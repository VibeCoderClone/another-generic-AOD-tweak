#import "AGAGraphPage.h"
#import "AGAControls.h"
#import "AGAGraph.h"

enum { AGAEaseGraph, AGABounceGraph, AGARandomGraph, AGAStepGraph };

#define AGA_CHOSEN 0x636366
#define AGA_GRID 0x48484a
#define AGA_HANDLE 0x8e8e93
#define AGA_LINEAR 3

static NSArray<NSArray<NSString *> *> *AGAPresetNames(void) {
	return @[@[@"In-out", @"In", @"Out", @"Linear"], @[@"Bounce", @"Elastic", @"Cyclic"], @[@"Random"], @[@"Steps", @"Elastic steps"]];
}

static CGPoint AGAPoint(double x, double y) {
	return CGPointMake(round(x * 100) / 100, round(y * 100) / 100);
}

static NSString *AGAPair(CGPoint p) {
	return [NSString stringWithFormat:@"%g %g", p.x, p.y];
}

#pragma mark - Building curves

// a fall, then parabolic rebounds. ends are where it touches the target, depths
// how far each rebound comes back, as a share of the whole move
static NSString *AGABouncePath(const double *ends, const double *depths, int rebounds) {
	NSMutableString *path = [NSMutableString stringWithFormat:@"M24 288Q%@ %@", AGAPair(AGAPoint((24 + ends[0]) / 2, 288)), AGAPair(AGAPoint(ends[0], 24))];
	for (int i = 1; i <= rebounds; i++) {
		// a quadratic reaches half way to its control point
		[path appendFormat:@"Q%@ %@", AGAPair(AGAPoint((ends[i - 1] + ends[i]) / 2, 24 + 528 * depths[i - 1])), AGAPair(AGAPoint(ends[i], 24))];
	}
	return path;
}

// smooth swings through the turning points. springy leaves the start at speed
static NSString *AGASwingPath(const CGPoint *points, int count, BOOL springy) {
	NSMutableString *path = [NSMutableString stringWithString:@"M24 288"];
	CGPoint from = CGPointMake(24, 288);
	for (int i = 0; i < count; i++) {
		CGPoint to = points[i];
		double wide = to.x - from.x;
		CGPoint first = springy && !i ? AGAPoint(from.x + wide * 0.28, from.y + (to.y - from.y) * 0.45) : AGAPoint(from.x + wide * 0.36, from.y);
		[path appendFormat:@"C%@ %@ %@", AGAPair(first), AGAPair(AGAPoint(to.x - wide * 0.36, to.y)), AGAPair(to)];
		from = to;
	}
	return path;
}

// n steps up to the target. first is where the first riser stands. elastic steps
// jump a little too far and settle, so the last one needs room before the end
static NSString *AGAStepPath(const double *levels, int n, double first, BOOL elastic) {
	double tread = (246 - first) / (n - (elastic ? 0.5 : 1));
	double blip = MIN(10, MIN(first, tread) * 0.3);
	NSMutableString *path = [NSMutableString stringWithString:@"M24 288"];
	for (int i = 0; i < n; i++) {
		double x = i == n - 1 && !elastic ? 270 : 24 + first + i * tread;
		double y = 288 - 264 * levels[i];
		[path appendFormat:@"H%g", AGAPoint(x, 0).x];
		if (elastic) [path appendFormat:@"V%gH%g", AGAPoint(0, y - 20).y, AGAPoint(x + blip, 0).x];
		[path appendFormat:@"V%g", AGAPoint(0, y).y];
	}
	if (elastic) [path appendString:@"H270"];
	return path;
}

static NSString *AGAPreset(NSInteger g, NSInteger p) {
	if (g == AGAEaseGraph) {
		return @[@"M24 288C171 288 123 24 270 24", @"M24 288C160 288 230 170 270 24", @"M24 288C64 142 134 24 270 24", @"M24 288C106 200 188 112 270 24"][p];
	}
	if (g == AGABounceGraph && p == 0) {
		// each rebound keeps half the speed: a quarter of the height, half the time
		double ends[] = {113.45, 202.91, 247.64, 270}, depths[] = {0.25, 0.0625, 0.015625};
		return AGABouncePath(ends, depths, 3);
	}
	if (g == AGABounceGraph && p == 1) {
		// swings past the target and back, smaller every time
		CGPoint points[] = {{78, -69}, {127, 58}, {176, 11}, {225, 29}, {270, 24}};
		return AGASwingPath(points, 5, YES);
	}
	if (g == AGABounceGraph) {
		CGPoint points[] = {{73.2, 24}, {122.4, 288}, {171.6, 24}, {220.8, 288}, {270, 24}};
		return AGASwingPath(points, 5, NO);
	}
	if (g == AGARandomGraph) return @"M24 288L60 120L96 210L130 60L170 250L205 90L240 180L270 24";
	double levels[] = {0.25, 0.5, 0.75, 1};
	return AGAStepPath(levels, 4, p ? 246 / 4.5 : 61.5, p == 1);
}

// elastic steps keep half a tread free at the end
static int AGAIntervals(NSInteger g, NSInteger p, double wide) {
	return MAX(2, MIN(16, (int)lround(246 / wide - (g == AGAStepGraph && p == 1 ? 0.5 : 0))));
}

// new random levels for an interval of this width, more of them when it is narrow
static NSString *AGARoll(NSInteger g, NSInteger p, double wide) {
	int n = AGAIntervals(g, p, wide);
	double levels[16];
	for (int i = 0; i < n - 1; i++) levels[i] = arc4random_uniform(1001) / 1000.0;
	if (g == AGARandomGraph) {
		NSMutableString *path = [NSMutableString stringWithFormat:@"M24 288L%@", AGAPair(AGAPoint(24 + wide, 24))];
		for (int i = 1; i < n - 1; i++) {
			[path appendFormat:@"L%@", AGAPair(AGAPoint(24 + wide + i * (246 - wide) / (n - 1), 288 - 264 * levels[i]))];
		}
		return [path stringByAppendingString:@"L270 24"];
	}
	// steps only climb
	for (int i = 1; i < n - 1; i++) {
		for (int j = i; j > 0 && levels[j] < levels[j - 1]; j--) {
			double swap = levels[j];
			levels[j] = levels[j - 1];
			levels[j - 1] = swap;
		}
	}
	levels[n - 1] = 1;
	return AGAStepPath(levels, n, wide, p == 1);
}

#pragma mark - Icons

static void AGAStrokeGraph(NSString *d, CGRect box, CGRect into, CGFloat width, UIColor *color) {
	NSData *data = AGAGraphSegments(d);
	const AGASegment *segments = data.bytes;
	int count = (int)(data.length / sizeof(AGASegment));
	CGFloat sx = into.size.width / box.size.width, sy = into.size.height / box.size.height;
	CGPoint (^at)(int, int) = ^(int i, int j) {
		return CGPointMake(into.origin.x + (segments[i].x[j] - box.origin.x) * sx, into.origin.y + (segments[i].y[j] - box.origin.y) * sy);
	};
	UIBezierPath *path = [UIBezierPath bezierPath];
	for (int i = 0; i < count; i++) {
		if (!i) [path moveToPoint:at(0, 0)];
		[path addCurveToPoint:at(i, 3) controlPoint1:at(i, 1) controlPoint2:at(i, 2)];
	}
	path.lineWidth = width;
	path.lineCapStyle = kCGLineCapRound;
	path.lineJoinStyle = kCGLineJoinRound;
	[color setStroke];
	[path stroke];
}

static UIImage *AGAGraphIcon(NSArray<NSString *> *paths, CGRect box, CGFloat side, BOOL null) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGRect all = CGRectMake(0, 0, side, side);
		for (NSString *d in paths) AGAStrokeGraph(d, box, all, 2, UIColor.whiteColor);
		if (!null) return;
		UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(all, side * 5 / 24, side * 5 / 24)];
		circle.lineWidth = 2;
		[UIColor.whiteColor setStroke];
		[circle stroke];
	}];
}

#pragma mark - Page

// kind: which handle, at: where it is drawn
typedef struct {
	int kind, index;
	CGPoint at;
	CGFloat size;
} AGADot;

enum { AGAAnchorDot, AGAControlDot, AGABounceDot, AGADepthDot, AGASwingDot, AGAIntervalDot };

@implementation AGAGraphPage {
	__weak AGACanvas *_canvas;
	NSInteger _g, _p;
	NSString *_d, *_seen;
	NSMutableDictionary<NSString *, NSString *> *_edits;
	NSArray<UIButton *> *_modes;
	UIView *_presets;
	UILabel *_hint;
	// the values at the bottom and top of the graph, wider when a curve overshoots
	double _low, _high;
	AGADot _dots[64];
	int _count, _dragged;
	double _wide;
}

- (instancetype)initWithCanvas:(AGACanvas *)canvas {
	if ((self = [super initWithFrame:CGRectMake(0, 0, 390, 400)])) {
		_canvas = canvas;
		_edits = [NSMutableDictionary dictionary];
		_dragged = -1;
		self.opaque = NO;
		self.contentMode = UIViewContentModeRedraw;
		UIImageView *mark = [[UIImageView alloc] initWithFrame:CGRectMake(16, 16, 44, 44)];
		mark.image = AGAGraphIcon(@[@"M3 3V21H21", @"M7 15L11 10L14 13L19 7"], CGRectMake(0, 0, 24, 24), 22, NO);
		mark.contentMode = UIViewContentModeCenter;
		mark.backgroundColor = AGAColor(AGA_TILE);
		mark.layer.cornerRadius = 22;
		[self addSubview:mark];
		UIView *column = [[UIView alloc] initWithFrame:CGRectMake(16, 72, 48, 180)];
		column.backgroundColor = AGAColor(AGA_TILE);
		column.layer.cornerRadius = 24;
		[self addSubview:column];
		NSArray *icons = @[@"M4 20C13 20 11 4 20 4", @"M3 20Q7 18 9 4Q12 12 14 4Q16 8 17.5 4Q19 6 21 4",
			@"M3 18L6 9L9 15L12 4L15 18L18 8L21 12", @"M3 20H9V14H15V8H21V4"];
		NSArray *names = @[@"Ease graph", @"Bounce graph", @"Random graph", @"Step graph"];
		NSMutableArray *modes = [NSMutableArray array];
		__weak __typeof__(self) weakSelf = self;
		for (NSInteger i = 0; i < 4; i++) {
			UIButton *button = AGAButton(column, CGRectMake(2, 2 + i * 44, 44, 44), nil, nil, ^(UIButton *sender) { [weakSelf choose:i preset:-1]; });
			[button setImage:AGAGraphIcon(@[icons[i]], CGRectMake(0, 0, 24, 24), 24, NO) forState:UIControlStateNormal];
			button.accessibilityLabel = names[i];
			button.layer.cornerRadius = 22;
			[modes addObject:button];
		}
		_modes = modes;
		_hint = AGAText(self, CGRectMake(80, 16, 206, 44), @"Needs two keyframes", 12, AGAColor(AGA_MUTED));
		[self reload];
	}
	return self;
}

- (void)reload {
	if (_dragged >= 0) return;
	NSMutableDictionary *element = _canvas.selected;
	NSDictionary *graph = [_canvas graphOf:element];
	BOOL ready = [_canvas hasTransition:element];
	_hint.hidden = ready;
	// only redraw for another curve, the playhead ticks all the time
	NSString *seen = !ready ? @"none" : graph ? [NSString stringWithFormat:@"%@ %@ %@", graph[@"g"], graph[@"p"], graph[@"d"]] : @"linear";
	if ([seen isEqual:_seen]) return;
	BOOL first = !_seen;
	_seen = seen;
	// without keyframes there is nothing to load, what is shown stays
	if (!ready && !first) return;
	_g = graph ? MIN(3, MAX(0, [graph[@"g"] integerValue])) : AGAEaseGraph;
	_p = graph ? MIN((NSInteger)AGAPresetNames()[_g].count - 1, MAX(0, [graph[@"p"] integerValue])) : AGA_LINEAR;
	_d = graph ? graph[@"d"] : AGAPreset(_g, _p);
	[self refresh];
}

#pragma mark Choosing

// preset -1 keeps the index, as far as the new type has that many
- (void)choose:(NSInteger)g preset:(NSInteger)p {
	BOOL tapped = p >= 0;
	if (!tapped) p = MIN(_p, (NSInteger)AGAPresetNames()[g].count - 1);
	NSString *key = [NSString stringWithFormat:@"%ld-%ld", (long)g, (long)p];
	// tapping a random or step preset again starts it over
	if (tapped && g >= AGARandomGraph && g == _g && p == _p) [_edits removeObjectForKey:key];
	_g = g;
	_p = p;
	_d = _edits[key] ?: AGAPreset(g, p);
	[self apply];
	[_canvas save];
	[self refresh];
}

- (void)apply {
	_edits[[NSString stringWithFormat:@"%ld-%ld", (long)_g, (long)_p]] = _d;
	NSMutableDictionary *element = _canvas.selected;
	if (![_canvas hasTransition:element]) return;
	// linear is what keyframes do without a curve
	NSDictionary *graph = _g == AGAEaseGraph && [_d isEqual:AGAPreset(AGAEaseGraph, AGA_LINEAR)] ? nil : @{@"g": @(_g), @"p": @(_p), @"d": _d};
	[_canvas setGraph:graph of:element];
	_seen = graph ? [NSString stringWithFormat:@"%@ %@ %@", graph[@"g"], graph[@"p"], graph[@"d"]] : @"linear";
	[_canvas setNeedsDisplay];
}

- (void)refresh {
	[_modes enumerateObjectsUsingBlock:^(UIButton *button, NSUInteger i, BOOL *stop) {
		button.backgroundColor = (NSInteger)i == _g ? AGAColor(AGA_CHOSEN) : UIColor.clearColor;
		button.selected = (NSInteger)i == _g;
	}];
	[_presets removeFromSuperview];
	NSArray *names = AGAPresetNames()[_g];
	CGFloat wide = names.count * 40 + 4 + (names.count > 3 ? 4 : 0);
	_presets = [[UIView alloc] initWithFrame:CGRectMake(195 - wide / 2, 344, wide, 40)];
	_presets.backgroundColor = AGAColor(AGA_TILE);
	_presets.layer.cornerRadius = 20;
	[self addSubview:_presets];
	__weak __typeof__(self) weakSelf = self;
	NSInteger g = _g;
	CGFloat gap = names.count > 1 ? (wide - 4 - names.count * 40) / (names.count - 1) : 0;
	for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
		UIButton *button = AGAButton(_presets, CGRectMake(2 + i * (40 + gap), 2, 40, 36), nil, nil, ^(UIButton *sender) { [weakSelf choose:g preset:i]; });
		button.accessibilityLabel = names[i];
		button.layer.cornerRadius = 18;
		button.backgroundColor = i == _p ? AGAColor(AGA_CHOSEN) : UIColor.clearColor;
		// random has no presets, its button is the empty sign
		UIImage *icon = g == AGARandomGraph ? AGAGraphIcon(@[@"M5 19L19 5"], CGRectMake(0, 0, 24, 24), 22, YES)
			: AGAGraphIcon(@[AGAPreset(g, i)], i == 1 && g == AGABounceGraph ? CGRectMake(12, -81, 270, 381) : CGRectMake(12, 12, 270, 288), 18, NO);
		[button setImage:icon forState:UIControlStateNormal];
	}
	[self measure];
	[self mark];
	[self setNeedsDisplay];
}

#pragma mark Graph

- (CGPoint)screen:(CGPoint)p {
	double value = (288 - p.y) / 264;
	return CGPointMake(80 + (p.x - 12) * 294 / 270, 83 + (_high - value) / (_high - _low) * 242);
}

- (void)measure {
	NSData *data = AGAGraphSegments(_d);
	const AGASegment *segments = data.bytes;
	double top = 24, bottom = 288;
	for (NSUInteger i = 0; i < data.length / sizeof(AGASegment); i++) {
		for (int j = 0; j <= 16; j++) {
			double y = AGAGraphCubic(segments[i].y, j / 16.0);
			top = MIN(top, y);
			bottom = MAX(bottom, y);
		}
	}
	_high = (288 - top) / 264;
	_low = (288 - bottom) / 264;
}

- (void)dot:(int)kind index:(int)index at:(CGPoint)at size:(CGFloat)size {
	if (_count < 64) _dots[_count++] = (AGADot){kind, index, at, size};
}

// places the handles of the curve shown
- (void)mark {
	NSData *data = AGAGraphSegments(_d);
	const AGASegment *s = data.bytes;
	int n = (int)(data.length / sizeof(AGASegment));
	_count = 0;
	if (!n) return;
	if (_g == AGAEaseGraph) {
		for (int i = 0; i < n; i++) {
			if (i) [self dot:AGAAnchorDot index:i * 3 at:CGPointMake(s[i].x[0], s[i].y[0]) size:10];
			[self dot:AGAControlDot index:i * 3 + 1 at:CGPointMake(s[i].x[1], s[i].y[1]) size:18];
			[self dot:AGAControlDot index:i * 3 + 2 at:CGPointMake(s[i].x[2], s[i].y[2]) size:18];
		}
	} else if (_g == AGABounceGraph && _p == 0) {
		for (int i = 0; i + 1 < n; i++) [self dot:AGABounceDot index:i at:CGPointMake(s[i].x[3], s[i].y[3]) size:12];
		// the control point of the first rebound sets the height of them all
		if (n > 1) [self dot:AGADepthDot index:0 at:CGPointMake((s[1].x[0] + s[1].x[3]) / 2, s[1].y[0] + (s[1].y[1] - s[1].y[0]) * 1.5) size:18];
	} else if (_g == AGABounceGraph) {
		for (int i = 0; i + 1 < n; i++) [self dot:AGASwingDot index:i at:CGPointMake(s[i].x[3], s[i].y[3]) size:14];
	} else if (_g == AGARandomGraph) {
		[self dot:AGAIntervalDot index:0 at:CGPointMake(s[0].x[3], s[0].y[3]) size:18];
	} else if (n > 1) {
		[self dot:AGAIntervalDot index:0 at:CGPointMake(s[1].x[3], s[1].y[3]) size:18];
	}
}

- (void)line:(CGPoint)from to:(CGPoint)to width:(CGFloat)width color:(UIColor *)color {
	UIBezierPath *path = [UIBezierPath bezierPath];
	[path moveToPoint:from];
	[path addLineToPoint:to];
	path.lineWidth = width;
	[color setStroke];
	[path stroke];
}

- (void)drawRect:(CGRect)rect {
	for (int i = 0; i <= 4; i++) {
		double x = 24 + i * 61.5, y = 24 + i * 66;
		[self line:[self screen:CGPointMake(x, 24)] to:[self screen:CGPointMake(x, 288)] width:1 color:AGAColor(AGA_GRID)];
		[self line:[self screen:CGPointMake(24, y)] to:[self screen:CGPointMake(270, y)] width:1 color:AGAColor(AGA_GRID)];
	}
	NSData *data = AGAGraphSegments(_d);
	const AGASegment *s = data.bytes;
	int n = (int)(data.length / sizeof(AGASegment));
	if (_g == AGAEaseGraph) {
		for (int i = 0; i < n; i++) {
			for (int end = 0; end < 2; end++) {
				[self line:[self screen:CGPointMake(s[i].x[end * 3], s[i].y[end * 3])] to:[self screen:CGPointMake(s[i].x[end + 1], s[i].y[end + 1])] width:1.5 color:AGAColor(AGA_HANDLE)];
			}
		}
	} else if (_g == AGABounceGraph && _p == 0 && _count && _dots[_count - 1].kind == AGADepthDot) {
		AGADot depth = _dots[_count - 1];
		CGPoint crest = CGPointMake(depth.at.x, (s[1].y[0] + depth.at.y) / 2);
		[self line:[self screen:crest] to:[self screen:depth.at] width:1.5 color:AGAColor(AGA_HANDLE)];
	}
	// the range maps design y onto the screen, the same way for every point
	CGPoint top = [self screen:CGPointMake(12, 24)], bottom = [self screen:CGPointMake(282, 288)];
	AGAStrokeGraph(_d, CGRectMake(12, 24, 270, 264), CGRectMake(top.x, top.y, bottom.x - top.x, bottom.y - top.y), 3, UIColor.whiteColor);
	for (int i = 0; i < _count; i++) {
		CGPoint at = [self screen:_dots[i].at];
		CGFloat size = _dots[i].size;
		UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(at.x - size / 2 - 1, at.y - size / 2 - 1, size + 2, size + 2)];
		ring.lineWidth = 2;
		[_dots[i].kind == AGAAnchorDot || _dots[i].kind == AGABounceDot ? UIColor.whiteColor : AGAColor(AGA_HANDLE) setFill];
		[UIColor.whiteColor setStroke];
		[ring fill];
		[ring stroke];
	}
}

#pragma mark Dragging

- (int)dotNear:(CGPoint)point {
	int found = -1;
	CGFloat best = 22;
	for (int i = 0; i < _count; i++) {
		CGPoint at = [self screen:_dots[i].at];
		CGFloat away = hypot(point.x - at.x, point.y - at.y);
		if (away > best) continue;
		best = away;
		found = i;
	}
	return found;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	_dragged = [self dotNear:[touches.anyObject locationInView:self]];
	if (_dragged >= 0 && _dots[_dragged].kind == AGAIntervalDot) _wide = _dots[_dragged].at.x - 24;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (_dragged < 0 || _dragged >= _count) return;
	CGPoint now = [touches.anyObject locationInView:self], before = [touches.anyObject previousLocationInView:self];
	AGADot dot = _dots[_dragged];
	double dx = (now.x - before.x) * 270 / 294, dy = (now.y - before.y) / 242 * (_high - _low) * 264;
	[self drag:dot by:CGPointMake(dx, dy)];
	[self apply];
	// the range stays put until the finger lifts, so the curve doesn't slide away under it
	[self mark];
	[self setNeedsDisplay];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (_dragged < 0) return;
	if (_dragged < _count && _dots[_dragged].kind == AGAIntervalDot) _d = AGARoll(_g, _p, _wide);
	_dragged = -1;
	[self apply];
	[_canvas save];
	[self measure];
	[self mark];
	[self setNeedsDisplay];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[self touchesEnded:touches withEvent:event];
}

static double AGAClamp(double value, double low, double high) {
	return MIN(MAX(value, low), MAX(low, high));
}

- (void)drag:(AGADot)dot by:(CGPoint)move {
	NSData *data = AGAGraphSegments(_d);
	const AGASegment *s = data.bytes;
	int n = MIN(32, (int)(data.length / sizeof(AGASegment))), i = dot.index;
	if (dot.kind == AGAIntervalDot) {
		// narrower means more intervals, and new ones every time the number changes
		int before = AGAIntervals(_g, _p, _wide);
		_wide = AGAClamp(_wide + move.x, 246.0 / 16, 123);
		if (AGAIntervals(_g, _p, _wide) != before) _d = AGARoll(_g, _p, _wide);
		return;
	}
	// a theme written by hand can hold more than the handles can rebuild
	if (dot.kind != AGAAnchorDot && dot.kind != AGAControlDot && i + 1 >= n) return;
	if (dot.kind == AGABounceDot || dot.kind == AGADepthDot) {
		double ends[32], depths[32];
		for (int k = 0; k < n; k++) ends[k] = s[k].x[3];
		for (int k = 1; k < n; k++) depths[k - 1] = (s[k].y[1] - s[k].y[0]) * 1.5 / 528;
		if (dot.kind == AGABounceDot) {
			ends[i] = AGAClamp(ends[i] + move.x, (i ? ends[i - 1] : 24) + 6, ends[i + 1] - 6);
		} else {
			double deepest = AGAClamp(depths[0] + move.y / 528, 0.01, 0.5), by = deepest / MAX(depths[0], 0.01);
			for (int k = 0; k < n - 1; k++) depths[k] = AGAClamp(depths[k] * by, 0, 0.5);
		}
		_d = AGABouncePath(ends, depths, n - 1);
		return;
	}
	if (dot.kind == AGASwingDot) {
		CGPoint points[32];
		for (int k = 0; k < n; k++) points[k] = CGPointMake(s[k].x[3], s[k].y[3]);
		double x = AGAClamp(points[i].x + move.x, (i ? points[i - 1].x : 24) + 6, points[i + 1].x - 6);
		points[i] = AGAPoint(x, AGAClamp(points[i].y + move.y, -108, 420));
		_d = AGASwingPath(points, n, _p == 1);
		return;
	}
	// ease: anchors at every third point, a handle stays between its anchors
	CGPoint p[97];
	p[0] = CGPointMake(s[0].x[0], s[0].y[0]);
	for (int k = 0; k < n; k++) {
		for (int j = 1; j < 4; j++) p[k * 3 + j] = CGPointMake(s[k].x[j], s[k].y[j]);
	}
	int last = n * 3;
	if (i <= 0 || i >= last) return;
	if (dot.kind == AGAAnchorDot) {
		double x = AGAClamp(p[i].x + move.x, p[i - 3].x, p[i + 3].x), y = AGAClamp(p[i].y + move.y, 24, 288);
		double byX = x - p[i].x, byY = y - p[i].y;
		p[i] = AGAPoint(x, y);
		for (int side = -1; side <= 1; side += 2) p[i + side] = AGAPoint(p[i + side].x + byX, AGAClamp(p[i + side].y + byY, 24, 288));
	} else {
		p[i] = AGAPoint(p[i].x + move.x, AGAClamp(p[i].y + move.y, 24, 288));
	}
	for (int k = 0; k < n; k++) {
		for (int j = 1; j < 3; j++) p[k * 3 + j].x = AGAClamp(p[k * 3 + j].x, p[k * 3].x, p[k * 3 + 3].x);
	}
	NSMutableString *path = [NSMutableString stringWithFormat:@"M%@", AGAPair(p[0])];
	for (int k = 0; k < n; k++) [path appendFormat:@"C%@ %@ %@", AGAPair(p[k * 3 + 1]), AGAPair(p[k * 3 + 2]), AGAPair(p[k * 3 + 3])];
	_d = path;
}

@end
