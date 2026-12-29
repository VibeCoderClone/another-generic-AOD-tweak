#import "AGAControls.h"
#import "AGACanvas.h"
#import "AGADesignIcons.h"

static UIColor *AGADynamic(uint32_t light, uint32_t dark) {
	return [UIColor colorWithDynamicProvider:^(UITraitCollection *traits) {
		return AGAColor(traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light);
	}];
}
UIColor *AGAInk(void) { return AGADynamic(0x1c1c1e, 0xf4f4f5); }
UIColor *AGAPaper(void) { return AGADynamic(0xffffff, 0x121214); }

// the design's typeface when the device has it
UIFont *AGAFont(CGFloat size) {
	return [UIFont fontWithName:@"SpaceGrotesk-SemiBold" size:size] ?: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
}

UILabel *AGAText(UIView *parent, CGRect frame, NSString *text, CGFloat size, UIColor *color) {
	UILabel *label = [[UILabel alloc] initWithFrame:frame];
	label.text = text;
	label.font = AGAFont(size);
	label.textColor = color;
	label.textAlignment = NSTextAlignmentCenter;
	label.numberOfLines = 0;
	[parent addSubview:label];
	return label;
}

// icon only, title only, or the icon above the title
UIButton *AGAButton(UIView *parent, CGRect frame, NSString *title, NSString *icon, void (^tap)(UIButton *)) {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
	button.frame = frame;
	button.accessibilityLabel = title ?: icon;
	[button addAction:[UIAction actionWithHandler:^(UIAction *action) {
		if (tap) tap((UIButton *)action.sender);
	}] forControlEvents:UIControlEventTouchUpInside];
	if (title && icon) {
		UIImageView *image = [[UIImageView alloc] initWithImage:AGADesignIcon(icon, 24, UIColor.whiteColor, 2)];
		[button addSubview:image];
		UILabel *label = AGAText(button, CGRectMake(8, 0, frame.size.width - 16, 36), title, 14, UIColor.whiteColor);
		CGFloat tall = ceil([label sizeThatFits:CGSizeMake(frame.size.width - 16, CGFLOAT_MAX)].height);
		CGFloat top = floor((frame.size.height - 24 - 4 - tall) / 2);
		image.center = CGPointMake(frame.size.width / 2, top + 12);
		label.frame = CGRectMake(8, top + 28, frame.size.width - 16, tall);
	} else if (icon) {
		[button setImage:AGADesignIcon(icon, 22, UIColor.whiteColor, 2) forState:UIControlStateNormal];
	} else {
		[button setTitle:title forState:UIControlStateNormal];
		[button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
		button.titleLabel.font = AGAFont(15);
	}
	[parent addSubview:button];
	return button;
}

#pragma mark - Momentum

@implementation AGAMomentum {
	CADisplayLink *_link;
	CGPoint _velocity;
	CFTimeInterval _last;
	BOOL (^_step)(CGPoint move);
	void (^_done)(void);
}
- (instancetype)init {
	// touching the canvas stops whatever is still coasting
	if ((self = [super init])) [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(stop) name:@"AGAStopMomentum" object:nil];
	return self;
}
- (void)start:(CGPoint)velocity step:(BOOL (^)(CGPoint move))step done:(void (^)(void))done {
	[self stop];
	_velocity = velocity;
	_step = [step copy];
	_done = [done copy];
	_last = CACurrentMediaTime();
	_link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
	[_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	// a slow release doesn't coast
	if (hypot(velocity.x, velocity.y) < 60) [self stop];
}
- (void)tick:(CADisplayLink *)link {
	double passed = MAX(0, link.timestamp - _last);
	_last = link.timestamp;
	BOOL moved = !_step || _step(CGPointMake(_velocity.x * passed, _velocity.y * passed));
	double slow = pow(UIScrollViewDecelerationRateNormal, passed * 1000);
	_velocity = CGPointMake(_velocity.x * slow, _velocity.y * slow);
	if (!moved || hypot(_velocity.x, _velocity.y) < 10) [self stop];
}
- (void)stop {
	if (!_link) return;
	[_link invalidate];
	_link = nil;
	void (^done)(void) = _done;
	_step = nil;
	_done = nil;
	if (done) done();
}
@end

#pragma mark - Ruler

@implementation AGARuler {
	double _raw;
	AGAMomentum *_momentum;
}
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.opaque = NO;
		self.contentMode = UIViewContentModeRedraw;
		_step = 1;
		[self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)]];
	}
	return self;
}
- (void)setValue:(double)value {
	_value = _raw = value;
	[self setNeedsDisplay];
}
- (double)clamped:(double)value {
	return _max > _min ? MIN(_max, MAX(_min, value)) : value;
}
- (BOOL)moveBy:(CGPoint)move {
	double before = _raw;
	_raw = [self clamped:_raw - (_vertical ? move.y : move.x) / 5 * _step];
	double value = _raw;
	if (value != _value) {
		_value = value;
		[self setNeedsDisplay];
		if (self.changed) self.changed(value);
	}
	return _raw != before;
}
- (void)snap {
	double value = [self clamped:round(_raw / _step) * _step];
	if (value != _value) {
		self.value = value;
		if (self.changed) self.changed(value);
	}
	if (self.ended) self.ended();
}
- (void)dragged:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self];
	[pan setTranslation:CGPointZero inView:self];
	[self moveBy:move];
	if (pan.state == UIGestureRecognizerStateCancelled) [self snap];
	if (pan.state != UIGestureRecognizerStateEnded) return;
	if (!_momentum) _momentum = [AGAMomentum new];
	CGPoint velocity = [pan velocityInView:self];
	__weak __typeof__(self) weakSelf = self;
	// along the ruler only, so a sideways flick can't keep it running
	[_momentum start:_vertical ? CGPointMake(0, velocity.y) : CGPointMake(velocity.x, 0)
		step:^BOOL(CGPoint step) { return [weakSelf moveBy:step]; }
		done:^{ [weakSelf snap]; }];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[super touchesBegan:touches withEvent:event];
	[_momentum stop];
}
- (void)willMoveToWindow:(UIWindow *)window {
	[super willMoveToWindow:window];
	if (!window) [_momentum stop];
}
- (void)drawRect:(CGRect)rect {
	CGSize size = self.bounds.size;
	CGFloat length = _vertical ? size.height : size.width, middle = length / 2;
	double ticks = _value / _step * 5 / 14;
	for (int i = -20; i <= 20; i++) {
		double index = floor(ticks) + i;
		CGFloat at = middle + (index - ticks) * (_vertical ? 10 : 14);
		if (at < 0 || at > length) continue;
		BOOL major = ((long long)index % 5) == 0;
		// the fade at the start only appears once there is something behind it
		CGFloat fade = MIN(1, (at > middle || _min < 0 || _value > 5 ? MIN(at, length - at) : length - at) / 80);
		[[UIColor colorWithWhite:0.65 alpha:MAX(0, fade) * (major ? 1 : 0.6)] setFill];
		CGFloat tall = major ? 1 : 0.5;
		if (_vertical) UIRectFillUsingBlendMode(CGRectMake(size.width * 0.15, at, size.width * 0.7, 1), kCGBlendModeNormal);
		else UIRectFillUsingBlendMode(CGRectMake(at, size.height * (1 - tall) / 2, major ? 3 : 2, size.height * tall), kCGBlendModeNormal);
	}
}
@end

@implementation AGADial
- (void)drawRect:(CGRect)rect {
	CGFloat radius = 260;
	CGPoint middle = CGPointMake(self.bounds.size.width / 2, radius + 24);
	int first = (int)floor((self.value - 45) / 3) * 3;
	for (int degrees = first; degrees <= self.value + 45; degrees += 3) {
		double offset = degrees - self.value, angle = -M_PI_2 + offset * M_PI / 180;
		BOOL major = degrees % 15 == 0;
		CGFloat fade = MAX(0, 1 - fabs(offset) / 42), length = major ? 24 : 14;
		UIColor *color = [UIColor colorWithWhite:major ? 1 : 0.65 alpha:fade];
		UIBezierPath *tick = [UIBezierPath bezierPath];
		[tick moveToPoint:CGPointMake(middle.x + cos(angle) * radius, middle.y + sin(angle) * radius)];
		[tick addLineToPoint:CGPointMake(middle.x + cos(angle) * (radius - length), middle.y + sin(angle) * (radius - length))];
		tick.lineWidth = 2;
		[color setStroke];
		[tick stroke];
		if (!major) continue;
		NSString *text = @(degrees).stringValue;
		NSDictionary *style = @{NSFontAttributeName: AGAFont(12), NSForegroundColorAttributeName: color};
		CGSize size = [text sizeWithAttributes:style];
		[text drawAtPoint:CGPointMake(middle.x + cos(angle) * (radius - 40) - size.width / 2, middle.y + sin(angle) * (radius - 40) - size.height / 2) withAttributes:style];
	}
}
@end

#pragma mark - Pad

@implementation AGAPad
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = AGAColor(AGA_TILE);
		self.layer.cornerRadius = 20;
		self.layer.borderWidth = 1;
		self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
		[self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)]];
	}
	return self;
}
- (void)dragged:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self];
	[pan setTranslation:CGPointZero inView:self];
	if (self.moved) self.moved(move);
	if (pan.state == UIGestureRecognizerStateEnded && self.ended) self.ended();
}
@end

#pragma mark - Colour wheel

// gray, white and black carry no hue, so the last one is kept across rebuilds of the wheel
static CGFloat AGAWheelHue;
static uint32_t AGAWheelRgb;

@implementation AGAWheel {
	CGFloat _hue, _saturation, _brightness;
	BOOL _ring;
}
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.opaque = NO;
		UILongPressGestureRecognizer *touch = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(touched:)];
		touch.minimumPressDuration = 0;
		[self addGestureRecognizer:touch];
	}
	return self;
}
- (void)setRgb:(uint32_t)rgb {
	_rgb = rgb;
	[AGAColor(rgb) getHue:&_hue saturation:&_saturation brightness:&_brightness alpha:NULL];
	BOOL gray = ((rgb >> 16) & 0xff) == ((rgb >> 8) & 0xff) && ((rgb >> 8) & 0xff) == (rgb & 0xff);
	if (gray || rgb == AGAWheelRgb) _hue = AGAWheelHue;
	[self setNeedsDisplay];
}
// the hue corner points at the hue on the ring, white and black follow it round
- (void)corners:(CGPoint *)points {
	CGPoint middle = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	CGFloat radius = self.bounds.size.width / 2 - 26;
	CGFloat tip = (_hue - 0.25) * M_PI * 2;
	for (int i = 0; i < 3; i++) {
		CGFloat angle = tip - i * M_PI * 2 / 3;
		points[i] = CGPointMake(middle.x + cos(angle) * radius, middle.y + sin(angle) * radius);
	}
}
- (void)touched:(UILongPressGestureRecognizer *)touch {
	CGPoint point = [touch locationInView:self];
	CGPoint middle = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	if (touch.state == UIGestureRecognizerStateBegan) _ring = hypot(point.x - middle.x, point.y - middle.y) > self.bounds.size.width / 2 - 26;
	if (_ring) {
		_hue = fmod(atan2(point.y - middle.y, point.x - middle.x) / (M_PI * 2) + 1.25, 1);
	} else {
		CGPoint p[3];
		[self corners:p];
		double d = (p[1].y - p[2].y) * (p[0].x - p[2].x) + (p[2].x - p[1].x) * (p[0].y - p[2].y);
		double a = MAX(0, ((p[1].y - p[2].y) * (point.x - p[2].x) + (p[2].x - p[1].x) * (point.y - p[2].y)) / d);
		double b = MAX(0, ((p[2].y - p[0].y) * (point.x - p[2].x) + (p[0].x - p[2].x) * (point.y - p[2].y)) / d);
		_brightness = MIN(1, a + b);
		_saturation = a + b > 0 ? a / (a + b) : 0;
	}
	CGFloat r, g, bl;
	[[UIColor colorWithHue:_hue saturation:_saturation brightness:_brightness alpha:1] getRed:&r green:&g blue:&bl alpha:NULL];
	_rgb = (uint32_t)lround(r * 255) << 16 | (uint32_t)lround(g * 255) << 8 | (uint32_t)lround(bl * 255);
	AGAWheelHue = _hue;
	AGAWheelRgb = _rgb;
	[self setNeedsDisplay];
	if (self.picked) self.picked(_rgb);
	if (touch.state == UIGestureRecognizerStateEnded && self.ended) self.ended();
}
// the hue ring never changes, so it is drawn once
- (UIImage *)ring {
	static UIImage *ring;
	CGSize size = self.bounds.size;
	if (ring && CGSizeEqualToSize(ring.size, size)) return ring;
	CGPoint middle = CGPointMake(size.width / 2, size.height / 2);
	CGFloat radius = size.width / 2 - 12;
	ring = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		for (int i = 0; i < 360; i++) {
			UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:middle radius:radius startAngle:(i - 90) * M_PI / 180 endAngle:(i - 88.5) * M_PI / 180 clockwise:YES];
			arc.lineWidth = 24;
			[[UIColor colorWithHue:i / 360.0 saturation:1 brightness:1 alpha:1] setStroke];
			[arc stroke];
		}
	}];
	return ring;
}
- (void)drawRect:(CGRect)rect {
	CGContextRef context = UIGraphicsGetCurrentContext();
	CGPoint middle = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	CGFloat radius = self.bounds.size.width / 2 - 12;
	[[self ring] drawAtPoint:CGPointZero];
	CGPoint p[3];
	[self corners:p];
	CGContextSaveGState(context);
	UIBezierPath *triangle = [UIBezierPath bezierPath];
	[triangle moveToPoint:p[0]];
	[triangle addLineToPoint:p[1]];
	[triangle addLineToPoint:p[2]];
	[triangle addClip];
	// black, then the hue and white each fade in towards their own corner and add up
	[UIColor.blackColor setFill];
	[triangle fill];
	CGContextSetBlendMode(context, kCGBlendModePlusLighter);
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	UIColor *tips[2] = {[UIColor colorWithHue:_hue saturation:1 brightness:1 alpha:1], [UIColor colorWithRed:1 green:1 blue:1 alpha:1]};
	for (int i = 0; i < 2; i++) {
		CGPoint other = p[1 - i];
		CGPoint base = CGPointMake((other.x + p[2].x) / 2, (other.y + p[2].y) / 2);
		NSArray *stops = @[(id)[UIColor colorWithRed:0 green:0 blue:0 alpha:1].CGColor, (id)tips[i].CGColor];
		CGGradientRef shade = CGGradientCreateWithColors(space, (__bridge CFArrayRef)stops, NULL);
		CGContextDrawLinearGradient(context, shade, base, p[i], 0);
		CGGradientRelease(shade);
	}
	CGColorSpaceRelease(space);
	CGContextRestoreGState(context);
	double a = _brightness * _saturation, b = _brightness - a, angle = (_hue - 0.25) * M_PI * 2;
	CGPoint marks[2] = {
		CGPointMake(p[2].x + a * (p[0].x - p[2].x) + b * (p[1].x - p[2].x), p[2].y + a * (p[0].y - p[2].y) + b * (p[1].y - p[2].y)),
		CGPointMake(middle.x + cos(angle) * radius, middle.y + sin(angle) * radius)};
	for (int i = 0; i < 2; i++) {
		UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(marks[i].x - 8, marks[i].y - 8, 16, 16)];
		ring.lineWidth = 2;
		[UIColor.whiteColor setStroke];
		[ring stroke];
	}
}
@end

#pragma mark - Gradient

#define AGA_INSET 40

@implementation AGAGradientPad {
	NSInteger _held;
	BOOL _dragged;
}
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.opaque = NO;
		self.contentMode = UIViewContentModeRedraw;
		UILongPressGestureRecognizer *touch = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(touched:)];
		touch.minimumPressDuration = 0;
		[self addGestureRecognizer:touch];
	}
	return self;
}
- (CGPoint)point:(NSUInteger)i {
	CGRect box = CGRectInset(self.bounds, AGA_INSET, AGA_INSET);
	return CGPointMake(box.origin.x + _points[i * 2].doubleValue * box.size.width, box.origin.y + _points[i * 2 + 1].doubleValue * box.size.height);
}
- (void)touched:(UILongPressGestureRecognizer *)touch {
	CGPoint at = [touch locationInView:self];
	CGRect box = CGRectInset(self.bounds, AGA_INSET, AGA_INSET);
	if (touch.state == UIGestureRecognizerStateBegan) {
		CGPoint a = [self point:0], b = [self point:1];
		_held = hypot(at.x - a.x, at.y - a.y) < hypot(at.x - b.x, at.y - b.y) ? 0 : 1;
		_dragged = NO;
		return;
	}
	// a cancelled drag still has to be saved, a cancelled tap does nothing
	if (touch.state == UIGestureRecognizerStateEnded || touch.state == UIGestureRecognizerStateCancelled) {
		if (_dragged) {
			if (self.ended) self.ended();
		} else if (touch.state == UIGestureRecognizerStateEnded && self.chosen) {
			self.chosen(_held);
		}
		return;
	}
	CGPoint old = [self point:_held];
	if (!_dragged && hypot(at.x - old.x, at.y - old.y) < 8) return;
	_dragged = YES;
	NSMutableArray *points = [_points mutableCopy];
	points[_held * 2] = @((at.x - box.origin.x) / box.size.width);
	points[_held * 2 + 1] = @((at.y - box.origin.y) / box.size.height);
	self.points = points;
	if (self.moved) self.moved(points);
	[self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
	CGContextRef context = UIGraphicsGetCurrentContext();
	CGPoint a = [self point:0], b = [self point:1];
	CGContextSaveGState(context);
	[[UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds, AGA_INSET, AGA_INSET) cornerRadius:36] addClip];
	NSArray *stops = @[(id)AGAColor(_colors[0].unsignedIntValue).CGColor, (id)AGAColor(_colors[1].unsignedIntValue).CGColor];
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)stops, NULL);
	CGContextDrawLinearGradient(context, gradient, a, b, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
	CGGradientRelease(gradient);
	CGColorSpaceRelease(space);
	CGContextRestoreGState(context);
	UIBezierPath *line = [UIBezierPath bezierPath];
	[line moveToPoint:a];
	[line addLineToPoint:b];
	line.lineWidth = 2;
	[UIColor.whiteColor setStroke];
	[line stroke];
	for (int i = 0; i < 2; i++) {
		CGPoint p = i ? b : a;
		UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x - 15, p.y - 15, 30, 30)];
		[AGAColor(_colors[i].unsignedIntValue) setFill];
		[dot fill];
		dot.lineWidth = 3;
		[dot stroke];
	}
}
@end
