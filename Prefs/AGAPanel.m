#import "AGAPanel.h"
#import "AGAControls.h"
#import "AGAScript.h"
#import "AGAInspector.h"
#import "AGAGraphPage.h"
#import "AGAEffects.h"
#import "AGAEffectsPage.h"
#import "AGAPresetsPage.h"
#import "AGADesignIcons.h"
#import "AGALog.h"

@implementation AGAPanel {
	__weak UIButton *_letter;
	__weak AGAGraphPage *_graph;
	UIView *_page;
	NSString *_name, *_tab, *_group, *_tool, *_colorKey, *_section;
	NSUInteger _stop;
	// a gradient point's colour is open, it stays until "back"
	BOOL _colouring;
	// the "Mark as" list is showing
	BOOL _marking;
	// the effect whose settings are showing, -1 for none
	NSInteger _openEffect;
}

- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = AGAColor(AGA_PANEL);
		self.layer.cornerRadius = 44;
		self.clipsToBounds = YES;
		self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		_tab = @"media";
		_group = @"stroke";
		_tool = @"pen";
		_colorKey = @"color";
		_section = @"mask";
		_openEffect = -1;
	}
	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat scale = self.bounds.size.width / 390;
	_page.transform = CGAffineTransformIdentity;
	_page.bounds = CGRectMake(0, 0, 390, self.pageHeight);
	_page.center = CGPointMake(195 * scale, self.pageHeight / 2 * scale);
	_page.transform = CGAffineTransformMakeScale(scale, scale);
}

// the select page is short, so the selected track shows above it
- (CGFloat)pageHeight {
	if ([@[@"graph", @"effect", @"marker"] containsObject:_name ?: @""]) return 400;
	return [_name isEqual:@"select"] && !AGAIsPlainNull(_canvas.selected) ? 272 : 380;
}

- (void)show:(NSString *)page {
	// leaving the pen pages ends the path
	if ([_name isEqual:@"pen"] || [_name isEqual:@"hand"]) {
		_canvas.showsCursor = NO;
		_canvas.tool = @"move";
	}
	BOOL opening = self.hidden;
	BOOL turning = !opening && ![_name isEqual:page];
	if (![page isEqual:@"effect"]) _openEffect = -1;
	if (![page isEqual:@"color"]) _colouring = NO;
	if (![page isEqual:@"marker"]) _marking = NO;
	_name = page;
	[_page removeFromSuperview];
	_page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 380)];
	[self addSubview:_page];
	self.hidden = NO;
	NSDictionary *builders = @{@"add": @"buildAdd", @"select": @"buildSelect", @"text": @"buildText", @"edges": @"buildEdges",
		@"background": @"buildBackground", @"overflow": @"buildOverflow", @"effect": @"buildEffect", @"pen": @"buildPen", @"hand": @"buildHand",
		@"script": @"buildScript", @"speed": @"buildSpeed", @"volume": @"buildVolume", @"color": @"buildColor", @"blend": @"buildBlend",
		@"move": @"buildMove", @"graph": @"buildGraph", @"marker": @"buildMarker"};
	SEL builder = NSSelectorFromString(builders[page] ?: @"buildSelect");
	((void (*)(id, SEL))[self methodForSelector:builder])(self, builder);
	[self setNeedsLayout];
	[self.superview setNeedsLayout];
	// lay the new page out now, so nothing inside it is still unplaced when things start moving
	if (self.bounds.size.width > 0) [UIView performWithoutAnimation:^{ [self layoutIfNeeded]; }];
	if (turning) [self slideInPage];
	// the whole panel only slides up when it was closed
	if (!opening) return;
	// further than the panel is tall, it may not have been laid out yet
	self.transform = CGAffineTransformMakeTranslation(0, 600);
	[UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
		animations:^{ self.transform = CGAffineTransformIdentity; } completion:nil];
}

// the new page's contents travel and fade in while the panel glides to its height.
// Layer animations, because the page's transform is taken by its scale
- (void)slideInPage {
	CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position.y"];
	move.additive = YES;
	move.fromValue = @48;
	move.toValue = @0;
	CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
	fade.fromValue = @0;
	CAAnimationGroup *both = [CAAnimationGroup animation];
	both.animations = @[move, fade];
	both.duration = 0.3;
	both.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
	[_page.layer addAnimation:both forKey:@"aga.in"];
}

- (void)dismiss {
	// a picture of the panel slides away, the panel itself is gone at once
	UIView *leaving = self.hidden ? nil : [self snapshotViewAfterScreenUpdates:NO];
	if (leaving) {
		leaving.frame = self.frame;
		leaving.userInteractionEnabled = NO;
		[self.superview insertSubview:leaving aboveSubview:self];
		[UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut
			animations:^{ leaving.transform = CGAffineTransformMakeTranslation(0, leaving.bounds.size.height); }
			completion:^(BOOL finished) { [leaving removeFromSuperview]; }];
	}
	_canvas.showsCursor = NO;
	_canvas.tool = @"move";
	_name = nil;
	self.hidden = YES;
	if (self.closed) self.closed();
}

- (void)rebuild {
	[self show:_name];
}

- (NSArray<NSString *> *)keyframeKeys {
	NSDictionary *element = _canvas.selected;
	NSString *page = self.hidden ? @"select" : _name, *type = element[@"type"];
	if (!element || [@[@"add", @"pen", @"hand", @"script", @"marker"] containsObject:page]) return @[];
	// on the graph, the keyframe button keys what is animated already
	if ([page isEqual:@"graph"] && [element[@"keys"] count]) return [element[@"keys"] allKeys];
	if ([type isEqual:@"audio"]) return @[@"volume", @"speed"];
	if (AGAIsPlainNull(element)) return @[@"x", @"y", @"w", @"h"];
	BOOL label = [type isEqual:@"time"] || [type isEqual:@"date"];
	if ([page isEqual:@"move"]) {
		if ([_group isEqual:@"size"]) return label ? @[@"scale"] : @[@"w", @"h", @"scale"];
		if ([_group isEqual:@"rotate"]) return @[@"rot"];
		if ([_group isEqual:@"skew"]) return @[@"skewX"];
		return @[@"x", @"y", @"z"];
	}
	if ([page isEqual:@"edges"]) return @[[_group stringByAppendingString:@"Width"]];
	if ([page isEqual:@"background"]) return [_group isEqual:@"offset"] ? @[@"bgX", @"bgY"] : [_group isEqual:@"radius"] ? @[@"bgRadius"] : @[@"padding"];
	if ([page isEqual:@"blend"]) return @[@"alpha"];
	if ([page isEqual:@"text"]) return @[@"font"];
	if ([page isEqual:@"speed"] || [page isEqual:@"volume"]) return @[page];
	return @[@"x", @"y", @"scale", @"rot", @"alpha"];
}

- (void)showSpecial {
	NSDictionary *element = _canvas.selected;
	NSString *type = element[@"type"];
	if ([@[@"text", @"time", @"date"] containsObject:type ?: @""]) [self show:@"text"];
	else if (element[@"mark"]) [self show:@"marker"];
	else if ([type isEqual:@"null"]) [self show:@"script"];
	else if ([element[@"vector"] boolValue]) [self show:@"pen"];
	// shapes have no special page for now, the button does nothing
	else if ([type isEqual:@"shape"]) return;
	else if (element) [AGAInspector presentFrom:_host canvas:_canvas];
}

#pragma mark - Pieces

- (UIButton *)tile:(CGRect)frame title:(NSString *)title icon:(NSString *)icon tap:(void (^)(void))tap {
	UIButton *button = AGAButton(_page, frame, title, icon, ^(UIButton *sender) { tap(); });
	button.backgroundColor = AGAColor(AGA_TILE);
	button.layer.cornerRadius = 22;
	return button;
}

// a round button, white when chosen
- (UIButton *)round:(CGRect)frame icon:(NSString *)icon on:(BOOL)on tap:(void (^)(void))tap {
	UIButton *button = AGAButton(_page, frame, nil, icon, ^(UIButton *sender) { tap(); });
	button.backgroundColor = on ? UIColor.whiteColor : AGAColor(AGA_TILE);
	button.layer.cornerRadius = frame.size.height / 2;
	if (on) [button setImage:AGADesignIcon(icon, 22, AGAColor(AGA_PANEL), 2) forState:UIControlStateNormal];
	return button;
}

- (void)back:(NSString *)page {
	__weak __typeof__(self) weakSelf = self;
	AGAButton(_page, CGRectMake(294, 16, 84, 44), @"\u2190 back", nil, ^(UIButton *sender) { [weakSelf show:page]; });
}

- (UIView *)pill:(CGRect)frame {
	UIView *pill = [[UIView alloc] initWithFrame:frame];
	pill.backgroundColor = AGAColor(AGA_TILE);
	pill.layer.cornerRadius = MIN(frame.size.width, frame.size.height) / 2;
	[_page addSubview:pill];
	return pill;
}

- (void)segments:(CGRect)frame titles:(NSArray *)titles icons:(BOOL)icons chosen:(NSInteger)chosen tap:(void (^)(NSInteger index))tap {
	UIView *back = [self pill:frame];
	back.layer.cornerRadius = 8;
	CGFloat width = (frame.size.width - 4) / titles.count;
	for (NSUInteger i = 0; i < titles.count; i++) {
		UIButton *button = AGAButton(back, CGRectMake(2 + i * width, 2, width, frame.size.height - 4), icons ? nil : titles[i], icons ? titles[i] : nil, ^(UIButton *sender) { tap(i); });
		button.layer.cornerRadius = 7;
		if ((NSInteger)i == chosen) button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.28];
	}
}

- (double)number:(NSString *)key {
	NSDictionary *element = _canvas.selected;
	if ([@[@"x", @"y", @"w", @"h"] containsObject:key]) {
		CGRect frame = [_canvas frameOf:element];
		return [key isEqual:@"x"] ? frame.origin.x : [key isEqual:@"y"] ? frame.origin.y : [key isEqual:@"w"] ? frame.size.width : frame.size.height;
	}
	return [_canvas value:key of:element];
}

- (void)put:(NSString *)key number:(double)value {
	NSMutableDictionary *element = _canvas.selected;
	if (!element || !isfinite(value)) return;
	if ([@[@"x", @"y", @"w", @"h"] containsObject:key]) {
		CGRect frame = [_canvas frameOf:element];
		if ([key isEqual:@"x"]) frame.origin.x = value;
		if ([key isEqual:@"y"]) frame.origin.y = value;
		if ([key isEqual:@"w"]) frame.size.width = value;
		if ([key isEqual:@"h"]) frame.size.height = value;
		[_canvas setFrame:frame of:element];
	} else {
		[_canvas set:key value:@(value) of:element];
	}
	[_canvas setNeedsDisplay];
	[self refreshLetter];
}

- (void)put:(NSString *)key object:(id)value {
	_canvas.selected[key] = value;
	[_canvas save];
	[self refreshLetter];
}

// a labelled ruler bound to one property
- (AGARuler *)ruler:(CGRect)frame key:(NSString *)key format:(NSString *)format min:(double)min max:(double)max step:(double)step {
	AGARuler *ruler = [[AGARuler alloc] initWithFrame:frame];
	ruler.min = min;
	ruler.max = max;
	ruler.step = step;
	ruler.value = [self number:key];
	[_page addSubview:ruler];
	UILabel *label = AGAText(_page, CGRectMake(frame.origin.x, CGRectGetMaxY(frame) + 4, frame.size.width, 18), [NSString stringWithFormat:format, ruler.value], 12, UIColor.whiteColor);
	__weak __typeof__(self) weakSelf = self;
	ruler.changed = ^(double value) {
		label.text = [NSString stringWithFormat:format, value];
		[weakSelf put:key number:value];
	};
	ruler.ended = ^{ [weakSelf.canvas save]; };
	return ruler;
}

- (UIImageView *)preview:(CGRect)frame {
	UIImageView *view = [[UIImageView alloc] initWithFrame:frame];
	view.contentMode = UIViewContentModeCenter;
	view.backgroundColor = AGAColor(AGA_TILE);
	view.layer.cornerRadius = 20;
	view.clipsToBounds = YES;
	if (_canvas.selected) view.image = [_canvas thumbnailOf:_canvas.selected side:MIN(frame.size.width, frame.size.height)];
	[_page addSubview:view];
	return view;
}

- (void)ask:(NSString *)title current:(NSString *)current done:(void (^)(NSString *))done {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = current; }];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		done(weakAlert.textFields.firstObject.text ?: @"");
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[_host presentViewController:alert animated:YES completion:nil];
}

#pragma mark - New item

- (CGRect)middleFrame:(CGSize)size {
	return CGRectMake(CGRectGetMidX(_canvas.bounds) - size.width / 2, CGRectGetMidY(_canvas.bounds) - size.height / 2, size.width, size.height);
}

- (void)addText {
	[_canvas add:@"text" frame:[self middleFrame:CGSizeMake(160, 40.8)] extra:@{@"text": @"Title"}];
	[self show:@"select"];
}

- (void)addShape:(NSString *)shape {
	if ([_canvas.selected[@"type"] isEqual:@"shape"]) [_canvas setShape:shape of:_canvas.selected];
	else [_canvas add:@"shape" frame:[self middleFrame:CGSizeMake(140, 140)] extra:@{@"shape": shape}];
	[self show:@"select"];
}

- (void)buildAdd {
	__weak __typeof__(self) weakSelf = self;
	NSArray *tabs = @[@"media", @"text", @"shape", @"audio", @"object", @"special"];
	NSArray *icons = @[@"clip-photo", @"clip-text", @"tab-shape", @"tab-audio", @"tab-object", @"tab-special"];
	for (NSUInteger i = 0; i < tabs.count; i++) {
		BOOL on = [_tab isEqual:tabs[i]];
		UIButton *button = AGAButton(_page, CGRectMake(12 + i * 53, 12, 53, 44), nil, icons[i], ^(UIButton *sender) {
			__typeof__(self) me = weakSelf;
			if ([tabs[i] isEqual:@"text"]) {
				[me addText];
				return;
			}
			me->_tab = tabs[i];
			[me rebuild];
		});
		button.alpha = on ? 1 : 0.6;
		if (on) [self pill:CGRectMake(12 + i * 53, 54, 53, 2)].backgroundColor = UIColor.whiteColor;
	}
	AGAButton(_page, CGRectMake(334, 12, 44, 44), nil, @"close", ^(UIButton *sender) { [weakSelf dismiss]; });
	void (^ask)(NSString *) = ^(NSString *what) { if (weakSelf.request) weakSelf.request(what); };
	if ([_tab isEqual:@"media"]) {
		[self tile:CGRectMake(16, 68, 173, 152) title:@"Add Photo from gallery" icon:@"clip-photo" tap:^{ ask(@"gallery"); }];
		[self tile:CGRectMake(201, 68, 173, 152) title:@"Pick from Files" icon:@"file" tap:^{ ask(@"files"); }];
		[self tile:CGRectMake(16, 232, 358, 132) title:@"Pick from absolute path" icon:@"terminal" tap:^{ ask(@"path"); }];
	} else if ([_tab isEqual:@"shape"]) {
		NSArray *shapes = @[@"square", @"rounded", @"circle", @"triangle", @"diamond", @"pentagon", @"hexagon", @"star", @"heart", @"arrow", @"cross", @"bubble"];
		for (NSUInteger i = 0; i < shapes.count; i++) {
			UIButton *button = AGAButton(_page, CGRectMake(28 + (i % 4) * 92, 80 + (i / 4) * 90, 58, 64), nil, nil, ^(UIButton *sender) { [weakSelf addShape:shapes[i]]; });
			button.accessibilityLabel = shapes[i];
			[button setImage:AGADesignIcon([@"s-" stringByAppendingString:shapes[i]], 36, UIColor.whiteColor, 0) forState:UIControlStateNormal];
		}
	} else if ([_tab isEqual:@"audio"]) {
		[self tile:CGRectMake(16, 72, 358, 150) title:@"Import from file" icon:@"file-up" tap:^{ ask(@"audio-files"); }];
		[self tile:CGRectMake(16, 234, 358, 130) title:@"Import from absolute path" icon:@"folder" tap:^{ ask(@"audio-path"); }];
	} else if ([_tab isEqual:@"object"]) {
		[self tile:CGRectMake(16, 72, 173, 180) title:@"Vector pen" icon:@"vector-pen" tap:^{ [weakSelf show:@"pen"]; }];
		[self tile:CGRectMake(201, 72, 173, 180) title:@"Hand pen" icon:@"hand-pen" tap:^{}]; // does nothing for now
		[self tile:CGRectMake(16, 264, 358, 84) title:@"Null" icon:@"null" tap:^{
			[weakSelf.canvas add:@"null" frame:[weakSelf middleFrame:CGSizeMake(40, 40)] extra:nil];
			[weakSelf show:@"select"];
		}];
	} else {
		[self tile:CGRectMake(16, 72, 358, 140) title:@"Script" icon:@"script" tap:^{
			[weakSelf.canvas add:@"null" frame:[weakSelf middleFrame:CGSizeMake(40, 40)] extra:@{@"name": @"Script"}];
			[weakSelf show:@"script"];
		}];
		[self tile:CGRectMake(16, 224, 358, 140) title:@"Marker" icon:@"marker" tap:^{
			[weakSelf.canvas add:@"null" frame:[weakSelf middleFrame:CGSizeMake(40, 40)] extra:@{@"name": @"Marker", @"mark": @"start"}];
			[weakSelf show:@"select"];
		}];
	}
}

#pragma mark - Selected element

- (void)buildSelect {
	__weak __typeof__(self) weakSelf = self;
	AGACanvas *canvas = _canvas;
	if (AGAIsPlainNull(canvas.selected)) {
		AGAText(_page, CGRectMake(16, 24, 358, 28), @"Null", 20, UIColor.whiteColor);
		[self ruler:CGRectMake(16, 80, 358, 90) key:@"w" format:@"Width %.0f px" min:0 max:INFINITY step:1];
		[self ruler:CGRectMake(16, 220, 358, 90) key:@"h" format:@"Height %.0f px" min:0 max:INFINITY step:1];
		return;
	}
	[self round:CGRectMake(16, 8, 44, 44) icon:@"speed" on:NO tap:^{ [weakSelf show:@"speed"]; }];
	NSArray *trims = @[@"split-left", @"split", @"split-right"];
	for (NSUInteger i = 0; i < 3; i++) {
		UIButton *button = [self tile:CGRectMake(68 + i * 86, 8, 82, 44) title:nil icon:trims[i] tap:^{
			if (i == 1) [canvas splitSelected];
			else [canvas trimSelected:i == 0];
		}];
		button.layer.cornerRadius = 12;
	}
	[self round:CGRectMake(330, 8, 44, 44) icon:@"volume" on:NO tap:^{ [weakSelf show:@"volume"]; }];
	[self tile:CGRectMake(16, 60, 175, 64) title:@"Color & Fill" icon:@"fill" tap:^{ [weakSelf show:@"color"]; }];
	[self tile:CGRectMake(199, 60, 175, 64) title:@"Blending & Opacity" icon:@"blend" tap:^{ [weakSelf show:@"blend"]; }];
	[self tile:CGRectMake(16, 130, 175, 64) title:@"Move & Transform" icon:@"move" tap:^{ [weakSelf show:@"move"]; }];
	[self tile:CGRectMake(199, 130, 175, 64) title:@"Special Select" icon:@"special" tap:^{ [weakSelf showSpecial]; }];
	[self tile:CGRectMake(16, 200, 175, 64) title:@"Presets" icon:@"presets" tap:^{ [weakSelf showPresets]; }];
	[self tile:CGRectMake(199, 200, 175, 64) title:@"Effects" icon:@"effects" tap:^{ [weakSelf show:@"effect"]; }];
}

- (void)buildSpeed { [self buildPlayback:@"speed" format:@"Speed %.0f%%" max:INFINITY]; }
- (void)buildVolume { [self buildPlayback:@"volume" format:@"Volume %.0f%%" max:100]; }

- (void)buildPlayback:(NSString *)key format:(NSString *)format max:(double)max {
	[self round:CGRectMake(16, 16, 44, 44) icon:key on:NO tap:^{}];
	[self back:@"select"];
	UIImageView *preview = [self preview:CGRectMake(70, 72, 250, 190)];
	// follows the canvas while the timeline plays
	__weak __typeof__(self) weakSelf = self;
	__weak UIImageView *weakPreview = preview;
	[NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
		AGACanvas *canvas = weakSelf.canvas;
		if (!weakPreview.window || !canvas.selected) {
			[timer invalidate];
			return;
		}
		if (canvas.playing) weakPreview.image = [canvas blendPreviewOf:canvas.selected mode:kCGBlendModeNormal side:190];
	}];
	[self ruler:CGRectMake(16, 278, 358, 84) key:key format:format min:[key isEqual:@"speed"] ? 1 : 0 max:max step:[key isEqual:@"speed"] ? 5 : 1];
}

#pragma mark - Text

// the "A" tile, drawn with the selected element's own look
- (void)letter:(void (^)(void))tap {
	_letter = [self tile:CGRectMake(16, 12, 112, 112) title:nil icon:nil tap:tap];
	_letter.accessibilityLabel = @"A";
	[self refreshLetter];
}

- (void)refreshLetter {
	if (!_letter || !_canvas.selected) return;
	[_letter setImage:[_canvas letterOf:_canvas.selected side:112] forState:UIControlStateNormal];
}

// the A tile with a heading, shared by the text sub-pages
- (void)header:(NSString *)title about:(NSString *)about back:(NSString *)page colorKey:(NSString *)colorKey {
	__weak __typeof__(self) weakSelf = self;
	[self letter:^{
		__typeof__(self) me = weakSelf;
		if (colorKey) {
			me->_colorKey = colorKey;
			[me show:@"color"];
		} else if ([me.canvas.selected[@"type"] isEqual:@"text"]) {
			[me ask:@"Text" current:me.canvas.selected[@"text"] done:^(NSString *text) { [weakSelf put:@"text" object:text]; }];
		}
	}];
	AGAText(_page, CGRectMake(144, 22, 150, 26), title, 20, UIColor.whiteColor).textAlignment = NSTextAlignmentLeft;
	AGAText(_page, CGRectMake(144, 56, 232, 56), about, 13, AGAColor(AGA_MUTED)).textAlignment = NSTextAlignmentLeft;
	[self back:page];
}

- (void)buildText {
	__weak __typeof__(self) weakSelf = self;
	NSMutableDictionary *element = _canvas.selected;
	[self letter:^{
		if (![weakSelf.canvas.selected[@"type"] isEqual:@"text"]) return;
		[weakSelf ask:@"Text" current:weakSelf.canvas.selected[@"text"] done:^(NSString *text) { [weakSelf put:@"text" object:text]; }];
	}];

	UIButton *family = [self tile:CGRectMake(144, 12, 230, 50) title:[NSString stringWithFormat:@"%@  \u2304", element[@"family"] ?: @"System"] icon:nil tap:^{}];
	NSMutableArray *fonts = [NSMutableArray array];
	for (NSString *name in [@[@"System"] arrayByAddingObjectsFromArray:[UIFont.familyNames sortedArrayUsingSelector:@selector(compare:)]]) {
		[fonts addObject:[UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction *action) {
			[weakSelf put:@"family" object:[name isEqual:@"System"] ? nil : name];
			[weakSelf rebuild];
		}]];
	}
	family.menu = [UIMenu menuWithChildren:fonts];
	family.showsMenuAsPrimaryAction = YES;

	AGAText(_page, CGRectMake(148, 74, 50, 50), @"Size", 15, UIColor.whiteColor);
	BOOL pixels = [AGAGet(@"editorPixels", @NO) boolValue];
	double unit = pixels ? UIScreen.mainScreen.scale : 1;
	double size = element[@"font"] ? [element[@"font"] doubleValue] : [_canvas value:@"font" of:element];
	[self tile:CGRectMake(237, 74, 66, 50) title:[NSString stringWithFormat:@"%.0f", size * unit] icon:nil tap:^{
		[weakSelf ask:@"Size" current:[NSString stringWithFormat:@"%.0f", size * unit] done:^(NSString *text) {
			double value = MAX(0.1, text.doubleValue / unit);
			AGACanvas *canvas = weakSelf.canvas;
			// a text's box scales along, so its lines break in the same places
			if ([canvas.selected[@"type"] isEqual:@"text"]) {
				CGRect frame = [canvas frameOf:canvas.selected];
				double ratio = value / MAX(size, 0.1);
				frame.size = CGSizeMake(frame.size.width * ratio, frame.size.height * ratio);
				[canvas setFrame:frame of:canvas.selected];
			}
			[weakSelf put:@"font" object:@(value)];
			[weakSelf rebuild];
		}];
	}];
	[self tile:CGRectMake(305, 74, 69, 50) title:pixels ? @"px  \u2304" : @"pt  \u2304" icon:nil tap:^{
		AGASet(@"editorPixels", @(!pixels));
		[weakSelf rebuild];
	}];
	[self tile:CGRectMake(16, 140, 173, 88) title:@"Edges" icon:@"outline" tap:^{ [weakSelf show:@"edges"]; }];
	[self tile:CGRectMake(201, 140, 173, 88) title:@"Background" icon:@"padding" tap:^{
		[weakSelf put:@"bg" object:@YES];
		__typeof__(self) me = weakSelf;
		me->_group = @"padding";
		[me show:@"background"];
	}];
	[self tile:CGRectMake(16, 240, 173, 88) title:@"Text overflow" icon:@"overflow" tap:^{ [weakSelf show:@"overflow"]; }];
	[self tile:CGRectMake(201, 240, 173, 88) title:@"Effect" icon:@"effects" tap:^{ [weakSelf show:@"effect"]; }];
	AGAButton(_page, CGRectMake(150, 336, 90, 36), @"\u2190 back", nil, ^(UIButton *sender) { [weakSelf show:@"select"]; });
}

// the column of three tools
- (void)column:(NSArray *)names {
	__weak __typeof__(self) weakSelf = self;
	[self pill:CGRectMake(12, 184, 52, 148)];
	for (NSUInteger i = 0; i < names.count; i++) {
		[self round:CGRectMake(16, 188 + i * 48, 44, 44) icon:names[i] on:[_group isEqual:names[i]] tap:^{
			__typeof__(self) me = weakSelf;
			me->_group = names[i];
			[me rebuild];
		}];
	}
}

- (void)sides:(NSString *)key {
	__weak __typeof__(self) weakSelf = self;
	[self segments:CGRectMake(120, 318, 184, 36) titles:@[@"Inner", @"Outer"] icons:NO chosen:[_canvas.selected[key] boolValue] ? 0 : 1 tap:^(NSInteger i) {
		[weakSelf put:key object:@(i == 0)];
		[weakSelf rebuild];
	}];
}

- (void)buildEdges {
	if (![@[@"stroke", @"outline", @"border"] containsObject:_group]) _group = @"stroke";
	NSString *title = [_group capitalizedString], *key = [_group stringByAppendingString:@"Width"];
	[self header:title about:[NSString stringWithFormat:@"Width of the %@. Tap A to change its color.", _group]
		back:[_canvas.selected[@"type"] isEqual:@"shape"] ? @"select" : @"text" colorKey:[_group stringByAppendingString:@"Color"]];
	[self column:@[@"stroke", @"outline", @"border"]];
	// one box is the border, two boxes the outline
	[self ruler:CGRectMake(84, 148, 290, 144) key:key format:@"%.1f px" min:0 max:INFINITY step:0.1];
	[self sides:[_group stringByAppendingString:@"Inner"]];
}

- (void)buildBackground {
	if (![@[@"padding", @"offset", @"radius"] containsObject:_group]) _group = @"padding";
	NSString *title = [_group isEqual:@"radius"] ? @"Border radius" : [_group capitalizedString];
	[self header:title about:@"Background behind the element. Tap A to change its color." back:@"text" colorKey:@"bgColor"];
	[self column:@[@"padding", @"offset", @"radius"]];
	if ([_group isEqual:@"padding"]) {
		[self ruler:CGRectMake(84, 148, 290, 144) key:@"padding" format:@"%.1f px" min:0 max:INFINITY step:0.1];
		[self sides:@"bgInner"];
	} else if ([_group isEqual:@"offset"]) {
		[self ruler:CGRectMake(84, 134, 290, 100) key:@"bgX" format:@"X %.1f px" min:-INFINITY max:INFINITY step:0.1];
		[self ruler:CGRectMake(84, 262, 290, 90) key:@"bgY" format:@"Y %.1f px" min:-INFINITY max:INFINITY step:0.1];
	} else {
		[self ruler:CGRectMake(84, 148, 290, 144) key:@"bgRadius" format:@"%.1f px" min:0 max:INFINITY step:0.1];
		__weak __typeof__(self) weakSelf = self;
		NSArray *corners = @[@"c-tl", @"c-tr", @"c-bl", @"c-br"];
		NSUInteger mask = _canvas.selected[@"bgCorners"] ? [_canvas.selected[@"bgCorners"] unsignedIntegerValue] : 15;
		UIView *back = [self pill:CGRectMake(120, 318, 184, 36)];
		back.layer.cornerRadius = 8;
		UIRectCorner bits[4] = {UIRectCornerTopLeft, UIRectCornerTopRight, UIRectCornerBottomLeft, UIRectCornerBottomRight};
		for (NSUInteger i = 0; i < 4; i++) {
			NSUInteger bit = bits[i];
			UIButton *button = AGAButton(back, CGRectMake(2 + i * 45, 2, 45, 32), nil, corners[i], ^(UIButton *sender) {
				[weakSelf put:@"bgCorners" object:@(mask ^ bit)];
				[weakSelf rebuild];
			});
			button.layer.cornerRadius = 7;
			if (mask & bit) button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.28];
		}
	}
}

- (void)choices:(NSArray *)titles values:(NSArray *)values key:(NSString *)key {
	__weak __typeof__(self) weakSelf = self;
	NSString *current = _canvas.selected[key] ?: values[0];
	for (NSUInteger i = 0; i < titles.count; i++) {
		BOOL on = [current isEqual:values[i]];
		UIButton *button = [self tile:CGRectMake(16 + (i % 2) * 185, 140 + (i / 2) * 100, 173, 88) title:titles[i] icon:nil tap:^{
			[weakSelf put:key object:[values[i] length] ? values[i] : nil];
			[weakSelf rebuild];
		}];
		if (on) {
			button.backgroundColor = UIColor.whiteColor;
			[button setTitleColor:AGAColor(AGA_PANEL) forState:UIControlStateNormal];
		}
	}
}

- (void)buildOverflow {
	[self header:@"Text Overflow" about:@"What happens when the text is wider than its box." back:@"text" colorKey:nil];
	[self choices:@[@"Wrap", @"Clip", @"Ellipsis", @"Shrink to fit"] values:@[@"wrap", @"clip", @"ellipsis", @"shrink"] key:@"overflow"];
}

- (void)buildEffect {
	__weak __typeof__(self) weakSelf = self;
	NSMutableDictionary *element = _canvas.selected;
	[self round:CGRectMake(16, 16, 44, 44) icon:@"tab-special" on:NO tap:^{}].accessibilityLabel = @"Effects";
	[self back:@"select"];
	void (^changed)(NSArray *, BOOL, NSString *) = ^(NSArray *effects, BOOL commit, NSString *name) {
		AGASetEffects(element, effects);
		AGACanvas *canvas = weakSelf.canvas;
		if (!commit) {
			[canvas setNeedsDisplay];
			return;
		}
		[canvas save];
		// a transition or a sound only shows while the timeline runs
		if (AGAIsTransition(name) || AGAIsSoundEffect(name)) {
			[canvas pause];
			canvas.time = [element[@"start"] doubleValue];
			[canvas play];
		}
		if (!effects.count) [weakSelf rebuild];
	};
	NSArray *effects = AGAEffectsOf(element);
	if (effects.count) {
		[_page addSubview:[[AGAEffectList alloc] initWithFrame:CGRectMake(16, 72, 358, 328) effects:effects open:_openEffect changed:changed opened:^(NSInteger open) {
			__typeof__(self) me = weakSelf;
			if (me) me->_openEffect = open;
		}]];
	} else {
		AGAText(_page, CGRectMake(0, 190, 390, 20), @"No active effect", 15, AGAColor(AGA_MUTED));
	}
	// floats over the list, bottom right
	[self round:CGRectMake(330, 340, 44, 44) icon:@"plus" on:YES tap:^{
		__typeof__(self) me = weakSelf;
		if (!me || !element) return;
		BOOL sound = [element[@"type"] isEqual:@"audio"] || [element[@"kind"] isEqual:@"video"];
		AGAEffectsPage *page = [[AGAEffectsPage alloc] initWithSound:sound picture:![element[@"type"] isEqual:@"audio"] picked:^(NSString *name) {
			NSArray *now = [AGAEffectsOf(element) arrayByAddingObject:AGANewEffect(name)];
			__typeof__(self) strong = weakSelf;
			if (!strong) return;
			// opened, so its settings are right there
			strong->_openEffect = now.count - 1;
			changed(now, YES, name);
			[strong rebuild];
		}];
		[me.host presentViewController:page animated:YES completion:nil];
	}].accessibilityLabel = @"Add effect";
}

#pragma mark - Pens

- (void)buildPen {
	__weak __typeof__(self) weakSelf = self;
	AGACanvas *canvas = _canvas;
	// picking the tool deselects, so only do it when nothing is being edited
	if (!canvas.selected) {
		canvas.tool = @"pen";
		canvas.pen = @"vector";
	}
	canvas.showsCursor = YES;
	[self pill:CGRectMake(12, 12, 52, 148)];
	NSArray *tools = @[@"pen", @"nodes", @"curve"];
	for (NSUInteger i = 0; i < 3; i++) {
		[self round:CGRectMake(16, 16 + i * 48, 44, 44) icon:tools[i] on:[_tool isEqual:tools[i]] tap:^{
			__typeof__(self) me = weakSelf;
			me->_tool = tools[i];
			[me rebuild];
		}];
	}
	[self pill:CGRectMake(12, 174, 52, 156)];
	AGARuler *width = [[AGARuler alloc] initWithFrame:CGRectMake(16, 184, 44, 136)];
	width.vertical = YES;
	width.min = 0;
	width.max = INFINITY;
	width.value = canvas.selected ? [canvas value:@"line" of:canvas.selected] : 5;
	width.changed = ^(double value) {
		if (weakSelf.canvas.selected) [weakSelf put:@"line" number:value];
	};
	width.ended = ^{ [weakSelf.canvas save]; };
	[_page addSubview:width];
	[self round:CGRectMake(16, 340, 44, 36) icon:@"plus" on:YES tap:^{ [canvas addAnchorAtCursor]; }];
	AGAPad *pad = [[AGAPad alloc] initWithFrame:CGRectMake(76, 12, 302, 320)];
	[_page addSubview:pad];
	pad.moved = ^(CGPoint move) {
		__typeof__(self) me = weakSelf;
		// a finger on the pad covers the whole canvas in about one swipe
		CGPoint scaled = CGPointMake(move.x * 1.3, move.y * 1.3);
		if ([me->_tool isEqual:@"curve"]) [canvas bendLastAnchor:scaled];
		else if ([me->_tool isEqual:@"nodes"]) [canvas moveNearestAnchor:scaled];
		else canvas.cursor = CGPointMake(canvas.cursor.x + scaled.x, canvas.cursor.y + scaled.y);
	};
	// the panel covers the timeline, so this is the only way off this page
	AGAButton(_page, CGRectMake(334, 338, 44, 40), nil, @"close", ^(UIButton *sender) {
		[canvas finishPath];
		[weakSelf dismiss];
	});
}

- (void)buildHand {
	__weak __typeof__(self) weakSelf = self;
	_canvas.tool = @"pen";
	_canvas.pen = @"pencil";
	AGAText(_page, CGRectMake(40, 140, 310, 60), @"Draw on the canvas with your finger.", 15, UIColor.whiteColor);
	AGAButton(_page, CGRectMake(145, 220, 100, 44), @"Done", nil, ^(UIButton *sender) { [weakSelf dismiss]; }).backgroundColor = AGAColor(AGA_TILE);
}

#pragma mark - Script

- (NSString *)when {
	NSDictionary *triggers = _canvas.selected[@"triggers"];
	if (triggers[@"once"]) return @"Immediately";
	if (triggers[@"tap"]) return @"On tap";
	if (triggers[@"after"]) return @"After 5 s";
	if (triggers[@"loop"]) return @"Every 10 s";
	return @"Run by hand";
}

- (void)buildScript {
	__weak __typeof__(self) weakSelf = self;
	NSMutableDictionary *element = _canvas.selected;
	UITextView *source = [[UITextView alloc] initWithFrame:CGRectMake(16, 16, 358, 304)];
	source.backgroundColor = AGAColor(AGA_TILE);
	source.textColor = UIColor.whiteColor;
	source.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
	source.textContainerInset = UIEdgeInsetsMake(20, 16, 16, 16);
	source.layer.cornerRadius = 26;
	source.autocorrectionType = UITextAutocorrectionTypeNo;
	source.autocapitalizationType = UITextAutocapitalizationTypeNone;
	source.smartQuotesType = UITextSmartQuotesTypeNo;
	source.smartDashesType = UITextSmartDashesTypeNo;
	source.text = element[@"script"] ?: @"";
	source.accessibilityLabel = @"Write your script\u2026";
	[_page addSubview:source];
	UILabel *hint = AGAText(source, CGRectMake(21, 18, 220, 22), @"Write your script\u2026", 15, AGAColor(AGA_MUTED));
	hint.textAlignment = NSTextAlignmentLeft;
	hint.hidden = source.text.length > 0;
	[NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidChangeNotification object:source queue:nil usingBlock:^(NSNotification *note) {
		UITextView *view = note.object;
		hint.hidden = view.text.length > 0;
		element[@"script"] = view.text.length ? [view.text copy] : nil;
		[weakSelf.canvas save];
	}];
	UIButton *when = [self tile:CGRectMake(16, 328, 302, 48) title:[NSString stringWithFormat:@"Execute when: %@  \u2303", [self when]] icon:nil tap:^{}];
	when.layer.cornerRadius = 16;
	NSArray *titles = @[@"Immediately", @"On tap", @"After 5 s", @"Every 10 s", @"Run by hand"];
	NSArray *triggers = @[@{@"once": @1}, @{@"tap": @1}, @{@"after": @5}, @{@"loop": @10}, @{}];
	NSMutableArray *actions = [NSMutableArray array];
	for (NSUInteger i = 0; i < titles.count; i++) {
		[actions addObject:[UIAction actionWithTitle:titles[i] image:nil identifier:nil handler:^(UIAction *action) {
			element[@"triggers"] = [triggers[i] count] ? triggers[i] : nil;
			[weakSelf.canvas save];
			[weakSelf run:NO];
			[weakSelf rebuild];
		}]];
	}
	when.menu = [UIMenu menuWithChildren:actions];
	when.showsMenuAsPrimaryAction = YES;
	[self round:CGRectMake(326, 328, 48, 48) icon:@"run" on:YES tap:^{ [weakSelf run:YES]; }];
}

// asks once for each version of a script, then plays it with the panel out of the way
- (void)run:(BOOL)play {
	[self endEditing:YES];
	NSMutableDictionary *element = _canvas.selected;
	if (![element[@"script"] length]) return;
	NSDictionary *item = [_canvas scriptItemOf:element script:element[@"script"]];
	AGAPermission needed = AGAScriptNeeds(item, AGAScriptHasTriggers(element));
	__weak __typeof__(self) weakSelf = self;
	void (^then)(void) = ^{
		if (!play) return;
		[weakSelf.canvas clearAnimations];
		// off the main thread, a script may be waiting for the network
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			NSString *error = nil, *shown = nil;
			NSArray<NSDictionary *> *changes = nil;
			NSString *printed = AGAScriptRunEvent(item, @"run", 1, &shown, &changes, &error);
			dispatch_async(dispatch_get_main_queue(), ^{
				if (error || printed.length || shown.length) {
					UIAlertController *alert = [UIAlertController alertControllerWithTitle:error ? @"Script failed" : @"Output" message:error ?: [printed stringByAppendingString:shown ?: @""] preferredStyle:UIAlertControllerStyleAlert];
					[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
					[weakSelf.host presentViewController:alert animated:YES completion:nil];
				}
				if (!changes.count) return;
				double longest = 0;
				for (NSDictionary *change in changes) longest = MAX(longest, [change[@"seconds"] doubleValue]);
				[weakSelf.canvas animate:changes];
				if (weakSelf.stepAside) weakSelf.stepAside(longest + 1);
			});
		});
	};
	if (![AGAGet(@"scripting", @NO) boolValue] || (AGAScriptPermissions(item) & needed) == needed) {
		then();
		return;
	}
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Run this script?" message:[NSString stringWithFormat:@"%@Only allow scripts you trust.\n\n%@", needed & AGAPermissionAuto ? @"Its triggers will run it on the AOD without asking again. " : @"", AGAScriptNotice(item)] preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Allow" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		AGAScriptSetPermissions(item, needed | AGAScriptPermissions(item));
		then();
	}]];
	[_host presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Marker

- (void)buildMarker {
	__weak __typeof__(self) weakSelf = self;
	NSMutableDictionary *element = _canvas.selected;
	[self round:CGRectMake(16, 16, 44, 44) icon:@"marker" on:NO tap:^{}].accessibilityLabel = @"Marker";
	[self back:@"select"];
	NSArray *titles = @[@"Start", @"Loop", @"End"], *marks = @[@"start", @"loop", @"end"];
	NSUInteger chosen = [marks indexOfObject:element[@"mark"] ?: @"start"];
	if (chosen == NSNotFound) chosen = 0;
	AGAText(_page, CGRectMake(95, 150, 200, 20), @"Mark as", 15, AGAColor(AGA_MUTED));
	BOOL open = _marking;
	UIButton *field = [self tile:CGRectMake(95, 182, 200, 44) title:nil icon:nil tap:^{
		__typeof__(self) me = weakSelf;
		if (!me) return;
		me->_marking = !open;
		[me rebuild];
	}];
	field.accessibilityLabel = [@"Mark as: " stringByAppendingString:titles[chosen]];
	AGAText(field, CGRectMake(16, 0, 140, 44), titles[chosen], 15, UIColor.whiteColor).textAlignment = NSTextAlignmentLeft;
	AGAText(field, CGRectMake(160, 0, 24, 44), open ? @"\u2303" : @"\u2304", 15, UIColor.whiteColor);
	if (!open) return;
	field.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
	UIView *list = [[UIView alloc] initWithFrame:CGRectMake(95, 226, 200, 138)];
	list.backgroundColor = AGAColor(AGA_TILE);
	list.layer.cornerRadius = 22;
	list.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
	[_page addSubview:list];
	UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 1)];
	line.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
	[list addSubview:line];
	for (NSUInteger i = 0; i < 3; i++) {
		UIButton *row = AGAButton(list, CGRectMake(0, i * 44, 200, 44), nil, nil, ^(UIButton *sender) {
			__typeof__(self) me = weakSelf;
			if (!me) return;
			me->_marking = NO;
			element[@"mark"] = marks[i];
			[me.canvas save];
			[me rebuild];
		});
		row.accessibilityLabel = titles[i];
		AGAText(row, CGRectMake(16, 0, 140, 44), titles[i], 15, UIColor.whiteColor).textAlignment = NSTextAlignmentLeft;
		if (i == chosen) AGAText(row, CGRectMake(160, 0, 24, 44), @"\u2713", 15, UIColor.whiteColor);
	}
}

#pragma mark - Color & Fill

// swatches are the colours picked before
- (NSArray *)swatches {
	return AGAGet(@"swatches", @[@0xffffff, @0x000000, @0xff3b30, @0xff9500, @0xffcc00, @0x34c759, @0x007aff, @0xaf52de]);
}

- (void)remember:(uint32_t)rgb {
	NSMutableArray *colors = [[self swatches] mutableCopy];
	[colors removeObject:@(rgb)];
	[colors insertObject:@(rgb) atIndex:0];
	while (colors.count > 8) [colors removeLastObject];
	AGASet(@"swatches", colors);
}

- (void)paint:(uint32_t)rgb {
	NSMutableDictionary *element = _canvas.selected;
	if (!element) return;
	if ([_colorKey isEqual:@"color"] && [element[@"fill"] isEqual:@"gradient"]) {
		NSMutableArray *colors = [(element[@"grad"] ?: @[@0x007aff, @0xaf52de]) mutableCopy];
		colors[_stop] = @(rgb);
		element[@"grad"] = [colors copy];
	} else {
		element[_colorKey] = @(rgb);
	}
	[_canvas setNeedsDisplay];
}

- (void)wheel {
	__weak __typeof__(self) weakSelf = self;
	NSDictionary *element = _canvas.selected;
	BOOL gradient = [_colorKey isEqual:@"color"] && [element[@"fill"] isEqual:@"gradient"];
	AGAWheel *wheel = [[AGAWheel alloc] initWithFrame:CGRectMake(40, 70, 250, 250)];
	wheel.rgb = gradient ? [(element[@"grad"] ?: @[@0x007aff, @0xaf52de])[_stop] unsignedIntValue]
		: element[_colorKey] ? [element[_colorKey] unsignedIntValue] : (uint32_t)[_canvas value:@"color" of:element];
	wheel.picked = ^(uint32_t rgb) { [weakSelf paint:rgb]; };
	__weak AGAWheel *weakWheel = wheel;
	wheel.ended = ^{
		[weakSelf remember:weakWheel.rgb];
		[weakSelf.canvas save];
		[weakSelf rebuild];
	};
	[_page addSubview:wheel];
	AGARuler *alpha = [[AGARuler alloc] initWithFrame:CGRectMake(318, 74, 48, 220)];
	alpha.vertical = YES;
	alpha.min = 0;
	alpha.max = 100;
	alpha.value = [_canvas value:@"fillAlpha" of:element];
	[_page addSubview:alpha];
	UILabel *label = AGAText(_page, CGRectMake(312, 298, 60, 18), [NSString stringWithFormat:@"%.0f%%", alpha.value], 12, UIColor.whiteColor);
	alpha.changed = ^(double value) {
		label.text = [NSString stringWithFormat:@"%.0f%%", value];
		[weakSelf put:@"fillAlpha" number:value];
	};
	alpha.ended = ^{ [weakSelf.canvas save]; };
	NSArray *swatches = [self swatches];
	for (NSUInteger i = 0; i < swatches.count; i++) {
		uint32_t rgb = [swatches[i] unsignedIntValue];
		UIButton *button = AGAButton(_page, CGRectMake(16 + i * 46.4, 332, 34, 34), nil, nil, ^(UIButton *sender) {
			[weakSelf paint:rgb];
			[weakSelf.canvas save];
			[weakSelf rebuild];
		});
		button.backgroundColor = AGAColor(rgb);
		button.layer.cornerRadius = 17;
		button.layer.borderWidth = 2;
		button.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
		button.accessibilityLabel = [NSString stringWithFormat:@"#%06x", rgb];
	}
}

- (void)buildColor {
	__weak __typeof__(self) weakSelf = self;
	NSMutableDictionary *element = _canvas.selected;
	[self round:CGRectMake(16, 16, 44, 44) icon:@"fill" on:NO tap:^{}];
	// a stroke, border or background colour is always solid
	if (![_colorKey isEqual:@"color"]) {
		AGAButton(_page, CGRectMake(294, 16, 84, 44), @"\u2190 back", nil, ^(UIButton *sender) {
			__typeof__(self) me = weakSelf;
			NSString *page = [me->_colorKey isEqual:@"bgColor"] ? @"background" : @"edges";
			me->_colorKey = @"color";
			[me show:page];
		});
		[self wheel];
		return;
	}
	if (_colouring && [element[@"fill"] isEqual:@"gradient"]) {
		// back goes to the gradient, not out of Color & Fill
		AGAButton(_page, CGRectMake(294, 16, 84, 44), @"\u2190 back", nil, ^(UIButton *sender) {
			__typeof__(self) me = weakSelf;
			if (!me) return;
			me->_colouring = NO;
			[me rebuild];
		});
	} else {
		_colouring = NO;
		[self back:@"select"];
	}
	NSArray *fills = @[@"none", @"solid", @"gradient", @"media"];
	NSString *fill = element[@"fill"] ?: @"solid";
	[self segments:CGRectMake(70, 20, 224, 36) titles:fills icons:YES chosen:[fills indexOfObject:fill] tap:^(NSInteger i) {
		__typeof__(self) me = weakSelf;
		me->_stop = 0;
		me->_colouring = NO;
		[me put:@"fill" object:fills[i]];
		[me rebuild];
	}];
	if ([fill isEqual:@"solid"]) {
		[self wheel];
	} else if ([fill isEqual:@"gradient"]) {
		if (_stop > 1) _stop = 0;
		// the wheel takes the pad's place while a point is coloured
		if (_colouring) {
			[self wheel];
			return;
		}
		AGAGradientPad *pad = [[AGAGradientPad alloc] initWithFrame:CGRectMake(15, 50, 360, 320)];
		pad.colors = element[@"grad"] ?: @[@0x007aff, @0xaf52de];
		pad.points = element[@"gradPoints"] ?: @[@0, @0, @1, @1];
		pad.moved = ^(NSArray *points) {
			element[@"gradPoints"] = points;
			[weakSelf.canvas setNeedsDisplay];
		};
		pad.ended = ^{ [weakSelf.canvas save]; };
		pad.chosen = ^(NSUInteger index) {
			__typeof__(self) me = weakSelf;
			me->_stop = index;
			me->_colouring = YES;
			[me rebuild];
		};
		[_page addSubview:pad];
	} else if ([fill isEqual:@"media"]) {
		void (^ask)(NSString *) = ^(NSString *what) { if (weakSelf.request) weakSelf.request(what); };
		[self tile:CGRectMake(16, 68, 173, 152) title:@"Add Photo from gallery" icon:@"clip-photo" tap:^{ ask(@"fill-gallery"); }];
		[self tile:CGRectMake(201, 68, 173, 152) title:@"Pick from Files" icon:@"file" tap:^{ ask(@"fill-files"); }];
		[self tile:CGRectMake(16, 232, 358, 132) title:@"Pick from absolute path" icon:@"terminal" tap:^{ ask(@"fill-path"); }];
	}
}

#pragma mark - Blending & Opacity

- (void)buildBlend {
	__weak __typeof__(self) weakSelf = self;
	NSMutableDictionary *element = _canvas.selected;
	[self round:CGRectMake(16, 16, 44, 44) icon:@"blend" on:NO tap:^{}];
	[self back:@"select"];
	[self ruler:CGRectMake(16, 76, 358, 90) key:@"alpha" format:@"Opacity %.0f%%" min:0 max:100 step:1];
	UIScrollView *list = [[UIScrollView alloc] initWithFrame:CGRectMake(16, 204, 358, 176)];
	list.backgroundColor = AGAColor(AGA_TILE);
	list.layer.cornerRadius = 20;
	[_page addSubview:list];
	__block CGFloat y = 0;
	NSDictionary *mask = [_canvas maskOf:element];
	NSUInteger index = element ? [_canvas.elements indexOfObjectIdenticalTo:element] : NSNotFound;
	NSMutableDictionary *below = index != NSNotFound && index ? _canvas.elements[index - 1] : nil;
	BOOL excluded = [element[@"exclude"] boolValue];
	NSArray *modes = @[@"Normal", @"Multiply", @"Screen", @"Overlay", @"Darken", @"Lighten", @"Difference", @"Add"];
	NSArray *filters = @[@"", @"multiplyBlendMode", @"screenBlendMode", @"overlayBlendMode", @"darkenBlendMode", @"lightenBlendMode", @"differenceBlendMode", @"plusL"];
	CGBlendMode graphics[] = {kCGBlendModeNormal, kCGBlendModeMultiply, kCGBlendModeScreen, kCGBlendModeOverlay, kCGBlendModeDarken, kCGBlendModeLighten, kCGBlendModeDifference, kCGBlendModePlusLighter};
	NSUInteger current = [filters indexOfObject:element[@"blend"] ?: @""];
	if (current == NSNotFound) current = 0;
	UIButton *(^row)(NSString *, UIImage *, BOOL, void (^)(void)) = ^UIButton *(NSString *title, UIImage *thumbnail, BOOL on, void (^tap)(void)) {
		UIButton *button = AGAButton(list, CGRectMake(0, y, 358, 48), nil, nil, ^(UIButton *sender) {
			tap();
			[weakSelf rebuild];
		});
		button.accessibilityLabel = title;
		if (thumbnail) {
			UIImageView *image = [[UIImageView alloc] initWithImage:thumbnail];
			image.frame = CGRectMake(36, 6, 36, 36);
			[button addSubview:image];
		}
		AGAText(button, CGRectMake(thumbnail ? 84 : 18, 0, 220, 48), title, 15, UIColor.whiteColor).textAlignment = NSTextAlignmentLeft;
		if (on) AGAText(button, CGRectMake(314, 0, 30, 48), @"\u2713", 17, UIColor.whiteColor);
		[list addSubview:({
			UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y + 47, 358, 1)];
			line.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
			line;
		})];
		y += 48;
		return button;
	};
	BOOL masks = [_section isEqual:@"mask"], blends = [_section isEqual:@"blend"];
	// the default, always on top, even with the Mask section folded
	row(@"None", nil, !mask, ^{
		[element removeObjectForKey:@"exclude"];
		[weakSelf.canvas maskLayer:element with:nil];
	});
	row(masks ? @"Mask  \u2304" : @"Mask  \u203a", nil, NO, ^{
		__typeof__(self) me = weakSelf;
		me->_section = masks ? nil : @"mask";
	});
	if (masks) {
		UIImage *thumbnail = element ? [_canvas thumbnailOf:element side:36] : nil;
		// both use the layer below as the shape
		row(@"Masking", thumbnail, mask && !excluded, ^{
			[element removeObjectForKey:@"exclude"];
			if (below) [weakSelf.canvas maskLayer:element with:below];
		});
		row(@"Exclude", thumbnail, mask && excluded, ^{
			element[@"exclude"] = @YES;
			if (below) [weakSelf.canvas maskLayer:element with:below];
		});
	}
	row([NSString stringWithFormat:@"%@  %@", modes[current], blends ? @"\u2304" : @"\u203a"], nil, NO, ^{
		__typeof__(self) me = weakSelf;
		me->_section = blends ? nil : @"blend";
	});
	if (blends) {
		for (NSUInteger i = 0; i < modes.count; i++) {
			UIImage *thumbnail = element ? [_canvas blendPreviewOf:element mode:graphics[i] side:36] : nil;
			row(modes[i], thumbnail, i == current, ^{ [weakSelf put:@"blend" object:i ? filters[i] : nil]; });
		}
	}
	list.contentSize = CGSizeMake(358, y);
}

#pragma mark - Move & Transform

- (void)buildMove {
	if (![@[@"position", @"size", @"rotate", @"skew"] containsObject:_group]) _group = @"position";
	__weak __typeof__(self) weakSelf = self;
	[self round:CGRectMake(16, 16, 44, 44) icon:@"move" on:NO tap:^{}];
	[self back:@"select"];
	[self pill:CGRectMake(12, 72, 52, 196)];
	NSArray *tools = @[@"position", @"size", @"rotate", @"skew"];
	for (NSUInteger i = 0; i < 4; i++) {
		[self round:CGRectMake(16, 76 + i * 48, 44, 44) icon:tools[i] on:[_group isEqual:tools[i]] tap:^{
			__typeof__(self) me = weakSelf;
			me->_group = tools[i];
			[me rebuild];
		}];
	}
	if ([_group isEqual:@"position"]) {
		NSArray *names = @[@"X", @"Y", @"Z"], *keys = @[@"x", @"y", @"z"];
		NSMutableArray<UIButton *> *fields = [NSMutableArray array];
		for (NSUInteger i = 0; i < 3; i++) {
			UIButton *field = [self tile:CGRectMake(70 + i * 75, 20, 73, 36) title:[NSString stringWithFormat:@"%@ %.0f px", names[i], [self number:keys[i]]] icon:nil tap:^{
				[weakSelf ask:names[i] current:[NSString stringWithFormat:@"%.0f", [weakSelf number:keys[i]]] done:^(NSString *text) {
					[weakSelf put:keys[i] number:text.doubleValue];
					[weakSelf.canvas save];
					[weakSelf rebuild];
				}];
			}];
			field.layer.cornerRadius = 8;
			field.titleLabel.font = AGAFont(12);
			[fields addObject:field];
		}
		AGAPad *pad = [[AGAPad alloc] initWithFrame:CGRectMake(76, 72, 298, 296)];
		[_page addSubview:pad];
		pad.moved = ^(CGPoint move) {
			[weakSelf put:@"x" number:[weakSelf number:@"x"] + move.x];
			[weakSelf put:@"y" number:[weakSelf number:@"y"] + move.y];
			for (NSUInteger i = 0; i < 2; i++) [fields[i] setTitle:[NSString stringWithFormat:@"%@ %.0f px", names[i], [weakSelf number:keys[i]]] forState:UIControlStateNormal];
		};
		pad.ended = ^{ [weakSelf.canvas save]; };
	} else if ([_group isEqual:@"size"]) {
		[self ruler:CGRectMake(80, 76, 298, 62) key:@"w" format:@"Width %.0f px" min:0 max:INFINITY step:1];
		[self ruler:CGRectMake(80, 176, 298, 62) key:@"h" format:@"Height %.0f px" min:0 max:INFINITY step:1];
		[self ruler:CGRectMake(80, 276, 298, 62) key:@"scale" format:@"Scale %.0f%%" min:0 max:INFINITY step:1];
	} else if ([_group isEqual:@"rotate"]) {
		UILabel *label = AGAText(_page, CGRectMake(80, 90, 298, 50), [NSString stringWithFormat:@"%.0f\u00b0", [self number:@"rot"]], 36, UIColor.whiteColor);
		AGADial *dial = [[AGADial alloc] initWithFrame:CGRectMake(72, 150, 312, 180)];
		dial.value = [self number:@"rot"];
		dial.changed = ^(double value) {
			label.text = [NSString stringWithFormat:@"%.0f\u00b0", value];
			[weakSelf put:@"rot" number:value];
		};
		dial.ended = ^{ [weakSelf.canvas save]; };
		[_page addSubview:dial];
	} else {
		[self ruler:CGRectMake(80, 160, 298, 64) key:@"skewX" format:@"X %.0f\u00b0" min:-INFINITY max:INFINITY step:1];
	}
}

#pragma mark - Graph

- (void)buildGraph {
	AGAGraphPage *graph = [[AGAGraphPage alloc] initWithCanvas:_canvas];
	[_page addSubview:graph];
	_graph = graph;
	[self back:@"select"];
}

- (void)timeChanged {
	if (!self.hidden && [_name isEqual:@"graph"]) [_graph reload];
}

#pragma mark - Presets

- (void)showPresets {
	NSMutableDictionary *element = _canvas.selected;
	if (!element) return;
	__weak AGACanvas *canvas = _canvas;
	AGAPresetsPage *page = [[AGAPresetsPage alloc] initWithCanvas:_canvas element:element applied:^{ [canvas play]; }];
	[_host presentViewController:page animated:YES completion:nil];
}

@end
