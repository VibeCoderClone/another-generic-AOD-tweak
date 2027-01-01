#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSUserDefaults+Private.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <notify.h>
#import <mach/mach.h>
#import <ptrauth.h>
#import <CoreMotion/CoreMotion.h>
#import "Prefs/AGAHUD.h"
#import "Prefs/AGACanvas.h"
#import "Prefs/AGALog.h"
#import "Prefs/AGAScript.h"

static NSString * nsDomainString = @"org.maberu-studio.another-generic-aod-tweak";
static NSString * nsNotificationString = @"org.maberu-studio.another-generic-aod-tweak/preferences.changed";
static BOOL enabled;

static id agaPref(NSString *key) {
	return [[NSUserDefaults standardUserDefaults] objectForKey:key inDomain:nsDomainString];
}

// AGAScript.m reads the preferences through these, the bundle has its own
id AGAGet(NSString *key, id fallback) {
	return agaPref(key) ?: fallback;
}
void AGASet(NSString *key, id value) {
	[[NSUserDefaults standardUserDefaults] setObject:value forKey:key inDomain:nsDomainString];
}

// one at a time and at low priority, so scripts can't pile up or stall SpringBoard
static dispatch_queue_t agaScriptQueue(void) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		queue = dispatch_queue_create("aga.script", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
	});
	return queue;
}

static void notificationCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	NSNumber * enabledValue = (NSNumber *)agaPref(@"enabled");
	enabled = (enabledValue)? [enabledValue boolValue] : YES;
	AGALog(@"preferences: lowerFps=%@ disableFaceID=%@ hideAssistiveTouch=%@", agaPref(@"lowerFps"), agaPref(@"disableFaceID"), agaPref(@"hideAssistiveTouch"));
	AGALog(@"preferences: enabled=%d lowerHz=%@ lowPower=%@ antiBurnIn=%@ dim=%@ activeTheme=%@ (nil means default)",
		enabled, agaPref(@"lowerHz"), agaPref(@"lowPower"), agaPref(@"antiBurnIn"), agaPref(@"dim"), agaPref(@"activeTheme"));
}

@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
- (void)lockUIFromSource:(int)source withOptions:(id)options;
@end

@interface UIApplication (AGA)
- (id)_accessibilityFrontMostApplication;
- (id)screenshotManager;
- (void)takeScreenshot;
@end

@interface SBCoverSheetPresentationManager : NSObject
+ (instancetype)sharedInstance;
- (UIViewController *)coverSheetViewController;
@end

@interface NSObject (AGAPrivate)
- (id)idleTimerController;
- (id)lockScreenEnvironment;
- (id)backlightController;
- (BOOL)isInScreenOffMode;
- (void)addDisabledIdleTimerAssertionReason:(id)reason;
- (void)removeDisabledIdleTimerAssertionReason:(id)reason;
- (BOOL)setPowerMode:(long long)mode error:(NSError **)error;
- (void)setPowerMode:(long long)mode fromSource:(NSString *)source;
- (NSArray *)currentCalls;
+ (instancetype)sharedInstance;
+ (instancetype)batterySaver;
+ (instancetype)sharedInstanceIfExists;
+ (id)disabledIdleTimerDescriptor;
- (void)resetIdleTimerForReason:(NSString *)reason;
- (void)_idleTimerPrefsChanged;
- (void)noteScreenDidTurnOff;
- (void)noteScreenWillTurnOn;
@end

#pragma mark - Always On Display

static void agaHide(NSString *reason);
static void agaFadeReset(void);
static BOOL agaCovered; // blanked because something is over the proximity sensor

// seconds without input on the lock screen before the AOD comes back
static CFTimeInterval agaIdleDelay(void) {
	NSNumber *seconds = agaPref(@"returnAfter");
	return seconds ? MAX(5, seconds.doubleValue) : 10;
}
static CFTimeInterval agaLastActivity;
static __weak UIViewController *agaPowerDown;

static BOOL agaScreenBlanked(void) {
	int token;
	uint64_t blanked = 0;
	if (notify_register_check("com.apple.springboard.hasBlankedScreen", &token) == NOTIFY_STATUS_OK) {
		notify_get_state(token, &blanked);
		notify_cancel(token);
	}
	return blanked != 0;
}

#pragma mark - Refresh rate cap

// 0 means no cap. iOS treats the range as a request and rounds to what the panel can do
static float agaCap;
static NSHashTable *agaLinks;
static const void *agaRequestedKey = &agaRequestedKey;

static CAFrameRateRange agaCapped(CAFrameRateRange range) {
	float top = range.maximum > 0 ? MIN(range.maximum, agaCap) : agaCap;
	float preferred = range.preferred > 0 ? MIN(range.preferred, top) : top;
	float low = range.minimum > 0 ? MIN(range.minimum, preferred) : preferred;
	return CAFrameRateRangeMake(low, top, preferred);
}

// re-sends each link its own requested range, the hook below caps it while agaCap is set
static void agaSetCap(float cap) {
	agaCap = cap;
	NSArray *links;
	@synchronized(agaLinks) {
		links = agaLinks.allObjects;
	}
	for (CADisplayLink *link in links) {
		NSValue *saved = objc_getAssociatedObject(link, agaRequestedKey);
		CAFrameRateRange range = link.preferredFrameRateRange;
		if (saved) [saved getValue:&range size:sizeof(range)];
		link.preferredFrameRateRange = range;
	}
	AGALog(@"refresh cap=%.0f Hz (0 is off), applied to %lu display links, screen maximum=%ld Hz", cap, (unsigned long)links.count, (long)UIScreen.mainScreen.maximumFramesPerSecond);
}

%hook CADisplayLink
- (void)addToRunLoop:(NSRunLoop *)runLoop forMode:(NSRunLoopMode)mode {
	%orig;
	@synchronized(agaLinks) {
		[agaLinks addObject:self];
	}
	if (agaCap > 0) self.preferredFrameRateRange = self.preferredFrameRateRange;
}
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
	// remember what was asked for, but never save our own capped value on top of it
	CAFrameRateRange current = self.preferredFrameRateRange;
	if (!(agaCap > 0 && CAFrameRateRangeIsEqualToRange(range, current) && objc_getAssociatedObject(self, agaRequestedKey))) {
		objc_setAssociatedObject(self, agaRequestedKey, [NSValue valueWithBytes:&range objCType:@encode(CAFrameRateRange)], OBJC_ASSOCIATION_RETAIN);
	}
	%orig(agaCap > 0 ? agaCapped(range) : range);
}
- (void)setPreferredFramesPerSecond:(NSInteger)fps {
	if (agaCap > 0) self.preferredFrameRateRange = fps > 0 ? CAFrameRateRangeMake(fps, fps, fps) : CAFrameRateRangeDefault;
	else %orig;
}
%end

%hook CAAnimation
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
	%orig(agaCap > 0 ? agaCapped(range) : range);
}
%end

// these two let a window appear above the lock screen
@interface AGAWindow : UIWindow
@end
@implementation AGAWindow
- (BOOL)_shouldCreateContextAsSecure {
	return YES;
}
@end

static void agaTapped(NSString *reason);

// one element's script and where it has got to
@interface AGAElementScript : NSObject
@property (nonatomic, copy) NSDictionary *item, *triggers;
// the canvas's own, not a copy
@property (nonatomic, weak) NSDictionary *element;
@property (nonatomic, copy) NSString *shown;
@property (nonatomic, strong) NSTimer *after, *loop;
@property (nonatomic) NSUInteger runs;
@property (nonatomic) BOOL tapQueued;
@end
@implementation AGAElementScript
@end

#pragma mark - Wallpaper

// iOS keeps blurred copies of the wallpaper beside the sharp one
static BOOL agaIsBlurClass(UIView *view) {
	NSString *name = NSStringFromClass(view.class);
	return [view isKindOfClass:UIVisualEffectView.class] || [name containsString:@"Blur"] || [name containsString:@"Effect"]
		|| [name containsString:@"Material"] || [name containsString:@"Backdrop"];
}

// whether a capture of this view would come out blurred
static BOOL agaShowsBlur(UIView *view) {
	if (view.hidden || view.alpha < 0.01) return NO;
	if (agaIsBlurClass(view)) return YES;
	for (id filter in view.layer.filters) {
		if ([[filter description] rangeOfString:@"blur" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
	}
	for (UIView *child in view.subviews) {
		if (agaShowsBlur(child)) return YES;
	}
	return NO;
}

// views that hold or show the wallpaper. iOS keeps changing where it lives, so look for them
static void agaFindWallpaper(UIView *view, NSMutableArray<UIImage *> *images, NSMutableArray<UIView *> *drawn) {
	// nothing inside a blur is worth taking
	if (agaIsBlurClass(view)) return;
	NSString *name = NSStringFromClass(view.class);
	if ([name containsString:@"Wallpaper"] || [name containsString:@"Poster"]) {
		for (NSString *key in @[@"wallpaperImage", @"_displayedImage"]) {
			if (![view respondsToSelector:NSSelectorFromString(key)]) continue;
			@try {
				id value = [view valueForKey:key];
				if ([value isKindOfClass:UIImage.class]) {
					AGALog(@"wallpaper: found %@ of %@", key, name);
					[images addObject:value];
				}
			} @catch (NSException *exception) {}
		}
		CGSize size = view.bounds.size, screen = UIScreen.mainScreen.bounds.size;
		if (size.width >= screen.width && size.height >= screen.height) [drawn addObject:view];
	}
	for (UIView *child in view.subviews) agaFindWallpaper(child, images, drawn);
}

// a capture can "succeed" and still be all black: mid-lock, or when another process draws the wallpaper
static BOOL agaIsBlack(UIImage *image) {
	static const size_t side = 64;
	uint8_t pixels[64 * 64 * 4] = {0};
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGContextRef context = CGBitmapContextCreate(pixels, side, side, 8, side * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	CGColorSpaceRelease(space);
	if (!context) return NO;
	UIGraphicsPushContext(context);
	[image drawInRect:CGRectMake(0, 0, side, side)];
	UIGraphicsPopContext();
	CGContextRelease(context);
	for (size_t i = 0; i < sizeof(pixels); i += 4) {
		if (pixels[i] > 3 || pixels[i + 1] > 3 || pixels[i + 2] > 3) return NO;
	}
	return YES;
}

// iOS 15 keeps a copy on disk
static UIImage *agaStoredWallpaper(void) {
	if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion > 15) return nil;
	void *library = dlopen("/System/Library/PrivateFrameworks/AppSupport.framework/AppSupport", RTLD_NOW);
	CFArrayRef (*decode)(CFDataRef, void *, int, void *) = library ? (CFArrayRef (*)(CFDataRef, void *, int, void *))dlsym(library, "CPBitmapCreateImagesFromData") : NULL;
	if (!decode) return nil;
	for (NSString *name in @[@"LockBackground", @"HomeBackground"]) {
		NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"/var/mobile/Library/SpringBoard/%@.cpbitmap", name]];
		NSArray *images = data ? CFBridgingRelease(decode((__bridge CFDataRef)data, NULL, 1, NULL)) : nil;
		if (images.count) return [UIImage imageWithCGImage:(__bridge CGImageRef)images[0]];
	}
	return nil;
}

static UIImage *agaWallpaper(void) {
	AGA_PROFILE(AGAProfWallpaper);
	NSMutableArray<UIImage *> *images = [NSMutableArray array];
	NSMutableArray<UIView *> *drawn = [NSMutableArray array];
	for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
		if (![scene isKindOfClass:UIWindowScene.class]) continue;
		for (UIWindow *window in ((UIWindowScene *)scene).windows) agaFindWallpaper(window, images, drawn);
	}
	for (UIImage *image in images) {
		if (!agaIsBlack(image)) return image;
	}
	UIImage *stored = agaStoredWallpaper();
	if (stored && !agaIsBlack(stored)) return stored;
	// innermost first, outer views are more likely to have a blur laid over them
	for (UIView *view in drawn.reverseObjectEnumerator) {
		if (agaShowsBlur(view)) {
			AGALog(@"wallpaper: %@ skipped, it is blurred", view.class);
			continue;
		}
		__block BOOL whole = NO;
		// the view can be larger than the screen and off centre (parallax), so keep its place
		CGRect screen = (CGRect){CGPointZero, UIScreen.mainScreen.bounds.size};
		CGRect place = [view convertRect:view.bounds toView:nil];
		if (!CGRectContainsRect(CGRectInset(place, -1, -1), screen)) place = view.bounds;
		UIImage *picture = [[[UIGraphicsImageRenderer alloc] initWithSize:screen.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
			whole = [view drawViewHierarchyInRect:place afterScreenUpdates:NO];
		}];
		if (whole && !agaIsBlack(picture)) return picture;
		AGALog(@"wallpaper: capture of %@ rejected (complete=%d)", view.class, whole);
	}
	AGAError(@"wallpaper not found, keeping the last one");
	return nil;
}

@interface AGAAODController : UIViewController
- (void)setCovered:(BOOL)covered;
- (void)start;
- (BOOL)playOutro:(void (^)(void))done;
@end
@implementation AGAAODController {
	AGACanvas *_canvas;
	NSTimer *_timer;
	// the applied theme's element scripts that have triggers, back to front
	NSMutableArray<AGAElementScript *> *_scripts;
	UILabel *_shown;
	BOOL _stopped;
	// the End section is playing, another tap leaves at once
	BOOL _leaving;
	UIImageView *_wallpaper;
	NSUInteger _step; // of the burn-in walk, 0 is centred
	CMMotionManager *_motion;
	// the shake being counted, and the "leave?" popup
	CFTimeInterval _jolt, _firstJolt;
	NSUInteger _jolts;
	UIView *_ask;
}
- (BOOL)_canShowWhileLocked {
	return YES;
}
- (BOOL)prefersStatusBarHidden {
	return YES;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
	return YES;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.blackColor;
	NSDictionary *theme = agaPref(@"theme");
	AGALog(@"building AOD view: bounds=%@ hasTheme=%d", NSStringFromCGRect(self.view.bounds), [theme isKindOfClass:NSDictionary.class]);
	if (![theme isKindOfClass:NSDictionary.class]) theme = @{};
	// the theme is relative, so it is laid out for this screen and never scaled
	_canvas = [[AGACanvas alloc] initWithFrame:self.view.bounds theme:theme];
	_canvas.userInteractionEnabled = NO;
	_canvas.onAOD = YES;
	// the screen edge clips already, and the burn-in shift needs what lies just outside
	_canvas.clipsElements = NO;
	// exactly the screen, anything bigger shows the picture zoomed in
	_wallpaper = [[UIImageView alloc] initWithFrame:self.view.bounds];
	_wallpaper.contentMode = UIViewContentModeScaleAspectFill;
	_wallpaper.clipsToBounds = YES;
	[self.view addSubview:_wallpaper];
	[self.view addSubview:_canvas];
	// now, not after the window is up, or the first frames are black
	[self loadWallpaper];
	[self loadScripts];
	// tap to get back to the lock screen, a shake works too
	UITapGestureRecognizer *leave = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(screenTapped)];
	[self.view addGestureRecognizer:leave];
	BOOL tappable = NO;
	for (AGAElementScript *script in _scripts) tappable |= [script.triggers[@"tap"] boolValue];
	if (tappable) {
		// one tap runs the scripts, so leaving takes two
		leave.numberOfTapsRequired = 2;
		UITapGestureRecognizer *run = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(scriptTapped)];
		[run requireGestureRecognizerToFail:leave];
		[self.view addGestureRecognizer:run];
	}
	[self watchShakes];

	// redraw at the start of every minute, a still picture lets the display idle
	NSDate *next = [NSDate dateWithTimeIntervalSinceReferenceDate:(floor(NSDate.timeIntervalSinceReferenceDate / 60) + 1) * 60];
	__weak __typeof__(self) weakSelf = self;
	_timer = [[NSTimer alloc] initWithFireDate:next interval:60 repeats:YES block:^(NSTimer *timer) {
		[weakSelf tick];
	}];
	[NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
	[self startScripts];
	if ([agaPref(@"cpuProfiler") boolValue]) [self.view addSubview:[[AGAHUD alloc] initWithFrame:CGRectMake(12, 56, 0, 0)]];
}

#pragma mark Scripts

// keeps the scripts that have triggers and are allowed, while Scripting is on
- (void)loadScripts {
	_scripts = [NSMutableArray array];
	if (![agaPref(@"scripting") boolValue]) return;
	for (NSDictionary *item in agaPref(@"themes")) {
		if ([item[@"id"] isEqual:agaPref(@"activeTheme")]) _canvas.name = item[@"name"];
	}
	BOOL refused = NO;
	for (NSDictionary *element in _canvas.elements) {
		// a hidden element's script stays off too
		if ([_canvas flag:@"hidden" of:element] || !AGAScriptHasTriggers(element) || ![element[@"script"] length]) continue;
		NSDictionary *item = [_canvas scriptItemOf:element script:element[@"script"]];
		AGAPermission needed = AGAScriptNeeds(item, YES);
		if ((AGAScriptPermissions(item) & needed) != needed) {
			refused = YES;
			AGALog(@"script triggers skipped for a %@ element, no permission for this version", element[@"type"]);
			continue;
		}
		AGAElementScript *script = [AGAElementScript new];
		script.item = item;
		script.element = element;
		script.triggers = element[@"triggers"];
		[_scripts addObject:script];
	}
	if (!_scripts.count && !refused) return;
	CGSize screen = self.view.bounds.size;
	// one label for all of them, one below the other
	_shown = [[UILabel alloc] initWithFrame:CGRectMake(20, screen.height - 220, screen.width - 40, 170)];
	_shown.numberOfLines = 8;
	_shown.textAlignment = NSTextAlignmentCenter;
	_shown.font = [UIFont systemFontOfSize:15];
	_shown.textColor = AGAColor(AGA_CLOCK);
	if (refused) {
		// an entry with no triggers, so other scripts' output doesn't replace this
		AGAElementScript *notice = [AGAElementScript new];
		notice.shown = @"A script is not allowed yet: open its element and tap ▶";
		[_scripts insertObject:notice atIndex:0];
		_shown.text = notice.shown;
	}
	[self.view addSubview:_shown];
}

- (NSTimer *)timer:(NSTimeInterval)seconds run:(void (^)(void))block {
	NSTimer *timer = [NSTimer timerWithTimeInterval:seconds repeats:NO block:^(NSTimer *ignored) { block(); }];
	// lets iOS group wakeups
	timer.tolerance = seconds / 10;
	[NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
	return timer;
}

- (void)startScripts {
	for (AGAElementScript *script in _scripts) {
		if ([script.triggers[@"once"] boolValue]) [self fire:script trigger:@"once" done:nil];
		double after = [script.triggers[@"after"] doubleValue];
		if (after > 0) [self scheduleAfter:script in:after];
		[self scheduleLoop:script took:0];
	}
}

- (void)scheduleAfter:(AGAElementScript *)script in:(NSTimeInterval)seconds {
	__weak __typeof__(self) weakSelf = self;
	__weak AGAElementScript *weakScript = script;
	script.after = [self timer:seconds run:^{
		// in a pocket, look again shortly
		if (agaCovered) [weakSelf scheduleAfter:weakScript in:5];
		else [weakSelf fire:weakScript trigger:@"after" done:nil];
	}];
}

// the next round is only set up once the last has finished, and waits long enough
// that all the looping scripts together use no more than 5% of one core
- (void)scheduleLoop:(AGAElementScript *)script took:(NSTimeInterval)took {
	double every = [script.triggers[@"loop"] doubleValue];
	if (_stopped || every <= 0) return;
	NSUInteger loops = 0;
	for (AGAElementScript *other in _scripts) loops += [other.triggers[@"loop"] doubleValue] > 0;
	__weak __typeof__(self) weakSelf = self;
	__weak AGAElementScript *weakScript = script;
	script.loop = [self timer:MAX(MAX(1, every), took * 20 * loops) run:^{
		__typeof__(self) strongSelf = weakSelf;
		if (!strongSelf) return;
		// nothing to see in a pocket
		if (agaCovered) [strongSelf scheduleLoop:weakScript took:0];
		else [strongSelf fire:weakScript trigger:@"loop" done:^(NSTimeInterval spent, BOOL failed) {
			// a failing script would only fail again
			if (!failed) [weakSelf scheduleLoop:weakScript took:spent];
		}];
	}];
}

- (void)fire:(AGAElementScript *)script trigger:(NSString *)trigger done:(void (^)(NSTimeInterval, BOOL))done {
	if (_stopped || !script || agaCovered) return;
	NSDictionary *item = script.item;
	NSUInteger count = ++script.runs;
	__weak __typeof__(self) weakSelf = self;
	dispatch_async(agaScriptQueue(), ^{
		NSString *shown = nil, *error = nil;
		NSArray<NSDictionary *> *changes = nil;
		CFTimeInterval start = CACurrentMediaTime();
		NSString *printed = AGAScriptRunEvent(item, trigger, count, &shown, &changes, &error);
		CFTimeInterval spent = CACurrentMediaTime() - start;
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf finished:script trigger:trigger printed:printed shown:shown changes:changes error:error];
			if (done) done(spent, error != nil);
		});
	});
}

- (void)finished:(AGAElementScript *)script trigger:(NSString *)trigger printed:(NSString *)printed shown:(NSString *)shown changes:(NSArray<NSDictionary *> *)changes error:(NSString *)error {
	if (_stopped) return;
	[_canvas animate:changes];
	if ([trigger isEqualToString:@"tap"]) script.tapQueued = NO;
	if (printed.length) AGALog(@"script (%@): %@", trigger, printed);
	if (error) AGALog(@"script (%@) failed: %@", trigger, error);
	NSString *text = error ? [@"Script error: " stringByAppendingString:error] : shown;
	if (!text) return;
	script.shown = text;
	NSMutableArray *lines = [NSMutableArray array];
	for (AGAElementScript *other in _scripts) {
		if (other.shown.length) [lines addObject:other.shown];
	}
	NSString *all = [lines componentsJoinedByString:@"\n"];
	// only touch the label on a change, so the display can stay idle
	if (![all isEqualToString:_shown.text]) _shown.text = all;
}

- (void)scriptTapped {
	if (agaCovered) return;
	for (AGAElementScript *script in _scripts) {
		// quick taps must not queue up runs
		if (![script.triggers[@"tap"] boolValue] || script.tapQueued) continue;
		script.tapQueued = YES;
		[self fire:script trigger:@"tap" done:nil];
	}
}

- (void)shift {
	if (![agaPref(@"antiBurnIn") boolValue]) return;
	// only called by the timer, so every AOD opens centred
	// walk a small square so no pixel stays lit for long
	static const int offsets[8][2] = {{0, 0}, {6, 0}, {6, 6}, {0, 6}, {-6, 6}, {-6, 0}, {-6, -6}, {0, -6}};
	_step = (_step + 1) % 8;
	// the wallpaper and anything covering the screen stay put, or their edges show
	_canvas.drift = CGPointMake(offsets[_step][0], offsets[_step][1]);
	_shown.transform = CGAffineTransformMakeTranslation(offsets[_step][0], offsets[_step][1]);
	[self.view viewWithTag:AGA_HUD_TAG].transform = CGAffineTransformMakeTranslation(offsets[_step][0], offsets[_step][1]);
	AGALog(@"anti burn-in: offset=(%d, %d)", offsets[_step][0], offsets[_step][1]);
}
- (void)tick {
	[self shift];
	if (!_wallpaper.image) [self loadWallpaper];
	[_canvas setNeedsDisplay];
	AGALog(@"tick: offset=(%.0f, %.0f) brightness=%.2f", _canvas.drift.x, _canvas.drift.y, UIScreen.mainScreen.brightness);
}
- (void)tapped {
	agaTapped(@"tap");
}

#pragma mark Leaving

// beside the popup, a tap only closes it
- (void)screenTapped {
	if (_ask) [self cancelAsk];
	else [self tapped];
}

- (void)watchShakes {
	_motion = [CMMotionManager new];
	if (!_motion.accelerometerAvailable) return;
	__weak __typeof__(self) weakSelf = self;
	_motion.accelerometerUpdateInterval = 1.0 / 30;
	[_motion startAccelerometerUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMAccelerometerData *data, NSError *error) {
		if (data) [weakSelf moved:data.acceleration];
	}];
}

// three hard jolts within 1.5 s count as a shake, walking stays well below
- (void)moved:(CMAcceleration)force {
	if (_stopped || agaCovered || _ask) return;
	if (sqrt(force.x * force.x + force.y * force.y + force.z * force.z) < 2.2) return;
	CFTimeInterval now = CACurrentMediaTime();
	if (now - _jolt < 0.12) return;
	_jolt = now;
	if (!_jolts || now - _firstJolt > 1.5) {
		_jolts = 0;
		_firstJolt = now;
	}
	if (++_jolts < 3) return;
	_jolts = 0;
	[self ask];
}

- (void)ask {
	[[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning];
	CGSize screen = self.view.bounds.size;
	_ask = [[UIView alloc] initWithFrame:self.view.bounds];
	_ask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
	UIView *card = [[UIView alloc] initWithFrame:CGRectMake(screen.width / 2 - 135, screen.height / 2 - 70, 270, 140)];
	card.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1];
	card.layer.cornerRadius = 20;
	[_ask addSubview:card];
	UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(12, 20, 246, 44)];
	title.text = @"Exit Always On Display?";
	title.textColor = UIColor.whiteColor;
	title.textAlignment = NSTextAlignmentCenter;
	title.font = [UIFont boldSystemFontOfSize:17];
	[card addSubview:title];
	for (NSUInteger i = 0; i < 2; i++) {
		UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
		button.frame = CGRectMake(12 + i * 127, 76, 119, 48);
		button.backgroundColor = [UIColor colorWithWhite:i ? 0.5 : 0.25 alpha:1];
		button.tintColor = UIColor.whiteColor;
		button.layer.cornerRadius = 12;
		[button setTitle:i ? @"Exit" : @"Cancel" forState:UIControlStateNormal];
		[button addTarget:self action:i ? @selector(tapped) : @selector(cancelAsk) forControlEvents:UIControlEventTouchUpInside];
		[card addSubview:button];
	}
	[self.view addSubview:_ask];
	// an unanswered popup goes away again
	__weak __typeof__(self) weakSelf = self;
	__weak UIView *shown = _ask;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (shown) [weakSelf cancelAsk];
	});
}

- (void)cancelAsk {
	[_ask removeFromSuperview];
	_ask = nil;
}
- (void)loadWallpaper {
	// looked up on every opening, the user may have changed it. viewDidLoad and start share one look
	static UIImage *wallpaper;
	static CFTimeInterval looked;
	if (!wallpaper || CACurrentMediaTime() - looked > 5) {
		UIImage *found = agaWallpaper();
		if (found) {
			wallpaper = found;
			looked = CACurrentMediaTime();
			// for the editor's preview
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
				[UIImageJPEGRepresentation(found, 0.8) writeToFile:AGA_WALLPAPER_FILE atomically:YES];
			});
		}
	}
	// nothing readable since the respring: the last one that was saved
	_wallpaper.image = wallpaper ?: [UIImage imageWithContentsOfFile:AGA_WALLPAPER_FILE];
}
// sound, video and the timeline, started once the first frame is on screen
- (void)start {
	if (!agaCovered) [_canvas resumeMedia];
	// looks again if nothing was found before the window went up, a fresh one is just reused
	[self loadWallpaper];
}
- (BOOL)playOutro:(void (^)(void))done {
	if (_leaving || agaCovered) return NO;
	_leaving = [_canvas playEnding:done];
	return _leaving;
}
- (void)setCovered:(BOOL)covered {
	_canvas.hidden = covered;
	_wallpaper.hidden = covered;
	if (covered) [self cancelAsk];
	_shown.hidden = covered;
	[self.view viewWithTag:AGA_HUD_TAG].hidden = covered;
	if (covered) [_canvas stopMedia];
	else [_canvas resumeMedia];
}
- (void)stop {
	_stopped = YES;
	[_motion stopAccelerometerUpdates];
	[_timer invalidate];
	for (AGAElementScript *script in _scripts) {
		[script.after invalidate];
		[script.loop invalidate];
	}
	// its display link would keep the canvas alive
	[_canvas clearAnimations];
	[_canvas layoutIfNeeded];
	[_canvas stopMedia];
}
@end

static AGAWindow *agaWindow;
static CGFloat agaBrightness;

// -[UIScreen setBrightness:] had no effect from here, so talk to BackBoardServices directly
static CFTypeRef agaBrightnessLock; // keeps auto-brightness from undoing the dim
static float agaTarget; // what the screen should stay at while the AOD is up

static float agaGetBrightness(void) {
	float (*get)(void) = (float (*)(void))dlsym(RTLD_DEFAULT, "BKSDisplayBrightnessGetCurrent");
	return get ? get() : UIScreen.mainScreen.brightness;
}

static void agaSetBrightness(float level) {
	void (*set)(float, NSInteger) = (void (*)(float, NSInteger))dlsym(RTLD_DEFAULT, "BKSDisplayBrightnessSet");
	if (set) set(level, 1);
	else {
		AGAError(@"BKSDisplayBrightnessSet not found");
		UIScreen.mainScreen.brightness = level;
	}
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		AGALog(@"brightness check: wanted=%.3f actual=%.3f", level, agaGetBrightness());
	});
}

// waking for a notification, the lock transition and Auto-Lock can all set their own brightness
static void agaEnforceBrightness(void) {
	if (!agaWindow || agaCovered || agaScreenBlanked()) return;
	float current = agaGetBrightness();
	if (fabsf(current - agaTarget) < 0.005) return;
	AGALog(@"brightness was changed to %.3f, putting back %.3f", current, agaTarget);
	agaSetBrightness(agaTarget);
}

// for aga.device. While the AOD is up the script's level becomes the one that is kept
float AGAGetBrightness(void) {
	return agaGetBrightness();
}

void AGAPutBrightness(float level) {
	if (agaWindow) {
		agaTarget = level;
		if (agaCovered || agaScreenBlanked()) return;
	}
	agaSetBrightness(level);
}

static UIViewController *agaCoverSheet(void) {
	return [[%c(SBCoverSheetPresentationManager) sharedInstance] coverSheetViewController];
}

// stops the lock screen from turning the display off after a few seconds
static void agaKeepAwake(BOOL awake) {
	id controller = agaCoverSheet();
	if (![controller respondsToSelector:@selector(idleTimerController)]) {
		AGAError(@"no idle timer controller on %@, the screen may turn off", controller);
		return;
	}
	id provider = nil;
	@try {
		provider = [[controller idleTimerController] valueForKey:@"_dashBoardIdleTimerProvider"];
	} @catch (NSException *exception) {
		AGAError(@"idle timer provider lookup failed: %@", exception.reason);
	}
	if (![provider respondsToSelector:@selector(addDisabledIdleTimerAssertionReason:)]) {
		AGAError(@"no idle timer provider (got %@), the screen may turn off", [provider class]);
		return;
	}
	if (awake) [provider addDisabledIdleTimerAssertionReason:@"AGAODTweak"];
	else [provider removeDisabledIdleTimerAssertionReason:@"AGAODTweak"];
	AGALog(@"keep awake=%d via %@", awake, [provider class]);
}

// _PMLowPowerMode on newer systems, _CDBatterySaver on older ones
static void agaApplyLowPower(BOOL on);
static void agaLowPower(BOOL on) {
	// one queue, so off can never overtake on
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("aga.power", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
	dispatch_async(queue, ^{ agaApplyLowPower(on); });
}

static void agaApplyLowPower(BOOL on) {
	id modern = [%c(_PMLowPowerMode) sharedInstance];
	if ([modern respondsToSelector:@selector(setPowerMode:fromSource:)]) {
		[modern setPowerMode:on fromSource:@"SpringBoard"];
		AGALog(@"low power=%d requested through _PMLowPowerMode", on);
	} else {
		Class saver = %c(_CDBatterySaver);
		id old = [saver respondsToSelector:@selector(batterySaver)] ? [saver batterySaver] : nil;
		if (!old && [saver respondsToSelector:@selector(sharedInstance)]) old = [saver sharedInstance];
		if ([old respondsToSelector:@selector(setPowerMode:error:)]) {
			NSError *error = nil;
			BOOL ok = [old setPowerMode:on error:&error];
			AGALog(@"low power=%d through _CDBatterySaver: ok=%d error=%@", on, ok, error);
		} else {
			AGAError(@"no way to change Low Power Mode on this system");
		}
	}
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		AGALog(@"low power check: wanted=%d actual=%d", on, NSProcessInfo.processInfo.lowPowerModeEnabled);
	});
}

#pragma mark - While the AOD is up

static NSTimer *agaHeartbeat;
static BOOL agaFaceIDPaused;
static CFTimeInterval agaShownAt; // for "Turn off AOD after"

// counts as a touch for SpringBoard's Auto-Lock countdown
static void agaFakeActivity(void) {
	id coordinator = [%c(SBIdleTimerGlobalCoordinator) sharedInstanceIfExists];
	if ([coordinator respondsToSelector:@selector(resetIdleTimerForReason:)]) [coordinator resetIdleTimerForReason:@"AGAODTweak"];
	else AGAError(@"cannot reset the idle timer (coordinator=%@)", coordinator);
}

// makes SpringBoard build its idle timer again, which runs the hook below
static void agaRebuildIdleTimer(void) {
	id coordinator = [%c(SBIdleTimerGlobalCoordinator) sharedInstanceIfExists];
	if ([coordinator respondsToSelector:@selector(_idleTimerPrefsChanged)]) [coordinator _idleTimerPrefsChanged];
	else AGAError(@"cannot rebuild the idle timer (coordinator=%@)", coordinator);
	agaFakeActivity();
}

// tells Face ID the screen is off, so it stops its infrared scanning
static void agaPauseFaceID(void) {
	if (![agaPref(@"disableFaceID") boolValue]) return;
	id resource = [%c(SBUIBiometricResource) sharedInstance];
	if (![resource respondsToSelector:@selector(noteScreenDidTurnOff)]) {
		AGAError(@"cannot pause Face ID (resource=%@)", resource);
		return;
	}
	[resource noteScreenDidTurnOff];
	agaFaceIDPaused = YES;
	AGALog(@"Face ID told the screen is off");
}

static void agaResumeFaceID(BOOL screenOn) {
	if (!agaFaceIDPaused) return;
	agaFaceIDPaused = NO;
	// if the screen really went off, the system sends this itself on wake
	if (!screenOn) return;
	id resource = [%c(SBUIBiometricResource) sharedInstance];
	if ([resource respondsToSelector:@selector(noteScreenWillTurnOn)]) [resource noteScreenWillTurnOn];
	else AGAError(@"cannot resume Face ID, lock and wake the phone to restore it");
	AGALog(@"Face ID resumed");
}

// AssistiveTouch draws above everything from its own process, so switch the setting itself
static void agaSetAssistiveTouch(BOOL on) {
	void *library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW);
	void (*set)(BOOL) = library ? (void (*)(BOOL))dlsym(library, "_AXSAssistiveTouchSetEnabled") : NULL;
	if (set) set(on);
	else AGAError(@"cannot change AssistiveTouch");
	AGALog(@"AssistiveTouch set to %d", on);
}

static void agaHideAssistiveTouch(void) {
	NSNumber *wanted = agaPref(@"hideAssistiveTouch");
	if (wanted && !wanted.boolValue) return;
	void *library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW);
	Boolean (*get)(void) = library ? (Boolean (*)(void))dlsym(library, "_AXSAssistiveTouchEnabled") : NULL;
	if (!get || !get()) return;
	// saved first, so a respring during AOD can still turn it back on
	[[NSUserDefaults standardUserDefaults] setObject:@YES forKey:@"restoreAssistiveTouch" inDomain:nsDomainString];
	agaSetAssistiveTouch(NO);
}

static void agaRestoreAssistiveTouch(void) {
	if (![agaPref(@"restoreAssistiveTouch") boolValue]) return;
	agaSetAssistiveTouch(YES);
	[[NSUserDefaults standardUserDefaults] setObject:nil forKey:@"restoreAssistiveTouch" inDomain:nsDomainString];
}

static void agaRestoreLowPower(void) {
	if (![agaPref(@"restoreLowPower") boolValue]) return;
	agaLowPower(NO);
	[[NSUserDefaults standardUserDefaults] setObject:nil forKey:@"restoreLowPower" inDomain:nsDomainString];
}

#pragma mark - Quiet hours and low battery

// minutes after midnight, the hour is stored under key and the minutes under key + "Minute"
static NSInteger agaClockPref(NSString *key, NSInteger fallbackHour) {
	NSNumber *hour = agaPref(key);
	return (hour ? hour.integerValue : fallbackHour) * 60 + [agaPref([key stringByAppendingString:@"Minute"]) integerValue];
}

// why the AOD must stay off right now, nil if it may show
static NSString *agaCutoffReason(void) {
	if ([agaPref(@"quietHours") boolValue]) {
		NSInteger from = agaClockPref(@"quietStart", 23), to = agaClockPref(@"quietEnd", 7);
		NSDateComponents *time = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:NSDate.date];
		NSInteger now = time.hour * 60 + time.minute;
		// the range may run past midnight, equal ends mean no quiet time
		BOOL quiet = from <= to ? now >= from && now < to : now >= from || now < to;
		if (quiet) return @"quiet hours";
	}
	NSInteger cutoff = [agaPref(@"batteryCutoff") integerValue];
	if (cutoff > 0) {
		UIDevice.currentDevice.batteryMonitoringEnabled = YES;
		float level = UIDevice.currentDevice.batteryLevel; // -1 when unknown
		if (level >= 0 && lroundf(level * 100) < cutoff) return @"low battery";
	}
	return nil;
}

// turns the display off the way locking does
static void agaSleepScreen(void) {
	[[%c(SBLockScreenManager) sharedInstance] lockUIFromSource:1 withOptions:@{@"SBUILockOptionsForceLockKey": @YES, @"SBUILockOptionsTurnOffScreenFirstKey": @YES}];
}

#pragma mark - Pocket detection

// seconds between looks at the proximity sensor while the AOD is up
static const NSTimeInterval agaPocketInterval = 3;
static NSTimer *agaPocketTimer;
static NSUInteger agaSession; // tells a late sensor reading that its AOD is gone
static NSUInteger agaSensorUsers;
static BOOL agaSensorWasOn;
static CFTimeInterval agaSensorReleased; // when the sensor was last switched off

// powers the sensor just long enough to get one reading
static void agaReadProximity(NSTimeInterval wait, void (^done)(BOOL near)) {
	UIDevice *device = UIDevice.currentDevice;
	if (agaSensorUsers++ == 0) {
		agaSensorWasOn = device.proximityMonitoringEnabled;
		device.proximityMonitoringEnabled = YES;
	}
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		// reads back NO on a device without the sensor
		BOOL working = device.proximityMonitoringEnabled;
		BOOL near = working && device.proximityState;
		if (!working) AGAError(@"proximity monitoring could not be turned on");
		if (--agaSensorUsers == 0) {
			device.proximityMonitoringEnabled = agaSensorWasOn;
			agaSensorReleased = CACurrentMediaTime();
		}
		done(near);
	});
}

// the AOD stays up underneath, so it is back as soon as the sensor is clear
static void agaSetCovered(BOOL covered) {
	if (!agaWindow || covered == agaCovered) return;
	agaCovered = covered;
	[(AGAAODController *)agaWindow.rootViewController setCovered:covered];
	void (*blank)(BOOL) = (void (*)(BOOL))dlsym(RTLD_DEFAULT, "BKSDisplayServicesSetScreenBlanked");
	if (blank) blank(covered);
	else AGAError(@"BKSDisplayServicesSetScreenBlanked not found, dimming to zero instead");
	if (!covered) agaSetBrightness(agaTarget);
	else if (!blank) agaSetBrightness(0);
	AGALog(@"proximity: covered=%d", covered);
}

static void agaPocketCheck(void) {
	if (![agaPref(@"pocketDetection") boolValue]) {
		agaSetCovered(NO);
		return;
	}
	NSUInteger session = agaSession;
	agaReadProximity(0.4, ^(BOOL near) {
		if (session == agaSession) agaSetCovered(near);
	});
}

// true when a blanked screen is down to the proximity sensor, not a real screen off.
// iOS blanks the display by itself while the sensor is on and covered, and the
// notification for it can arrive just after the sensor was switched off again
static BOOL agaBlankedByPocket(void) {
	if (![agaPref(@"pocketDetection") boolValue]) return NO;
	return agaCovered || agaSensorUsers > 0 || CACurrentMediaTime() - agaSensorReleased < 1.5;
}

// leaving by hand plays the End marker's section first
static void agaLeave(NSString *reason) {
	if (!agaWindow) return;
	NSUInteger session = agaSession;
	if ([(AGAAODController *)agaWindow.rootViewController playOutro:^{
		if (session == agaSession) agaHide(reason);
	}]) return;
	agaHide(reason);
}

// a tap or the side button. From inside a pocket it must not wake anything, even
// between two checks, and coming out of the pocket it brings the AOD back first
static void agaTapped(NSString *reason) {
	if (![agaPref(@"pocketDetection") boolValue]) {
		agaLeave(reason);
		return;
	}
	NSUInteger session = agaSession;
	BOOL wasCovered = agaCovered;
	// someone is waiting on a tap, so a shorter look than the background checks
	agaReadProximity(0.2, ^(BOOL near) {
		if (session != agaSession) return;
		if (near) agaSetCovered(YES);
		else if (wasCovered) agaSetCovered(NO);
		else agaLeave(reason);
	});
}

// the screen is held on after leaving the AOD, until it is time to go back
static BOOL agaHolding;
static void agaRelease(void) {
	if (!agaHolding) return;
	agaHolding = NO;
	agaKeepAwake(NO);
	agaRebuildIdleTimer();
}

static void agaHide(NSString *reason) {
	if (!agaWindow) return;
	agaFadeReset();
	// never leave the display blanked behind us
	agaSetCovered(NO);
	agaSession++;
	[agaPocketTimer invalidate];
	agaPocketTimer = nil;
	[agaHeartbeat invalidate];
	agaHeartbeat = nil;
	AGAWindow *old = agaWindow;
	old.hidden = YES;
	agaWindow = nil;
	[(AGAAODController *)old.rootViewController stop];
	// give the lock screen its full delay before the AOD comes back
	agaLastActivity = CACurrentMediaTime();
	agaSetCap(0);
	agaSetBrightness(agaBrightness);
	if (agaBrightnessLock) CFRelease(agaBrightnessLock);
	agaBrightnessLock = NULL;
	agaRestoreLowPower();
	agaKeepAwake(NO);
	BOOL screenOn = ![reason isEqualToString:@"screen blanked"];
	agaResumeFaceID(screenOn);
	// after the lock screen is showing: these block, and so does freeing the players
	NSUInteger session = agaSession;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		(void)old;
		// a new AOD restores these itself when it ends
		if (session == agaSession && !agaWindow) agaRestoreAssistiveTouch();
	});
	// agaWindow is nil now, so this brings the normal Auto-Lock countdown back
	if (screenOn) agaRebuildIdleTimer();
	agaHolding = NO;
	// iOS turns a lock screen off sooner than "Return to AOD after", so hold it on until then
	if (enabled && ([reason isEqualToString:@"tap"] || [reason isEqualToString:@"sleep button"]) && [[%c(SBLockScreenManager) sharedInstance] isUILocked]) {
		agaKeepAwake(YES);
		agaHolding = YES;
	}
	AGALog(@"AOD hidden, reason=%@ brightness restored to %.2f", reason, agaBrightness);
}

@interface AGAProbe : NSObject {
@public
	NSUInteger frames;
}
@end
@implementation AGAProbe
- (void)frame:(CADisplayLink *)link {
	frames++;
}
@end

// with logging on, measures how fast a new display link really runs under the cap
static void agaProbeFps(void) {
	if (![agaPref(@"logging") boolValue]) return;
	AGAProbe *probe = [AGAProbe new];
	CADisplayLink *link = [CADisplayLink displayLinkWithTarget:probe selector:@selector(frame:)];
	[link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	float cap = agaCap;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		[link invalidate];
		AGALog(@"fps probe: %.1f fps over 3 s (cap=%.0f, 0 is off)", probe->frames / 3.0, cap);
	});
}

#pragma mark - Fade in

#define AGA_FADE_KEY @"aga.fade"
static NSHashTable<CALayer *> *agaFaded;

// clock, date, widgets and the rest, found by class name as they differ between iOS versions
static void agaFadeOut(UIView *view, NSTimeInterval seconds) {
	if (view.hidden || view.alpha < 0.01) return;
	NSString *name = NSStringFromClass(view.class);
	for (NSString *part in @[@"LockScreenDateView", @"ProminentTime", @"ProminentSubtitle", @"ProminentDisplay", @"Complication", @"Widget", @"QuickActions", @"PageControl", @"TeachableMoments", @"AdjunctList", @"NotificationList"]) {
		if (![name containsString:part]) continue;
		CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
		fade.fromValue = @(view.layer.opacity);
		fade.toValue = @0;
		fade.duration = seconds;
		// only the picture fades, removing the animation brings the view back
		fade.fillMode = kCAFillModeForwards;
		fade.removedOnCompletion = NO;
		[view.layer addAnimation:fade forKey:AGA_FADE_KEY];
		[agaFaded addObject:view.layer];
		AGALog(@"fading out %@", name);
		return;
	}
	for (UIView *child in view.subviews) agaFadeOut(child, seconds);
}

static void agaFadeReset(void) {
	for (CALayer *layer in agaFaded.allObjects) [layer removeAnimationForKey:AGA_FADE_KEY];
	[agaFaded removeAllObjects];
}

// the lock screen's own things fade first, then the AOD comes in over what is left
static void agaFadeIn(UIWindow *window) {
	if (!agaFaded) agaFaded = [NSHashTable weakObjectsHashTable];
	agaFadeReset();
	UIView *cover = agaCoverSheet().view;
	agaFadeOut(cover.window ?: cover, 0.35);
	window.alpha = 0;
	NSUInteger session = agaSession;
	[UIView animateWithDuration:0.35 delay:agaFaded.count ? 0.3 : 0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction animations:^{
		window.alpha = 1;
	} completion:^(BOOL finished) {
		if (session == agaSession) agaFadeReset();
	}];
}

static BOOL agaShow(void) {
	NSString *cutoff = agaCutoffReason();
	if (cutoff) {
		AGALog(@"AOD not shown: %@", cutoff);
		return NO;
	}
	// leave the button alone during calls
	if ([[[%c(TUCallCenter) sharedInstance] currentCalls] count]) {
		AGALog(@"AOD not shown: call in progress");
		return NO;
	}

	SBLockScreenManager *lock = [%c(SBLockScreenManager) sharedInstance];
	// there is only something to fade on a lock screen that is already showing
	BOOL wasLocked = [lock isUILocked];
	if (!wasLocked) [lock lockUIFromSource:1 withOptions:nil];
	// never cover an unlocked phone
	if (![lock isUILocked]) {
		AGAError(@"AOD not shown: could not lock the phone");
		return NO;
	}

	UIWindowScene *scene = agaCoverSheet().view.window.windowScene;
	if (!scene) scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
	agaWindow = [[AGAWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	agaWindow.windowScene = scene;
	agaWindow.windowLevel = 2050;
	agaWindow.rootViewController = [AGAAODController new];
	NSNumber *fadeSetting = agaPref(@"fadeToAOD");
	BOOL fading = wasLocked && !agaScreenBlanked() && (!fadeSetting || fadeSetting.boolValue);
	if (fading) agaFadeIn(agaWindow);
	agaWindow.hidden = NO;
	AGALog(@"window up: scene=%@ level=%.0f", scene, agaWindow.windowLevel);

	// lift any idle dim iOS already applied, so it isn't taken for the user's brightness
	agaFakeActivity();

	// "Dim screen" is how much to take off the current brightness
	NSNumber *dim = agaPref(@"dim");
	agaBrightness = agaGetBrightness();
	CFTypeRef (*create)(CFAllocatorRef) = (CFTypeRef (*)(CFAllocatorRef))dlsym(RTLD_DEFAULT, "BKSDisplayBrightnessTransactionCreate");
	if (create) agaBrightnessLock = create(kCFAllocatorDefault);
	agaTarget = agaBrightness * (1 - (dim ? dim.floatValue : 20) / 100);
	AGALog(@"dimming %.3f -> %.3f (dim=%@)", agaBrightness, agaTarget, dim);
	agaSetBrightness(agaTarget);

	agaKeepAwake(YES);
	agaHolding = NO;
	agaShownAt = CACurrentMediaTime();
	// everything that isn't needed for the first frame waits until it is on screen
	NSUInteger session = agaSession;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((fading ? 0.75 : 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (session != agaSession || !agaWindow) return;
		[(AGAAODController *)agaWindow.rootViewController start];

		BOOL wantLowPower = [agaPref(@"lowPower") boolValue];
		BOOL alreadyLow = NSProcessInfo.processInfo.lowPowerModeEnabled;
		AGALog(@"low power: setting=%d alreadyOn=%d", wantLowPower, alreadyLow);
		if (wantLowPower && !alreadyLow) {
			// saved first, so a respring during AOD can still turn it off again
			[[NSUserDefaults standardUserDefaults] setObject:@YES forKey:@"restoreLowPower" inDomain:nsDomainString];
			agaLowPower(YES);
		}
		// last, so it also covers links created while the window was set up
		// both work on any screen. 60 is off, except that Lower Hz goes to 120 on ProMotion
		NSNumber *hz = agaPref(@"lowerHz"), *fps = agaPref(@"lowerFps");
		float cap = fps && fps.floatValue < 60 ? MAX(1, fps.floatValue) : 0;
		NSInteger fastest = UIScreen.mainScreen.maximumFramesPerSecond;
		float limit = MIN(120, MAX(1, hz ? hz.floatValue : (fastest > 60 ? 1 : 60)));
		if (fastest > 60 || limit < 60) cap = cap > 0 ? MIN(cap, limit) : limit;
		agaSetCap(cap);
		agaProbeFps();

		agaHideAssistiveTouch();
		agaPauseFaceID();
	});

	agaRebuildIdleTimer();
	agaHeartbeat = [NSTimer scheduledTimerWithTimeInterval:10 repeats:YES block:^(NSTimer *timer) {
		agaFakeActivity();
		agaPauseFaceID();
	}];
	// once now, for a phone that is already in the pocket
	agaPocketCheck();
	agaPocketTimer = [NSTimer timerWithTimeInterval:agaPocketInterval repeats:YES block:^(NSTimer *timer) {
		agaPocketCheck();
	}];
	[NSRunLoop.mainRunLoop addTimer:agaPocketTimer forMode:NSRunLoopCommonModes];
	AGALog(@"AOD shown");
	return YES;
}

// get out of the way of calls and of a display that was switched off by something else
static void agaDismiss(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	// this notification also fires when the screen turns back on
	int token;
	uint64_t blanked = 1;
	if (notify_register_check("com.apple.springboard.hasBlankedScreen", &token) == NOTIFY_STATUS_OK) {
		notify_get_state(token, &blanked);
		notify_cancel(token);
	}
	AGALog(@"screen blank notification, blanked=%llu", blanked);
	if (!blanked) return;
	dispatch_async(dispatch_get_main_queue(), ^{
		if (agaWindow && agaBlankedByPocket()) {
			AGALog(@"screen blanked by the proximity sensor, keeping the AOD");
			return;
		}
		agaHide(@"screen blanked");
	});
}

// the lock screen camera runs in another process, so its touches never reach us
static BOOL agaCameraVisible(UIViewController *controller) {
	if (!controller) return NO;
	if ([NSStringFromClass(controller.class) containsString:@"Camera"] && controller.isViewLoaded && controller.view.window && !controller.view.hidden) {
		CGRect seen = CGRectIntersection([controller.view convertRect:controller.view.bounds toView:nil], UIScreen.mainScreen.bounds);
		if (!CGRectIsNull(seen) && seen.size.width > UIScreen.mainScreen.bounds.size.width / 2 && seen.size.height > UIScreen.mainScreen.bounds.size.height / 2) return YES;
	}
	for (UIViewController *child in controller.childViewControllers) {
		if (agaCameraVisible(child)) return YES;
	}
	return agaCameraVisible(controller.presentedViewController);
}

// runs every second. Doesn't rely on SpringBoard's idle timer to bring the AOD back
static void agaWatch(void) {
	if (agaWindow) {
		// Face ID or the home button may unlock underneath, never sit over an unlocked phone
		if (![[%c(SBLockScreenManager) sharedInstance] isUILocked]) {
			agaHide(@"unlocked");
			return;
		}
		// quiet hours can start, the battery run low, or its time run out while the AOD is up
		NSString *cutoff = agaCutoffReason();
		double minutes = [agaPref(@"turnOffAfter") doubleValue];
		if (!cutoff && minutes > 0 && CACurrentMediaTime() - agaShownAt >= minutes * 60) cutoff = @"time is up";
		if (cutoff) {
			agaHide(cutoff);
			agaSleepScreen();
		} else {
			agaEnforceBrightness();
		}
		return;
	}
	CFTimeInterval now = CACurrentMediaTime();
	// the countdown only runs on a lit lock screen
	if (!enabled || ![[%c(SBLockScreenManager) sharedInstance] isUILocked] || agaScreenBlanked()) {
		agaLastActivity = now;
		agaRelease();
		return;
	}
	if (now - agaLastActivity < agaIdleDelay()) return;
	// one attempt per delay, whether or not it works
	agaLastActivity = now;
	agaRelease();
	// an app left open under the lock screen still counts as frontmost, so that is not checked
	if (agaPowerDown.view.window || agaCameraVisible(agaCoverSheet())) return;
	AGALog(@"lock screen idle for %.0f s, going back to the AOD", agaIdleDelay());
	agaShow();
}

// no dim or Auto-Lock countdown while the AOD is up, whatever Settings or Low Power Mode say
%hook SBIdleTimerDescriptorFactory
- (id)idleTimerDescriptorForBehavior:(id)behavior {
	id descriptor = %orig;
	if (!agaWindow) return descriptor;
	AGALog(@"idle timer replaced with the never-lock one");
	id never = [%c(SBIdleTimerDescriptorFactory) disabledIdleTimerDescriptor];
	return never ?: descriptor;
}
%end

// Auto-Lock running out never touches the sleep button, so catch it here as well
static BOOL agaHandleAutoLock(id source) {
	AGALog(@"Auto-Lock expired (from %@): enabled=%d aodVisible=%d", [source class], enabled, agaWindow != nil);
	if (!enabled) return NO;
	if (agaWindow) {
		agaEnforceBrightness();
		return YES;
	}
	// never light up a screen that is already off
	if (agaScreenBlanked()) return NO;
	return agaShow();
}

// iOS dims the screen with a warning shortly before Auto-Lock runs out. That dim
// fought with "Dim screen", and was read as the user's own brightness, so skip it
// whenever the AOD is up or about to take over
static BOOL agaSkipDimWarning(void) {
	if (!enabled) return NO;
	if (agaWindow) return YES;
	return !agaCutoffReason() && ![[[%c(TUCallCenter) sharedInstance] currentCalls] count];
}

%hook SBIdleTimerPolicyAggregator
- (void)idleTimerDidWarn:(id)timer {
	if (!agaSkipDimWarning()) %orig;
}
- (void)idleTimerDidExpire:(id)timer {
	if (!agaHandleAutoLock(self)) %orig;
}
%end

%hook SBIdleTimerGlobalCoordinator
- (void)idleTimerDidWarn:(id)timer {
	if (!agaSkipDimWarning()) %orig;
}
- (void)idleTimerDidExpire:(id)timer {
	if (!agaHandleAutoLock(self)) %orig;
}
%end

// Control Center and the other edge swipes stay shut while the AOD is up
%hook SBSystemGestureManager
- (BOOL)gestureRecognizerShouldBegin:(id)recognizer {
	if (agaWindow) return NO;
	return %orig;
}
%end

// the power off and SOS sliders must stay reachable
%hook SBPowerDownViewController
- (void)viewWillAppear:(BOOL)animated {
	agaPowerDown = (UIViewController *)self;
	agaHide(@"power off screen");
	%orig;
}
%end

// Earlier versions saved a picture of the home screen, and copies of its widgets
// inside the themes. Delete all of it, this does nothing once it is gone
static NSDictionary *agaWithoutWidgets(NSDictionary *theme, NSSet *crops) {
	NSMutableDictionary *clean = [theme mutableCopy];
	NSMutableArray *kept = [NSMutableArray array];
	for (NSDictionary *element in theme[@"elements"]) {
		// matching the picture also catches duplicated widgets, which lost the flag
		if (!element[@"widget"] && !(element[@"image"] && [crops containsObject:element[@"image"]])) [kept addObject:element];
	}
	if (theme[@"elements"]) clean[@"elements"] = kept;
	[clean removeObjectForKey:@"hasWidgets"];
	return clean;
}

static void agaRemoveCaptures(void) {
	for (NSString *file in @[@"/var/mobile/Documents/agaodt_home.jpg", @"/var/mobile/Documents/agaodt_home.plist"]) {
		if ([NSFileManager.defaultManager removeItemAtPath:file error:nil]) AGALog(@"deleted %@", file);
	}

	// "theme" is the applied one, "themes" the saved list
	NSDictionary *theme = agaPref(@"theme");
	NSArray *themes = agaPref(@"themes");
	NSMutableArray *all = [NSMutableArray array];
	if (theme) [all addObject:theme];
	for (NSDictionary *item in themes) {
		if (item[@"data"]) [all addObject:item[@"data"]];
	}
	NSMutableSet *crops = [NSMutableSet set];
	for (NSDictionary *data in all) {
		for (NSDictionary *element in data[@"elements"]) {
			if (element[@"widget"] && element[@"image"]) [crops addObject:element[@"image"]];
		}
	}

	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if (theme) {
		NSDictionary *clean = agaWithoutWidgets(theme, crops);
		if (![clean isEqual:theme]) [defaults setObject:clean forKey:@"theme" inDomain:nsDomainString];
	}
	if (themes) {
		NSMutableArray *list = [NSMutableArray array];
		for (NSDictionary *item in themes) {
			NSMutableDictionary *copy = [item mutableCopy];
			if (item[@"data"]) copy[@"data"] = agaWithoutWidgets(item[@"data"], crops);
			[list addObject:copy];
		}
		if (![list isEqual:themes]) [defaults setObject:list forKey:@"themes" inDomain:nsDomainString];
	}
}

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
	%orig;
	// in case SpringBoard restarted while the AOD had these changed
	agaRestoreAssistiveTouch();
	agaRestoreLowPower();
	agaRemoveCaptures();
	agaLastActivity = CACurrentMediaTime();
	NSTimer *watch = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
		agaWatch();
	}];
	[NSRunLoop.mainRunLoop addTimer:watch forMode:NSRunLoopCommonModes];
	// react at once instead of waiting for the next tick
	[NSNotificationCenter.defaultCenter addObserverForName:UIScreenBrightnessDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		agaEnforceBrightness();
	}];
}
// any touch or button that reaches SpringBoard restarts the countdown
- (void)sendEvent:(UIEvent *)event {
	agaLastActivity = CACurrentMediaTime();
	%orig;
}
- (void)frontDisplayDidChange:(id)display {
	%orig;
	AGALog(@"front display changed: %@", [display class]);
}
%end

// the side button is half of the screenshot shortcut, so its release must not start the AOD
static CFTimeInterval agaScreenshotTime;
// an object's own flags, to compare a working screenshot with a failing one
static void agaLogIvars(id object) {
	if (!object) return;
	unsigned int count = 0;
	Ivar *ivars = class_copyIvarList(object_getClass(object), &count);
	for (unsigned int i = 0; i < count; i++) {
		const char *type = ivar_getTypeEncoding(ivars[i]);
		if (!type) continue;
		NSString *value = nil;
		if (type[0] == '@' && type[1] != '?') {
			id child = object_getIvar(object, ivars[i]);
			value = [child isKindOfClass:NSNumber.class] ? [child description] : [NSString stringWithFormat:@"%@ %p", [child class], child];
		} else if (strchr("BcCiIsSlLqQ", type[0])) {
			NSUInteger size = 0;
			NSGetSizeAndAlignment(type, &size, NULL);
			long long number = 0;
			memcpy(&number, (const char *)(__bridge void *)object + ivar_getOffset(ivars[i]), MIN(size, sizeof(number)));
			value = [NSString stringWithFormat:@"%lld", number];
		}
		if (value) AGALog(@"screenshot state: %@ %s=%@", [object class], ivar_getName(ivars[i]), value);
	}
	free(ivars);
}

static void agaLogScreenshotState(void) {
	UIApplication *app = UIApplication.sharedApplication;
	id manager = [app respondsToSelector:@selector(screenshotManager)] ? [app screenshotManager] : nil;
	AGALog(@"screenshot state: manager=%@ locked=%d blanked=%d", manager, [[%c(SBLockScreenManager) sharedInstance] isUILocked], agaScreenBlanked());
	agaLogIvars(manager);
}

// last time SpringBoard itself was asked for a screenshot
static CFTimeInterval agaTakenTime;

// only reports: the request is lost inside iOS if this fires, the log's "code:" lines show the checks there
static void agaExpectStep(CFTimeInterval pressed) {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (agaTakenTime < pressed) AGAError(@"screenshot: the button action ran but nothing asked for a screenshot afterwards");
	});
}

// iOS drops a button screenshot while the lock screen thinks the display is off. Locking
// without sleeping, as the AOD does, can leave it thinking that, even after unlocking
static BOOL agaLockScreenThinksOff(void) {
	id manager = [%c(SBLockScreenManager) sharedInstance];
	if (![manager respondsToSelector:@selector(lockScreenEnvironment)]) return NO;
	id environment = [manager lockScreenEnvironment];
	if (![environment respondsToSelector:@selector(backlightController)]) return NO;
	id backlight = [environment backlightController];
	return [backlight respondsToSelector:@selector(isInScreenOffMode)] && [backlight isInScreenOffMode];
}

// each step of the path from the buttons to the saved picture, the log shows where it stops
%hook SBCombinationHardwareButton
- (void)screenshotGesture:(id)recognizer {
	AGALog(@"screenshot step 1: buttons recognized, state=%ld aodVisible=%d", [recognizer isKindOfClass:UIGestureRecognizer.class] ? (long)[(UIGestureRecognizer *)recognizer state] : -1L, agaWindow != nil);
	agaScreenshotTime = CACurrentMediaTime();
	%orig;
}
%end

%hook SBCombinationHardwareButtonActions
- (void)performTakeScreenshotAction {
	AGALog(@"screenshot step 2: button action");
	agaScreenshotTime = CACurrentMediaTime();
	// walking every ivar is risky, so only when asked, and never in the way of the action
	if ([agaPref(@"logging") boolValue]) {
		@try {
			agaLogScreenshotState();
			agaLogIvars((id)self);
		} @catch (NSException *exception) {
			AGAError(@"screenshot state dump failed: %@", exception.reason);
		}
	}
	agaExpectStep(agaScreenshotTime);
	%orig;
	// still ask if the display is really lit. A screen that is off or blanked stays as iOS has it
	UIApplication *app = UIApplication.sharedApplication;
	if (agaTakenTime < agaScreenshotTime && !agaCovered && !agaScreenBlanked() && agaLockScreenThinksOff() && [app respondsToSelector:@selector(takeScreenshot)]) {
		AGALog(@"screenshot: lock screen wrongly in screen off mode, asking directly");
		[app takeScreenshot];
	}
	AGALog(@"screenshot step 2 returned");
}
%end

%hook SpringBoard
- (void)takeScreenshot {
	agaTakenTime = CACurrentMediaTime();
	AGALog(@"screenshot step 3: takeScreenshot");
	%orig;
}
- (void)takeScreenshotAndEdit:(BOOL)edit {
	agaTakenTime = CACurrentMediaTime();
	AGALog(@"screenshot step 4: takeScreenshotAndEdit:%d", edit);
	%orig;
}
%end

%hook SSScreenCaptureAbilityCheck
- (BOOL)isAbleToTakeScreenshots {
	BOOL able = %orig;
	AGALog(@"screenshot check: allowed=%d", able);
	return able;
}
%end

%hook SBScreenshotManager
- (void)saveScreenshotsWithCompletion:(id)completion {
	agaScreenshotTime = agaTakenTime = CACurrentMediaTime();
	AGALog(@"screenshot step 5: manager asked to save");
	%orig;
	AGALog(@"screenshot step 5 returned");
}
%end

%hook SBSleepWakeHardwareButtonInteraction
- (void)_performSleep {
	// stock iOS doesn't sleep on a screenshot either, so do nothing at all
	if (enabled && agaScreenshotTime > 0 && CACurrentMediaTime() - agaScreenshotTime < 1) {
		AGALog(@"sleep button ignored: part of a screenshot");
		return;
	}
	AGALog(@"sleep button: enabled=%d aodVisible=%d", enabled, agaWindow != nil);
	if (!enabled) {
		%orig; // normal behaviour
		return;
	}
	// second press wakes to the lock screen, or back to the AOD if the pocket had it blanked
	if (agaWindow && agaCovered) agaTapped(@"sleep button");
	else if (agaWindow) agaLeave(@"sleep button"); // plays the End section first
	else if (!agaShow()) {
		AGALog(@"falling back to normal sleep");
		%orig;
	}
}
%end

// method names differ between iOS versions, so record the ones this system really has
static void agaLogScreenshotMethods(void) {
	for (NSString *name in @[@"SpringBoard", @"SBScreenshotManager", @"SBCombinationHardwareButton", @"SBCombinationHardwareButtonActions"]) {
		unsigned int count = 0;
		// reads the method list without running +initialize
		Method *methods = class_copyMethodList(NSClassFromString(name), &count);
		for (unsigned int i = 0; i < count; i++) {
			NSString *selector = NSStringFromSelector(method_getName(methods[i]));
			if ([selector.lowercaseString containsString:@"screenshot"]) AGALog(@"screenshot method: -[%@ %@] types=%s", name, selector, method_getTypeEncoding(methods[i]));
		}
		free(methods);
	}
}

// prints what performTakeScreenshotAction really does on this iOS version
static BOOL agaRead(uintptr_t address, void *out, size_t size) {
	vm_size_t read = 0;
	return vm_read_overwrite(mach_task_self(), address, size, (vm_address_t)out, &read) == KERN_SUCCESS && read == size;
}

static NSString *agaSymbol(uintptr_t address) {
	Dl_info info;
	if (!dladdr((void *)address, &info) || !info.dli_sname) return @"?";
	return [NSString stringWithFormat:@"%s+%lu", info.dli_sname, (unsigned long)(address - (uintptr_t)info.dli_saddr)];
}

static NSString *agaString(uintptr_t address) {
	char text[128] = {0};
	for (size_t i = 0; i < sizeof(text) - 1; i++) {
		if (!agaRead(address + i, &text[i], 1) || !text[i]) break;
	}
	return [NSString stringWithUTF8String:text] ?: @"?";
}

// the address built by "adrp reg" followed by "add" or "ldr" on that register
static BOOL agaPair(uintptr_t pc, uint32_t first, uint32_t second, uintptr_t *address, BOOL *load) {
	if ((first & 0x9F000000) != 0x90000000 || ((second >> 5) & 31) != (first & 31)) return NO;
	int64_t pages = (int64_t)((((first >> 5) & 0x7FFFF) << 2) | ((first >> 29) & 3));
	if (pages & (1 << 20)) pages -= (1 << 21);
	uintptr_t page = (pc & ~(uintptr_t)0xFFF) + pages * 4096;
	uint32_t immediate = (second >> 10) & 0xFFF;
	if ((second & 0xFFC00000) == 0x91000000) *load = NO, *address = page + immediate;
	else if ((second & 0xFFC00000) == 0xF9400000) *load = YES, *address = page + immediate * 8;
	else return NO;
	return YES;
}

// the selector or pointer a register was loaded with
static NSString *agaOperand(uintptr_t address, BOOL load, uint32_t reg) {
	uint64_t value = address;
	if (load && !agaRead(address, &value, sizeof(value))) return @"unreadable";
	value &= 0x7FFFFFFFFFFFULL;
	if (reg == 1) return [NSString stringWithFormat:@"selector %@", agaString(value)];
	return [NSString stringWithFormat:@"%@ -> %@", agaSymbol(address), agaSymbol(value)];
}

// follows branch islands and names the selector if the target is an objc_msgSend stub
static NSString *agaTargetName(uintptr_t target) {
	for (int hop = 0; hop < 4; hop++) {
		uint32_t code[2];
		uintptr_t address;
		BOOL load;
		if (!agaRead(target, code, sizeof(code))) break;
		if ((code[0] & 0xFC000000) == 0x14000000) {
			int64_t offset = code[0] & 0x3FFFFFF;
			if (offset & (1 << 25)) offset -= (1 << 26);
			target += offset * 4;
			continue;
		}
		if (!agaPair(target, code[0], code[1], &address, &load)) break;
		uint32_t reg = code[0] & 31;
		if (reg == 1) return agaOperand(address, load, 1);
		if ((reg == 16 || reg == 17) && !load) {
			target = address;
			continue;
		}
		break;
	}
	return agaSymbol(target);
}

static void agaDumpMethod(NSString *className, NSString *selectorName) {
	if (![agaPref(@"logging") boolValue]) return;
	Method method = class_getInstanceMethod(NSClassFromString(className), NSSelectorFromString(selectorName));
	if (!method) return;
	uintptr_t start = (uintptr_t)ptrauth_strip((void *)method_getImplementation(method), ptrauth_key_function_pointer);
	Dl_info info = {0};
	dladdr((void *)start, &info);
	AGALog(@"code: -[%@ %@] at 0x%lx in %s", className, selectorName, (unsigned long)start, info.dli_fname ?: "?");
	uint32_t code[160];
	if (!agaRead(start, code, sizeof(code))) {
		AGAError(@"code: cannot read the method");
		return;
	}
	NSMutableString *hex = [NSMutableString string];
	for (int i = 0; i < 160; i++) {
		[hex appendFormat:@"%08x", code[i]];
		uintptr_t pc = start + i * 4;
		if ((code[i] & 0x7C000000) == 0x14000000) {
			int64_t offset = code[i] & 0x3FFFFFF;
			if (offset & (1 << 25)) offset -= (1 << 26);
			uintptr_t target = pc + offset * 4;
			// jumps inside the dumped range are plain control flow
			if (target < start || target >= start + sizeof(code)) AGALog(@"code: +0x%x branch to %@", i * 4, agaTargetName(target));
		}
		uintptr_t address;
		BOOL load;
		if (i < 159 && agaPair(pc, code[i], code[i + 1], &address, &load)) AGALog(@"code: +0x%x x%u = %@", i * 4, code[i + 1] & 31, agaOperand(address, load, code[i + 1] & 31));
	}
	AGALog(@"code: hex %@", hex);
}

%ctor {
	// must exist before any hook runs
	agaLinks = [NSHashTable weakObjectsHashTable];

	// Set variables on start up
	notificationCallback(NULL, NULL, NULL, NULL, NULL);

	// Register for 'PostNotification' notifications
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, notificationCallback, (CFStringRef)nsNotificationString, NULL, CFNotificationSuspensionBehaviorCoalesce);

	// Add any personal initializations
	[[NSNotificationCenter defaultCenter] addObserverForName:@"TUCallCenterCallStatusChangedNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		agaHide(@"call status changed");
	}];
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, agaDismiss, CFSTR("com.apple.springboard.hasBlankedScreen"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
	AGALog(@"loaded: iOS %@", NSProcessInfo.processInfo.operatingSystemVersionString);
	// a missing class or method means that hook silently does nothing
	for (NSArray *hook in @[@[@"SBSleepWakeHardwareButtonInteraction", @"_performSleep"], @[@"SBPowerDownViewController", @"viewWillAppear:"], @[@"SBSystemGestureManager", @"gestureRecognizerShouldBegin:"], @[@"SBIdleTimerDescriptorFactory", @"idleTimerDescriptorForBehavior:"], @[@"SBIdleTimerPolicyAggregator", @"idleTimerDidWarn:"], @[@"SBIdleTimerGlobalCoordinator", @"idleTimerDidWarn:"], @[@"SBIdleTimerPolicyAggregator", @"idleTimerDidExpire:"], @[@"SBIdleTimerGlobalCoordinator", @"idleTimerDidExpire:"], @[@"SpringBoard", @"frontDisplayDidChange:"], @[@"SBScreenshotManager", @"saveScreenshotsWithCompletion:"], @[@"SBCombinationHardwareButton", @"screenshotGesture:"], @[@"SBCombinationHardwareButtonActions", @"performTakeScreenshotAction"], @[@"SpringBoard", @"takeScreenshot"], @[@"SpringBoard", @"takeScreenshotAndEdit:"]]) {
		// class_getInstanceMethod, unlike a message to the class, doesn't run +initialize this early
		if (!class_getInstanceMethod(NSClassFromString(hook[0]), NSSelectorFromString(hook[1]))) AGAError(@"hook target missing: -[%@ %@]", hook[0], hook[1]);
		else AGALog(@"hook target found: -[%@ %@]", hook[0], hook[1]);
	}
	agaLogScreenshotMethods();
	// before %init, so this reads the method itself and not our hook
	agaDumpMethod(@"SBCombinationHardwareButtonActions", @"performTakeScreenshotAction");
	agaDumpMethod(@"SBCombinationHardwareButton", @"screenshotGesture:");

	%init;
}
