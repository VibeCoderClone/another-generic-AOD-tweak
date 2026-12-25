#import <PhotosUI/PhotosUI.h>
#import "AGAThemeController.h"
#import "AGAShared.h"

static BOOL AGAIsPad(void) {
	return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
}

#pragma mark - Canvas

@implementation AGACanvas {
	NSMutableDictionary *_selected;
	NSMutableArray<NSValue *> *_stroke;
	NSCache *_images;
	CGPoint _start;
	CGRect _original;
	BOOL _resizing, _dragging, _deleted;
	UIImage *_home;
	NSArray<NSString *> *_widgets;
	CGFloat _homeWidth;
}

static BOOL AGAIsLabel(NSDictionary *element) {
	return [element[@"type"] isEqual:@"time"] || [element[@"type"] isEqual:@"date"];
}

- (instancetype)initWithFrame:(CGRect)frame theme:(NSDictionary *)saved {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = AGAColor(0x11131f);
		self.contentMode = UIViewContentModeRedraw;
		_images = [NSCache new];
		_tool = @"move";
		_theme = [NSMutableDictionary dictionaryWithDictionary:@{@"color": @(AGA_CLOCK), @"time": AGAIsPad() ? @128 : @72, @"date": @15}];
		[_theme addEntriesFromDictionary:saved];
		_elements = [NSMutableArray array];
		for (NSDictionary *element in saved[@"elements"]) [_elements addObject:[element mutableCopy]];
		// written by the tweak in SpringBoard
		_home = [UIImage imageWithContentsOfFile:@"/var/mobile/Documents/agaodt_home.jpg"];
		NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Documents/agaodt_home.plist"];
		_widgets = info[@"widgets"];
		_homeWidth = [info[@"width"] doubleValue];
		[self addDefaults];
		[self addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)]];
	}
	return self;
}

// Clock, date and widgets become ordinary elements once, so removing them sticks
- (void)addDefaults {
	NSUInteger index = 0;
	if (_home && _homeWidth > 0 && _widgets.count && ![_theme[@"hasWidgets"] boolValue]) {
		for (NSString *string in _widgets) {
			CGRect rect = CGRectFromString(string);
			NSData *crop = UIImageJPEGRepresentation([self crop:rect], 0.8);
			if (!crop) continue;
			[_elements insertObject:[@{@"type": @"picture", @"widget": @YES, @"image": crop, @"x": @(rect.origin.x - _homeWidth / 2), @"y": @(rect.origin.y), @"w": @(rect.size.width), @"h": @(rect.size.height)} mutableCopy] atIndex:index++];
		}
		_theme[@"hasWidgets"] = @YES;
	}
	if (![_theme[@"hasClock"] boolValue]) {
		CGFloat date = [_theme[@"date"] doubleValue];
		[_elements insertObject:[@{@"type": @"date", @"x": @0, @"y": @72, @"w": @0, @"h": @0} mutableCopy] atIndex:index++];
		[_elements insertObject:[@{@"type": @"time", @"x": @0, @"y": @(72 + date * 1.2), @"w": @0, @"h": @0} mutableCopy] atIndex:index];
		_theme[@"hasClock"] = @YES;
	}
}

- (void)reset {
	[_elements filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *element, NSDictionary *bindings) {
		return !AGAIsLabel(element) && !element[@"widget"];
	}]];
	[_theme removeObjectsForKeys:@[@"hasClock", @"hasWidgets"]];
	_selected = nil;
	[self addDefaults];
	[self save];
}

// part of the home screen picture, rect in screen points
- (UIImage *)crop:(CGRect)rect {
	CGFloat scale = CGImageGetWidth(_home.CGImage) / _homeWidth;
	CGImageRef part = CGImageCreateWithImageInRect(_home.CGImage, CGRectApplyAffineTransform(rect, CGAffineTransformMakeScale(scale, scale)));
	if (!part) return nil;
	UIImage *image = [UIImage imageWithCGImage:part];
	CGImageRelease(part);
	return image;
}

- (void)drawBackground {
	if (!_home || _homeWidth <= 0) return;
	CGFloat fit = self.bounds.size.width / _homeWidth;
	[_home drawInRect:CGRectMake(0, 0, self.bounds.size.width, _home.size.height * self.bounds.size.width / _home.size.width)];
	if ([_theme[@"hasWidgets"] boolValue]) {
		// cover the original widgets with the wallpaper right beside them
		for (NSString *string in _widgets) {
			CGRect rect = CGRectInset(CGRectFromString(string), -2, -2);
			CGFloat x = rect.origin.x >= 6 ? rect.origin.x - 4 : CGRectGetMaxX(rect) + 2;
			UIImage *strip = [self crop:CGRectMake(x, rect.origin.y, 2, rect.size.height)];
			CGRect target = CGRectApplyAffineTransform(rect, CGAffineTransformMakeScale(fit, fit));
			CGContextSaveGState(UIGraphicsGetCurrentContext());
			[[UIBezierPath bezierPathWithRoundedRect:target cornerRadius:22] addClip];
			[strip drawInRect:target];
			CGContextRestoreGState(UIGraphicsGetCurrentContext());
		}
	}
	[[UIColor colorWithWhite:0 alpha:0.35] setFill];
	UIRectFillUsingBlendMode(self.bounds, kCGBlendModeNormal);
}

- (NSString *)textOf:(NSDictionary *)element {
	NSDateFormatter *formatter = [NSDateFormatter new];
	[formatter setLocalizedDateFormatFromTemplate:[element[@"type"] isEqual:@"time"] ? @"jmm" : @"EEEEMMMMd"];
	if ([element[@"type"] isEqual:@"time"]) {
		// no AM/PM, like the lock screen
		formatter.dateFormat = [[formatter.dateFormat stringByReplacingOccurrencesOfString:@"a" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	}
	return [formatter stringFromDate:NSDate.date];
}

- (NSDictionary *)styleOf:(NSDictionary *)element {
	return @{NSFontAttributeName: [UIFont systemFontOfSize:[_theme[element[@"type"]] doubleValue] weight:UIFontWeightSemibold], NSForegroundColorAttributeName: AGAColor([_theme[@"color"] unsignedIntValue])};
}

// the X sits on the top left corner of the selection box, kept on screen
- (CGPoint)deletePoint {
	CGRect frame = CGRectInset([self frameOf:_selected], -4, -4);
	return CGPointMake(MAX(16, frame.origin.x), MAX(16, frame.origin.y));
}

- (void)save {
	_theme[@"elements"] = _elements;
	NSMutableDictionary *copy = [_theme mutableCopy];
	copy[@"elements"] = [[NSArray alloc] initWithArray:_elements copyItems:YES];
	if (self.changed) self.changed(copy);
	[self setNeedsDisplay];
}

- (CGRect)frameOf:(NSDictionary *)element {
	if (AGAIsLabel(element)) {
		// x is the offset of the text's centre, size follows the font
		CGSize size = [[self textOf:element] sizeWithAttributes:[self styleOf:element]];
		return CGRectMake(CGRectGetMidX(self.bounds) + [element[@"x"] doubleValue] - size.width / 2, [element[@"y"] doubleValue], size.width, size.height);
	}
	return CGRectMake(CGRectGetMidX(self.bounds) + [element[@"x"] doubleValue], [element[@"y"] doubleValue], [element[@"w"] doubleValue], [element[@"h"] doubleValue]);
}

- (void)setFrame:(CGRect)frame of:(NSMutableDictionary *)element {
	element[@"x"] = @((AGAIsLabel(element) ? CGRectGetMidX(frame) : frame.origin.x) - CGRectGetMidX(self.bounds));
	element[@"y"] = @(frame.origin.y);
	element[@"w"] = @(frame.size.width);
	element[@"h"] = @(frame.size.height);
}

- (void)add:(NSString *)type frame:(CGRect)frame extra:(NSDictionary *)extra {
	NSMutableDictionary *element = [NSMutableDictionary dictionaryWithDictionary:extra ?: @{}];
	element[@"type"] = type;
	[self setFrame:frame of:element];
	[_elements addObject:element];
	_selected = element;
	[self save];
}

- (void)drawRect:(CGRect)rect {
	[self drawBackground];

	for (NSMutableDictionary *element in _elements) {
		CGRect frame = [self frameOf:element];
		NSString *type = element[@"type"];
		CGContextRef context = UIGraphicsGetCurrentContext();
		CGContextSaveGState(context);
		if (AGAIsLabel(element)) {
			[[self textOf:element] drawAtPoint:frame.origin withAttributes:[self styleOf:element]];
		} else if ([type isEqualToString:@"shape"]) {
			[AGAColor(AGA_ORANGE) setFill];
			[[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:12] fill];
		} else if ([type isEqualToString:@"picture"]) {
			UIImage *image = [_images objectForKey:element[@"image"]];
			if (!image && (image = [UIImage imageWithData:element[@"image"]])) [_images setObject:image forKey:element[@"image"]];
			[[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:element[@"widget"] ? 22 : 12] addClip];
			[image drawInRect:frame];
			if (element[@"widget"]) {
				[[UIColor colorWithWhite:0 alpha:0.35] setFill];
				UIRectFillUsingBlendMode(frame, kCGBlendModeNormal);
			}
		} else if ([type isEqualToString:@"text"]) {
			[element[@"text"] drawInRect:frame withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:frame.size.height / 1.2 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: AGAColor(AGA_TEXT)}];
		} else {
			[self strokePoints:element[@"points"] in:frame];
		}
		CGContextRestoreGState(context);
	}

	if (_stroke.count > 1) {
		UIBezierPath *path = [UIBezierPath bezierPath];
		[path moveToPoint:_stroke.firstObject.CGPointValue];
		for (NSValue *value in _stroke) [path addLineToPoint:value.CGPointValue];
		[self stylePen:path];
	}

	if (_selected) {
		CGRect frame = CGRectInset([self frameOf:_selected], -4, -4);
		UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:16];
		outline.lineWidth = 2;
		[AGAColor(0x636366) setStroke];
		[outline stroke];
		CGPoint corner = [self deletePoint];
		[AGAColor(0x2c2c2e) setFill];
		UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(corner.x - 14, corner.y - 14, 28, 28)];
		[circle fill];
		circle.lineWidth = 1.5;
		[circle stroke];
		UIBezierPath *cross = [UIBezierPath bezierPath];
		[cross moveToPoint:CGPointMake(corner.x - 5, corner.y - 5)];
		[cross addLineToPoint:CGPointMake(corner.x + 5, corner.y + 5)];
		[cross moveToPoint:CGPointMake(corner.x + 5, corner.y - 5)];
		[cross addLineToPoint:CGPointMake(corner.x - 5, corner.y + 5)];
		cross.lineWidth = 2.5;
		cross.lineCapStyle = kCGLineCapRound;
		[AGAColor(AGA_TEXT) setStroke];
		[cross stroke];
		// the clock and date are sized from the Property panel
		if (AGAIsLabel(_selected)) return;
		// resize handle around the bottom right corner
		UIBezierPath *handle = [UIBezierPath bezierPathWithArcCenter:CGPointMake(CGRectGetMaxX(frame) - 15, CGRectGetMaxY(frame) - 15) radius:15 startAngle:0.13 endAngle:M_PI_2 - 0.13 clockwise:YES];
		handle.lineWidth = 8;
		handle.lineCapStyle = kCGLineCapRound;
		[AGAColor(AGA_CLOCK) setStroke];
		[handle stroke];
	}
}

- (void)stylePen:(UIBezierPath *)path {
	path.lineWidth = 5;
	path.lineCapStyle = kCGLineCapRound;
	path.lineJoinStyle = kCGLineJoinRound;
	[AGAColor(AGA_GREEN) setStroke];
	[path stroke];
}

// Pen points are stored as fractions of the element's frame, so resizing scales them
- (void)strokePoints:(NSArray *)points in:(CGRect)frame {
	UIBezierPath *path = [UIBezierPath bezierPath];
	for (NSArray *point in points) {
		CGPoint p = CGPointMake(frame.origin.x + [point[0] doubleValue] * frame.size.width, frame.origin.y + [point[1] doubleValue] * frame.size.height);
		if (path.empty) [path moveToPoint:p]; else [path addLineToPoint:p];
	}
	[self stylePen:path];
}

- (NSMutableDictionary *)elementAt:(CGPoint)point {
	for (NSMutableDictionary *element in _elements.reverseObjectEnumerator) {
		if (CGRectContainsPoint(CGRectInset([self frameOf:element], -8, -8), point)) return element;
	}
	return nil;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	_start = [touches.anyObject locationInView:self];
	_dragging = NO;
	CGPoint corner = _selected ? [self deletePoint] : CGPointZero;
	_deleted = _selected && hypot(_start.x - corner.x, _start.y - corner.y) < 22;
	if (_deleted) {
		[_elements removeObjectIdenticalTo:_selected];
		_selected = nil;
		[self save];
		return;
	}
	// the resize handle works with any tool
	CGRect selected = _selected ? [self frameOf:_selected] : CGRectNull;
	_resizing = _selected && !AGAIsLabel(_selected) && hypot(_start.x - CGRectGetMaxX(selected), _start.y - CGRectGetMaxY(selected)) < 30;
	if (_resizing) {
		_original = selected;
	} else if ([_tool isEqualToString:@"pen"]) {
		_selected = nil;
		_stroke = [NSMutableArray arrayWithObject:[NSValue valueWithCGPoint:_start]];
	} else if ([_tool isEqualToString:@"move"]) {
		_selected = [self elementAt:_start];
		if (_selected) _original = [self frameOf:_selected];
	}
	[self setNeedsDisplay];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (_deleted) return;
	CGPoint point = [touches.anyObject locationInView:self];
	CGFloat dx = point.x - _start.x, dy = point.y - _start.y;
	if (!_dragging && hypot(dx, dy) < 6 && !_stroke) return;
	_dragging = YES;
	if (_stroke) {
		[_stroke addObject:[NSValue valueWithCGPoint:point]];
	} else if ((_resizing || [_tool isEqualToString:@"move"]) && _selected) {
		CGRect frame = _original;
		if (_resizing) {
			frame.size = CGSizeMake(MAX(30, frame.size.width + dx), MAX(30, frame.size.height + dy));
		} else {
			frame = CGRectOffset(frame, dx, dy);
		}
		[self setFrame:frame of:_selected];
	}
	[self setNeedsDisplay];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (_deleted) return;
	CGPoint point = [touches.anyObject locationInView:self];
	if (_resizing) {
		if (_dragging) [self save];
	} else if (_stroke) {
		CGRect box = CGRectMake(_start.x, _start.y, 0, 0);
		for (NSValue *value in _stroke) box = CGRectUnion(box, (CGRect){value.CGPointValue, CGSizeZero});
		box.size = CGSizeMake(MAX(box.size.width, 1), MAX(box.size.height, 1));
		NSMutableArray *points = [NSMutableArray array];
		for (NSValue *value in _stroke) {
			CGPoint p = value.CGPointValue;
			[points addObject:@[@((p.x - box.origin.x) / box.size.width), @((p.y - box.origin.y) / box.size.height)]];
		}
		BOOL keep = _stroke.count > 1;
		_stroke = nil;
		if (keep) [self add:@"pen" frame:box extra:@{@"points": points}];
	} else if ([_tool isEqualToString:@"shape"]) {
		// drag to draw, or tap for the default 180x120
		CGRect frame = _dragging ? CGRectStandardize(CGRectMake(_start.x, _start.y, point.x - _start.x, point.y - _start.y)) : CGRectMake(point.x - 90, point.y - 60, 180, 120);
		frame.size = CGSizeMake(MAX(30, frame.size.width), MAX(30, frame.size.height));
		[self add:@"shape" frame:frame extra:nil];
	} else if ([_tool isEqualToString:@"text"]) {
		self.wantsText(point);
	} else if (_dragging && _selected) {
		[self save];
	}
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	_stroke = nil;
	[self setNeedsDisplay];
}

// Hold an element with the Move tool to delete it
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
	return [_tool isEqualToString:@"move"] && [self elementAt:[gesture locationInView:self]] != nil;
}

- (void)held:(UILongPressGestureRecognizer *)press {
	if (press.state != UIGestureRecognizerStateBegan) return;
	NSMutableDictionary *element = [self elementAt:[press locationInView:self]];
	if (!element) return;
	[_elements removeObjectIdenticalTo:element];
	_selected = nil;
	[[UIImpactFeedbackGenerator new] impactOccurred];
	[self save];
}

- (void)setTool:(NSString *)tool {
	_tool = [tool copy];
	if (![tool isEqualToString:@"move"]) _selected = nil;
	[self setNeedsDisplay];
}

@end

#pragma mark - Editor

@interface AGAThemeController () <PHPickerViewControllerDelegate>
@end

@implementation AGAThemeController {
	AGACanvas *_canvas;
	UIView *_toolbar, *_panel;
	UIButton *_done;
	UILabel *_timeLabel, *_dateLabel;
	NSMutableArray<UIButton *> *_tools;
	CGPoint _toolbarOffset;
	NSDictionary *_initial;
	void (^_changed)(NSDictionary *);
}

- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *))changed {
	if ((self = [super init])) {
		_initial = theme;
		_changed = changed;
		self.modalPresentationStyle = UIModalPresentationFullScreen;
		self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	}
	return self;
}

- (UIButton *)button:(CGRect)frame title:(NSString *)title in:(UIView *)parent action:(SEL)action {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
	button.frame = frame;
	[button setTitle:title forState:UIControlStateNormal];
	[button setTitleColor:AGAColor(AGA_TEXT) forState:UIControlStateNormal];
	button.titleLabel.font = [UIFont systemFontOfSize:22];
	[button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
	[parent addSubview:button];
	return button;
}

- (UILabel *)label:(CGRect)frame text:(NSString *)text color:(UIColor *)color in:(UIView *)parent {
	UILabel *label = [[UILabel alloc] initWithFrame:frame];
	label.text = text;
	label.textColor = color;
	label.font = [UIFont systemFontOfSize:17];
	[parent addSubview:label];
	return label;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	_canvas = [[AGACanvas alloc] initWithFrame:self.view.bounds theme:_initial];
	_canvas.changed = _changed;
	self.view.tintColor = AGAColor(AGA_BLUE);
	_canvas.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	__weak __typeof__(self) weakSelf = self;
	_canvas.wantsText = ^(CGPoint point) { [weakSelf askTextAt:point]; };
	[self.view addSubview:_canvas];

	_done = [self button:CGRectMake(12, 0, 64, 44) title:@"Done" in:self.view action:@selector(close)];
	_done.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

	_toolbar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 332, 60)];
	_toolbar.backgroundColor = AGAColor(0x1c1c1e);
	_toolbar.layer.cornerRadius = 16;
	_toolbar.layer.shadowOpacity = 0.25;
	_toolbar.layer.shadowRadius = 12;
	_toolbar.layer.shadowOffset = CGSizeMake(0, 8);
	UIView *grip = [[UIView alloc] initWithFrame:CGRectMake(4, 8, 20, 44)];
	grip.accessibilityLabel = @"Drag to move toolbar";
	for (int i = 0; i < 3; i++) {
		UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(8, 13 + i * 7, 4, 4)];
		dot.backgroundColor = AGAColor(0x8e8e93);
		dot.layer.cornerRadius = 2;
		[grip addSubview:dot];
	}
	[grip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragToolbar:)]];
	[_toolbar addSubview:grip];
	_tools = [NSMutableArray array];
	NSArray *names = @[@"move", @"picture", @"shape", @"pen", @"text", @"sliders"];
	NSArray *labels = @[@"Move", @"Picture", @"Shape", @"Pen", @"Text", @"Property"];
	for (NSUInteger i = 0; i < names.count; i++) {
		UIButton *button = [self button:CGRectMake(30 + i * 50, 8, 44, 44) title:nil in:_toolbar action:@selector(pick:)];
		[button setImage:AGAIcon(names[i], 22, AGAColor(AGA_TEXT), 1.8) forState:UIControlStateNormal];
		button.accessibilityLabel = labels[i];
		button.accessibilityIdentifier = names[i];
		button.layer.cornerRadius = 9;
		[_tools addObject:button];
	}
	_tools.firstObject.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
	[self.view addSubview:_toolbar];
	[self buildPanel];
}

- (void)buildPanel {
	_panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 312, 274)];
	_panel.backgroundColor = AGAColor(0x1c1c1e);
	_panel.layer.cornerRadius = 16;
	_panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
	_panel.hidden = YES;
	[self label:CGRectMake(20, 20, 200, 24) text:@"Property" color:AGAColor(AGA_TEXT) in:_panel].font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

	NSArray *colors = @[@AGA_ORANGE, @AGA_PINK, @AGA_GREEN, @AGA_BLUE_FILL];
	NSArray *colorNames = @[@"Orange", @"Pink", @"Green", @"Blue"];
	for (NSUInteger i = 0; i < colors.count; i++) {
		UIButton *swatch = [self button:CGRectMake(20 + i * 60, 58, 44, 44) title:nil in:_panel action:@selector(pickColor:)];
		swatch.backgroundColor = AGAColor([colors[i] unsignedIntValue]);
		swatch.layer.cornerRadius = 12;
		swatch.tag = [colors[i] integerValue];
		swatch.accessibilityLabel = colorNames[i];
	}

	for (int row = 0; row < 2; row++) {
		CGFloat y = 116 + row * 58;
		NSString *name = row ? @"Date size" : @"Time size";
		[self label:CGRectMake(20, y, 100, 44) text:name color:AGAColor(0x8e8e93) in:_panel];
		UILabel *value = [self label:CGRectMake(204, y, 32, 44) text:nil color:AGAColor(AGA_TEXT) in:_panel];
		value.textAlignment = NSTextAlignmentCenter;
		value.adjustsFontSizeToFitWidth = YES;
		if (row) _dateLabel = value; else _timeLabel = value;
		for (int side = 0; side < 2; side++) {
			UIButton *step = [self button:CGRectMake(side ? 248 : 148, y, 44, 44) title:side ? @"+" : @"−" in:_panel action:@selector(step:)];
			step.backgroundColor = AGAColor(0x2c2c2e);
			step.layer.cornerRadius = 10;
			step.tag = (side ? 1 : -1) * (row + 1);
			step.accessibilityLabel = [name stringByAppendingString:side ? @" larger" : @" smaller"];
		}
	}
	UIButton *reset = [self button:CGRectMake(20, 226, 272, 40) title:@"Reset clock, date and widgets" in:_panel action:@selector(reset)];
	reset.titleLabel.font = [UIFont systemFontOfSize:15];
	reset.backgroundColor = AGAColor(0x2c2c2e);
	reset.layer.cornerRadius = 10;
	[self refreshValues];
	[self.view addSubview:_panel];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGSize size = self.view.bounds.size;
	_done.frame = CGRectMake(12, self.view.safeAreaInsets.top, 64, 44);
	_toolbar.center = CGPointMake(size.width / 2 + _toolbarOffset.x, size.height - 58 + _toolbarOffset.y);
	_panel.center = CGPointMake(size.width / 2, size.height - 88 - 137);
	[_canvas setNeedsDisplay];
}

- (void)dragToolbar:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self.view];
	[pan setTranslation:CGPointZero inView:self.view];
	CGSize size = self.view.bounds.size;
	CGFloat limit = MAX(0, (size.width - 332) / 2);
	_toolbarOffset.x = MIN(limit, MAX(-limit, _toolbarOffset.x + move.x));
	_toolbarOffset.y = MIN(0, MAX(130 - size.height, _toolbarOffset.y + move.y));
	[self.view setNeedsLayout];
}

- (void)pick:(UIButton *)button {
	NSString *name = button.accessibilityIdentifier;
	if ([name isEqualToString:@"sliders"]) {
		BOOL show = _panel.hidden;
		_panel.hidden = !show;
		if (show) {
			_panel.alpha = 0;
			_panel.transform = CGAffineTransformMakeTranslation(0, 8);
			[UIView animateWithDuration:0.25 animations:^{
				self->_panel.alpha = 1;
				self->_panel.transform = CGAffineTransformIdentity;
			}];
		}
		return;
	}
	_panel.hidden = YES;
	if ([name isEqualToString:@"picture"]) {
		PHPickerConfiguration *configuration = [PHPickerConfiguration new];
		configuration.filter = [PHPickerFilter imagesFilter];
		PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
		picker.delegate = self;
		picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		[self presentViewController:picker animated:YES completion:nil];
		return;
	}
	for (UIButton *tool in _tools) tool.backgroundColor = tool == button ? [UIColor colorWithWhite:1 alpha:0.14] : UIColor.clearColor;
	_canvas.tool = name;
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	[picker dismissViewControllerAnimated:YES completion:nil];
	[results.firstObject.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
		UIImage *image = (UIImage *)object;
		if (!image) return;
		dispatch_async(dispatch_get_main_queue(), ^{
			// shrink before storing in preferences
			CGFloat scale = MIN(1, 800 / MAX(image.size.width, image.size.height));
			UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
			format.scale = 1;
			format.opaque = YES;
			CGSize size = CGSizeMake(floor(image.size.width * scale), floor(image.size.height * scale));
			NSData *data = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] JPEGDataWithCompressionQuality:0.7 actions:^(UIGraphicsImageRendererContext *context) {
				[image drawInRect:(CGRect){CGPointZero, size}];
			}];
			CGFloat width = 180, height = width * size.height / MAX(size.width, 1);
			[self->_canvas add:@"picture" frame:CGRectMake(self.view.bounds.size.width / 2 - width / 2, 300, width, height) extra:@{@"image": data}];
		});
	}];
}

- (void)askTextAt:(CGPoint)point {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Add text" message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"Hello"; }];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		NSString *text = weakAlert.textFields.firstObject.text;
		if (!text.length) return;
		CGSize size = [text sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:34 weight:UIFontWeightSemibold]}];
		[self->_canvas add:@"text" frame:CGRectMake(point.x, point.y, ceil(size.width) + 2, 40.8) extra:@{@"text": text}];
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)pickColor:(UIButton *)swatch {
	_canvas.theme[@"color"] = @(swatch.tag);
	[_canvas save];
}

- (void)step:(UIButton *)button {
	BOOL isDate = labs((long)button.tag) == 2;
	NSString *key = isDate ? @"date" : @"time";
	int delta = (button.tag > 0 ? 1 : -1) * (isDate ? 1 : 8);
	int low = isDate ? 12 : (AGAIsPad() ? 80 : 48);
	int high = isDate ? 24 : (AGAIsPad() ? 176 : 96);
	_canvas.theme[key] = @(MIN(high, MAX(low, [_canvas.theme[key] intValue] + delta)));
	[_canvas save];
	[self refreshValues];
}

- (void)reset {
	[_canvas reset];
}

- (void)refreshValues {
	_timeLabel.text = [_canvas.theme[@"time"] stringValue];
	_dateLabel.text = [_canvas.theme[@"date"] stringValue];
}

- (void)close {
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
	return UIStatusBarStyleLightContent;
}

@end
