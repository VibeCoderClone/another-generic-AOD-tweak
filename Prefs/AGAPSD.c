#include "AGAPSD.h"
#include <stdlib.h>
#include <string.h>

typedef struct { const uint8_t *d; size_t n, at; int bad; } reader;

static uint32_t take(reader *r, int bytes) {
	uint32_t v = 0;
	if (r->bad || r->n - r->at < (size_t)bytes) { r->bad = 1; return 0; }
	while (bytes--) v = v << 8 | r->d[r->at++];
	return v;
}
static void skip(reader *r, size_t bytes) {
	if (r->bad || r->n - r->at < bytes) r->bad = 1;
	else r->at += bytes;
}
static int signature(const uint8_t *p) {
	return !memcmp(p, "8BIM", 4) || !memcmp(p, "8B64", 4);
}

// the "luni" name, UTF-16 to UTF-8
static void unicodeName(reader r, char *out) {
	uint32_t count = take(&r, 4);
	size_t n = 0;
	for (uint32_t i = 0; i < count && !r.bad && n < 250; i++) {
		uint32_t c = take(&r, 2);
		if (c >= 0xd800 && c < 0xdc00 && i + 1 < count) {
			c = 0x10000 + ((c - 0xd800) << 10) + (take(&r, 2) - 0xdc00);
			i++;
		}
		if (!c) break;
		if (c < 0x80) out[n++] = c;
		else if (c < 0x800) { out[n++] = 0xc0 | c >> 6; out[n++] = 0x80 | (c & 63); }
		else if (c < 0x10000) { out[n++] = 0xe0 | c >> 12; out[n++] = 0x80 | (c >> 6 & 63); out[n++] = 0x80 | (c & 63); }
		else { out[n++] = 0xf0 | c >> 18; out[n++] = 0x80 | (c >> 12 & 63); out[n++] = 0x80 | (c >> 6 & 63); out[n++] = 0x80 | (c & 63); }
	}
	out[n] = 0;
}

static void record(reader *r, aga_psd_layer *l) {
	l->top = take(r, 4); l->left = take(r, 4);
	l->height = (int)take(r, 4) - l->top; l->width = (int)take(r, 4) - l->left;
	int channels = take(r, 2);
	for (int i = 0; i < channels && !r->bad; i++) {
		int id = (int16_t)take(r, 2);
		size_t length = take(r, 4);
		if (l->channels < 8) { l->ids[l->channels] = id; l->lengths[l->channels++] = length; }
		else r->bad = 1;
	}
	skip(r, 4);
	for (int i = 0; i < 4; i++) l->blend[i] = take(r, 1);
	l->opacity = take(r, 1) / 255.0;
	skip(r, 1);
	l->hidden = (take(r, 1) & 2) != 0;
	skip(r, 1);
	size_t extra = take(r, 4);
	if (r->bad || r->n - r->at < extra) { r->bad = 1; return; }
	reader e = { r->d, r->at + extra, r->at, 0 };
	r->at += extra;
	size_t mask = take(&e, 4), maskEnd = e.at + mask;
	if (mask >= 18) {
		l->maskTop = take(&e, 4); l->maskLeft = take(&e, 4);
		l->maskHeight = (int)take(&e, 4) - l->maskTop; l->maskWidth = (int)take(&e, 4) - l->maskLeft;
		l->maskFill = take(&e, 1);
		l->maskOff = (take(&e, 1) & 2) != 0;
	}
	if (maskEnd > e.n) return;
	e.at = maskEnd;
	skip(&e, take(&e, 4)); // blending ranges
	size_t length = take(&e, 1);
	if (!e.bad && e.n - e.at >= length) memcpy(l->name, e.d + e.at, length);
	skip(&e, ((length + 4) & ~(size_t)3) - 1);
	while (!e.bad && e.n - e.at >= 12 && signature(e.d + e.at)) {
		skip(&e, 4);
		uint32_t key = take(&e, 4), size = take(&e, 4);
		if (e.bad || e.n - e.at < size) break;
		reader block = { e.d, e.at + size, e.at, 0 };
		if (key == 0x6c756e69) unicodeName(block, l->name); // luni
		if (key == 0x6c736374) { // lsct, a folder or where one ends
			uint32_t type = take(&block, 4);
			l->folder = type == 3 ? 2 : type ? 1 : 0;
		}
		e.at += size;
		// writers disagree on the padding
		for (int i = 0; i < 3 && e.n - e.at >= 4 && !signature(e.d + e.at); i++) e.at++;
	}
}

int aga_psd_open(const uint8_t *data, size_t length, aga_psd *psd) {
	memset(psd, 0, sizeof(*psd));
	reader r = { data, length, 0, 0 };
	if (length < 26 || memcmp(data, "8BPS", 4)) return -1;
	skip(&r, 4);
	if (take(&r, 2) != 1) return -1; // 2 is PSB
	skip(&r, 8);
	psd->height = take(&r, 4); psd->width = take(&r, 4);
	int depth = take(&r, 2), mode = take(&r, 2);
	if (depth != 8 || (mode != 1 && mode != 3) || psd->width < 1 || psd->height < 1) return -2;
	psd->gray = mode == 1;
	psd->data = data;
	skip(&r, take(&r, 4)); // color mode
	skip(&r, take(&r, 4)); // resources
	if (!take(&r, 4)) return r.bad ? -1 : 0; // no layers section
	if (!take(&r, 4)) return r.bad ? -1 : 0; // no layer info
	int count = abs((int16_t)take(&r, 2));
	if (r.bad || count > 2000) return -1;
	psd->layers = calloc(count ? count : 1, sizeof(aga_psd_layer));
	if (!psd->layers) return -1;
	psd->count = count;
	for (int i = 0; i < count && !r.bad; i++) record(&r, &psd->layers[i]);
	// the pixels follow all the records, in the same order
	for (int i = 0; i < count && !r.bad; i++) {
		for (int c = 0; c < psd->layers[i].channels; c++) {
			psd->layers[i].offsets[c] = r.at;
			skip(&r, psd->layers[i].lengths[c]);
		}
	}
	if (r.bad) { aga_psd_close(psd); return -1; }
	// front to back, so each folder comes before what is in it
	double opacity[64] = {1};
	int hidden[64] = {0}, depthNow = 0;
	for (int i = count - 1; i >= 0; i--) {
		aga_psd_layer *l = &psd->layers[i];
		if (l->folder == 2) { if (depthNow) depthNow--; continue; }
		double o = l->opacity * opacity[depthNow];
		int h = l->hidden || hidden[depthNow];
		if (l->folder == 1 && depthNow < 63) { depthNow++; opacity[depthNow] = o; hidden[depthNow] = h; }
		l->opacity = o;
		l->hidden = h;
	}
	return 0;
}

// one channel into every "step"th byte of out
static int channel(const uint8_t *d, size_t n, int w, int h, uint8_t *out, int step) {
	reader r = { d, n, 0, 0 };
	int compression = take(&r, 2);
	size_t total = (size_t)w * h;
	if (r.bad || compression > 1) return 0;
	if (!compression) {
		if (n - 2 < total) return 0;
		for (size_t i = 0; i < total; i++) out[i * step] = d[2 + i];
		return 1;
	}
	reader sizes = r;
	skip(&r, (size_t)h * 2);
	for (int y = 0; y < h && !r.bad; y++) {
		size_t size = take(&sizes, 2), start = r.at;
		skip(&r, size);
		if (r.bad) break;
		size_t i = start, end = start + size;
		int x = 0;
		uint8_t *row = out + (size_t)y * w * step;
		while (i < end && x < w) {
			int code = (int8_t)d[i++];
			if (code >= 0) for (int k = 0; k <= code && i < end && x < w; k++) row[x++ * step] = d[i++];
			else if (code != -128 && i < end) {
				uint8_t v = d[i++];
				for (int k = 0; k <= -code && x < w; k++) row[x++ * step] = v;
			}
		}
	}
	return !r.bad;
}

uint8_t *aga_psd_pixels(const aga_psd *psd, int index) {
	const aga_psd_layer *l = &psd->layers[index];
	int w = l->width, h = l->height;
	if (l->folder || w < 1 || h < 1 || w > 16384 || h > 16384 || (size_t)w * h > 40000000) return NULL;
	uint8_t *out = malloc((size_t)w * h * 4);
	if (!out) return NULL;
	memset(out, 255, (size_t)w * h * 4);
	int colors = 0;
	for (int c = 0; c < l->channels; c++) {
		int id = l->ids[c];
		const uint8_t *d = psd->data + l->offsets[c];
		if (id >= -1 && id < (psd->gray ? 1 : 3)) {
			if (!channel(d, l->lengths[c], w, h, out + (id < 0 ? 3 : id), 4)) { free(out); return NULL; }
			colors += id >= 0;
		}
	}
	if (colors < (psd->gray ? 1 : 3)) { free(out); return NULL; }
	if (psd->gray) for (size_t i = 0; i < (size_t)w * h; i++) out[i * 4 + 1] = out[i * 4 + 2] = out[i * 4];
	// the layer mask has a rectangle of its own
	for (int c = 0; c < l->channels; c++) {
		int mw = l->maskWidth, mh = l->maskHeight;
		if (l->ids[c] != -2 || l->maskOff || mw < 0 || mh < 0 || mw > 16384 || mh > 16384) continue;
		uint8_t *mask = malloc((size_t)mw * mh + 1);
		if (mask && channel(psd->data + l->offsets[c], l->lengths[c], mw, mh, mask, 1)) {
			for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
				int mx = x + l->left - l->maskLeft, my = y + l->top - l->maskTop;
				int m = mx >= 0 && my >= 0 && mx < mw && my < mh ? mask[(size_t)my * mw + mx] : l->maskFill;
				uint8_t *a = &out[((size_t)y * w + x) * 4 + 3];
				*a = *a * m / 255;
			}
		}
		free(mask);
	}
	return out;
}

void aga_psd_close(aga_psd *psd) {
	free(psd->layers);
	psd->layers = NULL;
	psd->count = 0;
}
