#pragma once
#include <stddef.h>
#include <stdint.h>

// Reads the layers of a PSD: 8 bit RGB or grayscale, raw or RLE channels. Plain C,
// so it can be tested anywhere. "data" has to outlive the aga_psd
typedef struct {
	char name[256], blend[5];
	int left, top, width, height, hidden, folder; // folder: 0 layer, 1 folder, 2 its end
	int maskLeft, maskTop, maskWidth, maskHeight, maskFill, maskOff;
	double opacity; // 0 to 1, folders included
	int channels, ids[8];
	size_t offsets[8], lengths[8];
} aga_psd_layer;

typedef struct {
	const uint8_t *data;
	int width, height, gray, count;
	aga_psd_layer *layers; // back to front
} aga_psd;

// 0 on success
int aga_psd_open(const uint8_t *data, size_t length, aga_psd *psd);
// straight alpha RGBA of width * height, to be freed. NULL for anything unreadable
uint8_t *aga_psd_pixels(const aga_psd *psd, int index);
void aga_psd_close(aga_psd *psd);
