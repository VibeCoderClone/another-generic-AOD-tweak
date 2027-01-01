#import "AGACanvas.h"
#import "AGAEffects.h"
#import "AGAAudioFX.h"
#import "AGAGraph.h"
#import "AGALog.h"
#import "AGADesignIcons.h"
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

// Playback ignores the Ring/Silent switch, mixing leaves other apps' music running.
// Starting and stopping the session can block for a long time, so it happens off the main thread
static void agaAudio(BOOL on, dispatch_block_t ready) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("aga.audio", DISPATCH_QUEUE_SERIAL); });
	if (on ? agaAudioUsers++ != 0 : (!agaAudioUsers || --agaAudioUsers != 0)) {
		if (ready) dispatch_async(queue, ^{ dispatch_async(dispatch_get_main_queue(), ready); });
		return;
	}
	dispatch_async(queue, ^{
		AVAudioSession *session = AVAudioSession.sharedInstance;
		NSError *error = nil;
		if (on) {
			agaOldCategory = session.category;
			agaOldOptions = session.categoryOptions;
			if (![session setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&error] || ![session setActive:YES error:&error]) AGAError(@"cannot start audio: %@", error);
		} else {
			if (![session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error]) AGAError(@"cannot stop audio: %@", error);
			if (![session setCategory:agaOldCategory withOptions:agaOldOptions error:&error]) AGAError(@"cannot restore audio category: %@", error);
		}
		if (ready) dispatch_async(dispatch_get_main_queue(), ready);
	});
}

#pragma mark - Paths

// the star is stretched so its points touch all four sides
static UIBezierPath *AGAShapePath(NSString *shape, CGRect bounds, CGFloat radius) {
	if ([shape isEqual:@"circle"]) return [UIBezierPath bezierPathWithOvalInRect:bounds];
	NSString *design = shape ? AGADesignPaths()[[@"s-" stringByAppendingString:shape]] : nil;
	if (design && ![shape isEqual:@"star"]) {
		UIBezierPath *path = AGAParsePath(design);
		CGRect box = CGPathGetPathBoundingBox(path.CGPath);
		CGAffineTransform fit = CGAffineTransformMakeTranslation(bounds.origin.x, bounds.origin.y);
		fit = CGAffineTransformScale(fit, bounds.size.width / box.size.width, bounds.size.height / box.size.height);
		[path applyTransform:CGAffineTransformTranslate(fit, -box.origin.x, -box.origin.y)];
		return path;
	}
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
	if ([@[@"hidden", @"text", @"shape", @"bg"] containsObject:key]) return p < 0.5 ? change[@"from"] : change[@"to"];
	if ([key isEqual:@"color"] || [key hasSuffix:@"Color"]) {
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

#pragma mark - History

// immutable all the way down, so a later edit can't reach into an old state
static id AGADeepCopy(id value) {
	if ([value isKindOfClass:NSDictionary.class]) {
		NSMutableDictionary *copy = [NSMutableDictionary dictionary];
		for (id key in value) copy[key] = AGADeepCopy(value[key]);
		return [copy copy];
	}
	if ([value isKindOfClass:NSArray.class]) {
		NSMutableArray *copy = [NSMutableArray array];
		for (id item in value) [copy addObject:AGADeepCopy(item)];
		return [copy copy];
	}
	return value;
}

#pragma mark - Element views

// frames are downscaled and capped, because SpringBoard has little memory to spare
static UIImage *AGAGif(NSString *path) {
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSCache new];
		// SpringBoard has little memory to spare
		cache.countLimit = 4;
	});
	UIImage *known = [cache objectForKey:path];
	if (known) return known;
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
	UIImage *animated = [UIImage animatedImageWithImages:frames duration:duration];
	if (animated) [cache setObject:animated forKey:path];
	return animated;
}

// the frame a GIF shows this many seconds in
static UIImage *AGAGifFrame(UIImage *gif, double at) {
	NSUInteger count = gif.images.count;
	if (!count || gif.duration <= 0) return gif;
	return gif.images[MIN((NSUInteger)(fmod(at, gif.duration) / gif.duration * count), count - 1)];
}

@interface AGAVideoView : UIView
@property (nonatomic, strong) AVQueuePlayer *player;
@property (nonatomic, strong) AVPlayerLooper *looper;
@property (nonatomic, strong) AGAAudioFX *sounds;
// how the frames must be turned to stand upright, 0 until known
@property (nonatomic) CGImagePropertyOrientation upright;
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
		_sounds = [[AGAAudioFX alloc] initWithPlayer:_player looper:_looper];
	}
	return self;
}
- (void)dealloc {
	[_player pause];
}
@end

// draws the element itself, below its video or GIF
@class AGAElementView;
@interface AGAContentView : UIView
@property (nonatomic, weak) AGAElementView *owner;
@end

@interface AGAElementView : UIView
@property (nonatomic, strong) NSMutableDictionary *element;
@property (nonatomic, weak) AGACanvas *canvas;
@property (nonatomic, strong) UIView *media;
// a GIF's frames, kept because the editor shows one still frame at a time
@property (nonatomic, strong) UIImage *animation;
// everything the element shows, Wipe and Iris cut this
@property (nonatomic, strong, readonly) UIView *stage;
@property (nonatomic, strong, readonly) AGAContentView *content;
// holds the media at the size of the frame
@property (nonatomic, strong, readonly) UIView *frameBox;
// a video or GIF with picture effects is shown here, one rendered frame at a time
@property (nonatomic, strong, readonly) UIImageView *processed;
// room around the frame for strokes, backgrounds and shadows
@property (nonatomic) CGFloat spill;
// what was last drawn, so moving a layer doesn't redraw it
@property (nonatomic, strong) NSArray *look;
// used as the mask of a video or GIF, which is its whole box
@property (nonatomic) BOOL silhouette;
// the frame last read, and what it was last rendered with
@property (nonatomic, strong) CIImage *frameImage, *underImage;
@property (nonatomic, strong) NSArray *pumped;
@property (nonatomic) NSUInteger frameIndex;
- (void)fit;
@end

@interface AGACanvas () <UITextViewDelegate>
@end

@interface AGACanvas (Drawing)
- (void)drawElement:(NSDictionary *)element in:(CGRect)bounds;
@end

@implementation AGAContentView
- (void)drawRect:(CGRect)rect {
	AGAElementView *owner = self.owner;
	// the rendered frames have it all already
	if (owner.processed.image) return;
	CGRect inner = CGRectInset(self.bounds, owner.spill, owner.spill);
	if (owner.silhouette) {
		[UIColor.blackColor setFill];
		[[UIBezierPath bezierPathWithRoundedRect:inner cornerRadius:owner.layer.cornerRadius ?: owner.frameBox.layer.cornerRadius] fill];
		return;
	}
	[owner.canvas drawElement:owner.element in:inner];
}
@end

@implementation AGAElementView
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		_stage = [UIView new];
		_content = [AGAContentView new];
		_content.owner = self;
		_content.opaque = NO;
		_content.backgroundColor = UIColor.clearColor;
		_frameBox = [UIView new];
		_frameBox.clipsToBounds = YES;
		_processed = [UIImageView new];
		_processed.hidden = YES;
		[self addSubview:_stage];
		for (UIView *view in @[_content, _frameBox, _processed]) [_stage addSubview:view];
	}
	return self;
}
// right away, masks and thumbnails are read before the next layout
- (void)fit {
	CGRect all = (CGRect){CGPointZero, self.bounds.size};
	_stage.frame = all;
	_content.frame = all;
	_processed.frame = all;
	_frameBox.frame = CGRectInset(all, _spill, _spill);
}
@end

// an inverted mask: everything except the other layer's shape
@interface AGAHoleView : UIView
@property (nonatomic, strong) NSArray *look;
@property (nonatomic, weak) AGAElementView *base;
@property (nonatomic, weak) AGAElementView *owner;
@end
@implementation AGAHoleView
- (void)drawRect:(CGRect)rect {
	CGContextRef context = UIGraphicsGetCurrentContext();
	[UIColor.blackColor setFill];
	UIRectFill(self.bounds);
	if (!self.base || !self.owner) return;
	CGPoint middle = [self.owner convertPoint:CGPointMake(CGRectGetMidX(self.base.bounds), CGRectGetMidY(self.base.bounds)) fromView:self.base];
	CGContextTranslateCTM(context, middle.x, middle.y);
	CGContextConcatCTM(context, CGAffineTransformConcat(self.base.transform, CGAffineTransformInvert(self.owner.transform)));
	CGContextTranslateCTM(context, -self.base.bounds.size.width / 2, -self.base.bounds.size.height / 2);
	CGContextSetBlendMode(context, kCGBlendModeDestinationOut);
	CGContextBeginTransparencyLayer(context, NULL);
	CGContextSetBlendMode(context, kCGBlendModeNormal);
	if (self.base.element[@"media"]) UIRectFill(self.base.bounds);
	else [self.base.canvas drawElement:self.base.element in:CGRectInset(self.base.bounds, self.base.spill, self.base.spill)];
	CGContextEndTransparencyLayer(context);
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
	// holds the element views, so they can be clipped without cutting the selection box
	UIView *_content;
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
	UITextView *_typer;
	NSMutableDictionary *_typing;
	NSString *_typedBefore;
	// by element: what scripts set, drawn in place of its own values, and what is still moving
	NSMapTable *_live, *_animations;
	CADisplayLink *_link, *_clock, *_pump;
	CFTimeInterval _last;
	// set while the End section plays on the way out
	void (^_ended)(void);
	double _endingAt;
	// stopMedia was called, the frame pump must stay off
	BOOL _stopped;
	// frameState of the last frame the running AOD asked to have laid out
	NSArray *_shownState;
	// states for undo, _at is the one on screen
	NSMutableArray<NSDictionary *> *_history;
	NSUInteger _at;
	CFTimeInterval _savedAt;
}

static BOOL AGAIsLabel(NSDictionary *element) {
	return [element[@"type"] isEqual:@"time"] || [element[@"type"] isEqual:@"date"];
}

- (instancetype)initWithFrame:(CGRect)frame theme:(NSDictionary *)saved {
	if ((self = [super initWithFrame:frame])) {
		// everything below works in points of this canvas
		saved = AGALoadTheme(saved, frame.size);
		// what is behind the elements is the wallpaper, black is an element like any other
		self.backgroundColor = UIColor.clearColor;
		self.opaque = NO;
		self.contentMode = UIViewContentModeRedraw;
		static NSCache *images;
		static dispatch_once_t cached;
		dispatch_once(&cached, ^{
			images = [NSCache new];
			images.countLimit = 12;
		});
		_images = images;
		_views = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_live = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_animations = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
		_content = [[UIView alloc] initWithFrame:self.bounds];
		_content.userInteractionEnabled = NO;
		_content.clipsToBounds = YES;
		[self addSubview:_content];
		_overlay = [[AGAOverlay alloc] initWithFrame:self.bounds];
		_overlay.canvas = self;
		_overlay.userInteractionEnabled = NO;
		_overlay.backgroundColor = UIColor.clearColor;
		_overlay.contentMode = UIViewContentModeRedraw;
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
	// a little larger than the screen, so the burn-in shift shows no edge. Locked, so taps pass it by
	if (![_theme[@"hasBackground"] boolValue]) {
		CGSize size = self.bounds.size;
		[_elements insertObject:[@{@"type": @"shape", @"shape": @"rect", @"name": @"Background", @"color": @0, @"radius": @0, @"locked": @YES,
			@"x": @(-size.width / 2 - 8), @"y": @-8, @"w": @(size.width + 16), @"h": @(size.height + 16)} mutableCopy] atIndex:0];
		_theme[@"hasBackground"] = @YES;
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
	// making a formatter is slow and this runs many times a frame
	static NSMutableDictionary *formatters;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		formatters = [NSMutableDictionary dictionary];
		for (NSNotificationName name in @[NSCurrentLocaleDidChangeNotification, NSSystemTimeZoneDidChangeNotification]) {
			[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [formatters removeAllObjects]; }];
		}
	});
	BOOL time = [element[@"type"] isEqual:@"time"];
	NSDateFormatter *formatter = formatters[@(time)];
	if (!formatter) {
		formatter = [NSDateFormatter new];
		[formatter setLocalizedDateFormatFromTemplate:time ? @"jmm" : @"EEEEMMMMd"];
		// no AM/PM, like the lock screen
		if (time) formatter.dateFormat = [[formatter.dateFormat stringByReplacingOccurrencesOfString:@"a" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
		formatters[@(time)] = formatter;
	}
	return [formatter stringFromDate:NSDate.date];
}

#pragma mark - Timeline

// the playhead for this element. Stepped only during playback, so editing stays exact
- (double)timeOf:(NSDictionary *)element {
	return _playing ? AGAQuantizedTime(AGAShownEffects(element), _time) : _time;
}

// the keyframed value at the playhead, nil when the property isn't animated
- (NSNumber *)keyed:(NSString *)key of:(NSDictionary *)element {
	NSArray<NSArray *> *track = element[@"keys"][key];
	if (!track.count) return nil;
	double time = [self timeOf:element];
	if (time <= [track[0][0] doubleValue]) return track[0][1];
	for (NSUInteger i = 1; i < track.count; i++) {
		double from = [track[i - 1][0] doubleValue], to = [track[i][0] doubleValue];
		if (time > to) continue;
		double a = [track[i - 1][1] doubleValue], b = [track[i][1] doubleValue];
		double progress = (time - from) / MAX(to - from, 0.001);
		// a curve belongs to the keyframe it starts at
		NSDictionary *graph = track[i - 1].count > 2 ? track[i - 1][2] : nil;
		if (graph && time < to) progress = AGAGraphProgress(graph[@"d"], progress);
		double value = a + (b - a) * progress;
		// overshooting must not turn sizes negative or push percentages past their end
		if (graph && a >= 0 && b >= 0 && ![@[@"x", @"y", @"z", @"rot", @"skewX", @"bgX", @"bgY", @"panX", @"panY"] containsObject:key]) value = MAX(0, value);
		if (graph && ([key isEqual:@"alpha"] || [key isEqual:@"volume"])) value = MIN(100, value);
		return @(value);
	}
	return track.lastObject[1];
}

- (void)key:(NSString *)key value:(id)value of:(NSMutableDictionary *)element {
	NSMutableDictionary *keys = [NSMutableDictionary dictionaryWithDictionary:element[@"keys"] ?: @{}];
	NSMutableArray *track = [NSMutableArray arrayWithArray:keys[key] ?: @[]];
	NSDictionary *graph = nil;
	for (NSArray *frame in [track copy]) {
		if (fabs([frame[0] doubleValue] - _time) >= 0.05) continue;
		if (frame.count > 2) graph = frame[2];
		[track removeObject:frame];
	}
	[track addObject:graph ? @[@(_time), value, graph] : @[@(_time), value]];
	[track sortUsingComparator:^(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
	keys[key] = [track copy];
	element[@"keys"] = [keys copy];
}

- (void)set:(NSString *)key value:(id)value of:(NSMutableDictionary *)element {
	BOOL carries = ([key isEqual:@"x"] || [key isEqual:@"y"]) && ![element[@"keys"][key] count];
	double before = carries ? [[self read:key of:element] doubleValue] : 0;
	element[key] = value;
	if (element[@"keys"][key]) [self key:key value:value of:element];
	if (carries) [self carry:element key:key by:[value doubleValue] - before depth:0];
}

- (void)addKey:(NSString *)key of:(NSMutableDictionary *)element {
	double value = [self value:key of:element];
	if ([@[@"x", @"y", @"w", @"h"] containsObject:key]) value = [[self read:key of:element] doubleValue];
	[self key:key value:@(value) of:element];
	[self save];
}

- (NSNumber *)keyTimeOf:(NSDictionary *)element within:(double)tolerance {
	NSNumber *nearest = nil;
	double best = tolerance;
	for (NSArray<NSArray *> *track in [element[@"keys"] allValues]) {
		for (NSArray *frame in track) {
			double away = fabs([frame[0] doubleValue] - _time);
			if (away > best) continue;
			best = away;
			nearest = frame[0];
		}
	}
	return nearest;
}

- (void)removeKeysAt:(double)time of:(NSMutableDictionary *)element {
	NSMutableDictionary *keys = [NSMutableDictionary dictionaryWithDictionary:element[@"keys"] ?: @{}];
	for (NSString *key in keys.allKeys) {
		NSArray<NSArray *> *old = keys[key];
		NSMutableArray *track = [NSMutableArray array];
		for (NSArray *frame in old) {
			if (fabs([frame[0] doubleValue] - time) >= 0.05) [track addObject:frame];
		}
		if (track.count) {
			keys[key] = [track copy];
		} else {
			// the last one: the element keeps that value instead of jumping back
			if (old.count) element[key] = old.lastObject[1];
			[keys removeObjectForKey:key];
		}
	}
	if (keys.count) element[@"keys"] = [keys copy];
	else [element removeObjectForKey:@"keys"];
	[self save];
}

// the keyframe that starts the transition at the playhead, or the nearest one
static NSUInteger AGATransition(NSArray<NSArray *> *track, double time) {
	NSUInteger i = 0;
	while (i + 2 < track.count && [track[i + 1][0] doubleValue] <= time + 0.05) i++;
	return i;
}

- (BOOL)hasTransition:(NSDictionary *)element {
	for (NSArray *track in [element[@"keys"] allValues]) {
		if (track.count > 1) return YES;
	}
	return NO;
}

- (NSDictionary *)graphOf:(NSDictionary *)element {
	for (NSString *key in [[element[@"keys"] allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		NSArray<NSArray *> *track = element[@"keys"][key];
		if (track.count < 2) continue;
		NSArray *frame = track[AGATransition(track, _time)];
		if (frame.count > 2) return frame[2];
	}
	return nil;
}

- (void)setGraph:(NSDictionary *)graph of:(NSMutableDictionary *)element {
	NSMutableDictionary *keys = [NSMutableDictionary dictionaryWithDictionary:element[@"keys"] ?: @{}];
	for (NSString *key in keys.allKeys) {
		NSMutableArray<NSArray *> *track = [keys[key] mutableCopy];
		if (track.count < 2) continue;
		NSUInteger i = AGATransition(track, _time);
		track[i] = graph ? @[track[i][0], track[i][1], graph] : @[track[i][0], track[i][1]];
		keys[key] = [track copy];
	}
	if (keys.count) element[@"keys"] = [keys copy];
}

- (BOOL)onAir:(NSDictionary *)element {
	double start = [element[@"start"] doubleValue], duration = [element[@"duration"] doubleValue];
	// what reaches the end of the timeline stays on the last frame, or it would vanish from the AOD
	if (_time < start) return NO;
	if (duration <= 0 || _time < start + duration) return YES;
	// length walks every element, so it is only asked for once a clip is over
	double length = self.length;
	return _time >= length && start + duration >= length - 0.001;
}

- (BOOL)timed {
	for (NSDictionary *element in _elements) {
		if (element[@"start"] || element[@"duration"] || element[@"keys"] || [element[@"type"] isEqual:@"audio"] || AGAHasTimedEffect(AGAShownEffects(element))) return YES;
	}
	return NO;
}

- (double)length {
	double manual = [_theme[@"length"] doubleValue], end = 0, last = 0;
	if (manual > 0) return manual;
	for (NSDictionary *element in _elements) {
		double start = [element[@"start"] doubleValue], duration = [element[@"duration"] doubleValue];
		if (duration <= 0) {
			// open ended: a video or sound counts for its own length
			AGAElementView *view = [_views objectForKey:element];
			if ([view.media isKindOfClass:AGAVideoView.class]) {
				double media = CMTimeGetSeconds(((AGAVideoView *)view.media).player.currentItem.duration);
				double speed = [self value:@"speed" of:element] / 100;
				if (media > 0 && speed > 0) duration = media / speed;
			}
			if (duration <= 0 && start > 0) duration = 5;
		}
		if (duration > 0) end = MAX(end, start + duration);
		for (NSArray *track in [element[@"keys"] allValues]) {
			for (NSArray *key in track) last = MAX(last, [key[0] doubleValue]);
		}
	}
	// keyframes never shorten anything, one past the end only makes it longer
	return MAX(end > 0 ? end : 10, last);
}

// everything the playhead changes in layoutSubviews. Equal states look and sound the same.
// nil when a player is off its rate, which layout has to put right.
// Anything new in layout that depends on the time belongs here too
- (NSArray *)frameState {
	// the clock and date change on the minute
	NSMutableArray *state = [NSMutableArray arrayWithObject:@(floor(NSDate.timeIntervalSinceReferenceDate / 60))];
	for (NSDictionary *element in _elements) {
		[state addObject:@([self onAir:element])];
		for (NSString *key in element[@"keys"]) [state addObject:[self keyed:key of:element] ?: NSNull.null];
		AGAElementView *view = [_views objectForKey:element];
		if ([view.media isKindOfClass:AGAVideoView.class]) {
			float rate = view.hidden || self.hidden ? 0 : [self value:@"speed" of:element] / 100;
			if (((AGAVideoView *)view.media).player.rate != rate) return nil;
		}
		NSArray *effects = AGAShownEffects(element);
		if (!AGAHasTimedEffect(effects)) continue;
		double since, left;
		[self clip:element since:&since left:&left];
		AGAMotion motion = AGAMotionFor(effects, since, left);
		[state addObject:[NSData dataWithBytes:&motion length:sizeof(motion)]];
		[state addObject:@(AGACrossfadeFor(effects, since, left))];
	}
	return state;
}

- (void)setTime:(double)time {
	_time = MIN(MAX(0, time), self.length);
	if (!_playing) [self syncMedia];
	// the running AOD only lays out a frame that differs from the last one, the editor every one
	NSArray *state = _onAOD && _playing ? [self frameState] : nil;
	if (!state || ![state isEqualToArray:_shownState]) {
		_shownState = state;
		[self setNeedsDisplay];
	}
	if (self.ticked) self.ticked(_time);
}

#pragma mark Markers

// of the sections marked like this that end after "time", the one that ends first
- (BOOL)section:(NSString *)mark after:(double)time from:(double *)from to:(double *)to {
	BOOL found = NO;
	double length = self.length;
	for (NSDictionary *element in _elements) {
		if (![element[@"mark"] isEqual:mark] || [self flag:@"hidden" of:element]) continue;
		double start = [element[@"start"] doubleValue], duration = [element[@"duration"] doubleValue];
		double end = duration > 0 ? MIN(start + duration, length) : length;
		if (end - start < 0.1 || end <= time || (found && end >= *to)) continue;
		*from = start;
		*to = end;
		found = YES;
	}
	return found;
}

// where playback stops or wraps: before the End section, which is kept for leaving
- (double)finish {
	double from = 0, to = 0;
	return [self section:@"end" after:0 from:&from to:&to] && from > 0 ? from : self.length;
}

- (BOOL)playEnding:(void (^)(void))done {
	double from = 0, to = 0;
	if (![self section:@"end" after:0 from:&from to:&to] || from >= self.length - 0.05) return NO;
	self.time = from;
	[self play];
	[self syncMedia];
	_endingAt = to;
	_ended = [done copy];
	return YES;
}

- (void)play {
	if (_clock) return;
	double finish = self.finish;
	BOOL held = _onAOD && finish < self.length && fabs(_time - (finish - 0.001)) < 0.0005;
	if (held || _time >= self.length - 0.05) self.time = 0;
	// the AOD begins at the Start marker, not at whatever comes before it
	double from = 0, to = 0;
	if (_onAOD && [self section:@"start" after:0 from:&from to:&to] && _time < from) self.time = from;
	_playing = YES;
	_last = 0;
	_shownState = nil;
	[self syncMedia];
	_clock = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
	_clock.preferredFramesPerSecond = 30;
	[_clock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	[self setNeedsDisplay];
}

// moves every sound and video to where the playhead is inside its clip
- (void)syncMedia {
	for (NSMutableDictionary *element in _elements) {
		AGAElementView *view = [_views objectForKey:element];
		if (![view.media isKindOfClass:AGAVideoView.class]) continue;
		AVQueuePlayer *player = ((AGAVideoView *)view.media).player;
		double length = CMTimeGetSeconds(player.currentItem.duration);
		double at = MAX(0, _time - [element[@"start"] doubleValue]) * [self value:@"speed" of:element] / 100;
		// the length is unknown until the file has loaded
		if (length > 0) at = fmod(at, length);
		// exact while stopped, so the frame matches the playhead
		if (_playing) [player seekToTime:CMTimeMakeWithSeconds(at, 600)];
		else [player seekToTime:CMTimeMakeWithSeconds(at, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
	}
}

- (void)pause {
	_playing = NO;
	_ended = nil;
	[_clock invalidate];
	_clock = nil;
	[self setNeedsDisplay];
}

- (void)tick:(CADisplayLink *)link {
	double next = _last ? _time + link.timestamp - _last : _time;
	_last = link.timestamp;
	if (_ended) {
		if (next < _endingAt) {
			self.time = next;
			return;
		}
		void (^done)(void) = _ended;
		self.time = _endingAt - 0.001;
		[self pause];
		done();
		return;
	}
	// on the AOD a Loop section repeats as soon as the playhead reaches its end
	double from = 0, to = 0;
	if (_onAOD && [self section:@"loop" after:_time from:&from to:&to] && next >= to) {
		self.time = from + fmod(next - to, to - from);
		[self syncMedia];
		return;
	}
	// the AOD keeps the End section for leaving, the editor plays straight through it
	double length = self.length, finish = _onAOD ? self.finish : length;
	// already inside the End section, so play it out
	if (_time >= finish) finish = length;
	// a Start section only plays the first time, and what follows it repeats
	double first = 0, intro = 0;
	if (![self section:@"start" after:0 from:&first to:&intro] || intro >= finish - 0.1) intro = 0;
	if (next >= finish && ([_theme[@"loop"] boolValue] || intro > 0) && finish > 0) {
		self.time = intro + fmod(next - finish, finish - intro);
		[self syncMedia];
		return;
	}
	// stop at the end, holding the last frame before the End section
	if (next >= finish) {
		next = finish < length ? finish - 0.001 : length;
		[self pause];
	}
	self.time = next;
}

// the display link would keep a discarded canvas alive
- (void)willMoveToWindow:(UIWindow *)window {
	[super willMoveToWindow:window];
	if (!window) {
		[self pause];
		[_pump invalidate];
		_pump = nil;
	} else {
		[self setNeedsLayout];
	}
}

- (void)splitSelected {
	double start = [_selected[@"start"] doubleValue], duration = [_selected[@"duration"] doubleValue];
	if (!_selected || _time <= start || (duration > 0 && _time >= start + duration)) return;
	NSMutableDictionary *later = [_selected mutableCopy];
	[later removeObjectForKey:@"uid"];
	later[@"start"] = @(_time);
	if (duration > 0) later[@"duration"] = @(start + duration - _time);
	// both halves stay on one timeline row
	if (!_selected[@"track"]) _selected[@"track"] = later[@"track"] = NSUUID.UUID.UUIDString;
	_selected[@"duration"] = @(_time - start);
	[_elements insertObject:later atIndex:[_elements indexOfObjectIdenticalTo:_selected] + 1];
	[self save];
}

- (void)trimSelected:(BOOL)keepLater {
	double start = [_selected[@"start"] doubleValue], duration = [_selected[@"duration"] doubleValue];
	if (!_selected || _time <= start || (duration > 0 && _time >= start + duration)) return;
	if (keepLater) {
		if (duration > 0) _selected[@"duration"] = @(start + duration - _time);
		_selected[@"start"] = @(_time);
	} else {
		_selected[@"duration"] = @(_time - start);
	}
	[self save];
}

#pragma mark - Trackpad

- (void)setShowsCursor:(BOOL)shows {
	_showsCursor = shows;
	if (shows && CGPointEqualToPoint(_cursor, CGPointZero)) _cursor = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	[self setNeedsDisplay];
}

- (void)setCursor:(CGPoint)cursor {
	_cursor = CGPointMake(MIN(self.bounds.size.width, MAX(0, cursor.x)), MIN(self.bounds.size.height, MAX(0, cursor.y)));
	[self setNeedsDisplay];
}

- (void)addAnchorAtCursor {
	_selected = nil;
	[_path addObject:[@[@(_cursor.x), @(_cursor.y), @0, @0] mutableCopy]];
	if (self.pathChanged) self.pathChanged(_path.count);
	[self setNeedsDisplay];
}

- (void)moveNearestAnchor:(CGPoint)move {
	NSMutableArray *nearest = nil;
	CGFloat best = CGFLOAT_MAX;
	for (NSMutableArray *anchor in _path) {
		CGFloat distance = hypot(_cursor.x - [anchor[0] doubleValue], _cursor.y - [anchor[1] doubleValue]);
		if (distance < best) {
			best = distance;
			nearest = anchor;
		}
	}
	// too far away to grab, so the finger only moves the cursor
	if (best < 24 * MAX(1, _handleScale)) {
		nearest[0] = @([nearest[0] doubleValue] + move.x);
		nearest[1] = @([nearest[1] doubleValue] + move.y);
	}
	self.cursor = CGPointMake(_cursor.x + move.x, _cursor.y + move.y);
}

- (void)bendLastAnchor:(CGPoint)move {
	NSMutableArray *anchor = _path.lastObject;
	if (!anchor) return;
	anchor[2] = @([anchor[2] doubleValue] + move.x);
	anchor[3] = @([anchor[3] doubleValue] + move.y);
	[self setNeedsDisplay];
}

// what a script set, or else the keyframe, or else the element's own
- (id)read:(NSString *)key of:(NSDictionary *)element {
	return [_live objectForKey:element][key] ?: [self keyed:key of:element] ?: element[key];
}

- (double)value:(NSString *)key of:(NSDictionary *)element {
	id own = [self read:key of:element];
	if (own) return [own doubleValue];
	NSString *type = element[@"type"];
	if ([key isEqual:@"alpha"] || [key isEqual:@"zoom"] || [key isEqual:@"speed"] || [key isEqual:@"volume"] || [key isEqual:@"scale"] || [key isEqual:@"fillAlpha"]) return 100;
	if ([key isEqual:@"radius"]) return 12;
	if ([key isEqual:@"line"]) return 5;
	if ([key isEqual:@"strokeColor"] || [key isEqual:@"borderColor"] || [key isEqual:@"outlineColor"]) return 0xffffff;
	if ([key isEqual:@"bgColor"]) return 0x2c2c2e;
	if ([key isEqual:@"font"]) return AGAIsLabel(element) ? [_theme[type] doubleValue] : [[self read:@"h" of:element] doubleValue] / 1.2;
	if ([key isEqual:@"color"]) {
		if (AGAIsLabel(element)) return [_theme[@"color"] unsignedIntValue];
		return [type isEqual:@"shape"] ? AGA_ORANGE : ([type isEqual:@"pen"] ? AGA_GREEN : AGA_TEXT);
	}
	return 0;
}

- (UIFont *)fontOf:(NSDictionary *)element size:(CGFloat)size {
	NSString *family = element[@"family"];
	UIFont *font = nil;
	if (family) font = [UIFont fontWithDescriptor:[UIFontDescriptor fontDescriptorWithFontAttributes:@{UIFontDescriptorFamilyAttribute: family, UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(UIFontWeightSemibold)}}] size:size];
	return font ?: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
}

- (CGAffineTransform)transformOf:(NSDictionary *)element {
	double z = MIN(700, [self value:@"z" of:element]), scale = [self value:@"scale" of:element] / 100 * 800 / (800 - z);
	CGAffineTransform turn = CGAffineTransformMakeRotation([self value:@"rot" of:element] * M_PI / 180);
	turn = CGAffineTransformScale(turn, scale, scale);
	return CGAffineTransformConcat(CGAffineTransformMake(1, 0, tan([self value:@"skewX" of:element] * M_PI / 180), 1, 0, 0), turn);
}

- (CGFloat)extraOf:(NSDictionary *)element {
	CGFloat extra = 0;
	if (![element[@"strokeInner"] boolValue]) extra = MAX(extra, [self value:@"strokeWidth" of:element]);
	if (![element[@"borderInner"] boolValue]) extra = MAX(extra, [self value:@"borderWidth" of:element]);
	extra = MAX(extra, [self value:@"outlineWidth" of:element] * 3);
	if ([[self read:@"bg" of:element] boolValue]) extra = MAX(extra, fabs([self value:@"padding" of:element]) + MAX(fabs([self value:@"bgX" of:element]), fabs([self value:@"bgY" of:element])));
	NSArray *pictures = AGAPictureEffects(AGAShownEffects(element));
	if (pictures.count) extra += AGAEffectReach(pictures, [self frameOf:element].size) + 2;
	return ceil(extra);
}

- (NSDictionary *)styleOf:(NSDictionary *)element {
	return @{NSFontAttributeName: [self fontOf:element size:[self value:@"font" of:element]], NSForegroundColorAttributeName: AGAColor([self value:@"color" of:element])};
}

// where a corner of the element ends up once it is rotated
- (CGPoint)corner:(CGPoint)point of:(NSDictionary *)element {
	CGRect frame = [self frameOf:element];
	CGPoint middle = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
	CGPoint turned = CGPointApplyAffineTransform(CGPointMake(point.x - middle.x, point.y - middle.y), [self transformOf:element]);
	return CGPointMake(middle.x + turned.x, middle.y + turned.y);
}

// the X sits on the top left corner of the selection box and leaves the canvas with it,
// like the resize handle
- (CGPoint)deletePoint {
	CGRect frame = CGRectInset([self frameOf:_selected], -4, -4);
	return [self corner:frame.origin of:_selected];
}

- (void)save {
	[self linkMasks];
	AGAGroupsNormalize(_elements, _groups);
	[self record];
	[self publish];
}

- (void)publish {
	_theme[@"elements"] = _elements;
	if (self.changed) self.changed([self storedTheme]);
	[self setNeedsDisplay];
	if (self.saved) self.saved();
	if (self.edited) self.edited();
}

- (NSDictionary *)snapshot {
	NSMutableDictionary *theme = [_theme mutableCopy];
	[theme removeObjectsForKeys:@[@"elements", @"groups"]];
	return @{@"theme": AGADeepCopy(theme), @"elements": AGADeepCopy(_elements), @"groups": AGADeepCopy(_groups)};
}

- (void)startHistory {
	_history = [NSMutableArray arrayWithObject:[self snapshot]];
	_at = 0;
}

- (void)record {
	if (!_history) return;
	NSDictionary *state = [self snapshot];
	if ([state isEqual:_history[_at]]) return;
	CFTimeInterval now = CACurrentMediaTime();
	// saves in quick succession (a colour being dragged) are one step
	BOOL stream = _at > 0 && _at + 1 == _history.count && now - _savedAt < 0.3 && [state[@"elements"] count] == [_history[_at][@"elements"] count];
	_savedAt = now;
	if (stream) {
		_history[_at] = state;
		return;
	}
	[_history removeObjectsInRange:NSMakeRange(_at + 1, _history.count - _at - 1)];
	[_history addObject:state];
	if (_history.count > 50) [_history removeObjectAtIndex:0];
	_at = _history.count - 1;
}

- (BOOL)canUndo { return _at > 0; }
- (BOOL)canRedo { return _at + 1 < _history.count; }

- (void)undo {
	[self endTyping];
	[self finishPath];
	if (!self.canUndo) return;
	_at--;
	[self restore];
}

- (void)redo {
	[self endTyping];
	[self finishPath];
	if (!self.canRedo) return;
	_at++;
	[self restore];
}

- (void)restore {
	[self pause];
	[self clearAnimations];
	self.linking = nil;
	NSDictionary *state = _history[_at];
	NSUInteger index = _selected ? [_elements indexOfObjectIdenticalTo:_selected] : NSNotFound;
	NSString *type = _selected[@"type"];
	// unchanged layers keep their object, and with it their view and video player
	NSMutableArray *pool = [_elements mutableCopy];
	[_elements removeAllObjects];
	for (NSDictionary *saved in state[@"elements"]) {
		NSUInteger same = [pool indexOfObject:saved];
		[_elements addObject:same == NSNotFound ? [saved mutableCopy] : pool[same]];
		if (same != NSNotFound) [pool removeObjectAtIndex:same];
	}
	[_groups removeAllObjects];
	for (NSDictionary *group in state[@"groups"]) [_groups addObject:[group mutableCopy]];
	[_theme setDictionary:state[@"theme"]];
	_selected = index < _elements.count && [_elements[index][@"type"] isEqual:type] ? _elements[index] : nil;
	_anchor = -1;
	_savedAt = 0;
	// before publishing, the theme is stored relative to this size
	self.bounds = (CGRect){CGPointZero, AGACanvasSize(_theme, UIScreen.mainScreen.bounds.size)};
	[self publish];
}

#pragma mark - Linking

- (void)setLinking:(NSMutableDictionary *)linking {
	_linking = linking;
	if (self.linkingChanged) self.linkingChanged();
}

- (NSDictionary *)parentOf:(NSDictionary *)element {
	if (!element[@"parentID"]) return nil;
	for (NSDictionary *other in _elements) {
		if (other != element && [other[@"uid"] isEqual:element[@"parentID"]]) return other;
	}
	return nil;
}

- (BOOL)linkTo:(NSMutableDictionary *)parent {
	NSMutableDictionary *child = _linking;
	if (!child || !parent || [_elements indexOfObjectIdenticalTo:child] == NSNotFound) return NO;
	if ([child[@"type"] isEqual:@"audio"] || [parent[@"type"] isEqual:@"audio"]) return NO;
	// no loops: the new parent must not follow the child already
	NSDictionary *above = parent;
	for (NSUInteger i = 0; above && i <= _elements.count; i++, above = [self parentOf:above]) {
		if (above == child) return NO;
	}
	if (!parent[@"uid"]) parent[@"uid"] = NSUUID.UUID.UUIDString;
	child[@"parentID"] = parent[@"uid"];
	self.linking = nil;
	_selected = child;
	[self save];
	return YES;
}

- (void)unlink:(NSMutableDictionary *)element {
	[element removeObjectForKey:@"parentID"];
	[self save];
}

// moving a layer by hand takes its linked layers along, keyframes and all.
// A keyframed move needs none of this, inheritedBy: hands that on
- (void)carry:(NSDictionary *)parent key:(NSString *)key by:(double)delta depth:(NSUInteger)depth {
	if (!delta || !parent[@"uid"] || depth > _elements.count) return;
	for (NSMutableDictionary *child in _elements) {
		if ([self parentOf:child] != parent || [_mates indexOfObjectIdenticalTo:child] != NSNotFound) continue;
		NSDictionary *effect = AGAEffectNamed(AGAShownEffects(child), @"Parenting Helper");
		if (effect && !AGAEffectValue(effect, @"move")) continue;
		child[key] = @([child[key] doubleValue] + delta);
		if ([child[@"keys"][key] count]) {
			NSMutableArray *track = [NSMutableArray array];
			for (NSArray *frame in child[@"keys"][key]) {
				NSMutableArray *moved = [frame mutableCopy];
				moved[1] = @([frame[1] doubleValue] + delta);
				[track addObject:[moved copy]];
			}
			NSMutableDictionary *keys = [child[@"keys"] mutableCopy];
			keys[key] = [track copy];
			child[@"keys"] = [keys copy];
		}
		[self carry:child key:key by:delta depth:depth + 1];
	}
}

// the current theme, still in points
- (NSDictionary *)pointTheme {
	NSMutableDictionary *copy = [_theme mutableCopy];
	copy[@"elements"] = [[NSArray alloc] initWithArray:_elements copyItems:YES];
	// themes without groups stay as they were
	copy[@"groups"] = _groups.count ? [[NSArray alloc] initWithArray:_groups copyItems:YES] : nil;
	return copy;
}

- (NSDictionary *)storedTheme {
	return AGAStoreTheme([self pointTheme], self.bounds.size);
}

- (void)adaptFrom:(CGSize)from to:(CGSize)to {
	NSDictionary *laid = AGALoadTheme(AGAStoreTheme([self pointTheme], from), to);
	// the same objects, so the selection and the views stay theirs
	[_elements enumerateObjectsUsingBlock:^(NSMutableDictionary *element, NSUInteger i, BOOL *stop) {
		[element setDictionary:laid[@"elements"][i]];
	}];
	for (NSString *key in @[@"time", @"date"]) _theme[key] = laid[key];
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
	// the box follows a script's font size, unless the script sizes the box itself
	if (live[@"font"] && !live[@"w"] && !live[@"h"] && [element[@"type"] isEqual:@"text"]) {
		double base = [element[@"font"] doubleValue] ?: frame.size.height / 1.2;
		CGFloat ratio = [live[@"font"] doubleValue] / MAX(base, 0.1);
		frame.size = CGSizeMake(frame.size.width * ratio, frame.size.height * ratio);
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
		return CGRectMake(CGRectGetMidX(self.bounds) + [[self read:@"x" of:element] doubleValue] - size.width / 2, [[self read:@"y" of:element] doubleValue], size.width, size.height);
	}
	return CGRectMake(CGRectGetMidX(self.bounds) + [[self read:@"x" of:element] doubleValue], [[self read:@"y" of:element] doubleValue], [[self read:@"w" of:element] doubleValue], [[self read:@"h" of:element] doubleValue]);
}

- (void)setFrame:(CGRect)frame of:(NSMutableDictionary *)element {
	// a text's box and font are set apart: before its height first changes, it keeps the size it had
	if ([element[@"type"] isEqual:@"text"] && !element[@"font"]) {
		double old = [[self read:@"h" of:element] doubleValue];
		if (old != frame.size.height) element[@"font"] = @((old > 0 ? old : frame.size.height) / 1.2);
	}
	[self set:@"x" value:@((AGAIsLabel(element) ? CGRectGetMidX(frame) : frame.origin.x) - CGRectGetMidX(self.bounds)) of:element];
	[self set:@"y" value:@(frame.origin.y) of:element];
	[self set:@"w" value:@(frame.size.width) of:element];
	[self set:@"h" value:@(frame.size.height) of:element];
}

- (void)add:(NSString *)type frame:(CGRect)frame extra:(NSDictionary *)extra {
	NSMutableDictionary *element = [NSMutableDictionary dictionaryWithDictionary:extra ?: @{}];
	element[@"type"] = type;
	[self setFrame:frame of:element];
	if (_time > 0) element[@"start"] = @(_time);
	// new elements last 5 seconds, a video keeps its own length
	if (![element[@"kind"] isEqual:@"video"]) element[@"duration"] = @5;
	[_elements addObject:element];
	_selected = element;
	[self save];
}

- (void)addPictures:(NSArray<NSDictionary *> *)pictures group:(NSString *)name {
	NSString *uid = NSUUID.UUID.UUIDString;
	[_groups addObject:[@{@"uid": uid, @"name": name.length ? name : @"PSD"} mutableCopy]];
	for (NSDictionary *picture in pictures) {
		NSMutableDictionary *element = [picture mutableCopy];
		[element removeObjectForKey:@"frame"];
		element[@"type"] = @"picture";
		element[@"group"] = uid;
		[self setFrame:[picture[@"frame"] CGRectValue] of:element];
		if (_time > 0) element[@"start"] = @(_time);
		element[@"duration"] = @5;
		[_elements addObject:element];
	}
	_selected = _elements.lastObject;
	[self save];
}

- (void)setNeedsDisplay {
	[super setNeedsDisplay];
	[_overlay setNeedsDisplay];
	[self setNeedsLayout];
}

// keeps one view per element, in the same order as the elements
- (void)setHandleScale:(CGFloat)handleScale {
	_handleScale = handleScale;
	[self setNeedsLayout];
}

// the overlay only draws editing marks, the AOD goes without it and its backing store
- (void)setOnAOD:(BOOL)onAOD {
	_onAOD = onAOD;
	if (!onAOD) return;
	[_overlay removeFromSuperview];
	_overlay = nil;
}

- (BOOL)clipsElements {
	return _content.clipsToBounds;
}

- (void)setDrift:(CGPoint)drift {
	_drift = drift;
	[self setNeedsLayout];
}

- (void)setClipsElements:(BOOL)clips {
	_content.clipsToBounds = clips;
}

// the overlay is bigger than the canvas, so the selection box isn't cut at the edges
- (void)layoutOverlay {
	CGFloat k = MAX(1, _handleScale), margin = 150 * k;
	// zoomed out it needs fewer pixels, which keeps the bigger layer cheap
	_overlay.contentScaleFactor = UIScreen.mainScreen.scale / k;
	// a negative bounds origin keeps drawing in canvas points
	_overlay.bounds = CGRectInset(self.bounds, -margin, -margin);
	_overlay.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	[_overlay setNeedsDisplay];
}

// lets the resize handle and the X be grabbed when they sit outside the canvas
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
	if (_reachesOutside || [super pointInside:point withEvent:event]) return YES;
	if (!_selected || [_selected[@"type"] isEqual:@"audio"] || [self flag:@"locked" of:_selected]) return NO;
	CGPoint cross = [self deletePoint];
	if (hypot(point.x - cross.x, point.y - cross.y) < 22 * MAX(1, _handleScale)) return YES;
	// the clock and date have no resize handle
	if (AGAIsLabel(_selected)) return NO;
	CGRect frame = [self frameOf:_selected];
	CGPoint end = [self corner:CGPointMake(CGRectGetMaxX(frame), CGRectGetMaxY(frame)) of:_selected];
	return hypot(point.x - end.x, point.y - end.y) < 30 * MAX(1, _handleScale);
}

#pragma mark - Typing in place

- (BOOL)typing {
	return _typer != nil;
}

- (void)startTyping {
	_typing = _selected;
	_typedBefore = [[self read:@"text" of:_typing] copy] ?: @"";
	UITextView *text = [[UITextView alloc] initWithFrame:CGRectZero];
	CGFloat size = [[self read:@"font" of:_typing] doubleValue] ?: [self frameOf:_typing].size.height / 1.2;
	text.font = [self fontOf:_typing size:size];
	text.textColor = AGAColor([self value:@"color" of:_typing]);
	text.backgroundColor = UIColor.clearColor;
	text.textContainerInset = UIEdgeInsetsZero;
	text.textContainer.lineFragmentPadding = 0;
	text.scrollEnabled = NO;
	text.clipsToBounds = NO;
	text.keyboardAppearance = UIKeyboardAppearanceDark;
	text.layer.borderColor = UIColor.systemBlueColor.CGColor;
	text.layer.borderWidth = MAX(1, _handleScale);
	text.text = _typedBefore;
	text.delegate = self;
	// Return makes a new line, so Done sits on the keyboard
	UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
	__weak __typeof__(self) weakSelf = self;
	UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
	UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone primaryAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf endTyping]; }]];
	bar.items = @[space, done];
	text.inputAccessoryView = bar;
	_typer = text;
	_overlay.hidden = YES;
	[self addSubview:text];
	[self setNeedsLayout];
	[text becomeFirstResponder];
	[text selectAll:nil];
	if (self.typingChanged) self.typingChanged();
}

// over the element, with its turn and scale, taller when the text needs it
- (void)placeTyper {
	if (!_typer) return;
	AGAElementView *view = [_views objectForKey:_typing];
	if (!view) return;
	CGSize size = [self frameOf:_typing].size;
	CGFloat tall = MAX(size.height, [_typer sizeThatFits:CGSizeMake(size.width, CGFLOAT_MAX)].height);
	view.alpha = 0;
	_typer.transform = CGAffineTransformIdentity;
	_typer.bounds = CGRectMake(0, 0, size.width, tall);
	CGPoint down = CGPointApplyAffineTransform(CGPointMake(0, (tall - size.height) / 2), view.transform);
	_typer.center = CGPointMake(view.center.x + down.x, view.center.y + down.y);
	_typer.transform = view.transform;
	[self bringSubviewToFront:_typer];
}

- (void)textViewDidChange:(UITextView *)text {
	[self set:@"text" value:[text.text copy] of:_typing];
	[self setNeedsLayout];
	[self setNeedsDisplay];
}

- (void)textViewDidEndEditing:(UITextView *)text {
	[self endTyping];
}

- (void)endTyping {
	UITextView *text = _typer;
	if (!text) return;
	_typer = nil;
	text.delegate = nil;
	// an empty text could not be found again, so the old one stays
	if (![text.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) [self set:@"text" value:_typedBefore of:_typing];
	BOOL changed = ![text.text isEqualToString:_typedBefore];
	[text resignFirstResponder];
	[text removeFromSuperview];
	_typing = nil;
	_overlay.hidden = NO;
	[self setNeedsLayout];
	[self setNeedsDisplay];
	if (changed) [self save];
	if (self.typingChanged) self.typingChanged();
	if (self.edited) self.edited();
}

- (void)layoutSubviews {
	[super layoutSubviews];
	// the panel's animation can flush this layout, elements must not glide along
	[UIView performWithoutAnimation:^{
		[self arrangeElements];
		[self placeTyper];
	}];
}

- (void)arrangeElements {
	AGA_PROFILE(AGAProfLayout);
	[self layoutOverlay];
	_content.frame = self.bounds;
	NSHashTable *live = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
	NSUInteger index = 0;
	for (NSMutableDictionary *element in _elements) {
		[live addObject:element];
		AGAElementView *view = [_views objectForKey:element];
		if (!view) {
			view = [[AGAElementView alloc] initWithFrame:CGRectZero];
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
		if (index >= _content.subviews.count || _content.subviews[index] != view) [_content insertSubview:view atIndex:index];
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
	[self updatePump];
}

// creates the player for a video or GIF, once
- (void)place:(NSDictionary *)element in:(AGAElementView *)view {
	if (!element[@"media"]) return;
	NSString *path = [AGA_MEDIA_DIR stringByAppendingPathComponent:element[@"media"]];
	if (![NSFileManager.defaultManager fileExistsAtPath:path]) {
		AGAError(@"media file missing: %@", path);
		return;
	}
	view.media = [@[@"video", @"audio"] containsObject:element[@"kind"] ?: @""] ? [[AGAVideoView alloc] initWithPath:path] : [[UIImageView alloc] initWithImage:AGAGif(path)];
	if ([view.media isKindOfClass:AGAVideoView.class]) ((AGAVideoView *)view.media).player.muted = !_sound;
	if ([view.media isKindOfClass:UIImageView.class]) view.animation = ((UIImageView *)view.media).image;
	[view.frameBox addSubview:view.media];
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
		for (NSDictionary *element in _elements) video |= [@[@"video", @"audio"] containsObject:element[@"kind"] ?: @""];
		if (!video) return;
	}
	_sound = sound;
	if (!sound) {
		for (AVQueuePlayer *player in [self players]) player.muted = YES;
		agaAudio(NO, nil);
		return;
	}
	// unmuted only once the session is ready, or it could cut off other apps' music
	__weak __typeof__(self) weakSelf = self;
	agaAudio(YES, ^{
		__typeof__(self) strongSelf = weakSelf;
		if (!strongSelf || !strongSelf->_sound) return;
		for (AVQueuePlayer *player in [strongSelf players]) player.muted = NO;
	});
}

- (void)resumeMedia {
	_stopped = NO;
	self.sound = YES;
	// layout gives each paused player its rate back, hidden and speed included
	if ([self timed]) [self play];
	[self setNeedsDisplay];
}
- (void)stopMedia {
	_stopped = YES;
	[_pump invalidate];
	_pump = nil;
	[self pause];
	for (AVQueuePlayer *player in [self players]) [player pause];
	self.sound = NO;
}

- (void)dealloc {
	if (_sound) agaAudio(NO, nil);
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
	view.spill = [self extraOf:element];
	spill += view.spill;
	view.transform = CGAffineTransformIdentity;
	view.bounds = CGRectMake(0, 0, frame.size.width + spill * 2, frame.size.height + spill * 2);
	CGPoint drift = CGRectContainsRect(frame, self.bounds) ? CGPointZero : _drift;
	AGAMotion motion = [self motionOf:element];
	double fade = 1;
	CGAffineTransform inherited = [self inheritedBy:element fade:&fade seen:[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality]];
	CGPoint middle = CGPointApplyAffineTransform(CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)), inherited);
	middle.x += drift.x;
	middle.y += drift.y;
	// position is in the centre, the view only takes the turn and the size
	inherited.tx = inherited.ty = 0;
	// all the way off the canvas and no further
	CGFloat halfWide = view.bounds.size.width / 2, halfTall = view.bounds.size.height / 2;
	middle.x += motion.slide.x * (motion.slide.x < 0 ? middle.x + halfWide : self.bounds.size.width - middle.x + halfWide);
	middle.y += motion.slide.y * (motion.slide.y < 0 ? middle.y + halfTall : self.bounds.size.height - middle.y + halfTall);
	view.center = middle;
	view.transform = CGAffineTransformConcat(CGAffineTransformScale([self transformOf:element], MAX(0.001, motion.scale), MAX(0.001, motion.scale)), inherited);
	// a matte only lends its shape: invisible, but still selectable and movable
	view.alpha = [self isMatte:element] ? 0 : [self value:@"alpha" of:element] / 100 * motion.alpha * fade;
	view.hidden = [self flag:@"hidden" of:element] || ![self onAir:element];
	view.layer.compositingFilter = element[@"blend"];
	CGFloat radius = [element[@"type"] isEqual:@"picture"] ? [self value:@"radius" of:element] : 0;
	view.layer.cornerRadius = spill > 0 ? 0 : radius;
	[view fit];
	view.frameBox.layer.cornerRadius = radius;
	view.media.frame = [self contentOf:element in:view.frameBox.bounds];
	[self cut:view.stage with:motion];
}

#pragma mark - Parenting Helper

// how far a property is from where it starts: its first keyframe, or the set value
- (double)change:(NSString *)key of:(NSDictionary *)element {
	id rest = [element[@"keys"][key] firstObject][1] ?: element[key];
	id now = [self read:key of:element];
	return rest && now ? [now doubleValue] - [rest doubleValue] : 0;
}

// what the element takes over from its parent: a transform of canvas points and an
// opacity share. "seen" stops two layers that name each other
- (CGAffineTransform)inheritedBy:(NSDictionary *)element fade:(double *)fade seen:(NSHashTable *)seen {
	NSDictionary *effect = AGAEffectNamed(AGAShownEffects(element), @"Parenting Helper");
	NSDictionary *parent = [self parentOf:element];
	NSUInteger index = [_elements indexOfObjectIdenticalTo:(NSMutableDictionary *)element];
	if ((!effect && !parent) || index == NSNotFound) return CGAffineTransformIdentity;
	[seen addObject:element];
	if (!parent) {
		// without a link the effect takes a neighbour, elements run back to front
		NSInteger at = (NSInteger)index + (AGAEffectValue(effect, @"parent") == 0 ? -1 : 1);
		if (at >= 0 && at < (NSInteger)_elements.count) parent = _elements[at];
	}
	if (!parent || [seen containsObject:parent]) return CGAffineTransformIdentity;
	// a plain link has the effect's defaults: position, rotation and scale
	if (!effect) effect = @{@"name": @"Parenting Helper"};

	CGRect frame = [self frameOf:parent];
	CGPoint shift = CGPointMake([self change:@"x" of:parent], [self change:@"y" of:parent]);
	// x and y of the clock and date already name their middle
	if (!AGAIsLabel(parent)) {
		shift.x += [self change:@"w" of:parent] / 2;
		shift.y += [self change:@"h" of:parent] / 2;
	}
	CGPoint pivot = CGPointMake(CGRectGetMidX(frame) - shift.x, CGRectGetMidY(frame) - shift.y);
	double turn = AGAEffectValue(effect, @"spin") ? [self change:@"rot" of:parent] * M_PI / 180 : 0;
	double grow = 1;
	if (AGAEffectValue(effect, @"grow")) {
		double now = [self value:@"scale" of:parent], rest = now - [self change:@"scale" of:parent];
		if (rest > 0) grow = MAX(0.001, now / rest);
	}
	if (!AGAEffectValue(effect, @"move")) shift = CGPointZero;
	if (AGAEffectValue(effect, @"fade")) *fade *= [self value:@"alpha" of:parent] / 100;

	CGAffineTransform own = CGAffineTransformMakeTranslation(-pivot.x, -pivot.y);
	own = CGAffineTransformConcat(own, CGAffineTransformMakeScale(grow, grow));
	own = CGAffineTransformConcat(own, CGAffineTransformMakeRotation(turn));
	own = CGAffineTransformConcat(own, CGAffineTransformMakeTranslation(pivot.x + shift.x, pivot.y + shift.y));
	// the parent may have a parent of its own
	return CGAffineTransformConcat(own, [self inheritedBy:parent fade:fade seen:seen]);
}

#pragma mark - Effects over time

- (AGAMotion)motionOf:(NSDictionary *)element {
	NSArray *effects = AGAShownEffects(element);
	double since = 0, left = 0;
	if (AGAHasTimedEffect(effects)) [self clip:element since:&since left:&left];
	else effects = @[];
	return AGAMotionFor(effects, since, left);
}

// how far into its clip the playhead is, and how much is left of it
- (void)clip:(NSDictionary *)element since:(double *)since left:(double *)left {
	double start = [element[@"start"] doubleValue], duration = [element[@"duration"] doubleValue];
	double end = duration > 0 ? start + duration : self.length;
	// keyframes mark where the element's animation begins and ends, effects keep inside them
	double first = INFINITY, last = -INFINITY;
	for (NSArray<NSArray *> *track in [element[@"keys"] allValues]) {
		if (!track.count) continue;
		first = MIN(first, [track.firstObject[0] doubleValue]);
		last = MAX(last, [track.lastObject[0] doubleValue]);
	}
	// a single keyframe spans no time, the clip stays in charge then
	if (last > first && MIN(end, last) > MAX(start, first)) {
		start = MAX(start, first);
		end = MIN(end, last);
	}
	double time = [self timeOf:element];
	*since = time - start;
	*left = end - time;
}

// Wipe and Iris show only part of the element
- (void)cut:(UIView *)stage with:(AGAMotion)motion {
	BOOL wiped = NO;
	for (int i = 0; i < 4; i++) wiped |= motion.wipe[i] < 1;
	if (!wiped && motion.iris >= 1) {
		stage.layer.mask = nil;
		return;
	}
	CGFloat w = stage.bounds.size.width, h = stage.bounds.size.height;
	// from the left, right, top and bottom
	CGFloat x = w * (1 - motion.wipe[1]), y = h * (1 - motion.wipe[3]);
	CGRect shown = CGRectMake(x, y, MAX(0, w * motion.wipe[0] - x), MAX(0, h * motion.wipe[2] - y));
	UIBezierPath *path = [UIBezierPath bezierPathWithRect:shown];
	CAShapeLayer *mask = [stage.layer.mask isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)stage.layer.mask : [CAShapeLayer layer];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	if (motion.iris < 1) {
		CGFloat radius = motion.iris * hypot(w, h) / 2;
		path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(w / 2 - radius, h / 2 - radius, radius * 2, radius * 2)];
		// together with a wipe, only where both allow
		if (wiped) {
			CALayer *box = [CALayer layer];
			box.frame = shown;
			box.backgroundColor = UIColor.blackColor.CGColor;
			mask.mask = box;
		} else {
			mask.mask = nil;
		}
	} else {
		mask.mask = nil;
	}
	mask.frame = stage.bounds;
	mask.path = path.CGPath;
	stage.layer.mask = mask;
	[CATransaction commit];
}

#pragma mark - Effects on video and GIF

- (BOOL)renders:(AGAElementView *)view {
	return view.media && ![view.element[@"kind"] isEqual:@"audio"] && AGAPictureEffects(AGAShownEffects(view.element)).count;
}

// runs only while some layer needs it, a still picture lets the display idle
- (void)updatePump {
	BOOL needed = NO;
	for (AGAElementView *view in _views.objectEnumerator) {
		if ([self renders:view]) {
			needed = YES;
			// a new setting shows at once, not at the next frame
			if (view.pumped && !view.hidden && ![[self lookOf:view] isEqual:view.pumped]) [self render:view];
		} else if (view.processed.image) {
			view.processed.image = nil;
			view.processed.hidden = YES;
			view.frameBox.hidden = NO;
			view.frameImage = view.underImage = nil;
			view.pumped = nil;
			[view.content setNeedsDisplay];
		}
	}
	if (needed && self.window && !_stopped) {
		if (_pump) return;
		_pump = [CADisplayLink displayLinkWithTarget:self selector:@selector(pump:)];
		_pump.preferredFramesPerSecond = 20;
		[_pump addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	} else {
		[_pump invalidate];
		_pump = nil;
	}
}

- (void)pump:(CADisplayLink *)link {
	if (self.hidden) return;
	for (AGAElementView *view in _views.objectEnumerator) {
		if (!view.hidden && [self renders:view]) [self render:view];
	}
}

// reads the newest frame of a video or GIF, YES when it is another one than before
- (BOOL)readFrame:(AGAElementView *)view {
	if ([view.media isKindOfClass:AGAVideoView.class]) {
		AGAVideoView *video = (AGAVideoView *)view.media;
		AVPlayerItem *item = video.player.currentItem;
		if (!item) return NO;
		AVPlayerItemVideoOutput *output = nil;
		for (AVPlayerItemOutput *other in item.outputs) {
			if ([other isKindOfClass:AVPlayerItemVideoOutput.class]) output = (AVPlayerItemVideoOutput *)other;
		}
		// the looper moves between items, each needs its own
		if (!output) {
			output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)}];
			[item addOutput:output];
		}
		CMTime now = item.currentTime;
		if (view.frameImage && ![output hasNewPixelBufferForItemTime:now]) return NO;
		CVPixelBufferRef buffer = [output copyPixelBufferForItemTime:now itemTimeForDisplay:NULL];
		if (!buffer) return NO;
		CIImage *frame = [CIImage imageWithCVPixelBuffer:buffer];
		CVPixelBufferRelease(buffer);
		if (!video.upright) {
			AVAssetTrack *track = [item.asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
			CGAffineTransform turn = track ? track.preferredTransform : CGAffineTransformIdentity;
			video.upright = turn.b == 1 && turn.c == -1 ? kCGImagePropertyOrientationRight
				: turn.b == -1 && turn.c == 1 ? kCGImagePropertyOrientationLeft
				: turn.a == -1 && turn.d == -1 ? kCGImagePropertyOrientationDown : kCGImagePropertyOrientationUp;
		}
		view.frameImage = [frame imageByApplyingCGOrientation:video.upright];
		return YES;
	}
	UIImage *gif = view.animation;
	NSArray<UIImage *> *frames = gif.images ?: (gif ? @[gif] : @[]);
	if (!frames.count) return NO;
	double speed = [self value:@"speed" of:view.element] / 100;
	NSUInteger index = gif.duration > 0 ? (NSUInteger)(fmod((_onAOD ? CACurrentMediaTime() : MAX(0, _time - [view.element[@"start"] doubleValue])) * speed, gif.duration) / gif.duration * frames.count) : 0;
	index = MIN(index, frames.count - 1);
	if (view.frameImage && index == view.frameIndex) return NO;
	view.frameIndex = index;
	view.frameImage = [CIImage imageWithCGImage:frames[index].CGImage];
	return YES;
}

- (void)render:(AGAElementView *)view {
	AGA_PROFILE(AGAProfMedia);
	BOOL fresh = [self readFrame:view];
	CIImage *frame = view.frameImage;
	CGSize size = view.bounds.size;
	if (!frame || size.width < 1 || size.height < 1) return;
	NSArray *look = [self lookOf:view];
	BOOL changed = ![look isEqual:view.pumped];
	if (!fresh && !changed) return;
	view.pumped = look;
	NSDictionary *element = view.element;
	// pixels per point, capped to spare memory and battery
	CGFloat scale = MIN(UIScreen.mainScreen.scale, 900 / MAX(size.width, size.height));
	CGRect canvas = CGRectMake(0, 0, round(size.width * scale), round(size.height * scale));
	CGRect inner = CGRectInset((CGRect){CGPointZero, size}, view.spill, view.spill);
	if (changed || !view.underImage) {
		// the background, border and so on, which sit below the frames
		UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
		format.opaque = NO;
		format.scale = scale;
		format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
		UIImage *under = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
			[self drawPlain:element in:inner];
		}];
		view.underImage = under.CGImage ? [CIImage imageWithCGImage:under.CGImage] : nil;
	}
	// CoreImage counts upwards from the bottom
	CGRect (^pixels)(CGRect) = ^(CGRect r) {
		return CGRectMake(r.origin.x * scale, (size.height - CGRectGetMaxY(r)) * scale, r.size.width * scale, r.size.height * scale);
	};
	CGRect box = pixels(inner), place = pixels([self contentOf:element in:inner]), from = frame.extent;
	if (from.size.width < 1 || from.size.height < 1) return;
	CGAffineTransform fit = CGAffineTransformMakeTranslation(place.origin.x, place.origin.y);
	fit = CGAffineTransformScale(fit, place.size.width / from.size.width, place.size.height / from.size.height);
	fit = CGAffineTransformTranslate(fit, -from.origin.x, -from.origin.y);
	CIImage *picture = [[frame imageByApplyingTransform:fit] imageByCroppingToRect:box];
	CGFloat radius = MIN([self value:@"radius" of:element] * scale, MIN(box.size.width, box.size.height) / 2);
	if ([element[@"type"] isEqual:@"picture"] && radius > 0) {
		CIFilter *round = [CIFilter filterWithName:@"CIRoundedRectangleGenerator" withInputParameters:@{
			@"inputExtent": [CIVector vectorWithCGRect:box], @"inputRadius": @(radius), @"inputColor": CIColor.whiteColor}];
		if (round.outputImage) picture = [picture imageByApplyingFilter:@"CISourceInCompositing" withInputParameters:@{kCIInputBackgroundImageKey: round.outputImage}];
	}
	CIImage *below = view.underImage ?: [[CIImage imageWithColor:CIColor.clearColor] imageByCroppingToRect:canvas];
	CIImage *whole = [[picture imageByCompositingOverImage:below] imageByCroppingToRect:canvas];
	whole = AGAApplyEffects(whole, AGAShownEffects(element), box, scale, (uint32_t)[self value:@"color" of:element]);
	CGImageRef result = [AGARenderContext() createCGImage:whole fromRect:canvas];
	if (!result) return;
	BOOL first = !view.processed.image;
	view.processed.image = [UIImage imageWithCGImage:result scale:scale orientation:UIImageOrientationUp];
	CGImageRelease(result);
	if (first) {
		view.processed.hidden = NO;
		view.frameBox.hidden = YES;
		[view.content setNeedsDisplay];
	}
}

// everything that changes the pixels. position, rotation and opacity don't, the view handles those
- (NSArray *)lookOf:(AGAElementView *)view {
	NSDictionary *element = view.element;
	NSMutableDictionary *own = [NSMutableDictionary dictionaryWithDictionary:element];
	for (NSString *key in element[@"keys"]) own[key] = [self keyed:key of:element];
	NSDictionary *live = [_live objectForKey:element];
	if (live) [own addEntriesFromDictionary:live];
	[own removeObjectsForKeys:@[@"keys", @"x", @"y", @"z", @"rot", @"scale", @"skewX", @"alpha", @"hidden", @"locked", @"blend", @"start", @"duration"]];
	if (AGAIsLabel(element)) {
		own[@"shownText"] = [self textOf:element];
		own[@"themeColor"] = _theme[@"color"] ?: @0;
		own[@"themeFont"] = _theme[element[@"type"]] ?: @0;
	}
	return @[own, NSStringFromCGSize(view.bounds.size), @(view.spill)];
}

- (void)redraw:(AGAElementView *)view {
	NSArray *look = [self lookOf:view];
	if ([look isEqual:view.look]) return;
	view.look = look;
	[view.content setNeedsDisplay];
}

- (void)finish:(AGAElementView *)view maskedBy:(AGAElementView *)base {
	NSDictionary *element = view.element;
	// hiding a mask hides what it masks
	view.hidden = view.hidden || base.hidden;
	if ([view.media isKindOfClass:AGAVideoView.class]) {
		AVQueuePlayer *player = ((AGAVideoView *)view.media).player;
		NSArray *effects = AGAShownEffects(element);
		[((AGAVideoView *)view.media).sounds setEffects:effects];
		double share = 1;
		if (AGAHasTimedEffect(effects)) {
			double since, left;
			[self clip:element since:&since left:&left];
			share = AGACrossfadeFor(effects, since, left);
		}
		player.volume = [self value:@"volume" of:element] / 100 * share;
		// a blanked AOD hides the canvas, and redraws must not restart its videos
		// in the editor nothing runs until play is pressed, on the AOD only sound waits for it
		BOOL silent = view.hidden || self.hidden || (!_playing && (!_onAOD || [element[@"kind"] isEqual:@"audio"]));
		float rate = silent ? 0 : [self value:@"speed" of:element] / 100;
		if (player.rate != rate) player.rate = rate;
	} else if (view.media) {
		UIImageView *gif = (UIImageView *)view.media;
		double speed = [self value:@"speed" of:element] / 100;
		if (_onAOD) {
			gif.layer.speed = speed;
		} else {
			UIImage *frame = AGAGifFrame(view.animation, MAX(0, _time - [element[@"start"] doubleValue]) * speed);
			if (gif.image != frame) gif.image = frame;
		}
	}
	[self mask:view with:base];
	[self redraw:view];
}

// The mask is a second copy of the lower layer's outline, only its alpha counts.
// It lives inside the masked view, so its place is worked out in that view's space
- (void)mask:(AGAElementView *)view with:(AGAElementView *)base {
	if (!base) {
		view.maskView = nil;
		return;
	}
	if ([view.element[@"exclude"] boolValue]) {
		AGAHoleView *hole = [view.maskView isKindOfClass:AGAHoleView.class] ? (AGAHoleView *)view.maskView : [AGAHoleView new];
		hole.opaque = NO;
		hole.base = base;
		hole.owner = view;
		hole.frame = view.bounds;
		view.maskView = hole;
		NSArray *look = @[[self lookOf:base], NSStringFromCGPoint(CGPointMake(base.center.x - view.center.x, base.center.y - view.center.y)),
			NSStringFromCGAffineTransform(base.transform), NSStringFromCGAffineTransform(view.transform), NSStringFromCGRect(view.bounds)];
		if (![look isEqual:hole.look]) {
			hole.look = look;
			[hole setNeedsDisplay];
		}
		return;
	}
	AGAElementView *mask = [view.maskView isKindOfClass:AGAElementView.class] ? (AGAElementView *)view.maskView : nil;
	if (!mask) {
		mask = [[AGAElementView alloc] initWithFrame:CGRectZero];
		mask.canvas = self;
		mask.opaque = NO;
		mask.clipsToBounds = YES;
		view.maskView = mask;
	}
	mask.element = base.element;
	mask.spill = base.spill;
	// a video or GIF has nothing to draw, its whole box is the mask
	mask.silhouette = base.element[@"media"] != nil;
	mask.backgroundColor = UIColor.clearColor;
	mask.layer.cornerRadius = base.layer.cornerRadius;
	mask.frameBox.layer.cornerRadius = base.frameBox.layer.cornerRadius;
	// the mask's transitions count too
	AGAMotion motion = [self motionOf:base.element];
	mask.alpha = [self value:@"alpha" of:base.element] / 100 * motion.alpha;
	double turn = [self value:@"rot" of:view.element] * M_PI / 180;
	CGPoint offset = CGPointApplyAffineTransform(CGPointMake(base.center.x - view.center.x, base.center.y - view.center.y), CGAffineTransformMakeRotation(-turn));
	mask.transform = CGAffineTransformIdentity;
	mask.bounds = base.bounds;
	mask.center = CGPointMake(CGRectGetMidX(view.bounds) + offset.x, CGRectGetMidY(view.bounds) + offset.y);
	mask.transform = CGAffineTransformScale(CGAffineTransformMakeRotation([self value:@"rot" of:base.element] * M_PI / 180 - turn), MAX(0.001, motion.scale), MAX(0.001, motion.scale));
	[mask fit];
	[self cut:mask.stage with:motion];
	[self redraw:mask];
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
		if (element[@"uid"] && [other[@"parentID"] isEqual:element[@"uid"]]) [other removeObjectForKey:@"parentID"];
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
		if ([element[@"type"] isEqual:@"picture"] && element[@"media"]) {
			// videos and GIFs show their poster
			[[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:[self value:@"radius" of:element]] addClip];
			[[self posterOf:element width:bounds.size.width] drawInRect:[self contentOf:element in:bounds]];
		} else {
			[self drawElement:element in:bounds];
		}
		CGContextEndTransparencyLayer(graphics);
	}];
}

// the glyphs, shape or stroke itself. width above 0 draws only its outline
- (void)drawBody:(NSDictionary *)element in:(CGRect)bounds color:(UIColor *)color width:(CGFloat)width {
	NSString *type = element[@"type"];
	if (AGAIsLabel(element) || [type isEqual:@"text"]) {
		BOOL label = AGAIsLabel(element);
		NSString *text = label ? [self textOf:element] : [self read:@"text" of:element] ?: @"";
		CGFloat size = label ? [self value:@"font" of:element] : [[self read:@"font" of:element] doubleValue] ?: bounds.size.height / 1.2;
		NSString *overflow = label ? nil : element[@"overflow"];
		if ([overflow isEqual:@"shrink"]) {
			while (size > 4 && [text sizeWithAttributes:@{NSFontAttributeName: [self fontOf:element size:size]}].width > bounds.size.width) size -= 1;
		}
		NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
		if ([overflow isEqual:@"clip"] || [overflow isEqual:@"shrink"]) paragraph.lineBreakMode = NSLineBreakByClipping;
		if ([overflow isEqual:@"ellipsis"]) paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
		NSMutableDictionary *style = [@{NSFontAttributeName: [self fontOf:element size:size], NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: paragraph} mutableCopy];
		if (width > 0) {
			style[NSStrokeColorAttributeName] = color;
			style[NSStrokeWidthAttributeName] = @(width * 2 / MAX(size, 1) * 100);
		}
		if (label) [text drawAtPoint:bounds.origin withAttributes:style];
		else [text drawInRect:bounds withAttributes:style];
	} else if ([type isEqual:@"shape"]) {
		UIBezierPath *path = AGAShapePath([self read:@"shape" of:element], bounds, [self value:@"radius" of:element]);
		[color set];
		path.lineWidth = width * 2;
		path.lineJoinStyle = kCGLineJoinRound;
		if (width > 0) [path stroke];
		else [path fill];
	} else if ([type isEqual:@"picture"]) {
		if (element[@"media"] || width > 0 || !element[@"image"]) return;
		UIImage *image = [self imageFor:element[@"image"]];
		CGContextRef context = UIGraphicsGetCurrentContext();
		CGContextSaveGState(context);
		[[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:[self value:@"radius" of:element]] addClip];
		[image drawInRect:[self contentOf:element in:bounds]];
		CGContextRestoreGState(context);
	} else if ([type isEqual:@"pen"]) {
		CGFloat line = [self value:@"line" of:element];
		CGRect inner = CGRectInset(bounds, line, line);
		if ([element[@"vector"] boolValue]) [self stylePen:AGAVectorPath(element[@"points"], inner, [element[@"closed"] boolValue]) width:line + width * 2 color:color];
		else [self strokePoints:element[@"points"] in:inner width:line + width * 2 color:color];
	}
}

- (UIImage *)imageFor:(NSData *)data {
	if (!data) return nil;
	UIImage *image = [_images objectForKey:data];
	if (!image && (image = [UIImage imageWithData:data])) [_images setObject:image forKey:data];
	return image;
}

// a video's or GIF's poster with the picture effects, width is what it is shown at in points
- (UIImage *)posterOf:(NSDictionary *)element width:(CGFloat)width {
	UIImage *image = [self imageFor:element[@"image"]];
	NSArray *effects = AGAPictureEffects(AGAShownEffects(element));
	if (!image.CGImage || !effects.count) return image;
	CIImage *input = [CIImage imageWithCGImage:image.CGImage];
	return AGARendered(AGAApplyEffects(input, effects, input.extent, input.extent.size.width / MAX(1, width), (uint32_t)[self value:@"color" of:element]), image);
}

- (UIColor *)color:(NSString *)key of:(NSDictionary *)element fallback:(uint32_t)fallback {
	id value = [self read:key of:element];
	return AGAColor(value ? [value unsignedIntValue] : fallback);
}

- (void)drawBackground:(NSDictionary *)element in:(CGRect)bounds {
	CGFloat padding = [self value:@"padding" of:element] * ([element[@"bgInner"] boolValue] ? -1 : 1);
	CGRect box = CGRectOffset(CGRectInset(bounds, -padding, -padding), [self value:@"bgX" of:element], [self value:@"bgY" of:element]);
	UIRectCorner corners = element[@"bgCorners"] ? [element[@"bgCorners"] unsignedIntegerValue] : UIRectCornerAllCorners;
	CGFloat radius = [self value:@"bgRadius" of:element];
	[[self color:@"bgColor" of:element fallback:0x2c2c2e] setFill];
	[[UIBezierPath bezierPathWithRoundedRect:box byRoundingCorners:corners cornerRadii:CGSizeMake(radius, radius)] fill];
}

// the body with its fill: none, solid, gradient or media
- (void)drawFill:(NSDictionary *)element in:(CGRect)bounds {
	NSString *fill = element[@"fill"];
	if ([fill isEqual:@"none"]) return;
	CGContextRef context = UIGraphicsGetCurrentContext();
	UIColor *solid = AGAColor([self value:@"color" of:element]);
	// a plain opaque fill needs no offscreen layer
	double opacity = [self value:@"fillAlpha" of:element];
	if (opacity >= 100 && ![fill isEqual:@"gradient"] && ![fill isEqual:@"media"]) {
		[self drawBody:element in:bounds color:solid width:0];
		return;
	}
	CGContextSaveGState(context);
	CGContextSetAlpha(context, opacity / 100);
	CGContextBeginTransparencyLayer(context, NULL);
	[self drawBody:element in:bounds color:solid width:0];
	BOOL gradient = [fill isEqual:@"gradient"], media = [fill isEqual:@"media"] && element[@"fillImage"];
	if (gradient || media) {
		CGContextSetBlendMode(context, kCGBlendModeSourceIn);
		CGContextBeginTransparencyLayer(context, NULL);
		CGContextSetBlendMode(context, kCGBlendModeNormal);
		if (media) {
			[[self imageFor:element[@"fillImage"]] drawInRect:bounds];
		} else {
			NSArray *colors = element[@"grad"] ?: @[@0x007aff, @0xaf52de], *at = element[@"gradPoints"] ?: @[@0, @0, @1, @1];
			NSArray *stops = @[(id)AGAColor([colors[0] unsignedIntValue]).CGColor, (id)AGAColor([colors[1] unsignedIntValue]).CGColor];
			CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
			CGGradientRef shade = CGGradientCreateWithColors(space, (__bridge CFArrayRef)stops, NULL);
			CGPoint from = CGPointMake(bounds.origin.x + [at[0] doubleValue] * bounds.size.width, bounds.origin.y + [at[1] doubleValue] * bounds.size.height);
			CGPoint to = CGPointMake(bounds.origin.x + [at[2] doubleValue] * bounds.size.width, bounds.origin.y + [at[3] doubleValue] * bounds.size.height);
			CGContextDrawLinearGradient(context, shade, from, to, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
			CGGradientRelease(shade);
			CGColorSpaceRelease(space);
		}
		CGContextEndTransparencyLayer(context);
	}
	CGContextEndTransparencyLayer(context);
	CGContextRestoreGState(context);
}

- (UIImage *)blendPreviewOf:(NSDictionary *)element mode:(CGBlendMode)mode side:(CGFloat)side {
	[self layoutIfNeeded];
	AGAElementView *view = [_views objectForKey:element];
	CGRect area = CGRectInset(view.frame, -8, -8);
	CGFloat scale = side / MAX(1, MAX(area.size.width, area.size.height));
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *renderer) {
		CGContextRef context = renderer.CGContext;
		[[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:8] addClip];
		[UIColor.blackColor setFill];
		UIRectFill(CGRectMake(0, 0, side, side));
		CGContextTranslateCTM(context, side / 2, side / 2);
		CGContextScaleCTM(context, scale, scale);
		CGContextTranslateCTM(context, -CGRectGetMidX(area), -CGRectGetMidY(area));
		for (NSMutableDictionary *other in self.elements) {
			AGAElementView *layer = [self->_views objectForKey:other];
			BOOL chosen = other == element;
			if (!layer || (!chosen && layer.hidden)) continue;
			CGContextSaveGState(context);
			CGContextTranslateCTM(context, layer.center.x, layer.center.y);
			CGContextConcatCTM(context, layer.transform);
			CGContextTranslateCTM(context, -layer.bounds.size.width / 2, -layer.bounds.size.height / 2);
			CGContextSetAlpha(context, layer.alpha);
			if (chosen) CGContextSetBlendMode(context, mode);
			CGContextBeginTransparencyLayer(context, NULL);
			CGContextSetBlendMode(context, kCGBlendModeNormal);
			CGRect inner = CGRectInset(layer.bounds, layer.spill, layer.spill);
			// videos and GIFs show their poster
			if (layer.processed.image) [layer.processed.image drawInRect:layer.bounds];
			else if (other[@"media"] && other[@"image"]) [[self posterOf:other width:inner.size.width] drawInRect:inner];
			else [self drawElement:other in:inner];
			CGContextEndTransparencyLayer(context);
			CGContextRestoreGState(context);
			// only what is underneath changes how it blends
			if (chosen) break;
		}
	}];
}

- (UIImage *)letterOf:(NSDictionary *)element side:(CGFloat)side {
	NSMutableDictionary *letter = [element mutableCopy];
	// the values as they are at the playhead
	for (NSString *key in @[@"strokeWidth", @"borderWidth", @"outlineWidth", @"padding", @"bgX", @"bgY", @"bgRadius", @"fillAlpha"]) {
		if (element[key] || element[@"keys"][key]) letter[key] = @([self value:key of:element]);
	}
	letter[@"color"] = @([self value:@"color" of:element]);
	[letter removeObjectsForKeys:@[@"keys", @"overflow"]];
	letter[@"type"] = @"text";
	letter[@"text"] = @"A";
	letter[@"font"] = @(side * 0.7);
	CGSize size = [@"A" sizeWithAttributes:@{NSFontAttributeName: [self fontOf:letter size:side * 0.7]}];
	CGRect bounds = CGRectMake((side - ceil(size.width) - 2) / 2, (side - ceil(size.height)) / 2, ceil(size.width) + 2, ceil(size.height));
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[self drawElement:letter in:bounds];
	}];
}

- (void)drawElement:(NSDictionary *)element in:(CGRect)bounds {
	AGA_PROFILE(AGAProfDraw);
	NSArray *effects = AGAPictureEffects(AGAShownEffects(element));
	// videos and GIFs play in their own view, their frames get the effects there
	if (effects.count && !element[@"media"]) [self drawFiltered:element effects:effects in:bounds];
	else [self drawPlain:element in:bounds];
}

- (void)drawFiltered:(NSDictionary *)element effects:(NSArray<NSDictionary *> *)effects in:(CGRect)bounds {
	AGA_PROFILE(AGAProfEffects);
	CGFloat pad = [self extraOf:element] + ([element[@"type"] isEqual:@"pen"] ? [self value:@"line" of:element] : 0);
	CGRect area = CGRectInset(bounds, -pad, -pad);
	if (area.size.width < 1 || area.size.height < 1) return;
	UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
	format.opaque = NO;
	format.scale = MIN(UIScreen.mainScreen.scale, 2048 / MAX(area.size.width, area.size.height));
	format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
	UIImage *plain = [[[UIGraphicsImageRenderer alloc] initWithSize:area.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextTranslateCTM(context.CGContext, -area.origin.x, -area.origin.y);
		[self drawPlain:element in:bounds];
	}];
	if (!plain.CGImage) return;
	CGFloat scale = plain.scale;
	CGRect box = CGRectMake(pad * scale, pad * scale, bounds.size.width * scale, bounds.size.height * scale);
	CIImage *output = AGAApplyEffects([CIImage imageWithCGImage:plain.CGImage], effects, box, scale, (uint32_t)[self value:@"color" of:element]);
	[AGARendered(output, plain) drawInRect:area];
}

// the element itself, without effects
- (void)drawPlain:(NSDictionary *)element in:(CGRect)bounds {
	CGContextRef context = UIGraphicsGetCurrentContext();
	CGContextSaveGState(context);
	if ([[self read:@"bg" of:element] boolValue]) [self drawBackground:element in:bounds];
	CGFloat stroke = [self value:@"strokeWidth" of:element];
	BOOL inner = [element[@"strokeInner"] boolValue];
	UIColor *edge = [self color:@"strokeColor" of:element fallback:0xffffff];
	if (stroke > 0 && !inner) [self drawBody:element in:bounds color:edge width:stroke];
	// only an inner stroke has to be composited apart
	BOOL apart = stroke > 0 && inner;
	if (apart) CGContextBeginTransparencyLayer(context, NULL);
	[self drawFill:element in:bounds];
	if (stroke > 0 && inner) {
		CGContextSetBlendMode(context, kCGBlendModeSourceAtop);
		[self drawBody:element in:bounds color:edge width:stroke];
	}
	if (apart) CGContextEndTransparencyLayer(context);
	CGFloat border = [self value:@"borderWidth" of:element];
	if (border > 0) {
		CGFloat by = [element[@"borderInner"] boolValue] ? border / 2 : -border / 2;
		UIBezierPath *box = [UIBezierPath bezierPathWithRect:CGRectInset(bounds, by, by)];
		box.lineWidth = border;
		[[self color:@"borderColor" of:element fallback:0xffffff] setStroke];
		[box stroke];
	}
	CGFloat outline = [self value:@"outlineWidth" of:element];
	if (outline > 0) {
		CGFloat by = outline * ([element[@"outlineInner"] boolValue] ? 2 : -2);
		UIBezierPath *box = [UIBezierPath bezierPathWithRect:CGRectInset(bounds, by, by)];
		box.lineWidth = outline;
		[[self color:@"outlineColor" of:element fallback:0xffffff] setStroke];
		[box stroke];
	}
	CGContextRestoreGState(context);
}

- (void)drawOverlay {
	CGFloat k = MAX(1, _handleScale);
	if (_stroke.count > 1) {
		UIBezierPath *path = [UIBezierPath bezierPath];
		[path moveToPoint:_stroke.firstObject.CGPointValue];
		for (NSValue *value in _stroke) [path addLineToPoint:value.CGPointValue];
		[self stylePen:path width:5 color:AGAColor(AGA_GREEN)];
	}
	[self drawPath];
	if (_showsCursor) {
		UIBezierPath *arrow = AGAParsePath(AGADesignPaths()[@"cursor"]);
		CGAffineTransform place = CGAffineTransformMakeTranslation(_cursor.x, _cursor.y);
		[arrow applyTransform:CGAffineTransformTranslate(CGAffineTransformScale(place, 1.4 * k, 1.4 * k), -3, -3)];
		[UIColor.blackColor setFill];
		[arrow fill];
		arrow.lineWidth = 2 * k;
		[UIColor.whiteColor setStroke];
		[arrow stroke];
	}
	if (!_selected || [_selected[@"type"] isEqual:@"audio"]) return;
	CGRect frame = CGRectInset([self frameOf:_selected], -4, -4);
	UIBezierPath *outline = [UIBezierPath bezierPath];
	[outline moveToPoint:[self corner:frame.origin of:_selected]];
	[outline addLineToPoint:[self corner:CGPointMake(CGRectGetMaxX(frame), frame.origin.y) of:_selected]];
	[outline addLineToPoint:[self corner:CGPointMake(CGRectGetMaxX(frame), CGRectGetMaxY(frame)) of:_selected]];
	[outline addLineToPoint:[self corner:CGPointMake(frame.origin.x, CGRectGetMaxY(frame)) of:_selected]];
	[outline closePath];
	outline.lineWidth = 2 * k;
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
	UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(corner.x - 14 * k, corner.y - 14 * k, 28 * k, 28 * k)];
	[circle fill];
	circle.lineWidth = 1.5 * k;
	[circle stroke];
	UIBezierPath *cross = [UIBezierPath bezierPath];
	[cross moveToPoint:CGPointMake(corner.x - 5 * k, corner.y - 5 * k)];
	[cross addLineToPoint:CGPointMake(corner.x + 5 * k, corner.y + 5 * k)];
	[cross moveToPoint:CGPointMake(corner.x + 5 * k, corner.y - 5 * k)];
	[cross addLineToPoint:CGPointMake(corner.x - 5 * k, corner.y + 5 * k)];
	cross.lineWidth = 2.5 * k;
	cross.lineCapStyle = kCGLineCapRound;
	[AGAColor(AGA_TEXT) setStroke];
	[cross stroke];
	// the clock and date are sized from the panel
	if (AGAIsLabel(_selected)) return;
	CGPoint end = [self corner:CGPointMake(CGRectGetMaxX(frame), CGRectGetMaxY(frame)) of:_selected];
	[AGAColor(AGA_CLOCK) setFill];
	[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(end.x - 8 * k, end.y - 8 * k, 16 * k, 16 * k)] fill];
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
			if (hypot(x, y) > 14 && hypot(point.x - [a[0] doubleValue] - x, point.y - [a[1] doubleValue] - y) < 18 * MAX(1, _handleScale)) {
				*index = _anchor;
				*part = side;
				return YES;
			}
		}
	}
	for (NSUInteger i = 0; i < anchors.count; i++) {
		if (hypot(point.x - [anchors[i][0] doubleValue], point.y - [anchors[i][1] doubleValue]) >= 18 * MAX(1, _handleScale)) continue;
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
		if ([self flag:@"hidden" of:element] || [self flag:@"locked" of:element] || ![self onAir:element] || [@[@"audio", @"null"] containsObject:element[@"type"]]) continue;
		AGAElementView *view = [_views objectForKey:element];
		CGFloat grow = view ? MAX(0, view.spill - 24) - 8 : 0;
		if (!view || view.hidden || !CGRectContainsPoint(CGRectInset(view.bounds, grow, grow), [self convertPoint:point toView:view])) continue;
		NSDictionary *mask = [self maskOf:element];
		UIView *base = mask ? [_views objectForKey:mask] : nil;
		if (base && !CGRectContainsPoint(CGRectInset(base.bounds, -8, -8), [self convertPoint:point toView:base])) continue;
		return element;
	}
	return nil;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[NSNotificationCenter.defaultCenter postNotificationName:@"AGAStopMomentum" object:nil];
	// editing works on the real values, or a preview would end up saved
	[self clearAnimations];
	[self layoutIfNeeded];
	if (_typer) {
		// a tap outside the text finishes it, and does nothing else
		if (![touches.anyObject.view isDescendantOfView:_typer]) [self endTyping];
		_deleted = YES;
		_editing = _dragging = NO;
		return;
	}
	_start = [touches.anyObject locationInView:self];
	// picking what to link to: a layer links, an empty spot cancels
	if (_linking) {
		NSMutableDictionary *hit = [self elementAt:_start];
		if (hit) [self linkTo:hit];
		else self.linking = nil;
		_deleted = YES;
		_editing = _dragging = NO;
		return;
	}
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
	BOOL locked = [self flag:@"locked" of:_selected] || [_selected[@"type"] isEqual:@"audio"];
	CGPoint corner = _selected ? [self deletePoint] : CGPointZero;
	_deleted = _selected && !locked && hypot(_start.x - corner.x, _start.y - corner.y) < 22 * MAX(1, _handleScale);
	if (_deleted) {
		[self drop:_selected];
		_selected = nil;
		[self save];
		return;
	}
	// the second tap of a double tap on a selected text types into it
	if (touches.anyObject.tapCount == 2 && !locked && [_selected[@"type"] isEqual:@"text"]) {
		AGAElementView *view = [_views objectForKey:_selected];
		// some slack, the preview may move a bit after the first tap
		if (view && CGRectContainsPoint(CGRectInset(view.bounds, -30, -30), [self convertPoint:_start toView:view])) {
			_deleted = YES; // the rest of this touch is ignored
			[self startTyping];
			return;
		}
	}
	// the resize handle works with any tool
	CGRect selected = _selected ? [self frameOf:_selected] : CGRectNull;
	CGPoint end = _selected ? [self corner:CGPointMake(CGRectGetMaxX(selected), CGRectGetMaxY(selected)) of:_selected] : CGPointZero;
	_resizing = _selected && !locked && !AGAIsLabel(_selected) && hypot(_start.x - end.x, _start.y - end.y) < 30 * MAX(1, _handleScale);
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
			frame.size = CGSizeMake(MAX(1, frame.size.width + local.x), MAX(1, frame.size.height + local.y));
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
	_mates = nil;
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
	if (!_dragging && self.edited) self.edited();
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
	_mates = nil;
	_dragging = NO;
	_stroke = nil;
	if (_placing) {
		_placing = NO;
		[_path removeLastObject];
		if (self.pathChanged) self.pathChanged(_path.count);
	}
	[self setNeedsDisplay];
}

// Hold a layer for its menu
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
	// holding in the text field is for its own cursor
	if (_typer) return gesture.view != self;
	if (![gesture isKindOfClass:UILongPressGestureRecognizer.class]) return YES;
	// this touch is spoken for
	if (_deleted) return NO;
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
	if (self.wantsMenu) {
		_selected = element;
		[self setNeedsDisplay];
		self.wantsMenu(element, [press locationInView:self]);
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
	if ([type isEqual:@"audio"]) [keys addObjectsFromArray:@[@"speed", @"volume"]];
	// the rest belongs to what is actually drawn
	if ([type isEqual:@"audio"] || [type isEqual:@"null"]) return keys;
	[keys addObjectsFromArray:@[@"z", @"scale", @"skewX", @"borderWidth", @"borderColor", @"outlineWidth", @"outlineColor", @"bg", @"padding", @"bgX", @"bgY", @"bgRadius", @"bgColor"]];
	if (![type isEqual:@"picture"]) [keys addObjectsFromArray:@[@"strokeWidth", @"strokeColor", @"fillAlpha"]];
	return keys;
}

// an element's own name, or what kind of thing it is
- (NSString *)scriptNameOf:(NSDictionary *)element {
	if ([element[@"name"] isKindOfClass:NSString.class] && [element[@"name"] length]) return element[@"name"];
	if ([element[@"kind"] isEqual:@"video"]) return @"Video";
	if ([element[@"kind"] isEqual:@"gif"]) return @"GIF";
	if ([element[@"vector"] boolValue]) return @"Vector path";
	NSString *type = element[@"type"];
	if ([type isEqual:@"shape"]) return @{@"square": @"Square", @"circle": @"Circle", @"star": @"Star"}[element[@"shape"] ?: @""] ?: @"Rectangle";
	return @{@"time": @"Clock", @"date": @"Date", @"pen": @"Drawing", @"text": @"Text", @"picture": @"Photo", @"audio": @"Audio", @"null": @"Null"}[type ?: @""] ?: @"Layer";
}

- (NSDictionary *)scriptItemOf:(NSDictionary *)element script:(NSString *)script {
	NSUInteger own = [_elements indexOfObjectIdenticalTo:(NSMutableDictionary *)element];
	if (own == NSNotFound) return nil;
	NSMutableArray *described = [NSMutableArray array];
	for (NSDictionary *other in _elements) {
		NSDictionary *group = AGAGroupOf(_groups, other);
		[described addObject:@{@"name": [self scriptNameOf:other], @"type": other[@"type"] ?: @"",
			@"group": group ? @([_groups indexOfObjectIdenticalTo:(NSMutableDictionary *)group]) : @-1,
			@"properties": [self scriptPropertiesOf:other]}];
	}
	NSMutableDictionary *item = [@{@"name": _name ?: @"", @"data": @{@"script": [script copy] ?: @""}, @"elements": described,
		@"groups": [_groups valueForKey:@"name"] ?: @[], @"targets": [_elements copy], @"self": @(own)} mutableCopy];
	item[@"uid"] = element[@"uid"];
	return item;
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

- (void)animate:(NSArray<NSDictionary *> *)changes {
	CFTimeInterval now = CACurrentMediaTime();
	for (NSDictionary *change in changes) {
		NSDictionary *element = change[@"target"];
		// it may have been removed while the script was running
		if ([_elements indexOfObjectIdenticalTo:(NSMutableDictionary *)element] == NSNotFound) continue;
		NSMutableDictionary *running = [_animations objectForKey:element] ?: [NSMutableDictionary dictionary];
		NSMutableDictionary *entry = [change mutableCopy];
		[entry removeObjectForKey:@"target"];
		if (!entry[@"from"]) entry[@"from"] = [self currentValue:change[@"key"] of:element];
		entry[@"start"] = @(now);
		running[change[@"key"]] = entry;
		[_animations setObject:running forKey:element];
		if (![_live objectForKey:element]) [_live setObject:[NSMutableDictionary dictionary] forKey:element];
	}
	if (!_animations.count) return;
	// width and height set together have to be seen together
	for (NSDictionary *element in NSAllMapTableKeys(_animations)) {
		NSMutableSet *keys = [NSMutableSet set];
		for (NSDictionary *change in changes) {
			if (change[@"target"] == element) [keys addObject:change[@"key"]];
		}
		if (keys.count) [self supersede:keys of:element];
	}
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
	// a copy gets its own timeline row
	[copy removeObjectForKey:@"track"];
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
