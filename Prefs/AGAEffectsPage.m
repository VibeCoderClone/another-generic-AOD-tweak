#import "AGAEffectsPage.h"
#import "AGAEffects.h"
#import "AGAControls.h"
#import "AGAShared.h"
#import "AGADesignIcons.h"

static NSArray<NSArray *> *AGACatalog(void) {
	return @[
		@[@"Presets", @[@"Bevel Edges", @"Mosaics", @"PiPs", @"Shadow", @"Glow"]],
		@[@"Lumetri Presets", @[@"Cinematic", @"Monochrome", @"Technical"]],
		@[@"Audio Effects", @[@"Amplitude", @"Delay & Echo", @"Noise Reduction", @"Reverb"]],
		@[@"Audio Transitions", @[@"Crossfade"]],
		@[@"Video Effects", @[@"Adjust", @"Blur & Sharpen", @"Color Correction", @"Distort", @"Keying", @"Stylize", @"Transform"]],
		@[@"Motion", @[@"Time Quantize", @"Parenting Helper"]],
		@[@"Video Transitions", @[@"Dissolve", @"Iris", @"Slide", @"Wipe", @"Zoom"]],
	];
}

// everything the search looks through
static NSArray<NSString *> *AGAAllEffects(void) {
	NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSetWithArray:@[@"Blur", @"Monochrome", @"Vivid", @"Brighten"]];
	for (NSArray *category in AGACatalog()) [names addObjectsFromArray:category[1]];
	return names.array;
}

#pragma mark - Thumbnails

static UIImage *AGAPicture(CGFloat side, void (^draw)(CGContextRef context)) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		draw(context.CGContext);
	}];
}

static void AGABlock(uint32_t rgb, CGRect frame) {
	[AGAColor(rgb) setFill];
	UIRectFill(frame);
}

static void AGADisc(uint32_t rgb, CGFloat x, CGFloat y, CGFloat rx, CGFloat ry) {
	[AGAColor(rgb) setFill];
	[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x - rx, y - ry, rx * 2, ry * 2)] fill];
}

static void AGAShade(CGContextRef context, uint32_t from, uint32_t to, CGPoint end) {
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	NSArray *colors = @[(id)AGAColor(from).CGColor, (id)AGAColor(to).CGColor];
	CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
	CGContextDrawLinearGradient(context, gradient, CGPointZero, end, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
	CGGradientRelease(gradient);
	CGColorSpaceRelease(space);
}

// sky, sun and hill
static void AGAScene(CGContextRef context, CGFloat side, CGFloat sun) {
	AGAShade(context, 0x6fb6ff, 0xf4c7a1, CGPointMake(0, side));
	AGADisc(0xffe08a, side * 0.68, side * 0.3, side * sun, side * sun);
	AGADisc(0x2f7d5b, side * 0.3, side * 1.1, side * 0.54, side * 0.86);
}

static void AGAChecks(CGFloat side, CGFloat square, uint32_t one, uint32_t other) {
	for (int row = 0; row * square < side; row++) {
		for (int column = 0; column * square < side; column++) {
			AGABlock((row + column) % 2 ? other : one, CGRectMake(column * square, row * square, square, square));
		}
	}
}

static UIImage *AGAGraded(UIImage *image, double saturation, double contrast, double degrees) {
	CIImage *output = [CIImage imageWithCGImage:image.CGImage];
	output = [output imageByApplyingFilter:@"CIColorControls" withInputParameters:@{@"inputSaturation": @(saturation), @"inputContrast": @(contrast)}];
	output = [output imageByApplyingFilter:@"CIHueAdjust" withInputParameters:@{@"inputAngle": @(degrees * M_PI / 180)}];
	return AGARendered(output, image);
}

// sun is its radius as a share of the side
static UIImage *AGAThumb(NSString *name, CGFloat side, CGFloat sun) {
	static NSDictionary *bars;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ bars = @{
		@"Amplitude": @[@8, @16, @26, @20, @28, @14, @22, @10],
		@"Delay & Echo": @[@28, @6, @20, @5, @13, @4, @8, @3],
		@"Noise Reduction": @[@4, @4, @22, @26, @20, @4, @4, @4],
		@"Reverb": @[@26, @22, @18, @15, @12, @9, @6, @4],
		@"Crossfade": @[@26, @20, @13, @6, @6, @13, @20, @26],
	}; });
	CGFloat half = side / 2;
	NSArray *heights = bars[name];
	if (heights) return AGAPicture(side, ^(CGContextRef context) {
		AGABlock(AGA_TILE, CGRectMake(0, 0, side, side));
		[AGAColor(0x5aa2ff) setFill];
		for (NSUInteger i = 0; i < heights.count; i++) {
			CGFloat tall = [heights[i] doubleValue];
			[[UIBezierPath bezierPathWithRoundedRect:CGRectMake((side - 38) / 2 + i * 5, (side - tall) / 2, 3, tall) cornerRadius:1.5] fill];
		}
	});
	if ([name isEqual:@"Shadow"] || [name isEqual:@"Glow"]) return AGAPicture(side, ^(CGContextRef context) {
		BOOL glow = [name isEqual:@"Glow"];
		AGABlock(glow ? AGA_TILE : 0x8e8e93, CGRectMake(0, 0, side, side));
		CGContextSetShadowWithColor(context, glow ? CGSizeZero : CGSizeMake(4, 4), side / 5, (glow ? UIColor.whiteColor : UIColor.blackColor).CGColor);
		AGABlock(0xffffff, CGRectInset(CGRectMake(0, 0, side, side), side * 0.3, side * 0.3));
	});
	if ([name isEqual:@"Mosaics"]) return AGAPicture(side, ^(CGContextRef context) { AGAChecks(side, side / 5, 0x6fb6ff, 0x2f7d5b); });
	if ([name isEqual:@"Keying"]) return AGAPicture(side, ^(CGContextRef context) {
		AGAChecks(side, 5, 0x777777, 0xbbbbbb);
		AGADisc(0xffe08a, half, half, 9, 9);
	});
	if ([name isEqual:@"Dissolve"]) return AGAPicture(side, ^(CGContextRef context) { AGAShade(context, 0x6fb6ff, 0x5b2a6e, CGPointMake(side, 0)); });
	if ([name isEqual:@"Iris"]) return AGAPicture(side, ^(CGContextRef context) {
		AGABlock(0x2f7d5b, CGRectMake(0, 0, side, side));
		AGADisc(0xff9a5c, half, half, 11, 11);
	});
	if ([name isEqual:@"Slide"]) return AGAPicture(side, ^(CGContextRef context) {
		AGABlock(0x2f7d5b, CGRectMake(0, 0, side, side));
		AGABlock(0xff9a5c, CGRectMake(side * 0.6, 0, side * 0.4, side));
	});
	if ([name isEqual:@"Wipe"]) return AGAPicture(side, ^(CGContextRef context) {
		AGABlock(0x5b2a6e, CGRectMake(0, 0, side, side));
		for (NSArray *band in @[@[@0xffffff, @1.06], @[@0x6fb6ff, @1.0]]) {
			CGFloat at = side * [band[1] doubleValue];
			UIBezierPath *path = [UIBezierPath bezierPath];
			[path moveToPoint:CGPointZero];
			[path addLineToPoint:CGPointMake(at + side * 0.2, 0)];
			[path addLineToPoint:CGPointMake(at - side * 0.27, side)];
			[path addLineToPoint:CGPointMake(0, side)];
			[AGAColor([band[0] unsignedIntValue]) setFill];
			[path fill];
		}
	});
	if ([name isEqual:@"Zoom"]) return AGAPicture(side, ^(CGContextRef context) {
		for (int ring = 6; ring > 0; ring--) AGADisc(ring % 2 ? 0x6fb6ff : 0x5b2a6e, half, half, ring * 5, ring * 5);
	});

	// steps, for time held between frames
	if ([name isEqual:@"Time Quantize"]) return AGAPicture(side, ^(CGContextRef context) {
		AGABlock(0x5b2a6e, CGRectMake(0, 0, side, side));
		for (int i = 0; i < 4; i++) AGABlock(0x6fb6ff, CGRectMake(i * side / 4, side * (3 - i) / 4, side / 4, side / 8));
	});
	// a small layer tied to a big one
	if ([name isEqual:@"Parenting Helper"]) return AGAPicture(side, ^(CGContextRef context) {
		AGABlock(0x2f7d5b, CGRectMake(0, 0, side, side));
		AGABlock(0xffffff, CGRectMake(side * 0.3, side * 0.48, side * 0.4, side * 0.04));
		AGABlock(0xff9a5c, CGRectMake(side * 0.12, side * 0.3, side * 0.4, side * 0.4));
		AGABlock(0x6fb6ff, CGRectMake(side * 0.66, side * 0.4, side * 0.2, side * 0.2));
	});

	// the rest are the scene, changed
	CGAffineTransform turn = CGAffineTransformIdentity;
	if ([name isEqual:@"Distort"]) turn = CGAffineTransformMake(1, 0, -tan(M_PI / 18), 1, 0, 0);
	if ([name isEqual:@"Transform"]) turn = CGAffineTransformMakeRotation(-8 * M_PI / 180);
	CGFloat zoom = [name isEqual:@"Distort"] || [name isEqual:@"Transform"] ? 1.35 : [name hasPrefix:@"Blur"] ? 1.2 : 1;
	UIImage *scene = AGAPicture(side, ^(CGContextRef context) {
		CGContextTranslateCTM(context, half, half);
		CGContextConcatCTM(context, turn);
		CGContextScaleCTM(context, zoom, zoom);
		CGContextTranslateCTM(context, -half, -half);
		AGAScene(context, side, sun);
	});
	if ([name isEqual:@"Monochrome"]) return AGAGraded(scene, 0, 1, 0);
	if ([name isEqual:@"Cinematic"]) scene = AGAGraded(scene, 0.8, 1.3, 0);
	if ([name isEqual:@"Technical"]) return AGAGraded(scene, 0.4, 1.4, -20);
	if ([name isEqual:@"Color Correction"] || [name isEqual:@"Vivid"]) return AGAGraded(scene, 2, 1, 0);
	if ([name isEqual:@"Stylize"]) return AGAGraded(scene, 1, 1.6, 120);
	if ([name isEqual:@"Adjust"] || [name isEqual:@"Brighten"]) return AGAFiltered(scene, @[@"Brighten"]);
	if ([name isEqual:@"Blur"]) return AGAFiltered(scene, @[@"Blur"]);
	if ([name isEqual:@"Blur & Sharpen"]) {
		CIImage *blurred = [[CIImage imageWithCGImage:scene.CGImage] imageByApplyingGaussianBlurWithSigma:2 * scene.scale];
		return AGARendered(blurred, scene);
	}
	if (![@[@"Bevel Edges", @"PiPs", @"Cinematic"] containsObject:name]) return scene;
	return AGAPicture(side, ^(CGContextRef context) {
		[scene drawAtPoint:CGPointZero];
		if ([name isEqual:@"PiPs"]) {
			AGABlock(0xffffff, CGRectMake(side * 0.55, side * 0.55, side * 0.35, side * 0.35));
		} else if ([name isEqual:@"Cinematic"]) {
			AGABlock(0x000000, CGRectMake(0, 0, side, 5));
			AGABlock(0x000000, CGRectMake(0, side - 5, side, 5));
		} else {
			[[UIColor colorWithWhite:1 alpha:0.6] setFill];
			UIRectFillUsingBlendMode(CGRectMake(0, 0, side, 3), kCGBlendModeNormal);
			UIRectFillUsingBlendMode(CGRectMake(0, 3, 3, side - 3), kCGBlendModeNormal);
			[[UIColor colorWithWhite:0 alpha:0.45] setFill];
			UIRectFillUsingBlendMode(CGRectMake(3, side - 3, side - 3, 3), kCGBlendModeNormal);
			UIRectFillUsingBlendMode(CGRectMake(side - 3, 3, 3, side - 6), kCGBlendModeNormal);
		}
	});
}

#pragma mark - Effect list

#define AGA_ROW 48
#define AGA_GAP 8

@implementation AGAEffectList {
	NSMutableArray<NSDictionary *> *_effects;
	NSMutableArray<UIView *> *_rows;
	void (^_changed)(NSArray<NSDictionary *> *, BOOL, NSString *);
	void (^_opened)(NSInteger);
	NSInteger _open;
	CGFloat _from;
}

- (instancetype)initWithFrame:(CGRect)frame effects:(NSArray<NSDictionary *> *)effects open:(NSInteger)open
		changed:(void (^)(NSArray<NSDictionary *> *, BOOL, NSString *))changed opened:(void (^)(NSInteger))opened {
	if (!(self = [super initWithFrame:frame])) return nil;
	_effects = [effects mutableCopy];
	_rows = [NSMutableArray array];
	_changed = changed;
	_opened = opened;
	_open = open < (NSInteger)effects.count ? open : -1;
	// or a slider only follows after a moment
	self.delaysContentTouches = NO;
	[self reload];
	[self reveal];
	return self;
}

- (void)reload {
	for (UIView *row in _rows) [row removeFromSuperview];
	[_rows removeAllObjects];
	CGFloat width = self.bounds.size.width, y = 0;
	__weak __typeof__(self) weakSelf = self;
	for (NSUInteger i = 0; i < _effects.count; i++) {
		NSDictionary *effect = _effects[i];
		BOOL hidden = [effect[@"hidden"] boolValue], open = (NSInteger)i == _open;
		UIView *row = [[UIView alloc] initWithFrame:CGRectMake(0, y, width, AGA_ROW)];
		row.backgroundColor = AGAColor(AGA_TILE);
		row.layer.cornerRadius = 12;
		row.clipsToBounds = YES;
		[self addSubview:row];
		[_rows addObject:row];

		UIButton *header = AGAButton(row, CGRectMake(0, 0, width - (open ? 140 : 96), AGA_ROW), nil, nil, ^(UIButton *sender) { [weakSelf expand:i]; });
		header.accessibilityLabel = effect[@"name"];
		header.accessibilityValue = open ? @"expanded" : @"collapsed";
		UIImageView *chevron = [[UIImageView alloc] initWithImage:AGADesignIcon(@"expand", 14, UIColor.whiteColor, 2)];
		chevron.center = CGPointMake(21, 24);
		if (open) chevron.transform = CGAffineTransformMakeRotation(M_PI_2);
		[header addSubview:chevron];
		UILabel *name = AGAText(header, CGRectMake(38, 0, width - (open ? 178 : 134), AGA_ROW), effect[@"name"], 14, UIColor.whiteColor);
		name.textAlignment = NSTextAlignmentLeft;
		name.numberOfLines = 1;
		name.alpha = chevron.alpha = hidden ? 0.4 : 1;

		// only the open effect can be deleted from its header
		if (open) {
			UIButton *trash = AGAButton(row, CGRectMake(width - 136, 2, 44, 44), nil, nil, ^(UIButton *sender) { [weakSelf remove:i]; });
			[trash setImage:AGAIcon(@"trash-2", 18, AGAColor(AGA_PLAYHEAD), 2) forState:UIControlStateNormal];
			trash.accessibilityLabel = @"Delete effect";
		}

		UIButton *eye = AGAButton(row, CGRectMake(width - 92, 2, 44, 44), nil, nil, ^(UIButton *sender) { [weakSelf toggle:i]; });
		[eye setImage:AGADesignIcon(hidden ? @"eye-off" : @"eye", 18, UIColor.whiteColor, 2) forState:UIControlStateNormal];
		eye.accessibilityLabel = @"Toggle visibility";

		UIButton *handle = AGAButton(row, CGRectMake(width - 48, 2, 44, 44), nil, nil, nil);
		[handle setImage:AGADesignIcon(@"reorder", 18, UIColor.whiteColor, 2) forState:UIControlStateNormal];
		handle.accessibilityLabel = @"Reorder";
		UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
		[handle addGestureRecognizer:drag];
		// the handle moves its row, everywhere else scrolls
		[self.panGestureRecognizer requireGestureRecognizerToFail:drag];

		if (open) row.frame = CGRectMake(0, y, width, [self settings:i in:row]);
		y += row.bounds.size.height + AGA_GAP;
	}
	// room to scroll the last one clear of the plus button
	self.contentSize = CGSizeMake(width, y + 68);
}

- (void)reveal {
	if (_open < 0) return;
	UIView *row = _rows[_open];
	CGFloat y = MIN(row.frame.origin.y, MAX(0, self.contentSize.height - self.bounds.size.height));
	if (row.frame.origin.y < self.contentOffset.y || CGRectGetMaxY(row.frame) > self.contentOffset.y + self.bounds.size.height) self.contentOffset = CGPointMake(0, y);
}

// the open row's controls, returns how tall the row has to be
- (CGFloat)settings:(NSUInteger)index in:(UIView *)row {
	NSDictionary *effect = _effects[index];
	NSString *effectName = effect[@"name"];
	CGFloat width = row.bounds.size.width, y = AGA_ROW;
	__weak __typeof__(self) weakSelf = self;
	for (AGAParam *param in AGAEffectParams(effectName)) {
		NSString *key = param.key;
		UILabel *label = AGAText(row, CGRectMake(14, y, width - 120, 20), param.label, 12, AGAColor(AGA_MUTED));
		label.textAlignment = NSTextAlignmentLeft;
		if (param.kind == AGAParamNumber) {
			double now = AGAEffectValue(effect, key);
			UILabel *value = AGAText(row, CGRectMake(width - 104, y, 90, 20), [NSString stringWithFormat:param.format, now], 12, UIColor.whiteColor);
			value.textAlignment = NSTextAlignmentRight;
			UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(14, y + 20, width - 28, 32)];
			slider.minimumValue = param.min;
			slider.maximumValue = param.max;
			slider.value = now;
			slider.accessibilityLabel = param.label;
			NSString *format = param.format;
			double step = param.step;
			__weak UILabel *weakValue = value;
			[slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
				UISlider *moved = (UISlider *)action.sender;
				double chosen = round(moved.value / step) * step;
				weakValue.text = [NSString stringWithFormat:format, chosen];
				// VoiceOver changes the value without a touch to end
				[weakSelf set:key value:@(chosen) at:index commit:!moved.tracking];
			}] forControlEvents:UIControlEventValueChanged];
			[slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
				[weakSelf commit:index];
			}] forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
			[row addSubview:slider];
			y += 56;
		} else if (param.kind == AGAParamChoice) {
			UISegmentedControl *choice = [[UISegmentedControl alloc] initWithItems:param.choices];
			choice.frame = CGRectMake(14, y + 22, width - 28, 32);
			choice.selectedSegmentIndex = AGAEffectValue(effect, key);
			[choice addAction:[UIAction actionWithHandler:^(UIAction *action) {
				[weakSelf set:key value:@(((UISegmentedControl *)action.sender).selectedSegmentIndex) at:index commit:YES];
			}] forControlEvents:UIControlEventValueChanged];
			[row addSubview:choice];
			y += 62;
		} else {
			NSNumber *now = effect[key] ?: param.fallback;
			// one chip, the picker opens over it
			UIButton *chip = AGAButton(row, CGRectMake(14, y + 22, width - 28, 34), now ? nil : @"Element color", nil, ^(UIButton *sender) {
				[weakSelf pickColor:key at:index from:sender];
			});
			chip.backgroundColor = now ? AGAColor(now.unsignedIntValue) : [UIColor colorWithWhite:1 alpha:0.12];
			chip.layer.cornerRadius = 10;
			chip.layer.borderWidth = 1;
			chip.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
			chip.accessibilityLabel = now ? [NSString stringWithFormat:@"%@ #%06x", param.label, now.unsignedIntValue] : @"Element color";
			y += 62;
		}
	}
	CGFloat half = (width - 36) / 2;
	UIButton *reset = AGAButton(row, CGRectMake(14, y + 4, half, 36), @"Reset", nil, ^(UIButton *sender) { [weakSelf reset:index]; });
	UIButton *remove = AGAButton(row, CGRectMake(22 + half, y + 4, half, 36), @"Remove", nil, ^(UIButton *sender) { [weakSelf remove:index]; });
	for (UIButton *button in @[reset, remove]) {
		button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
		button.layer.cornerRadius = 8;
	}
	[remove setTitleColor:AGAColor(AGA_PLAYHEAD) forState:UIControlStateNormal];
	return y + 52;
}

// the colour wheel and recent swatches of Color & Fill, as a popup
- (void)pickColor:(NSString *)key at:(NSUInteger)index from:(UIButton *)chip {
	UIResponder *responder = self;
	while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
	UIViewController *host = (UIViewController *)responder;
	while (host.presentedViewController) host = host.presentedViewController;
	if (!host) return;

	AGAParam *param = nil;
	for (AGAParam *other in AGAEffectParams(_effects[index][@"name"])) {
		if ([other.key isEqual:key]) param = other;
	}
	NSNumber *now = _effects[index][key] ?: param.fallback;
	UIViewController *popup = [UIViewController new];
	popup.view.backgroundColor = AGAColor(AGA_PANEL);
	popup.preferredContentSize = CGSizeMake(300, param.fallback ? 340 : 388);
	UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, popup.preferredContentSize.height)];
	[popup.view addSubview:page];

	// strong on purpose: the list has to outlive a panel rebuild while the popup is up
	AGAEffectList *list = self;
	__weak UIViewController *weakPopup = popup;
	void (^show)(NSNumber *) = ^(NSNumber *color) {
		chip.backgroundColor = color ? AGAColor(color.unsignedIntValue) : [UIColor colorWithWhite:1 alpha:0.12];
		[chip setTitle:color ? nil : @"Element color" forState:UIControlStateNormal];
	};
	void (^choose)(NSNumber *) = ^(NSNumber *color) {
		[list set:key value:color at:index commit:YES];
		show(color);
		[weakPopup dismissViewControllerAnimated:YES completion:nil];
	};
	NSArray *swatches = AGAGet(@"swatches", @[@0xffffff, @0x000000, @0xff3b30, @0xff9500, @0xffcc00, @0x34c759, @0x007aff, @0xaf52de]);

	AGAWheel *wheel = [[AGAWheel alloc] initWithFrame:CGRectMake(25, 16, 250, 250)];
	wheel.rgb = now ? now.unsignedIntValue : 0xffffff;
	wheel.picked = ^(uint32_t rgb) {
		[list set:key value:@(rgb) at:index commit:NO];
		show(@(rgb));
	};
	__weak AGAWheel *weakWheel = wheel;
	wheel.ended = ^{
		[list commit:index];
		NSMutableArray *recent = [AGAGet(@"swatches", swatches) mutableCopy];
		[recent removeObject:@(weakWheel.rgb)];
		[recent insertObject:@(weakWheel.rgb) atIndex:0];
		while (recent.count > 8) [recent removeLastObject];
		AGASet(@"swatches", recent);
	};
	[page addSubview:wheel];

	for (NSUInteger i = 0; i < swatches.count && i < 8; i++) {
		NSNumber *color = swatches[i];
		UIButton *button = AGAButton(page, CGRectMake(10 + i * 36, 286, 28, 28), nil, nil, ^(UIButton *sender) { choose(color); });
		button.backgroundColor = AGAColor(color.unsignedIntValue);
		button.layer.cornerRadius = 14;
		button.layer.borderWidth = 2;
		button.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
		button.accessibilityLabel = [NSString stringWithFormat:@"#%06x", color.unsignedIntValue];
	}
	if (!param.fallback) {
		UIButton *follow = AGAButton(page, CGRectMake(16, 334, 268, 36), @"Use element color", nil, ^(UIButton *sender) { choose(nil); });
		follow.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
		follow.layer.cornerRadius = 8;
	}

	popup.modalPresentationStyle = UIModalPresentationPopover;
	popup.popoverPresentationController.sourceView = chip;
	popup.popoverPresentationController.sourceRect = chip.bounds;
	popup.popoverPresentationController.delegate = (id<UIPopoverPresentationControllerDelegate>)self;
	[host presentViewController:popup animated:YES completion:nil];
}

// a real popup on iPhone too, not a full sheet
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traits {
	return UIModalPresentationNone;
}

- (void)expand:(NSUInteger)index {
	_open = (NSInteger)index == _open ? -1 : (NSInteger)index;
	_opened(_open);
	[self reload];
	[self reveal];
}

// value nil goes back to the default
- (void)set:(NSString *)key value:(NSNumber *)value at:(NSUInteger)index commit:(BOOL)commit {
	NSMutableDictionary *effect = [_effects[index] mutableCopy];
	effect[key] = value;
	_effects[index] = [effect copy];
	_changed(_effects, commit, effect[@"name"]);
}

- (void)commit:(NSUInteger)index {
	_changed(_effects, YES, _effects[index][@"name"]);
}

- (void)reset:(NSUInteger)index {
	NSMutableDictionary *effect = [AGANewEffect(_effects[index][@"name"]) mutableCopy];
	effect[@"hidden"] = _effects[index][@"hidden"];
	_effects[index] = [effect copy];
	[self commit:index];
	[self reload];
}

- (void)remove:(NSUInteger)index {
	NSString *name = _effects[index][@"name"];
	[_effects removeObjectAtIndex:index];
	_open = -1;
	_opened(_open);
	_changed(_effects, YES, name);
	[self reload];
}

- (void)toggle:(NSUInteger)index {
	NSMutableDictionary *effect = [_effects[index] mutableCopy];
	effect[@"hidden"] = [effect[@"hidden"] boolValue] ? nil : @YES;
	_effects[index] = [effect copy];
	[self commit:index];
	[self reload];
}

- (void)dragged:(UIPanGestureRecognizer *)drag {
	UIView *row = drag.view.superview;
	NSUInteger from = [_rows indexOfObjectIdenticalTo:row];
	if (from == NSNotFound) return;
	if (drag.state == UIGestureRecognizerStateBegan) {
		_from = row.center.y;
		[self bringSubviewToFront:row];
	}
	CGFloat y = _from + [drag translationInView:self].y;
	row.center = CGPointMake(row.center.x, y);
	// rows differ in height when one is open, so count the ones whose middle is above
	NSUInteger to = 0;
	CGFloat top = 0;
	for (UIView *other in _rows) {
		if (other == row) continue;
		if (y > top + other.bounds.size.height / 2) to++;
		top += other.bounds.size.height + AGA_GAP;
	}
	if (to != from) {
		UIView *openRow = _open < 0 ? nil : _rows[_open];
		NSDictionary *effect = _effects[from];
		[_effects removeObjectAtIndex:from];
		[_effects insertObject:effect atIndex:to];
		[_rows removeObjectAtIndex:from];
		[_rows insertObject:row atIndex:to];
		if (openRow) _open = [_rows indexOfObjectIdenticalTo:openRow];
	}
	BOOL done = drag.state == UIGestureRecognizerStateEnded || drag.state == UIGestureRecognizerStateCancelled;
	[UIView animateWithDuration:0.15 animations:^{
		CGFloat next = 0;
		for (UIView *other in self->_rows) {
			if (other != row || done) other.center = CGPointMake(other.center.x, next + other.bounds.size.height / 2);
			next += other.bounds.size.height + AGA_GAP;
		}
	} completion:^(BOOL finished) {
		if (!done) return;
		// the buttons must learn their new places
		self->_opened(self->_open);
		[self commit:to];
		[self reload];
	}];
}

@end

#pragma mark - Add Effect

@implementation AGAEffectsPage {
	void (^_picked)(NSString *);
	UIView *_browse, *_search, *_empty;
	UIScrollView *_list, *_results;
	UITextField *_field;
	BOOL _sound, _picture;
	NSMutableSet<NSString *> *_open;
	CGSize _size;
}

- (instancetype)initWithSound:(BOOL)sound picture:(BOOL)picture picked:(void (^)(NSString *))picked {
	if ((self = [super init])) {
		_picked = picked;
		_sound = sound;
		_picture = picture;
		_open = [NSMutableSet setWithObject:picture ? @"Video Effects" : @"Audio Effects"];
		// a drawer that slides up, half the screen at first, drag it for all of it
		self.modalPresentationStyle = UIModalPresentationPageSheet;
		self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		UISheetPresentationController *sheet = self.sheetPresentationController;
		sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
		sheet.prefersGrabberVisible = YES;
		sheet.preferredCornerRadius = 32;
	}
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = AGAColor(AGA_PANEL);
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	// dragging the drawer only changes the height, which the autoresizing follows.
	// Rebuilding then would lose the scroll position and the keyboard
	if (_size.width == self.view.bounds.size.width) return;
	_size = self.view.bounds.size;
	[self build];
}

- (UIButton *)icon:(NSString *)icon label:(NSString *)label frame:(CGRect)frame parent:(UIView *)parent tap:(void (^)(void))tap {
	UIButton *button = AGAButton(parent, frame, nil, nil, ^(UIButton *sender) { tap(); });
	[button setImage:AGADesignIcon(icon, 24, UIColor.whiteColor, 2) forState:UIControlStateNormal];
	button.accessibilityLabel = label;
	return button;
}

- (void)build {
	__weak __typeof__(self) weakSelf = self;
	BOOL searching = _search && !_search.hidden;
	NSString *query = _field.text;
	[_browse removeFromSuperview];
	[_search removeFromSuperview];
	CGFloat width = MIN(_size.width, 500), left = (_size.width - width) / 2;
	CGFloat top = MAX(self.view.safeAreaInsets.top, 24), height = _size.height;
	CGRect column = CGRectMake(left, 0, width, height);

	_browse = [[UIView alloc] initWithFrame:column];
	_search = [[UIView alloc] initWithFrame:column];
	_browse.autoresizingMask = _search.autoresizingMask = UIViewAutoresizingFlexibleHeight;
	[self.view addSubview:_browse];
	[self.view addSubview:_search];

	[self icon:@"left" label:@"Back" frame:CGRectMake(12, top, 44, 44) parent:_browse tap:^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; }];
	AGAText(_browse, CGRectMake(64, top, width - 128, 44), @"Add Effect", 17, UIColor.whiteColor);
	[self icon:@"search" label:@"Search" frame:CGRectMake(width - 56, top, 44, 44) parent:_browse tap:^{ [weakSelf searching:YES]; }];
	_list = [[UIScrollView alloc] initWithFrame:CGRectMake(0, top + 56, width, height - top - 56)];
	_list.autoresizingMask = UIViewAutoresizingFlexibleHeight;
	[_browse addSubview:_list];

	[self icon:@"left" label:@"Back" frame:CGRectMake(12, top, 44, 44) parent:_search tap:^{ [weakSelf searching:NO]; }];
	UIView *box = [[UIView alloc] initWithFrame:CGRectMake(64, top, width - 80, 44)];
	box.backgroundColor = AGAColor(AGA_TILE);
	box.layer.cornerRadius = 12;
	[_search addSubview:box];
	UIImageView *glass = [[UIImageView alloc] initWithImage:AGADesignIcon(@"search", 18, AGAColor(AGA_MUTED), 2)];
	glass.center = CGPointMake(23, 22);
	[box addSubview:glass];
	_field = [[UITextField alloc] initWithFrame:CGRectMake(42, 0, box.bounds.size.width - 56, 44)];
	_field.font = AGAFont(15);
	_field.textColor = UIColor.whiteColor;
	_field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Type smth to search" attributes:@{NSForegroundColorAttributeName: AGAColor(AGA_MUTED)}];
	_field.accessibilityLabel = @"Search";
	_field.autocorrectionType = UITextAutocorrectionTypeNo;
	_field.clearButtonMode = UITextFieldViewModeWhileEditing;
	_field.returnKeyType = UIReturnKeySearch;
	_field.text = query;
	[_field addAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf showResults]; }] forControlEvents:UIControlEventEditingChanged];
	// return puts the keyboard away
	[_field addAction:[UIAction actionWithHandler:^(UIAction *action) { [(UITextField *)action.sender resignFirstResponder]; }] forControlEvents:UIControlEventEditingDidEndOnExit];
	[box addSubview:_field];
	_results = [[UIScrollView alloc] initWithFrame:CGRectMake(0, top + 72, width, height - top - 72)];
	_results.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
	_results.autoresizingMask = UIViewAutoresizingFlexibleHeight;
	[_search addSubview:_results];

	// high enough to show in the half open drawer
	_empty = [[UIView alloc] initWithFrame:CGRectMake(0, top + 120, width, 110)];
	_empty.userInteractionEnabled = NO;
	[_search addSubview:_empty];
	UIImageView *broken = [[UIImageView alloc] initWithImage:AGADesignIcon(@"search-broken", 72, AGAColor(AGA_MUTED), 1.5)];
	broken.center = CGPointMake(width / 2, 36);
	broken.transform = CGAffineTransformMakeRotation(M_PI / 12);
	[_empty addSubview:broken];
	AGAText(_empty, CGRectMake(0, 88, width, 20), @"", 15, AGAColor(AGA_MUTED)).tag = 1;

	_browse.hidden = searching;
	_search.hidden = !searching;
	[self showCategories];
	[self showResults];
}

- (void)searching:(BOOL)on {
	_browse.hidden = on;
	_search.hidden = !on;
	// all the way up, the keyboard needs the room
	UISheetPresentationController *sheet = self.sheetPresentationController;
	if (on) [sheet animateChanges:^{ sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge; }];
	if (on) [_field becomeFirstResponder];
	else [_field resignFirstResponder];
}

- (void)pick:(NSString *)name {
	[_field resignFirstResponder];
	_picked(name);
	[self dismissViewControllerAnimated:YES completion:nil];
}

// sound effects need something with sound, the rest something to see
- (BOOL)fits:(NSString *)name {
	return AGAIsSoundEffect(name) ? _sound : _picture;
}

- (void)showCategories {
	for (UIView *view in _list.subviews) [view removeFromSuperview];
	__weak __typeof__(self) weakSelf = self;
	CGFloat width = _list.bounds.size.width, y = 0;
	for (NSArray *category in AGACatalog()) {
		NSString *title = category[0];
		if (![self fits:[category[1] firstObject]]) continue;
		BOOL open = [_open containsObject:title];
		UIButton *header = AGAButton(_list, CGRectMake(0, y, width, 48), nil, nil, ^(UIButton *sender) {
			__typeof__(self) me = weakSelf;
			if (!me) return;
			if ([me->_open containsObject:title]) [me->_open removeObject:title];
			else [me->_open addObject:title];
			[me showCategories];
		});
		header.accessibilityLabel = title;
		header.accessibilityValue = open ? @"expanded" : @"collapsed";
		UIImageView *chevron = [[UIImageView alloc] initWithImage:AGADesignIcon(@"expand", 16, UIColor.whiteColor, 2)];
		chevron.center = CGPointMake(24, 24);
		if (open) chevron.transform = CGAffineTransformMakeRotation(M_PI_2);
		[header addSubview:chevron];
		AGAText(header, CGRectMake(42, 0, width - 58, 48), title, 15, UIColor.whiteColor).textAlignment = NSTextAlignmentLeft;
		y += 48;
		for (NSString *name in open ? category[1] : @[]) {
			UIButton *row = AGAButton(_list, CGRectMake(0, y, width, 48), nil, nil, ^(UIButton *sender) { [weakSelf pick:name]; });
			row.accessibilityLabel = name;
			UIImageView *thumb = [[UIImageView alloc] initWithImage:AGAThumb(name, 40, 0.125)];
			thumb.frame = CGRectMake(40, 4, 40, 40);
			thumb.layer.cornerRadius = 6;
			thumb.clipsToBounds = YES;
			[row addSubview:thumb];
			AGAText(row, CGRectMake(92, 0, width - 108, 48), name, 14, AGAColor(0xc7c7cc)).textAlignment = NSTextAlignmentLeft;
			y += 48;
		}
		UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y, width, 1)];
		line.backgroundColor = AGAColor(AGA_TILE);
		[_list addSubview:line];
		y += 1;
	}
	_list.contentSize = CGSizeMake(width, y + self.view.safeAreaInsets.bottom);
}

- (void)showResults {
	for (UIView *view in _results.subviews) [view removeFromSuperview];
	__weak __typeof__(self) weakSelf = self;
	NSString *query = [_field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	CGFloat side = floor((_results.bounds.size.width - 70) / 4);
	NSUInteger count = 0;
	for (NSString *name in query.length ? AGAAllEffects() : @[]) {
		if (![self fits:name] || ![name localizedCaseInsensitiveContainsString:query]) continue;
		CGRect frame = CGRectMake(20 + (count % 4) * (side + 10), (count / 4) * (side + 42), side, side + 32);
		UIButton *tile = AGAButton(_results, frame, nil, nil, ^(UIButton *sender) { [weakSelf pick:name]; });
		tile.accessibilityLabel = name;
		UIImageView *thumb = [[UIImageView alloc] initWithImage:AGAThumb(name, side, 0.2)];
		thumb.layer.cornerRadius = 10;
		thumb.clipsToBounds = YES;
		[tile addSubview:thumb];
		UILabel *label = AGAText(tile, CGRectMake(-4, side + 8, side + 8, 18), name, 12, UIColor.whiteColor);
		label.numberOfLines = 1;
		label.adjustsFontSizeToFitWidth = YES;
		count++;
	}
	// the extra room is for the keyboard
	_results.contentSize = CGSizeMake(_results.bounds.size.width, ((count + 3) / 4) * (side + 42) + 340);
	_empty.hidden = count > 0;
	((UILabel *)[_empty viewWithTag:1]).text = query.length ? @"No results" : @"No search query yet";
}

@end
