#import "AGACanvas.h"
#import "AGALog.h"

UIColor *AGAColor(uint32_t rgb) {
	return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1];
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
		AGALog(@"canvas: frame=%@ elements=%lu homeImage=%d widgets=%lu", NSStringFromCGRect(frame), (unsigned long)_elements.count, _home != nil, (unsigned long)_widgets.count);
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
