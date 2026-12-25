#import "AGACanvas.h"
#import "AGALog.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>

UIColor *AGAColor(uint32_t rgb) {
	return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1];
}

#pragma mark - Audio

// the host's own audio session settings, put back when the last canvas goes quiet
static NSUInteger agaAudioUsers;
static AVAudioSessionCategory agaOldCategory;
static AVAudioSessionCategoryOptions agaOldOptions;

// Playback ignores the Ring/Silent switch, mixing leaves other apps' music running
static void agaAudio(BOOL on) {
	AVAudioSession *session = AVAudioSession.sharedInstance;
	NSError *error = nil;
	if (on) {
		if (agaAudioUsers++) return;
		agaOldCategory = session.category;
		agaOldOptions = session.categoryOptions;
		if (![session setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&error] || ![session setActive:YES error:&error]) AGAError(@"cannot start audio: %@", error);
	} else {
		if (!agaAudioUsers || --agaAudioUsers) return;
		if (![session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error]) AGAError(@"cannot stop audio: %@", error);
		if (![session setCategory:agaOldCategory withOptions:agaOldOptions error:&error]) AGAError(@"cannot restore audio category: %@", error);
	}
}

#pragma mark - Element views

// frames are downscaled and capped, because SpringBoard has little memory to spare
static UIImage *AGAGif(NSString *path) {
	CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
	if (!source) return nil;
	size_t count = CGImageSourceGetCount(source), step = count / 90 + 1;
	NSMutableArray *frames = [NSMutableArray array];
	double duration = 0;
	for (size_t i = 0; i < count; i++) {
		NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, i, NULL));
		NSDictionary *gif = info[(__bridge NSString *)kCGImagePropertyGIFDictionary];
		double delay = [gif[(__bridge NSString *)kCGImagePropertyGIFUnclampedDelayTime] ?: gif[(__bridge NSString *)kCGImagePropertyGIFDelayTime] doubleValue];
		duration += delay > 0.01 ? delay : 0.1;
		if (i % step) continue;
		CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, i, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @480});
		if (!image) continue;
		[frames addObject:[UIImage imageWithCGImage:image]];
		CGImageRelease(image);
	}
	CFRelease(source);
	return [UIImage animatedImageWithImages:frames duration:duration];
}

@interface AGAVideoView : UIView
@property (nonatomic, strong) AVQueuePlayer *player;
@property (nonatomic, strong) AVPlayerLooper *looper;
@end
@implementation AGAVideoView
+ (Class)layerClass {
	return AVPlayerLayer.class;
}
- (instancetype)initWithPath:(NSString *)path {
	if ((self = [super initWithFrame:CGRectZero])) {
		_player = [AVQueuePlayer new];
		_player.muted = YES;
		_player.preventsDisplaySleepDuringVideoPlayback = NO;
		_looper = [AVPlayerLooper playerLooperWithPlayer:_player templateItem:[AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]]];
		((AVPlayerLayer *)self.layer).player = _player;
		((AVPlayerLayer *)self.layer).videoGravity = AVLayerVideoGravityResize;
	}
	return self;
}
- (void)dealloc {
	[_player pause];
}
@end

@interface AGAElementView : UIView
@property (nonatomic, strong) NSMutableDictionary *element;
@property (nonatomic, weak) AGACanvas *canvas;
@property (nonatomic, strong) UIView *media;
@end

@interface AGACanvas (Drawing)
- (void)drawElement:(NSDictionary *)element in:(CGRect)bounds;
@end

@implementation AGAElementView
- (void)drawRect:(CGRect)rect {
	[self.canvas drawElement:self.element in:self.bounds];
}
@end

// draws above every element
@interface AGAOverlay : UIView
@property (nonatomic, weak) AGACanvas *canvas;
@end
@interface AGACanvas (Overlay)
- (void)drawOverlay;
@end
@implementation AGAOverlay
- (void)drawRect:(CGRect)rect {
	[self.canvas drawOverlay];
}
@end

#pragma mark - Canvas

@implementation AGACanvas {
	NSMapTable *_views;
	AGAOverlay *_overlay;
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
		_views = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_overlay = [[AGAOverlay alloc] initWithFrame:self.bounds];
		_overlay.canvas = self;
		_overlay.userInteractionEnabled = NO;
		_overlay.backgroundColor = UIColor.clearColor;
		_overlay.contentMode = UIViewContentModeRedraw;
		_overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
		[self addSubview:_overlay];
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

- (double)value:(NSString *)key of:(NSDictionary *)element {
	if (element[key]) return [element[key] doubleValue];
	NSString *type = element[@"type"];
	if ([key isEqual:@"alpha"] || [key isEqual:@"zoom"] || [key isEqual:@"speed"]) return 100;
	if ([key isEqual:@"radius"]) return element[@"widget"] ? 22 : 12;
	if ([key isEqual:@"line"]) return 5;
	if ([key isEqual:@"font"]) return AGAIsLabel(element) ? [_theme[type] doubleValue] : [element[@"h"] doubleValue] / 1.2;
	if ([key isEqual:@"color"]) {
		if (AGAIsLabel(element)) return [_theme[@"color"] unsignedIntValue];
		return [type isEqual:@"shape"] ? AGA_ORANGE : ([type isEqual:@"pen"] ? AGA_GREEN : AGA_TEXT);
	}
	return 0;
}

- (NSDictionary *)styleOf:(NSDictionary *)element {
	return @{NSFontAttributeName: [UIFont systemFontOfSize:[self value:@"font" of:element] weight:UIFontWeightSemibold], NSForegroundColorAttributeName: AGAColor([self value:@"color" of:element])};
}

// where a corner of the element ends up once it is rotated
- (CGPoint)corner:(CGPoint)point of:(NSDictionary *)element {
	CGRect frame = [self frameOf:element];
	CGPoint middle = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
	CGPoint turned = CGPointApplyAffineTransform(CGPointMake(point.x - middle.x, point.y - middle.y), CGAffineTransformMakeRotation([self value:@"rot" of:element] * M_PI / 180));
	return CGPointMake(middle.x + turned.x, middle.y + turned.y);
}

// the X sits on the top left corner of the selection box, kept on screen
- (CGPoint)deletePoint {
	CGRect frame = CGRectInset([self frameOf:_selected], -4, -4);
	CGPoint point = [self corner:frame.origin of:_selected];
	return CGPointMake(MAX(16, point.x), MAX(16, point.y));
}

- (void)save {
	_theme[@"elements"] = _elements;
	NSMutableDictionary *copy = [_theme mutableCopy];
	copy[@"elements"] = [[NSArray alloc] initWithArray:_elements copyItems:YES];
	if (self.changed) self.changed(copy);
	[self setNeedsDisplay];
	if (self.saved) self.saved();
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
}

- (void)setNeedsDisplay {
	[super setNeedsDisplay];
	[_overlay setNeedsDisplay];
	[self setNeedsLayout];
}

// keeps one view per element, in the same order as the elements
- (void)layoutSubviews {
	[super layoutSubviews];
	NSHashTable *live = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
	NSUInteger index = 0;
	for (NSMutableDictionary *element in _elements) {
		[live addObject:element];
		AGAElementView *view = [_views objectForKey:element];
		if (!view) {
			view = [AGAElementView new];
			view.element = element;
			view.canvas = self;
			view.userInteractionEnabled = NO;
			view.backgroundColor = UIColor.clearColor;
			view.clipsToBounds = YES;
			[_views setObject:view forKey:element];
			[self place:element in:view];
		}
		[self update:view];
		// only reorder when needed, or layout would keep scheduling itself
		if (index >= self.subviews.count || self.subviews[index] != view) [self insertSubview:view atIndex:index];
		index++;
	}
	for (NSMutableDictionary *element in NSAllMapTableKeys(_views)) {
		if ([live containsObject:element]) continue;
		[[_views objectForKey:element] removeFromSuperview];
		[_views removeObjectForKey:element];
	}
}

// creates the player for a video or GIF, once
- (void)place:(NSDictionary *)element in:(AGAElementView *)view {
	if (!element[@"media"]) return;
	NSString *path = [AGA_MEDIA_DIR stringByAppendingPathComponent:element[@"media"]];
	if (![NSFileManager.defaultManager fileExistsAtPath:path]) {
		AGAError(@"media file missing: %@", path);
		return;
	}
	view.media = [element[@"kind"] isEqual:@"video"] ? [[AGAVideoView alloc] initWithPath:path] : [[UIImageView alloc] initWithImage:AGAGif(path)];
	if ([view.media isKindOfClass:AGAVideoView.class]) ((AGAVideoView *)view.media).player.muted = !_sound;
	[view addSubview:view.media];
}

- (NSArray<AVQueuePlayer *> *)players {
	NSMutableArray *players = [NSMutableArray array];
	for (AGAElementView *view in _views.objectEnumerator) {
		if ([view.media isKindOfClass:AGAVideoView.class]) [players addObject:((AGAVideoView *)view.media).player];
	}
	return players;
}

- (void)setSound:(BOOL)sound {
	if (_sound == sound) return;
	// only touch the audio session when the theme really has a video
	if (sound) {
		BOOL video = NO;
		for (NSDictionary *element in _elements) video |= [element[@"kind"] isEqual:@"video"];
		if (!video) return;
		agaAudio(YES);
	}
	_sound = sound;
	for (AVQueuePlayer *player in [self players]) player.muted = !sound;
	if (!sound) agaAudio(NO);
}

- (void)resumeMedia {
	self.sound = YES;
	// layout gives each paused player its rate back, hidden and speed included
	[self setNeedsDisplay];
}
- (void)stopMedia {
	for (AVQueuePlayer *player in [self players]) [player pause];
	self.sound = NO;
}

- (void)dealloc {
	if (_sound) agaAudio(NO);
}

// zoom and offset move the picture inside its frame
- (CGRect)contentOf:(NSDictionary *)element in:(CGRect)bounds {
	double zoom = [self value:@"zoom" of:element] / 100;
	CGSize size = CGSizeMake(bounds.size.width * zoom, bounds.size.height * zoom);
	return CGRectMake(CGRectGetMidX(bounds) - size.width / 2 + [self value:@"panX" of:element], CGRectGetMidY(bounds) - size.height / 2 + [self value:@"panY" of:element], size.width, size.height);
}

- (void)update:(AGAElementView *)view {
	NSDictionary *element = view.element;
	CGRect frame = [self frameOf:element];
	// pen strokes are wider than their points, so leave room for them
	CGFloat spill = [element[@"type"] isEqual:@"pen"] ? [self value:@"line" of:element] : 0;
	view.transform = CGAffineTransformIdentity;
	view.bounds = CGRectMake(0, 0, frame.size.width + spill * 2, frame.size.height + spill * 2);
	view.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
	view.transform = CGAffineTransformMakeRotation([self value:@"rot" of:element] * M_PI / 180);
	view.alpha = [self value:@"alpha" of:element] / 100;
	view.hidden = [element[@"hidden"] boolValue];
	view.layer.cornerRadius = [element[@"type"] isEqual:@"picture"] ? [self value:@"radius" of:element] : 0;
	view.media.frame = [self contentOf:element in:view.bounds];
	if ([view.media isKindOfClass:AGAVideoView.class]) {
		AVQueuePlayer *player = ((AGAVideoView *)view.media).player;
		float rate = view.hidden ? 0 : [self value:@"speed" of:element] / 100;
		if (player.rate != rate) player.rate = rate;
	} else if (view.media) {
		UIImageView *gif = (UIImageView *)view.media;
		gif.layer.speed = [self value:@"speed" of:element] / 100;
	}
	[view setNeedsDisplay];
}

- (void)drawElement:(NSDictionary *)element in:(CGRect)bounds {
	NSString *type = element[@"type"];
	if (AGAIsLabel(element)) {
		[[self textOf:element] drawAtPoint:bounds.origin withAttributes:[self styleOf:element]];
	} else if ([type isEqualToString:@"shape"]) {
		[AGAColor([self value:@"color" of:element]) setFill];
		[[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:[self value:@"radius" of:element]] fill];
	} else if ([type isEqualToString:@"picture"]) {
		if (element[@"media"]) return;
		UIImage *image = [_images objectForKey:element[@"image"]];
		if (!image && (image = [UIImage imageWithData:element[@"image"]])) [_images setObject:image forKey:element[@"image"]];
		[image drawInRect:[self contentOf:element in:bounds]];
		if (element[@"widget"]) {
			[[UIColor colorWithWhite:0 alpha:0.35] setFill];
			UIRectFillUsingBlendMode(bounds, kCGBlendModeNormal);
		}
	} else if ([type isEqualToString:@"text"]) {
		[element[@"text"] drawInRect:bounds withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:bounds.size.height / 1.2 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: AGAColor([self value:@"color" of:element])}];
	} else {
		CGFloat spill = [self value:@"line" of:element];
		[self strokePoints:element[@"points"] in:CGRectInset(bounds, spill, spill) width:spill color:AGAColor([self value:@"color" of:element])];
	}
}

- (void)drawOverlay {
	if (_stroke.count > 1) {
		UIBezierPath *path = [UIBezierPath bezierPath];
		[path moveToPoint:_stroke.firstObject.CGPointValue];
		for (NSValue *value in _stroke) [path addLineToPoint:value.CGPointValue];
		[self stylePen:path width:5 color:AGAColor(AGA_GREEN)];
	}
	if (!_selected) return;
	CGRect frame = CGRectInset([self frameOf:_selected], -4, -4);
	UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:16];
	CGAffineTransform turn = CGAffineTransformMakeTranslation(CGRectGetMidX(frame), CGRectGetMidY(frame));
	turn = CGAffineTransformRotate(turn, [self value:@"rot" of:_selected] * M_PI / 180);
	[outline applyTransform:CGAffineTransformTranslate(turn, -CGRectGetMidX(frame), -CGRectGetMidY(frame))];
	// the outline is rotated in place, around the element's centre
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
	// a pill that follows the outline's bottom right corner, smaller when the box is
	CGFloat radius = MIN(16, MIN(frame.size.width, frame.size.height) / 2);
	UIBezierPath *handle = [UIBezierPath bezierPathWithArcCenter:CGPointMake(CGRectGetMaxX(frame) - radius, CGRectGetMaxY(frame) - radius) radius:radius startAngle:0.13 endAngle:M_PI_2 - 0.13 clockwise:YES];
	// same rotation as the outline
	[handle applyTransform:CGAffineTransformTranslate(turn, -CGRectGetMidX(frame), -CGRectGetMidY(frame))];
	handle.lineWidth = 8;
	handle.lineCapStyle = kCGLineCapRound;
	[AGAColor(AGA_CLOCK) setStroke];
	[handle stroke];
}

- (void)stylePen:(UIBezierPath *)path width:(CGFloat)width color:(UIColor *)color {
	path.lineWidth = width;
	path.lineCapStyle = kCGLineCapRound;
	path.lineJoinStyle = kCGLineJoinRound;
	[color setStroke];
	[path stroke];
}

// Pen points are stored as fractions of the element's frame, so resizing scales them
- (void)strokePoints:(NSArray *)points in:(CGRect)frame width:(CGFloat)width color:(UIColor *)color {
	UIBezierPath *path = [UIBezierPath bezierPath];
	for (NSArray *point in points) {
		CGPoint p = CGPointMake(frame.origin.x + [point[0] doubleValue] * frame.size.width, frame.origin.y + [point[1] doubleValue] * frame.size.height);
		if (path.empty) [path moveToPoint:p]; else [path addLineToPoint:p];
	}
	[self stylePen:path width:width color:color];
}

- (NSMutableDictionary *)elementAt:(CGPoint)point {
	for (NSMutableDictionary *element in _elements.reverseObjectEnumerator) {
		if ([element[@"hidden"] boolValue]) continue;
		UIView *view = [_views objectForKey:element];
		if (view && CGRectContainsPoint(CGRectInset(view.bounds, -8, -8), [self convertPoint:point toView:view])) return element;
	}
	return nil;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[self layoutIfNeeded];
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
	CGPoint end = _selected ? [self corner:CGPointMake(CGRectGetMaxX(selected), CGRectGetMaxY(selected)) of:_selected] : CGPointZero;
	_resizing = _selected && !AGAIsLabel(_selected) && hypot(_start.x - end.x, _start.y - end.y) < 30;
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
			// measure the drag along the element's own sides
			CGPoint local = CGPointApplyAffineTransform(CGPointMake(dx, dy), CGAffineTransformMakeRotation(-[self value:@"rot" of:_selected] * M_PI / 180));
			frame.size = CGSizeMake(MAX(30, frame.size.width + local.x), MAX(30, frame.size.height + local.y));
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
	} else if (self.saved) {
		// a plain tap may have changed the selection
		self.saved();
	}
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	// a pinch took over, so undo the half-done drag
	if (_dragging && _selected && !_stroke) [self setFrame:_original of:_selected];
	_dragging = NO;
	_stroke = nil;
	[self setNeedsDisplay];
}

// Hold an element with the Move tool to delete it
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
	if (![gesture isKindOfClass:UILongPressGestureRecognizer.class]) return YES;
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

- (void)setSelected:(NSMutableDictionary *)selected {
	_selected = selected;
	[self setNeedsDisplay];
}

- (void)removeSelected {
	if (!_selected) return;
	[_elements removeObjectIdenticalTo:_selected];
	_selected = nil;
	[self save];
}

- (void)duplicateSelected {
	if (!_selected) return;
	NSMutableDictionary *copy = [_selected mutableCopy];
	copy[@"x"] = @([copy[@"x"] doubleValue] + 16);
	copy[@"y"] = @([copy[@"y"] doubleValue] + 16);
	[copy removeObjectForKey:@"widget"];
	[_elements addObject:copy];
	_selected = copy;
	[self save];
}

- (void)moveSelected:(NSInteger)step {
	NSUInteger index = _selected ? [_elements indexOfObjectIdenticalTo:_selected] : NSNotFound;
	if (index == NSNotFound || (NSInteger)index + step < 0 || index + step >= _elements.count) return;
	[_elements exchangeObjectAtIndex:index withObjectAtIndex:index + step];
	[self save];
}

@end
