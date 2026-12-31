#import <Foundation/Foundation.h>

// Keyframe easing curves. A curve is a path on the design's graph grid: time runs
// from x 24 to 270, the value from y 288 (start) to 24 (end). It may leave that
// range to overshoot. Only absolute M, L, H, V, C and Q, and x never goes back.
// The editor draws the same path that playback follows.

#define AGA_GRAPH_MAX 4096
// 16 elastic steps are the longest curve the editor makes
#define AGA_GRAPH_SEGMENTS 96

typedef struct {
	double x[4], y[4];
} AGASegment;

// the path as cubics, at most count of them
static inline int AGAGraphParse(const char *path, AGASegment *out, int count) {
	double x = 0, y = 0;
	int used = 0;
	char command = 0;
	while (*path && used < count) {
		if (*path == ' ') { path++; continue; }
		if (strchr("MLHVCQ", *path)) { command = *path++; continue; }
		int wanted = command == 'C' ? 6 : command == 'Q' ? 4 : command == 'H' || command == 'V' ? 1 : 2;
		double v[6] = {0};
		for (int i = 0; i < wanted; i++) {
			char *end;
			v[i] = strtod(path, &end);
			if (end == path || !isfinite(v[i])) return used;
			path = end;
		}
		if (!command) return used;
		if (command == 'M') { x = v[0]; y = v[1]; command = 'L'; continue; }
		double toX = command == 'H' ? v[0] : command == 'V' ? x : v[wanted - 2];
		double toY = command == 'V' ? v[0] : command == 'H' ? y : v[wanted - 1];
		AGASegment segment = {{x, x + (toX - x) / 3, x + (toX - x) * 2 / 3, toX}, {y, y + (toY - y) / 3, y + (toY - y) * 2 / 3, toY}};
		if (command == 'C') {
			segment = (AGASegment){{x, v[0], v[2], toX}, {y, v[1], v[3], toY}};
		} else if (command == 'Q') {
			segment = (AGASegment){{x, x + (v[0] - x) * 2 / 3, toX + (v[0] - toX) * 2 / 3, toX}, {y, y + (v[1] - y) * 2 / 3, toY + (v[1] - toY) * 2 / 3, toY}};
		}
		out[used++] = segment;
		x = toX;
		y = toY;
	}
	return used;
}

static inline double AGAGraphCubic(const double p[4], double s) {
	double r = 1 - s;
	return r * r * r * p[0] + 3 * r * r * s * p[1] + 3 * r * s * s * p[2] + s * s * s * p[3];
}

// the eased progress at time t (0 to 1), linear when there is no usable curve
static inline double AGAGraphSolve(const AGASegment *segments, int count, double t) {
	if (count <= 0 || t <= 0) return count > 0 ? (288 - segments[0].y[0]) / 264 : t;
	double x = 24 + 246 * t;
	for (int i = 0; i < count; i++) {
		// a jump has no width, so it is stepped over
		if (segments[i].x[3] <= x) continue;
		double low = 0, high = 1;
		for (int j = 0; j < 30; j++) {
			double middle = (low + high) / 2;
			if (AGAGraphCubic(segments[i].x, middle) < x) low = middle;
			else high = middle;
		}
		return (288 - AGAGraphCubic(segments[i].y, (low + high) / 2)) / 264;
	}
	return (288 - segments[count - 1].y[3]) / 264;
}

// parsed once, playback asks every frame
static inline NSData *AGAGraphSegments(NSString *path) {
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 64; });
	NSData *found = [cache objectForKey:path];
	if (found) return found;
	AGASegment segments[AGA_GRAPH_SEGMENTS];
	int count = AGAGraphParse(path.UTF8String, segments, AGA_GRAPH_SEGMENTS);
	found = [NSData dataWithBytes:segments length:count * sizeof(AGASegment)];
	[cache setObject:found forKey:path];
	return found;
}

static inline double AGAGraphProgress(NSString *path, double t) {
	NSData *data = AGAGraphSegments(path);
	return AGAGraphSolve((const AGASegment *)data.bytes, (int)(data.length / sizeof(AGASegment)), t);
}

// a keyframe's third item: {"g": type, "p": preset, "d": path}
static inline BOOL AGAGraphValid(id graph) {
	if (![graph isKindOfClass:NSDictionary.class]) return NO;
	id g = graph[@"g"], p = graph[@"p"], d = graph[@"d"];
	return [g isKindOfClass:NSNumber.class] && [p isKindOfClass:NSNumber.class] && [d isKindOfClass:NSString.class] && [d length] <= AGA_GRAPH_MAX;
}
