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

#pragma mark - Paths

// the star is stretched so its points touch all four sides
static UIBezierPath *AGAShapePath(NSString *shape, CGRect bounds, CGFloat radius) {
	if ([shape isEqual:@"circle"]) return [UIBezierPath bezierPathWithOvalInRect:bounds];
	if (![shape isEqual:@"star"]) return [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius];
	UIBezierPath *path = [UIBezierPath bezierPath];
	for (int i = 0; i < 10; i++) {
		CGFloat angle = -M_PI_2 + i * M_PI / 5, reach = i % 2 ? 0.42 : 1;
		CGPoint point = CGPointMake(cos(angle) * reach, sin(angle) * reach);
		if (i) [path addLineToPoint:point];
		else [path moveToPoint:point];
	}
	[path closePath];
	CGRect box = path.bounds;
	CGAffineTransform fit = CGAffineTransformMakeTranslation(bounds.origin.x, bounds.origin.y);
	fit = CGAffineTransformScale(fit, bounds.size.width / box.size.width, bounds.size.height / box.size.height);
	[path applyTransform:CGAffineTransformTranslate(fit, -box.origin.x, -box.origin.y)];
	return path;
}

// each anchor is [x, y, handle x, handle y] as fractions of the frame. The handle
// leads out of the anchor, the one leading in mirrors it
static UIBezierPath *AGAVectorPath(NSArray *anchors, CGRect frame, BOOL closed) {
	UIBezierPath *path = [UIBezierPath bezierPath];
	CGPoint (^at)(NSArray *, CGFloat) = ^(NSArray *a, CGFloat side) {
		return CGPointMake(frame.origin.x + ([a[0] doubleValue] + side * [a[2] doubleValue]) * frame.size.width,
			frame.origin.y + ([a[1] doubleValue] + side * [a[3] doubleValue]) * frame.size.height);
	};
	NSUInteger count = anchors.count;
	if (!count) return path;
	[path moveToPoint:at(anchors[0], 0)];
	for (NSUInteger i = 1; i < count + (closed ? 1 : 0); i++) {
		NSArray *from = anchors[i - 1], *to = anchors[i % count];
		[path addCurveToPoint:at(to, 0) controlPoint1:at(from, 1) controlPoint2:at(to, -1)];
	}
	if (closed) [path closePath];
	return path;
}

#pragma mark - Animation

static CGFloat AGABezier(CGFloat first, CGFloat second, CGFloat s) {
	return 3 * (1 - s) * (1 - s) * s * first + 3 * (1 - s) * s * s * second + s * s * s;
}

// the curve's height at time t. x only ever grows, so halving finds it
static CGFloat AGAEase(NSArray<NSNumber *> *curve, CGFloat t) {
	CGFloat low = 0, high = 1;
	for (int i = 0; i < 24; i++) {
		CGFloat middle = (low + high) / 2;
		if (AGABezier(curve[0].doubleValue, curve[2].doubleValue, middle) < t) low = middle;
		else high = middle;
	}
	return AGABezier(curve[1].doubleValue, curve[3].doubleValue, (low + high) / 2);
}

// a change's value at progress p, which may overshoot
static id AGAMix(NSDictionary *change, CGFloat p) {
	NSString *key = change[@"key"];
	// these can't be in between, they flip half way
	if ([@[@"hidden", @"text", @"shape"] containsObject:key]) return p < 0.5 ? change[@"from"] : change[@"to"];
	if ([key isEqual:@"color"]) {
		uint32_t from = [change[@"from"] unsignedIntValue], to = [change[@"to"] unsignedIntValue], mixed = 0;
		for (int shift = 0; shift <= 16; shift += 8) {
			double a = (from >> shift) & 0xff, b = (to >> shift) & 0xff;
			mixed |= (uint32_t)MIN(255, MAX(0, lround(a + (b - a) * p))) << shift;
		}
		return @(mixed);
	}
	double from = [change[@"from"] doubleValue], to = [change[@"to"] doubleValue];
	return @(MIN([change[@"max"] doubleValue], MAX([change[@"min"] doubleValue], from + (to - from) * p)));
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
	// the unfinished vector path, anchors in canvas points
	NSMutableArray<NSMutableArray *> *_path;
	BOOL _placing, _closed;
	// point editing: the chosen anchor, and which part is dragged (0 anchor, 1 or -1 a handle)
	NSInteger _anchor, _part;
	BOOL _editing;
	NSArray *_before;
	CGRect _box;
	// the rest of a group being dragged, and where each one started
	NSArray<NSMutableDictionary *> *_mates;
	NSMutableArray<NSValue *> *_origins;
	// picked in a list, so it moves without its group
	BOOL _solo;
	// by element: what scripts set, drawn in place of its own values, and what is still moving
	NSMapTable *_live, *_animations;
	CADisplayLink *_link;
}

static BOOL AGAIsLabel(NSDictionary *element) {
	return [element[@"type"] isEqual:@"time"] || [element[@"type"] isEqual:@"date"];
}

- (instancetype)initWithFrame:(CGRect)frame theme:(NSDictionary *)saved {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = UIColor.blackColor;
		self.contentMode = UIViewContentModeRedraw;
		_images = [NSCache new];
		_views = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_live = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_animations = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_overlay = [[AGAOverlay alloc] initWithFrame:self.bounds];
		_overlay.canvas = self;
		_overlay.userInteractionEnabled = NO;
		_overlay.backgroundColor = UIColor.clearColor;
		_overlay.contentMode = UIViewContentModeRedraw;
		_overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
		[self addSubview:_overlay];
		_tool = @"move";
		_shape = @"rect";
		_pen = @"pencil";
		_path = [NSMutableArray array];
		_theme = [NSMutableDictionary dictionaryWithDictionary:@{@"color": @(AGA_CLOCK), @"time": AGAIsPad() || saved[@"canvas"] ? @128 : @72, @"date": @15}];
		[_theme addEntriesFromDictionary:saved];
		_elements = [NSMutableArray array];
		for (NSDictionary *element in saved[@"elements"]) [_elements addObject:[element mutableCopy]];
		_groups = [NSMutableArray array];
		for (NSDictionary *group in saved[@"groups"]) [_groups addObject:[group mutableCopy]];
		[self addDefaults];
		[self adoptThemeScript];
		[self linkMasks];
		AGAGroupsNormalize(_elements, _groups);
		_anchor = -1;
		AGALog(@"canvas: frame=%@ elements=%lu", NSStringFromCGRect(frame), (unsigned long)_elements.count);
		[self addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)]];
	}
	return self;
}

// Clock and date become ordinary elements once, so removing them sticks
- (void)addDefaults {
	NSUInteger index = 0;
	if (![_theme[@"hasClock"] boolValue]) {
		CGFloat date = [_theme[@"date"] doubleValue];
		[_elements insertObject:[@{@"type": @"date", @"x": @0, @"y": @72, @"w": @0, @"h": @0} mutableCopy] atIndex:index++];
		[_elements insertObject:[@{@"type": @"time", @"x": @0, @"y": @(72 + date * 1.2), @"w": @0, @"h": @0} mutableCopy] atIndex:index];
		_theme[@"hasClock"] = @YES;
	}
}

// themes used to have one script for everything, it moves to the clock, or
// failing that to the first element that can run it
- (void)adoptThemeScript {
	if (!_theme[@"script"] && !_theme[@"triggers"]) return;
	NSMutableDictionary *target = nil;
	for (NSMutableDictionary *element in _elements) {
		if (element[@"script"] || [self flag:@"hidden" of:element]) continue;
		if (!target || [element[@"type"] isEqual:@"time"]) target = element;
	}
	// with nowhere to put it, it stays in the theme until there is
	if (!target) return;
	target[@"script"] = _theme[@"script"];
	target[@"triggers"] = _theme[@"triggers"];
	[_theme removeObjectsForKeys:@[@"script", @"triggers"]];
}

- (void)reset {
	// the new clock and date keep the old ones' scripts
	NSMutableDictionary *kept = [NSMutableDictionary dictionary];
	for (NSMutableDictionary *element in [_elements copy]) {
		if (!AGAIsLabel(element)) continue;
		if (element[@"script"]) kept[element[@"type"]] = element;
		[self drop:element];
	}
	[_theme removeObjectForKey:@"hasClock"];
	_selected = nil;
	[self addDefaults];
	for (NSMutableDictionary *element in _elements) {
		NSDictionary *old = AGAIsLabel(element) ? kept[element[@"type"]] : nil;
		if (!old) continue;
		element[@"script"] = old[@"script"];
		element[@"triggers"] = old[@"triggers"];
	}
	[self save];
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

// what a script set, or else the element's own
- (id)read:(NSString *)key of:(NSDictionary *)element {
	return [_live objectForKey:element][key] ?: element[key];
}

- (double)value:(NSString *)key of:(NSDictionary *)element {
	id own = [self read:key of:element];
	if (own) return [own doubleValue];
	NSString *type = element[@"type"];
	if ([key isEqual:@"alpha"] || [key isEqual:@"zoom"] || [key isEqual:@"speed"] || [key isEqual:@"volume"]) return 100;
	if ([key isEqual:@"radius"]) return 12;
	if ([key isEqual:@"line"]) return 5;
	if ([key isEqual:@"font"]) return AGAIsLabel(element) ? [_theme[type] doubleValue] : [[self read:@"h" of:element] doubleValue] / 1.2;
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
	[self linkMasks];
	AGAGroupsNormalize(_elements, _groups);
	_theme[@"elements"] = _elements;
	NSMutableDictionary *copy = [_theme mutableCopy];
	copy[@"elements"] = [[NSArray alloc] initWithArray:_elements copyItems:YES];
	// themes without groups stay as they were
	copy[@"groups"] = _groups.count ? [[NSArray alloc] initWithArray:_groups copyItems:YES] : nil;
	if (self.changed) self.changed(copy);
	[self setNeedsDisplay];
	if (self.saved) self.saved();
}

- (CGRect)frameOf:(NSDictionary *)element {
	CGRect frame = [self ownFrameOf:element];
	NSDictionary *live = [_live objectForKey:element];
	if (!live) return frame;
	if (live[@"w"]) frame.size.width = [live[@"w"] doubleValue];
	if (live[@"h"]) frame.size.height = [live[@"h"] doubleValue];
	if (AGALocksAspect(@{@"shape": [self read:@"shape" of:element] ?: @"rect"})) {
		NSNumber *side = live[@"w"] ?: live[@"h"];
		if (side) frame.size.width = frame.size.height = side.doubleValue;
		else {
			CGFloat least = MIN(frame.size.width, frame.size.height);
			frame = CGRectMake(CGRectGetMidX(frame) - least / 2, CGRectGetMidY(frame) - least / 2, least, least);
		}
	}
	// text is sized by its box, like in the Property panel
	if (live[@"font"] && [element[@"type"] isEqual:@"text"]) {
		CGFloat height = [live[@"font"] doubleValue] * 1.2;
		frame.size = CGSizeMake(frame.size.width * height / MAX(frame.size.height, 1), height);
	}
	// last, so squaring a shape can't move what the script placed
	if (live[@"x"]) frame.origin.x = [live[@"x"] doubleValue];
	if (live[@"y"]) frame.origin.y = [live[@"y"] doubleValue];
	return frame;
}

- (CGRect)ownFrameOf:(NSDictionary *)element {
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
	// every view is in place now, so masks above or below can be read
	for (NSMutableDictionary *element in _elements) {
		NSDictionary *mask = [self maskOf:element];
		[self finish:[_views objectForKey:element] maskedBy:mask ? [_views objectForKey:mask] : nil];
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
	// a matte only lends its shape: invisible, but still selectable and movable
	view.alpha = [self isMatte:element] ? 0 : [self value:@"alpha" of:element] / 100;
	view.hidden = [self flag:@"hidden" of:element];
	view.layer.cornerRadius = [element[@"type"] isEqual:@"picture"] ? [self value:@"radius" of:element] : 0;
	view.media.frame = [self contentOf:element in:view.bounds];
}

- (void)finish:(AGAElementView *)view maskedBy:(AGAElementView *)base {
	NSDictionary *element = view.element;
	// hiding a mask hides what it masks
	view.hidden = view.hidden || base.hidden;
	if ([view.media isKindOfClass:AGAVideoView.class]) {
		AVQueuePlayer *player = ((AGAVideoView *)view.media).player;
		player.volume = [self value:@"volume" of:element] / 100;
		// a blanked AOD hides the canvas, and redraws must not restart its videos
		float rate = view.hidden || self.hidden ? 0 : [self value:@"speed" of:element] / 100;
		if (player.rate != rate) player.rate = rate;
	} else if (view.media) {
		UIImageView *gif = (UIImageView *)view.media;
		gif.layer.speed = [self value:@"speed" of:element] / 100;
	}
	[self mask:view with:base];
	[view setNeedsDisplay];
}

// The mask is a second copy of the lower layer's outline, only its alpha counts.
// It lives inside the masked view, so its place is worked out in that view's space
- (void)mask:(AGAElementView *)view with:(AGAElementView *)base {
	if (!base) {
		view.maskView = nil;
		return;
	}
	AGAElementView *mask = (AGAElementView *)view.maskView;
	if (!mask) {
		mask = [AGAElementView new];
		mask.canvas = self;
		mask.opaque = NO;
		mask.clipsToBounds = YES;
		view.maskView = mask;
	}
	mask.element = base.element;
	// a video or GIF has nothing to draw, its whole box is the mask
	mask.backgroundColor = base.element[@"media"] ? UIColor.blackColor : UIColor.clearColor;
	mask.layer.cornerRadius = base.layer.cornerRadius;
	mask.alpha = [self value:@"alpha" of:base.element] / 100;
	double turn = [self value:@"rot" of:view.element] * M_PI / 180;
	CGPoint offset = CGPointApplyAffineTransform(CGPointMake(base.center.x - view.center.x, base.center.y - view.center.y), CGAffineTransformMakeRotation(-turn));
	mask.transform = CGAffineTransformIdentity;
	mask.bounds = base.bounds;
	mask.center = CGPointMake(CGRectGetMidX(view.bounds) + offset.x, CGRectGetMidY(view.bounds) + offset.y);
	mask.transform = CGAffineTransformMakeRotation([self value:@"rot" of:base.element] * M_PI / 180 - turn);
	[mask setNeedsDisplay];
}

// "maskID" names the masking layer's "uid", so the pair survives reordering
- (NSDictionary *)maskOf:(NSDictionary *)element {
	if (!element[@"maskID"]) return nil;
	for (NSDictionary *other in _elements) {
		if (other != element && [other[@"uid"] isEqual:element[@"maskID"]]) return other;
	}
	return nil;
}

- (BOOL)isMatte:(NSDictionary *)element {
	if (!element[@"uid"]) return NO;
	for (NSDictionary *other in _elements) {
		if ([other[@"stencil"] boolValue] && [other[@"maskID"] isEqual:element[@"uid"]]) return YES;
	}
	return NO;
}

- (void)link:(NSMutableDictionary *)element to:(NSMutableDictionary *)mask stencil:(BOOL)stencil {
	if (!mask[@"uid"]) mask[@"uid"] = NSUUID.UUID.UUIDString;
	element[@"maskID"] = mask[@"uid"];
	if (stencil) element[@"stencil"] = @YES;
	else [element removeObjectForKey:@"stencil"];
}

- (void)maskLayer:(NSMutableDictionary *)element with:(NSMutableDictionary *)mask {
	[element removeObjectForKey:@"maskID"];
	[element removeObjectForKey:@"stencil"];
	if (mask) {
		// no loops: the new mask can't itself be masked
		[mask removeObjectForKey:@"maskID"];
		[mask removeObjectForKey:@"stencil"];
		[self link:element to:mask stencil:YES];
	}
	[self save];
}

// turns the order-based "clip" and "matte" flags into links
- (void)linkMasks {
	for (NSUInteger i = 0; i < _elements.count; i++) {
		NSMutableDictionary *element = _elements[i];
		if ([element[@"matte"] boolValue] && i + 1 < _elements.count) {
			[self link:element to:_elements[i + 1] stencil:YES];
		} else if ([element[@"clip"] boolValue] && i) {
			// the nearest layer below that isn't clipped itself (already linked ones carry a maskID)
			NSUInteger base = i - 1;
			while (base && _elements[base][@"maskID"] && ![_elements[base][@"stencil"] boolValue]) base--;
			[self link:element to:_elements[base] stencil:NO];
		}
		[element removeObjectForKey:@"matte"];
		[element removeObjectForKey:@"clip"];
	}
}

// layers masked by a deleted one are released, so they don't jump to whatever is further down
- (void)drop:(NSMutableDictionary *)element {
	NSUInteger index = [_elements indexOfObjectIdenticalTo:element];
	if (index == NSNotFound) return;
	// release whatever this layer was masking
	for (NSMutableDictionary *other in _elements) {
		if (element[@"uid"] && [other[@"maskID"] isEqual:element[@"uid"]]) [other removeObjectsForKeys:@[@"maskID", @"stencil"]];
	}
	[_elements removeObjectAtIndex:index];
}

- (UIImage *)thumbnailOf:(NSDictionary *)element side:(CGFloat)side {
	CGFloat spill = [element[@"type"] isEqual:@"pen"] ? [self value:@"line" of:element] : 0;
	CGSize size = [self frameOf:element].size;
	CGRect bounds = CGRectMake(0, 0, MAX(1, size.width + spill * 2), MAX(1, size.height + spill * 2));
	CGFloat turn = [self value:@"rot" of:element] * M_PI / 180;
	CGRect turned = CGRectApplyAffineTransform(bounds, CGAffineTransformMakeRotation(turn));
	// a margin, so the chequerboard shows around even a solid rectangle
	CGFloat scale = (side - 10) / MAX(turned.size.width, turned.size.height);
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGRect all = CGRectMake(0, 0, side, side);
		[[UIBezierPath bezierPathWithRoundedRect:all cornerRadius:6] addClip];
		[AGAColor(0x1c1c1e) setFill];
		UIRectFill(all);
		[AGAColor(0x3a3a3c) setFill];
		CGFloat square = side / 8;
		for (int row = 0; row < 8; row++) {
			for (int column = row % 2; column < 8; column += 2) UIRectFill(CGRectMake(column * square, row * square, square, square));
		}
		CGContextRef graphics = context.CGContext;
		CGContextTranslateCTM(graphics, side / 2, side / 2);
		CGContextScaleCTM(graphics, scale, scale);
		CGContextRotateCTM(graphics, turn);
		CGContextTranslateCTM(graphics, -bounds.size.width / 2, -bounds.size.height / 2);
		CGContextClipToRect(graphics, bounds);
		NSDictionary *mask = [self maskOf:element];
		AGAElementView *shown = [_views objectForKey:element];
		if (mask && shown.maskView) {
			// same outline the canvas cuts with, moved into this layer's space
			UIView *cut = shown.maskView;
			CGRect box = CGRectMake(-cut.bounds.size.width / 2, -cut.bounds.size.height / 2, cut.bounds.size.width, cut.bounds.size.height);
			UIImage *stencil = [[[UIGraphicsImageRenderer alloc] initWithSize:box.size] imageWithActions:^(UIGraphicsImageRendererContext *ignored) {
				CGRect local = (CGRect){CGPointZero, box.size};
				if (mask[@"media"]) UIRectFill(local);
				else [self drawElement:mask in:local];
			}];
			// clip in the mask's own space, then return to the layer's
			CGAffineTransform place = CGAffineTransformConcat(cut.transform, CGAffineTransformMakeTranslation(cut.center.x, cut.center.y));
			CGContextConcatCTM(graphics, place);
			CGContextTranslateCTM(graphics, 0, box.origin.y * 2 + box.size.height);
			CGContextScaleCTM(graphics, 1, -1);
			CGContextClipToMask(graphics, box, stencil.CGImage);
			CGContextScaleCTM(graphics, 1, -1);
			CGContextTranslateCTM(graphics, 0, -(box.origin.y * 2 + box.size.height));
			CGContextConcatCTM(graphics, CGAffineTransformInvert(place));
		}
		CGContextSetAlpha(graphics, [self value:@"alpha" of:element] / 100);
		CGContextBeginTransparencyLayer(graphics, NULL);
		if ([element[@"type"] isEqual:@"picture"]) {
			// videos and GIFs show their poster
			[[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:[self value:@"radius" of:element]] addClip];
			[[UIImage imageWithData:element[@"image"]] drawInRect:[self contentOf:element in:bounds]];
		} else {
			[self drawElement:element in:bounds];
		}
		CGContextEndTransparencyLayer(graphics);
	}];
}

- (void)drawElement:(NSDictionary *)element in:(CGRect)bounds {
	NSString *type = element[@"type"];
	if (AGAIsLabel(element)) {
		[[self textOf:element] drawAtPoint:bounds.origin withAttributes:[self styleOf:element]];
	} else if ([type isEqualToString:@"shape"]) {
		[AGAColor([self value:@"color" of:element]) setFill];
		[AGAShapePath([self read:@"shape" of:element], bounds, [self value:@"radius" of:element]) fill];
	} else if ([type isEqualToString:@"picture"]) {
		if (element[@"media"]) return;
		UIImage *image = [_images objectForKey:element[@"image"]];
		if (!image && (image = [UIImage imageWithData:element[@"image"]])) [_images setObject:image forKey:element[@"image"]];
		[image drawInRect:[self contentOf:element in:bounds]];
	} else if ([type isEqualToString:@"text"]) {
		[[self read:@"text" of:element] drawInRect:bounds withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:bounds.size.height / 1.2 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: AGAColor([self value:@"color" of:element])}];
	} else {
		CGFloat spill = [self value:@"line" of:element];
		CGRect inner = CGRectInset(bounds, spill, spill);
		UIColor *color = AGAColor([self value:@"color" of:element]);
		if ([element[@"vector"] boolValue]) [self stylePen:AGAVectorPath(element[@"points"], inner, [element[@"closed"] boolValue]) width:spill color:color];
		else [self strokePoints:element[@"points"] in:inner width:spill color:color];
	}
}

- (void)drawOverlay {
	if (_stroke.count > 1) {
		UIBezierPath *path = [UIBezierPath bezierPath];
		[path moveToPoint:_stroke.firstObject.CGPointValue];
		for (NSValue *value in _stroke) [path addLineToPoint:value.CGPointValue];
		[self stylePen:path width:5 color:AGAColor(AGA_GREEN)];
	}
	[self drawPath];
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
	// dashed boxes show what else a drag will move
	for (NSDictionary *mate in [self matesOf:_selected]) {
		if ([self flag:@"hidden" of:mate]) continue;
		CGRect box = CGRectInset([self frameOf:mate], -4, -4);
		UIBezierPath *dashed = [UIBezierPath bezierPath];
		[dashed moveToPoint:[self corner:box.origin of:mate]];
		[dashed addLineToPoint:[self corner:CGPointMake(CGRectGetMaxX(box), box.origin.y) of:mate]];
		[dashed addLineToPoint:[self corner:CGPointMake(CGRectGetMaxX(box), CGRectGetMaxY(box)) of:mate]];
		[dashed addLineToPoint:[self corner:CGPointMake(box.origin.x, CGRectGetMaxY(box)) of:mate]];
		[dashed closePath];
		CGFloat dashes[] = {6, 4};
		[dashed setLineDash:dashes count:2 phase:0];
		dashed.lineWidth = 1.5;
		[dashed stroke];
	}
	// a locked layer shows its outline only
	if ([self flag:@"locked" of:_selected]) return;
	[self drawPoints];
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

#pragma mark - Group dragging

// what moves along with this layer
- (NSArray<NSMutableDictionary *> *)matesOf:(NSDictionary *)element {
	NSDictionary *group = _solo ? nil : AGAGroupOf(_groups, element);
	NSMutableArray *mates = [NSMutableArray array];
	for (NSMutableDictionary *other in group ? AGAMembers(_elements, group) : @[]) {
		if (other != element && ![self flag:@"locked" of:other]) [mates addObject:other];
	}
	return mates;
}

#pragma mark - Vector points

- (BOOL)canEditPoints {
	return [_selected[@"vector"] boolValue] && ![self flag:@"locked" of:_selected] && ![self flag:@"hidden" of:_selected]
		&& ([_tool isEqualToString:@"move"] || ([_tool isEqualToString:@"pen"] && [_pen isEqualToString:@"vector"]));
}

- (NSMutableArray *)mutableAnchors:(NSArray *)anchors {
	NSMutableArray *copy = [NSMutableArray array];
	for (NSArray *a in anchors) [copy addObject:[a mutableCopy]];
	return copy;
}

// the anchors being edited, all as [x, y, handle x, handle y] in canvas points
- (NSArray *)anchors {
	if (_path.count) return _path;
	if (![self canEditPoints]) return @[];
	CGRect frame = [self frameOf:_selected];
	CGPoint middle = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
	CGAffineTransform turn = CGAffineTransformMakeRotation([self value:@"rot" of:_selected] * M_PI / 180);
	NSMutableArray *anchors = [NSMutableArray array];
	for (NSArray *a in _selected[@"points"]) {
		CGPoint p = CGPointMake(frame.origin.x + [a[0] doubleValue] * frame.size.width - middle.x, frame.origin.y + [a[1] doubleValue] * frame.size.height - middle.y);
		p = CGPointApplyAffineTransform(p, turn);
		CGPoint h = CGPointApplyAffineTransform(CGPointMake([a[2] doubleValue] * frame.size.width, [a[3] doubleValue] * frame.size.height), turn);
		[anchors addObject:@[@(p.x + middle.x), @(p.y + middle.y), @(h.x), @(h.y)]];
	}
	return anchors;
}

- (BOOL)hitPoint:(CGPoint)point anchor:(NSInteger *)index part:(NSInteger *)part {
	NSArray *anchors = [self anchors];
	// the chosen anchor's handles come first
	if (_anchor >= 0 && _anchor < (NSInteger)anchors.count) {
		NSArray *a = anchors[_anchor];
		for (int side = 1; side >= -1; side -= 2) {
			CGFloat x = [a[2] doubleValue] * side, y = [a[3] doubleValue] * side;
			if (hypot(x, y) > 14 && hypot(point.x - [a[0] doubleValue] - x, point.y - [a[1] doubleValue] - y) < 18) {
				*index = _anchor;
				*part = side;
				return YES;
			}
		}
	}
	for (NSUInteger i = 0; i < anchors.count; i++) {
		if (hypot(point.x - [anchors[i][0] doubleValue], point.y - [anchors[i][1] doubleValue]) >= 18) continue;
		*index = i;
		*part = 0;
		return YES;
	}
	return NO;
}

- (void)movePoint:(CGPoint)move {
	NSMutableArray *a = [_before[_anchor] mutableCopy];
	if (_part) {
		a[2] = @([a[2] doubleValue] + _part * move.x);
		a[3] = @([a[3] doubleValue] + _part * move.y);
	} else {
		a[0] = @([a[0] doubleValue] + move.x);
		a[1] = @([a[1] doubleValue] + move.y);
	}
	if (_path.count) {
		_path[_anchor] = a;
		return;
	}
	// back into fractions of the frame the drag started with
	CGPoint middle = CGPointMake(CGRectGetMidX(_box), CGRectGetMidY(_box));
	CGAffineTransform back = CGAffineTransformMakeRotation(-[self value:@"rot" of:_selected] * M_PI / 180);
	CGPoint p = CGPointApplyAffineTransform(CGPointMake([a[0] doubleValue] - middle.x, [a[1] doubleValue] - middle.y), back);
	CGPoint h = CGPointApplyAffineTransform(CGPointMake([a[2] doubleValue], [a[3] doubleValue]), back);
	NSMutableArray *points = [_selected[@"points"] mutableCopy];
	points[_anchor] = @[@((p.x + middle.x - _box.origin.x) / _box.size.width), @((p.y + middle.y - _box.origin.y) / _box.size.height),
		@(h.x / _box.size.width), @(h.y / _box.size.height)];
	[self setFrame:_box of:_selected];
	_selected[@"points"] = points;
}

// grows or shrinks the frame around the edited points, without moving them on screen
- (void)fitPath {
	CGRect frame = [self frameOf:_selected], box = CGRectNull;
	for (NSArray *a in _selected[@"points"]) {
		for (int side = -1; side <= 1; side++) {
			CGPoint p = CGPointMake([a[0] doubleValue] + side * [a[2] doubleValue], [a[1] doubleValue] + side * [a[3] doubleValue]);
			box = CGRectUnion(box, (CGRect){p, CGSizeZero});
		}
	}
	box.size = CGSizeMake(MAX(box.size.width, 1 / MAX(frame.size.width, 1)), MAX(box.size.height, 1 / MAX(frame.size.height, 1)));
	NSMutableArray *points = [NSMutableArray array];
	for (NSArray *a in _selected[@"points"]) {
		[points addObject:@[@(([a[0] doubleValue] - box.origin.x) / box.size.width), @(([a[1] doubleValue] - box.origin.y) / box.size.height),
			@([a[2] doubleValue] / box.size.width), @([a[3] doubleValue] / box.size.height)]];
	}
	CGSize size = CGSizeMake(box.size.width * frame.size.width, box.size.height * frame.size.height);
	// the centre moves along the layer's rotated axes
	CGPoint shift = CGPointApplyAffineTransform(CGPointMake((CGRectGetMidX(box) - 0.5) * frame.size.width, (CGRectGetMidY(box) - 0.5) * frame.size.height),
		CGAffineTransformMakeRotation([self value:@"rot" of:_selected] * M_PI / 180));
	[self setFrame:CGRectMake(CGRectGetMidX(frame) + shift.x - size.width / 2, CGRectGetMidY(frame) + shift.y - size.height / 2, size.width, size.height) of:_selected];
	_selected[@"points"] = points;
}

// dots on every anchor, handles on the chosen one (all of them while still drawing)
- (void)drawPoints {
	NSArray *anchors = [self anchors];
	for (NSUInteger i = 0; i < anchors.count; i++) {
		NSArray *a = anchors[i];
		CGPoint p = CGPointMake([a[0] doubleValue], [a[1] doubleValue]);
		CGFloat x = [a[2] doubleValue], y = [a[3] doubleValue];
		BOOL chosen = (NSInteger)i == _anchor;
		if (chosen || _path.count) {
			UIBezierPath *handle = [UIBezierPath bezierPath];
			[handle moveToPoint:CGPointMake(p.x - x, p.y - y)];
			[handle addLineToPoint:CGPointMake(p.x + x, p.y + y)];
			[self stylePen:handle width:1 color:AGAColor(AGA_BLUE)];
			[AGAColor(AGA_BLUE) setFill];
			if (chosen && hypot(x, y) > 14) {
				for (int side = -1; side <= 1; side += 2) [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x + side * x - 4, p.y + side * y - 4, 8, 8)] fill];
			}
		}
		[(chosen ? AGAColor(AGA_BLUE) : AGAColor(AGA_TEXT)) setFill];
		CGFloat r = chosen ? 7 : 5;
		[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x - r, p.y - r, r * 2, r * 2)] fill];
	}
}

// the unfinished vector path, with its anchors and handles
- (void)drawPath {
	if (!_path.count) return;
	[self stylePen:AGAVectorPath(_path, CGRectMake(0, 0, 1, 1), NO) width:5 color:AGAColor(AGA_GREEN)];
	[self drawPoints];
}

- (void)finishPath {
	if (!_path.count) return;
	NSArray *anchors = [_path copy];
	BOOL closed = _closed;
	[_path removeAllObjects];
	_anchor = -1;
	_closed = _placing = NO;
	if (self.pathChanged) self.pathChanged(0);
	[self setNeedsDisplay];
	if (anchors.count < 2) return;
	// the box holds the handles too, a bezier curve never leaves them
	CGRect box = CGRectNull;
	for (NSArray *a in anchors) {
		for (int side = -1; side <= 1; side++) {
			CGPoint p = CGPointMake([a[0] doubleValue] + side * [a[2] doubleValue], [a[1] doubleValue] + side * [a[3] doubleValue]);
			box = CGRectUnion(box, (CGRect){p, CGSizeZero});
		}
	}
	box.size = CGSizeMake(MAX(box.size.width, 1), MAX(box.size.height, 1));
	NSMutableArray *points = [NSMutableArray array];
	for (NSArray *a in anchors) {
		[points addObject:@[@(([a[0] doubleValue] - box.origin.x) / box.size.width), @(([a[1] doubleValue] - box.origin.y) / box.size.height),
			@([a[2] doubleValue] / box.size.width), @([a[3] doubleValue] / box.size.height)]];
	}
	[self add:@"pen" frame:box extra:@{@"points": points, @"vector": @YES, @"closed": @(closed)}];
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
		if ([self flag:@"hidden" of:element] || [self flag:@"locked" of:element]) continue;
		UIView *view = [_views objectForKey:element];
		if (!view || view.hidden || !CGRectContainsPoint(CGRectInset(view.bounds, -8, -8), [self convertPoint:point toView:view])) continue;
		NSDictionary *mask = [self maskOf:element];
		UIView *base = mask ? [_views objectForKey:mask] : nil;
		if (base && !CGRectContainsPoint(CGRectInset(base.bounds, -8, -8), [self convertPoint:point toView:base])) continue;
		return element;
	}
	return nil;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	// editing works on the real values, or a preview would end up saved
	[self clearAnimations];
	[self layoutIfNeeded];
	_start = [touches.anyObject locationInView:self];
	_dragging = NO;
	_editing = NO;
	_mates = nil;
	NSInteger index, part;
	if ([self hitPoint:_start anchor:&index part:&part]) {
		_editing = YES;
		_deleted = NO;
		_anchor = index;
		_part = part;
		_box = _path.count ? CGRectZero : [self frameOf:_selected];
		_before = [[NSArray alloc] initWithArray:[self anchors] copyItems:YES];
		[self setNeedsDisplay];
		return;
	}
	_anchor = -1;
	BOOL locked = [self flag:@"locked" of:_selected];
	CGPoint corner = _selected ? [self deletePoint] : CGPointZero;
	_deleted = _selected && !locked && hypot(_start.x - corner.x, _start.y - corner.y) < 22;
	if (_deleted) {
		[self drop:_selected];
		_selected = nil;
		[self save];
		return;
	}
	// the resize handle works with any tool
	CGRect selected = _selected ? [self frameOf:_selected] : CGRectNull;
	CGPoint end = _selected ? [self corner:CGPointMake(CGRectGetMaxX(selected), CGRectGetMaxY(selected)) of:_selected] : CGPointZero;
	_resizing = _selected && !locked && !AGAIsLabel(_selected) && hypot(_start.x - end.x, _start.y - end.y) < 30;
	if (_resizing) {
		_original = selected;
	} else if ([_tool isEqualToString:@"pen"] && [_pen isEqualToString:@"vector"]) {
		_selected = nil;
		_placing = YES;
		[_path addObject:[@[@(_start.x), @(_start.y), @0, @0] mutableCopy]];
		if (self.pathChanged) self.pathChanged(_path.count);
	} else if ([_tool isEqualToString:@"pen"]) {
		_selected = nil;
		_stroke = [NSMutableArray arrayWithObject:[NSValue valueWithCGPoint:_start]];
	} else if ([_tool isEqualToString:@"move"]) {
		NSMutableDictionary *hit = [self elementAt:_start];
		// touching another layer picks up its whole group again
		if (hit != _selected) _solo = NO;
		_selected = hit;
		if (_selected) {
			_original = [self frameOf:_selected];
			_mates = [self matesOf:_selected];
			_origins = [NSMutableArray array];
			for (NSDictionary *mate in _mates) [_origins addObject:[NSValue valueWithCGRect:[self frameOf:mate]]];
		}
	}
	[self setNeedsDisplay];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (_deleted) return;
	CGPoint point = [touches.anyObject locationInView:self];
	CGFloat dx = point.x - _start.x, dy = point.y - _start.y;
	if (!_dragging && hypot(dx, dy) < 6 && !_stroke) return;
	_dragging = YES;
	if (_editing) {
		[self movePoint:CGPointMake(dx, dy)];
	} else if (_placing) {
		_path.lastObject[2] = @(dx);
		_path.lastObject[3] = @(dy);
	} else if (_stroke) {
		[_stroke addObject:[NSValue valueWithCGPoint:point]];
	} else if ((_resizing || [_tool isEqualToString:@"move"]) && _selected) {
		CGRect frame = _original;
		if (_resizing) {
			// measure the drag along the element's own sides
			CGPoint local = CGPointApplyAffineTransform(CGPointMake(dx, dy), CGAffineTransformMakeRotation(-[self value:@"rot" of:_selected] * M_PI / 180));
			frame.size = CGSizeMake(MAX(30, frame.size.width + local.x), MAX(30, frame.size.height + local.y));
			if (AGALocksAspect(_selected)) frame.size.width = frame.size.height = MAX(frame.size.width, frame.size.height);
		} else if (![self flag:@"locked" of:_selected]) {
			frame = CGRectOffset(frame, dx, dy);
			for (NSUInteger i = 0; i < _mates.count; i++) [self setFrame:CGRectOffset(_origins[i].CGRectValue, dx, dy) of:_mates[i]];
		}
		[self setFrame:frame of:_selected];
	}
	[self setNeedsDisplay];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (_deleted) return;
	CGPoint point = [touches.anyObject locationInView:self];
	if (_editing) {
		_editing = NO;
		// a tap on the first anchor of an unfinished path still closes it
		if (!_dragging && _path.count > 1 && _anchor == 0 && !_part) {
			_closed = YES;
			_anchor = -1;
			[self finishPath];
		} else if (_dragging && !_path.count) {
			[self fitPath];
			[self save];
		}
		[self setNeedsDisplay];
	} else if (_placing) {
		_placing = NO;
		[self setNeedsDisplay];
	} else if (_resizing) {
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
		NSDictionary *extra = @{@"shape": _shape};
		if (AGALocksAspect(extra)) {
			CGFloat side = _dragging ? MAX(frame.size.width, frame.size.height) : 120;
			// grow away from where the drag started
			frame = !_dragging ? CGRectMake(point.x - side / 2, point.y - side / 2, side, side)
				: CGRectMake(point.x < _start.x ? _start.x - side : _start.x, point.y < _start.y ? _start.y - side : _start.y, side, side);
		}
		[self add:@"shape" frame:frame extra:extra];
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
	if (_editing) {
		if (_path.count) _path = [self mutableAnchors:_before];
		else {
			_selected[@"points"] = _before;
			[self setFrame:_box of:_selected];
		}
		_editing = NO;
	} else if (_dragging && _selected && !_stroke) {
		[self setFrame:_original of:_selected];
		for (NSUInteger i = 0; i < _mates.count; i++) [self setFrame:_origins[i].CGRectValue of:_mates[i]];
	}
	_dragging = NO;
	_stroke = nil;
	if (_placing) {
		_placing = NO;
		[_path removeLastObject];
		if (self.pathChanged) self.pathChanged(_path.count);
	}
	[self setNeedsDisplay];
}

// Hold a shape to change it, hold anything else with the Move tool to delete it
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
	if (![gesture isKindOfClass:UILongPressGestureRecognizer.class]) return YES;
	NSInteger index, part;
	if ([self hitPoint:[gesture locationInView:self] anchor:&index part:&part]) return NO;
	NSDictionary *element = [self elementAt:[gesture locationInView:self]];
	if (!element) return NO;
	return [_tool isEqualToString:@"move"] || ([_tool isEqualToString:@"shape"] && [element[@"type"] isEqual:@"shape"]);
}

- (void)held:(UILongPressGestureRecognizer *)press {
	if (press.state != UIGestureRecognizerStateBegan) return;
	NSMutableDictionary *element = [self elementAt:[press locationInView:self]];
	if (!element) return;
	[[UIImpactFeedbackGenerator new] impactOccurred];
	if (self.wantsShapeMenu && [element[@"type"] isEqual:@"shape"]) {
		_selected = element;
		[self setNeedsDisplay];
		self.wantsShapeMenu(element, [press locationInView:self]);
		return;
	}
	[self drop:element];
	_selected = nil;
	[self save];
}

- (void)setPen:(NSString *)pen {
	[self finishPath];
	_pen = [pen copy];
}

- (void)setShape:(NSString *)shape of:(NSMutableDictionary *)element {
	// a preview's frame must not be saved
	[self clearAnimations];
	element[@"shape"] = shape;
	if (AGALocksAspect(element)) {
		CGRect frame = [self frameOf:element];
		CGFloat side = MIN(frame.size.width, frame.size.height);
		[self setFrame:CGRectMake(CGRectGetMidX(frame) - side / 2, CGRectGetMidY(frame) - side / 2, side, side) of:element];
	}
	[self save];
}

- (void)moveRow:(NSUInteger)from toRow:(NSUInteger)to {
	AGAMoveRow(_elements, _groups, from, to);
	[self save];
}

#pragma mark - Groups

- (BOOL)flag:(NSString *)key of:(NSDictionary *)element {
	NSNumber *live = [_live objectForKey:element][key];
	// a script can show or hide its element, but not against a hidden group
	if (live) return live.boolValue || [AGAGroupOf(_groups, element)[key] boolValue];
	return AGAFlag(_groups, element, key);
}

#pragma mark - Script changes

- (NSArray<NSString *> *)scriptPropertiesOf:(NSDictionary *)element {
	NSString *type = element[@"type"];
	NSMutableArray *keys = [@[@"x", @"y", @"alpha", @"rot", @"hidden"] mutableCopy];
	if (AGAIsLabel(element)) [keys addObjectsFromArray:@[@"font", @"color"]];
	else [keys addObjectsFromArray:@[@"w", @"h"]];
	if ([type isEqual:@"shape"]) [keys addObjectsFromArray:@[@"color", @"radius", @"shape"]];
	if ([type isEqual:@"pen"]) [keys addObjectsFromArray:@[@"color", @"line"]];
	if ([type isEqual:@"text"]) [keys addObjectsFromArray:@[@"color", @"font", @"text"]];
	if ([type isEqual:@"picture"]) {
		[keys addObjectsFromArray:@[@"radius", @"zoom", @"panX", @"panY"]];
		if (element[@"media"]) [keys addObject:@"speed"];
		if ([element[@"kind"] isEqual:@"video"]) [keys addObject:@"volume"];
	}
	return keys;
}

// where a change without a start value starts from
- (id)currentValue:(NSString *)key of:(NSDictionary *)element {
	CGRect frame = [self frameOf:element];
	if ([key isEqual:@"x"]) return @(frame.origin.x);
	if ([key isEqual:@"y"]) return @(frame.origin.y);
	if ([key isEqual:@"w"]) return @(frame.size.width);
	if ([key isEqual:@"h"]) return @(frame.size.height);
	if ([key isEqual:@"hidden"]) return @([[self read:key of:element] boolValue]);
	if ([key isEqual:@"shape"]) return [self read:key of:element] ?: @"rect";
	if ([key isEqual:@"text"]) return [self read:key of:element] ?: @"";
	return @([self value:key of:element]);
}

- (void)animate:(NSArray<NSDictionary *> *)changes of:(NSDictionary *)element {
	if (!element || !changes.count) return;
	NSMutableDictionary *running = [_animations objectForKey:element] ?: [NSMutableDictionary dictionary];
	CFTimeInterval now = CACurrentMediaTime();
	for (NSDictionary *change in changes) {
		NSMutableDictionary *entry = [change mutableCopy];
		if (!entry[@"from"]) entry[@"from"] = [self currentValue:change[@"key"] of:element];
		entry[@"start"] = @(now);
		running[change[@"key"]] = entry;
	}
	[_animations setObject:running forKey:element];
	if (![_live objectForKey:element]) [_live setObject:[NSMutableDictionary dictionary] forKey:element];
	[self supersede:[NSSet setWithArray:[changes valueForKey:@"key"]] of:element];
	// runs only while something moves, so the display can idle. The refresh cap applies to it
	if (!_link) {
		_link = [CADisplayLink displayLinkWithTarget:self selector:@selector(animationFrame)];
		[_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	}
	[self animationFrame];
}

// drops earlier values that would override a new width or height
- (void)supersede:(NSSet *)keys of:(NSDictionary *)element {
	if (![keys containsObject:@"w"] && ![keys containsObject:@"h"]) return;
	NSMutableDictionary *live = [_live objectForKey:element], *running = [_animations objectForKey:element];
	// an earlier font size sets a text box's height, so keep the box and let go of the font
	if (live[@"font"] && ![keys containsObject:@"font"] && [element[@"type"] isEqual:@"text"]) {
		CGSize size = [self frameOf:element].size;
		live[@"w"] = @(size.width);
		live[@"h"] = @(size.height);
		[live removeObjectForKey:@"font"];
		[running removeObjectForKey:@"font"];
	}
	// a square or circle has one side, the newest one counts
	if (!AGALocksAspect(@{@"shape": [self read:@"shape" of:element] ?: @"rect"})) return;
	for (NSString *side in @[@"w", @"h"]) {
		if ([keys containsObject:side]) continue;
		[live removeObjectForKey:side];
		[running removeObjectForKey:side];
	}
}

- (void)animationFrame {
	CFTimeInterval now = CACurrentMediaTime();
	for (NSDictionary *element in NSAllMapTableKeys(_animations)) {
		NSMutableDictionary *running = [_animations objectForKey:element];
		NSMutableDictionary *live = [_live objectForKey:element];
		for (NSString *key in running.allKeys) {
			NSDictionary *change = running[key];
			double seconds = [change[@"seconds"] doubleValue];
			double t = seconds > 0 ? MIN(1, (now - [change[@"start"] doubleValue]) / seconds) : 1;
			live[key] = AGAMix(change, t < 1 ? AGAEase(change[@"curve"], t) : 1);
			if (t >= 1) [running removeObjectForKey:key];
		}
		if (!running.count) [_animations removeObjectForKey:element];
	}
	if (!_animations.count) {
		[_link invalidate];
		_link = nil;
	}
	// nothing to draw behind a blanked AOD
	if (!self.hidden) [self setNeedsDisplay];
}

- (void)clearAnimations {
	if (!_live.count) return;
	[_link invalidate];
	_link = nil;
	[_animations removeAllObjects];
	[_live removeAllObjects];
	[self setNeedsDisplay];
}

- (void)addGroup {
	NSSet *taken = [NSSet setWithArray:[_groups valueForKey:@"name"]];
	NSUInteger number = 1;
	while ([taken containsObject:[NSString stringWithFormat:@"Group %lu", (unsigned long)number]]) number++;
	[_groups addObject:[@{@"uid": NSUUID.UUID.UUIDString, @"name": [NSString stringWithFormat:@"Group %lu", (unsigned long)number]} mutableCopy]];
	[self save];
}

- (void)setGroup:(NSDictionary *)group of:(NSMutableDictionary *)element {
	AGASetGroup(_elements, _groups, element, group);
	[self save];
}

- (void)removeGroup:(NSMutableDictionary *)group withLayers:(BOOL)withLayers {
	if (withLayers) {
		for (NSMutableDictionary *element in AGAMembers(_elements, group)) {
			if (element == _selected) _selected = nil;
			[self drop:element];
		}
	}
	[_groups removeObjectIdenticalTo:group];
	[self save];
}

- (void)setTool:(NSString *)tool {
	[self finishPath];
	_tool = [tool copy];
	if (![tool isEqualToString:@"move"]) _selected = nil;
	[self setNeedsDisplay];
}

- (void)setSelected:(NSMutableDictionary *)selected {
	if (selected != _selected) _anchor = -1;
	_selected = selected;
	_solo = YES;
	[self setNeedsDisplay];
}

- (void)removeSelected {
	if (!_selected) return;
	[self drop:_selected];
	_selected = nil;
	[self save];
}

- (void)duplicateSelected {
	if (!_selected) return;
	NSMutableDictionary *copy = [_selected mutableCopy];
	copy[@"x"] = @([copy[@"x"] doubleValue] + 16);
	copy[@"y"] = @([copy[@"y"] doubleValue] + 16);
	[copy removeObjectForKey:@"locked"];
	// the copy stays masked by the same layer, but masks nothing itself
	[copy removeObjectForKey:@"uid"];
	NSUInteger above = copy[@"group"] ? [_elements indexOfObjectIdenticalTo:_selected] + 1 : _elements.count;
	[_elements insertObject:copy atIndex:above];
	_selected = copy;
	[self save];
}

- (void)moveSelected:(NSInteger)step {
	if (!_selected) return;
	AGAStepElement(_elements, _selected, step);
	[self save];
}

@end
