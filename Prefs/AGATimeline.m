#import "AGATimeline.h"
#import "AGAControls.h"
#import "AGADesignIcons.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

#define AGA_SECOND 39.0

@interface AGAClip : UIView
@property (nonatomic, strong) NSMutableDictionary *element;
@end
@implementation AGAClip
@end

// the design's wave: white, with the icon and name showing through in the clip's colour
@interface AGAWave : UIView
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) UIColor *ink;
@end
@implementation AGAWave
- (void)drawRect:(CGRect)rect {
	static const int swing[] = {12, 12, 9, 8, 10, 11, 7, 6, 9, 11, 8, 5, 12, 7, 10, 4, 9, 11, 6, 8};
	CGFloat width = self.bounds.size.width, step = 17.9;
	UIBezierPath *wave = [UIBezierPath bezierPath];
	[wave moveToPoint:CGPointMake(0, 18)];
	int count = (int)ceil(width / step);
	for (int i = 0; i < count; i++) [wave addQuadCurveToPoint:CGPointMake((i + 1) * step, 18) controlPoint:CGPointMake((i + 0.5) * step, 18 - swing[i % 20] * 2)];
	for (int i = count - 1; i >= 0; i--) [wave addQuadCurveToPoint:CGPointMake(i * step, 18) controlPoint:CGPointMake((i + 0.5) * step, 18 + swing[i % 20] * 2)];
	[wave closePath];
	UIImage *icon = AGADesignIcon(@"tab-audio", 16, UIColor.whiteColor, 2);
	NSDictionary *style = @{NSFontAttributeName: AGAFont(13), NSForegroundColorAttributeName: UIColor.whiteColor};
	[icon drawAtPoint:CGPointMake(10, 10)];
	[self.name drawAtPoint:CGPointMake(40, 9) withAttributes:style];
	[UIColor.whiteColor setFill];
	[wave fill];
	[wave addClip];
	[AGADesignIcon(@"tab-audio", 16, self.ink, 2) drawAtPoint:CGPointMake(10, 10)];
	[self.name drawAtPoint:CGPointMake(40, 9) withAttributes:@{NSFontAttributeName: AGAFont(13), NSForegroundColorAttributeName: self.ink}];
}
@end

// begins once the finger has rested for 0.1 s. Moving restarts the wait
@interface AGAHold : UIGestureRecognizer
@end
@implementation AGAHold {
	CGPoint _anchor;
}
- (void)wait {
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(pickUp) object:nil];
	[self performSelector:@selector(pickUp) withObject:nil afterDelay:0.1 inModes:@[NSRunLoopCommonModes]];
}
- (void)pickUp {
	if (self.state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateBegan;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (self.numberOfTouches > 1) return;
	_anchor = [touches.anyObject locationInView:nil];
	[self wait];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (self.state != UIGestureRecognizerStatePossible) {
		self.state = UIGestureRecognizerStateChanged;
		return;
	}
	CGPoint point = [touches.anyObject locationInView:nil];
	// a resting finger still trembles a little
	if (hypot(point.x - _anchor.x, point.y - _anchor.y) < 3) return;
	_anchor = point;
	[self wait];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}
- (void)reset {
	[super reset];
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(pickUp) object:nil];
}
// the scroll starting first must not stop the pick up, nor this the long press menu
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
@end

@interface AGATimeline () <UIContextMenuInteractionDelegate>
@end

@implementation AGATimeline {
	UIButton *_play;
	UILabel *_clock;
	UIView *_rows, *_head, *_dot;
	NSMutableArray<AGAClip *> *_clips;
	NSArray *_look;
	AGAMomentum *_momentum;
	BOOL _sideways;
	NSUInteger _count;
	CGFloat _scroll;
	double _from, _start, _length;
	NSInteger _edge;
	UIPanGestureRecognizer *_scrub;
	UIView *_end;
	BOOL _moved;
	double _width;
}

- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.opaque = NO;
		self.clipsToBounds = YES;
		self.contentMode = UIViewContentModeRedraw;
		_clips = [NSMutableArray array];
		_rows = [UIView new];
		[self addSubview:_rows];
		_play = [UIButton buttonWithType:UIButtonTypeCustom];
		_play.tintColor = AGAInk();
		_play.accessibilityLabel = @"Play";
		[_play addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
		[self addSubview:_play];
		_settings = [UIButton buttonWithType:UIButtonTypeCustom];
		_settings.tintColor = AGAInk();
		_settings.accessibilityLabel = @"Settings";
		[_settings setImage:[AGADesignIcon(@"settings", 22, UIColor.blackColor, 2) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
		[self addSubview:_settings];
		_clock = AGAText(self, CGRectMake(16, 24, 120, 20), @"00:00", 13, AGAInk());
		_clock.textAlignment = NSTextAlignmentLeft;
		_head = [UIView new];
		_dot = [UIView new];
		for (UIView *view in @[_head, _dot]) {
			view.backgroundColor = AGAColor(AGA_PLAYHEAD);
			view.userInteractionEnabled = NO;
			[self addSubview:view];
		}
		_dot.layer.cornerRadius = 6;
		_scrub = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scrubbed:)];
		[self addGestureRecognizer:_scrub];
		// marks where the timeline stops
		_end = [UIView new];
		_end.backgroundColor = [AGAInk() colorWithAlphaComponent:0.5];
		_end.userInteractionEnabled = NO;
		[self addSubview:_end];
	}
	return self;
}

- (void)toggle {
	[_momentum stop];
	if (_canvas.playing) [_canvas pause];
	else [_canvas play];
	[self update];
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat width = self.bounds.size.width;
	_play.frame = CGRectMake(width / 2 - 22, 12, 44, 44);
	_settings.frame = CGRectMake(width - 56, 12, 44, 44);
	_head.frame = CGRectMake(width / 2 - 1, 66, 2, self.bounds.size.height - 66);
	_dot.frame = CGRectMake(width / 2 - 6, 62, 12, 12);
	[self update];
}

- (void)reload {
	// this runs after every tap and save, and building the clips is expensive
	NSMutableArray *look = [NSMutableArray arrayWithObject:[NSValue valueWithNonretainedObject:_canvas.selected]];
	for (NSDictionary *element in _canvas.elements) {
		[look addObject:@[[NSValue valueWithNonretainedObject:element], element[@"type"] ?: @"", element[@"name"] ?: @"", element[@"text"] ?: @"", element[@"keys"] ?: @{}, element[@"start"] ?: @0, element[@"track"] ?: @""]];
	}
	if ([look isEqual:_look]) {
		[self update];
		return;
	}
	_look = look;
	for (AGAClip *clip in _clips) [clip removeFromSuperview];
	[_clips removeAllObjects];
	NSDictionary *colors = @{@"text": @0x5b4bd6, @"time": @0x5b4bd6, @"date": @0x5b4bd6, @"shape": @0xa94a16, @"picture": @0x1f7260, @"audio": @0x2f5fb0, @"pen": @0x8a2f6b};
	NSDictionary *icons = @{@"text": @"clip-text", @"time": @"clip-text", @"date": @"clip-text", @"shape": @"clip-shape", @"picture": @"clip-photo", @"audio": @"tab-audio", @"pen": @"vector-pen"};
	for (NSMutableDictionary *element in _canvas.elements.reverseObjectEnumerator) {
		NSString *type = element[@"type"];
		AGAClip *clip = [AGAClip new];
		clip.element = element;
		clip.backgroundColor = AGAColor(colors[type] ? [colors[type] unsignedIntValue] : 0x48484a);
		clip.layer.cornerRadius = 10;
		clip.clipsToBounds = YES;
		if (element == _canvas.selected) {
			clip.layer.borderWidth = 2;
			clip.layer.borderColor = AGAInk().CGColor;
		}
		// hand drawings and vector paths are both "pen"
		NSString *symbol = [type isEqual:@"pen"] && ![element[@"vector"] boolValue] ? @"hand-pen" : icons[type] ?: @"tab-object";
		UIImageView *icon = [[UIImageView alloc] initWithImage:AGADesignIcon(symbol, 16, UIColor.whiteColor, 2)];
		icon.frame = CGRectMake(10, 10, 16, 16);
		[clip addSubview:icon];
		NSString *name = element[@"name"] ?: element[@"text"] ?: @{@"picture": @"Photo"}[type] ?: type.capitalizedString;
		UILabel *label = AGAText(clip, CGRectMake(40, 8, 160, 20), name, 13, UIColor.whiteColor);
		label.textAlignment = NSTextAlignmentLeft;
		label.numberOfLines = 1;
		clip.accessibilityLabel = name;
		[clip addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
		[clip addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
		[clip addGestureRecognizer:[[AGAHold alloc] initWithTarget:self action:@selector(dragged:)]];
		if ([type isEqual:@"audio"]) {
			[icon removeFromSuperview];
			[label removeFromSuperview];
			// longer than any clip on screen, the clip cuts it off
			AGAWave *wave = [[AGAWave alloc] initWithFrame:CGRectMake(0, 0, 1200, 36)];
			wave.opaque = NO;
			wave.userInteractionEnabled = NO;
			wave.name = name;
			wave.ink = clip.backgroundColor;
			[clip addSubview:wave];
		}
		// a gem for every keyframe
		NSMutableSet *times = [NSMutableSet set];
		for (NSArray *track in [element[@"keys"] allValues]) {
			for (NSArray *key in track) [times addObject:key[0]];
		}
		for (NSNumber *time in times) {
			UIView *gem = [[UIView alloc] initWithFrame:CGRectMake((time.doubleValue - [element[@"start"] doubleValue]) * AGA_SECOND - 3, 27, 6, 6)];
			gem.backgroundColor = UIColor.whiteColor;
			gem.transform = CGAffineTransformMakeRotation(M_PI_4);
			[clip addSubview:gem];
		}
		[_rows addSubview:clip];
		[_clips addObject:clip];
	}
	[self update];
}

- (void)update {
	int seconds = (int)_canvas.time, total = (int)ceil(_canvas.length);
	_clock.text = [NSString stringWithFormat:@"%02d:%02d / %02d:%02d", seconds / 60, seconds % 60, total / 60, total % 60];
	// drawn once, this runs on every frame of a scroll
	static UIImage *play, *pause;
	if (!play) {
		play = [AGADesignIcon(@"play", 20, UIColor.blackColor, 0) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
		pause = [UIImage systemImageNamed:@"pause.fill"];
	}
	[_play setImage:_canvas.playing ? pause : play forState:UIControlStateNormal];
	CGFloat width = self.bounds.size.width, origin = width / 2 - _canvas.time * AGA_SECOND;
	_rows.frame = CGRectMake(0, 92, width, MAX(0, self.bounds.size.height - 92));
	_rows.clipsToBounds = YES;
	// the two halves of a split share a track, and so a row
	NSMutableArray *tracks = [NSMutableArray array];
	for (AGAClip *clip in _clips) {
		id track = clip.element[@"track"] ?: [NSValue valueWithNonretainedObject:clip.element];
		NSUInteger row = [tracks indexOfObject:track];
		if (row == NSNotFound) {
			row = tracks.count;
			[tracks addObject:track];
		}
		double start = [clip.element[@"start"] doubleValue], duration = [clip.element[@"duration"] doubleValue];
		CGFloat x = origin + start * AGA_SECOND;
		// no duration runs to the end of the timeline
		CGFloat length = duration > 0 ? duration * AGA_SECOND : (_canvas.length - start) * AGA_SECOND;
		// nothing is drawn past the end
		length = MAX(0, MIN(length, (_canvas.length - start) * AGA_SECOND));
		clip.frame = CGRectMake(x, 6 + row * 44.0 - _scroll, length, 36);
	}
	_count = tracks.count;
	_end.frame = CGRectMake(origin + _canvas.length * AGA_SECOND, 68, 2, MAX(0, self.bounds.size.height - 68));
	[self setNeedsDisplay];
}

// the ruler, a tick every third of a second
- (void)drawRect:(CGRect)rect {
	CGFloat origin = self.bounds.size.width / 2 - _canvas.time * AGA_SECOND;
	[[AGAInk() colorWithAlphaComponent:0.3] setFill];
	for (CGFloat x = origin > 0 ? origin : fmod(origin, 13); x <= MIN(self.bounds.size.width, origin + _canvas.length * AGA_SECOND); x += 13) UIRectFillUsingBlendMode(CGRectMake(x, 72, 1, 10), kCGBlendModeNormal);
}

- (BOOL)scrollBy:(CGPoint)move {
	CGFloat scroll = _scroll;
	double time = _canvas.time;
	_scroll = MIN(MAX(0, _count * 44.0 - _rows.bounds.size.height + 90), MAX(0, _scroll - move.y));
	// setting the time redraws everything, so only when it changes
	if (move.x) _canvas.time = time - move.x / AGA_SECOND;
	else [self update];
	return _scroll != scroll || _canvas.time != time;
}

- (void)scrubbed:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self], velocity = [pan velocityInView:self];
	[pan setTranslation:CGPointZero inView:self];
	// one direction per swipe, so scrolling the rows doesn't drift through time
	if (pan.state == UIGestureRecognizerStateBegan) {
		[_momentum stop];
		_sideways = fabs(velocity.x) >= fabs(velocity.y);
		[_canvas pause];
	}
	[self scrollBy:_sideways ? CGPointMake(move.x, 0) : CGPointMake(0, move.y)];
	if (pan.state != UIGestureRecognizerStateEnded) return;
	if (!_momentum) _momentum = [AGAMomentum new];
	__weak __typeof__(self) weakSelf = self;
	[_momentum start:_sideways ? CGPointMake(velocity.x, 0) : CGPointMake(0, velocity.y)
		step:^BOOL(CGPoint step) { return [weakSelf scrollBy:step]; } done:nil];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[super touchesBegan:touches withEvent:event];
	[_momentum stop];
}

- (void)willMoveToWindow:(UIWindow *)window {
	[super willMoveToWindow:window];
	if (!window) [_momentum stop];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
	if (self.picked) self.picked(((AGAClip *)tap.view).element);
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
	NSMutableDictionary *element = ((AGAClip *)interaction.view).element;
	__weak AGACanvas *canvas = _canvas;
	UIAction *(^action)(NSString *, void (^)(void)) = ^(NSString *title, void (^run)(void)) {
		return [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *ignored) {
			canvas.selected = element;
			run();
		}];
	};
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray<UIMenuElement *> *suggested) {
		UIAction *remove = action(@"Delete", ^{ [canvas removeSelected]; });
		remove.attributes = UIMenuElementAttributesDestructive;
		return [UIMenu menuWithChildren:@[
			action(@"Duplicate", ^{ [canvas duplicateSelected]; }),
			action(@"Bring forward", ^{ [canvas moveSelected:1]; }),
			action(@"Send backward", ^{ [canvas moveSelected:-1]; }),
			action(@"Show forever", ^{
				[element removeObjectForKey:@"duration"];
				[canvas save];
			}),
			remove,
		]];
	}];
}

// the middle moves the clip, either end trims it
- (void)dragged:(AGAHold *)pan {
	AGAClip *clip = (AGAClip *)pan.view;
	NSMutableDictionary *element = clip.element;
	if (pan.state == UIGestureRecognizerStateBegan) {
		CGFloat x = [pan locationInView:clip].x;
		_edge = x < 24 ? -1 : x > clip.bounds.size.width - 24 ? 1 : 0;
		_start = [element[@"start"] doubleValue];
		_length = [element[@"duration"] doubleValue];
		_from = [pan locationInView:self].x;
		_moved = NO;
		// seconds on screen, which is the length of an open ended clip
		_width = clip.bounds.size.width / AGA_SECOND;
		// the clip is picked up, so the timeline stops scrolling
		_scrub.enabled = NO;
		_scrub.enabled = YES;
		[_momentum stop];
		[[UIImpactFeedbackGenerator new] impactOccurred];
		clip.alpha = 0.7;
	}
	BOOL done = pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled;
	if (done) clip.alpha = 1;
	if (fabs([pan locationInView:self].x - _from) > 3) _moved = YES;
	// a hold without a drag changes nothing
	if (!_moved) return;
	double move = ([pan locationInView:self].x - _from) / AGA_SECOND;
	// a duration set by hand is the limit, on Auto the timeline grows with the clip
	double limit = [_canvas.theme[@"length"] doubleValue] ?: 3600;
	if (_edge > 0) {
		element[@"duration"] = @(MAX(0.2, MIN(limit - _start, (_length > 0 ? _length : _width) + move)));
	} else {
		double start = MAX(0, MIN(_start + move, limit - (_edge ? 0.2 : MAX(0.2, _length))));
		if (_edge < 0 && _length > 0) start = MIN(start, _start + _length - 0.2);
		element[@"start"] = @(start);
		if (_edge < 0 && _length > 0) element[@"duration"] = @(_length + _start - start);
	}
	[self update];
	[_canvas setNeedsDisplay];
	if (done) [_canvas save];
}

@end
