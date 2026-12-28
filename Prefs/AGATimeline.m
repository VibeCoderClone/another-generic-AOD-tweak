#import "AGATimeline.h"
#import "AGAControls.h"
#import "AGADesignIcons.h"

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

@interface AGATimeline () <UIContextMenuInteractionDelegate>
@end

@implementation AGATimeline {
	UIButton *_play;
	UILabel *_clock;
	UIView *_rows, *_head, *_dot;
	NSMutableArray<AGAClip *> *_clips;
	NSArray *_look;
	CGFloat _scroll;
	double _from, _start, _length;
	NSInteger _edge;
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
		_clock = AGAText(self, CGRectMake(16, 24, 80, 20), @"00:00", 13, AGAInk());
		_clock.textAlignment = NSTextAlignmentLeft;
		_head = [UIView new];
		_dot = [UIView new];
		for (UIView *view in @[_head, _dot]) {
			view.backgroundColor = AGAColor(AGA_PLAYHEAD);
			view.userInteractionEnabled = NO;
			[self addSubview:view];
		}
		_dot.layer.cornerRadius = 6;
		[self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scrubbed:)]];
	}
	return self;
}

- (void)toggle {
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
		[look addObject:@[[NSValue valueWithNonretainedObject:element], element[@"type"] ?: @"", element[@"name"] ?: @"", element[@"text"] ?: @"", element[@"keys"] ?: @{}, element[@"start"] ?: @0]];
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
		[clip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)]];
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
	int seconds = (int)_canvas.time;
	_clock.text = [NSString stringWithFormat:@"%02d:%02d", seconds / 60, seconds % 60];
	UIImage *icon = _canvas.playing ? [UIImage systemImageNamed:@"pause.fill"] : [AGADesignIcon(@"play", 20, UIColor.blackColor, 0) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
	[_play setImage:icon forState:UIControlStateNormal];
	CGFloat width = self.bounds.size.width, origin = width / 2 - _canvas.time * AGA_SECOND;
	_rows.frame = CGRectMake(0, 92, width, MAX(0, self.bounds.size.height - 92));
	_rows.clipsToBounds = YES;
	[_clips enumerateObjectsUsingBlock:^(AGAClip *clip, NSUInteger i, BOOL *stop) {
		double start = [clip.element[@"start"] doubleValue], duration = [clip.element[@"duration"] doubleValue];
		CGFloat x = origin + start * AGA_SECOND;
		// no duration runs off the edge of the screen
		CGFloat length = duration > 0 ? duration * AGA_SECOND : MAX(220, width + 40 - x);
		clip.frame = CGRectMake(x, 6 + i * 44.0 - self->_scroll, length, 36);
	}];
	[self setNeedsDisplay];
}

// the ruler, a tick every third of a second
- (void)drawRect:(CGRect)rect {
	CGFloat origin = self.bounds.size.width / 2 - _canvas.time * AGA_SECOND;
	[[AGAInk() colorWithAlphaComponent:0.3] setFill];
	for (CGFloat x = origin > 0 ? origin : fmod(origin, 13); x < self.bounds.size.width; x += 13) UIRectFillUsingBlendMode(CGRectMake(x, 72, 1, 10), kCGBlendModeNormal);
}

- (void)scrubbed:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self];
	[pan setTranslation:CGPointZero inView:self];
	[_canvas pause];
	_scroll = MIN(MAX(0, _clips.count * 44.0 - _rows.bounds.size.height + 90), MAX(0, _scroll - move.y));
	_canvas.time = _canvas.time - move.x / AGA_SECOND;
	[self update];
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
- (void)dragged:(UIPanGestureRecognizer *)pan {
	AGAClip *clip = (AGAClip *)pan.view;
	NSMutableDictionary *element = clip.element;
	if (pan.state == UIGestureRecognizerStateBegan) {
		CGFloat x = [pan locationInView:clip].x;
		_edge = x < 24 ? -1 : x > clip.bounds.size.width - 24 ? 1 : 0;
		_start = [element[@"start"] doubleValue];
		_length = [element[@"duration"] doubleValue];
		_from = [pan locationInView:self].x;
	}
	double move = ([pan locationInView:self].x - _from) / AGA_SECOND;
	if (_edge > 0) {
		element[@"duration"] = @(MAX(0.2, (_length > 0 ? _length : clip.bounds.size.width / AGA_SECOND) + (pan.state == UIGestureRecognizerStateBegan ? 0 : move)));
	} else {
		double start = MAX(0, _start + move);
		if (_edge < 0 && _length > 0) start = MIN(start, _start + _length - 0.2);
		element[@"start"] = @(start);
		if (_edge < 0 && _length > 0) element[@"duration"] = @(_length + _start - start);
	}
	[self update];
	[_canvas setNeedsDisplay];
	if (pan.state == UIGestureRecognizerStateEnded) [_canvas save];
}

@end
