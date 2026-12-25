#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSUserDefaults+Private.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <notify.h>
#import "Prefs/AGACanvas.h"
#import "Prefs/AGALog.h"

static NSString * nsDomainString = @"org.maberu-studio.another-generic-aod-tweak";
static NSString * nsNotificationString = @"org.maberu-studio.another-generic-aod-tweak/preferences.changed";
static BOOL enabled;

static id agaPref(NSString *key) {
	return [[NSUserDefaults standardUserDefaults] objectForKey:key inDomain:nsDomainString];
}

static void notificationCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	NSNumber * enabledValue = (NSNumber *)agaPref(@"enabled");
	enabled = (enabledValue)? [enabledValue boolValue] : YES;
	AGALog(@"preferences: enabled=%d lowerHz=%@ lowPower=%@ antiBurnIn=%@ dim=%@ activeTheme=%@ (nil means default)",
		enabled, agaPref(@"lowerHz"), agaPref(@"lowPower"), agaPref(@"antiBurnIn"), agaPref(@"dim"), agaPref(@"activeTheme"));
}

@interface SBIconView : UIView
- (id)icon;
@end

@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
- (void)lockUIFromSource:(int)source withOptions:(id)options;
@end

@interface UIApplication (AGA)
- (id)_accessibilityFrontMostApplication;
@end

@interface SBHomeScreenViewController : UIViewController
@end

@interface SBCoverSheetPresentationManager : NSObject
+ (instancetype)sharedInstance;
- (UIViewController *)coverSheetViewController;
@end

@interface NSObject (AGAPrivate)
- (id)idleTimerController;
- (void)addDisabledIdleTimerAssertionReason:(id)reason;
- (void)removeDisabledIdleTimerAssertionReason:(id)reason;
- (BOOL)setPowerMode:(long long)mode error:(NSError **)error;
- (void)setPowerMode:(long long)mode fromSource:(NSString *)source;
- (NSArray *)currentCalls;
+ (instancetype)sharedInstance;
+ (instancetype)batterySaver;
@end

static __weak UIViewController *agaHome;
static NSUInteger agaRequest;

static void agaFindWidgets(UIView *view, NSMutableArray *frames) {
	if ([view isKindOfClass:NSClassFromString(@"SBIconView")] && [NSStringFromClass([[(SBIconView *)view icon] class]) containsString:@"Widget"]) {
		CGRect frame = [view convertRect:view.bounds toView:nil];
		// only the page on screen
		if (!view.hidden && CGRectContainsRect(CGRectInset(UIScreen.mainScreen.bounds, -1, -1), frame)) [frames addObject:NSStringFromCGRect(frame)];
		return;
	}
	for (UIView *child in view.subviews) agaFindWidgets(child, frames);
}

static void agaCapture(void) {
	if (!enabled || !agaHome) {
		AGALog(@"capture skipped: enabled=%d home=%@", enabled, agaHome);
		return;
	}
	if ([UIApplication.sharedApplication _accessibilityFrontMostApplication]) {
		AGALog(@"capture skipped: an app is in front");
		return;
	}
	if ([[%c(SBLockScreenManager) sharedInstance] isUILocked]) {
		AGALog(@"capture skipped: locked");
		return;
	}

	// returns a +1 object
	void *(*screenImage)(void) = (void *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
	if (!screenImage) {
		AGAError(@"_UICreateScreenUIImage not found");
		return;
	}
	UIImage *image = (__bridge_transfer UIImage *)screenImage();
	if (!image) {
		AGAError(@"screen capture returned nothing");
		return;
	}

	NSMutableArray *widgets = [NSMutableArray array];
	agaFindWidgets(agaHome.view, widgets);
	BOOL savedImage = [UIImageJPEGRepresentation(image, 0.85) writeToFile:@"/var/mobile/Documents/agaodt_home.jpg" atomically:YES];
	BOOL savedInfo = [@{@"width": @(UIScreen.mainScreen.bounds.size.width), @"widgets": widgets} writeToFile:@"/var/mobile/Documents/agaodt_home.plist" atomically:YES];
	AGALog(@"home screen captured: size=%@ widgets=%@ savedImage=%d savedInfo=%d", NSStringFromCGSize(image.size), widgets, savedImage, savedInfo);
}

// waits for the animation to settle, only the latest request runs
static void agaScheduleCapture(void) {
	NSUInteger request = ++agaRequest;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (request == agaRequest) agaCapture();
	});
}

#pragma mark - Always On Display

static void agaHide(NSString *reason);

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

@interface AGAAODController : UIViewController
@end
@implementation AGAAODController {
	AGACanvas *_canvas;
	NSTimer *_timer;
	NSUInteger _step;
}
- (BOOL)_canShowWhileLocked {
	return YES;
}
- (BOOL)prefersStatusBarHidden {
	return YES;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.blackColor;
	NSDictionary *theme = agaPref(@"theme");
	AGALog(@"building AOD view: bounds=%@ hasTheme=%d", NSStringFromCGRect(self.view.bounds), [theme isKindOfClass:NSDictionary.class]);
	_canvas = [[AGACanvas alloc] initWithFrame:self.view.bounds theme:[theme isKindOfClass:NSDictionary.class] ? theme : @{}];
	_canvas.userInteractionEnabled = NO;
	[self.view addSubview:_canvas];
	// tap to get back to the lock screen
	[self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];

	// redraw at the start of every minute, a still picture lets the display idle
	NSDate *next = [NSDate dateWithTimeIntervalSinceReferenceDate:(floor(NSDate.timeIntervalSinceReferenceDate / 60) + 1) * 60];
	__weak __typeof__(self) weakSelf = self;
	_timer = [[NSTimer alloc] initWithFireDate:next interval:60 repeats:YES block:^(NSTimer *timer) {
		[weakSelf tick];
	}];
	[NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)tick {
	if ([agaPref(@"antiBurnIn") boolValue]) {
		// walk a small square so no pixel stays lit for long
		static const int offsets[8][2] = {{0, 0}, {6, 0}, {6, 6}, {0, 6}, {-6, 6}, {-6, 0}, {-6, -6}, {0, -6}};
		_step = (_step + 1) % 8;
		_canvas.transform = CGAffineTransformMakeTranslation(offsets[_step][0], offsets[_step][1]);
	}
	[_canvas setNeedsDisplay];
	AGALog(@"tick: offset=(%.0f, %.0f) brightness=%.2f", _canvas.transform.tx, _canvas.transform.ty, UIScreen.mainScreen.brightness);
}
- (void)tapped {
	agaHide(@"tap");
}
- (void)stop {
	[_timer invalidate];
}
@end

static AGAWindow *agaWindow;
static CGFloat agaBrightness;
static BOOL agaTurnedOnLowPower;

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
static void agaLowPower(BOOL on) {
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

static void agaHide(NSString *reason) {
	if (!agaWindow) return;
	[(AGAAODController *)agaWindow.rootViewController stop];
	agaWindow.hidden = YES;
	agaWindow = nil;
	agaSetCap(0);
	UIScreen.mainScreen.brightness = agaBrightness;
	if (agaTurnedOnLowPower) agaLowPower(NO);
	agaTurnedOnLowPower = NO;
	agaKeepAwake(NO);
	AGALog(@"AOD hidden, reason=%@ brightness restored to %.2f", reason, agaBrightness);
}

static BOOL agaShow(void) {
	// leave the button alone during calls
	if ([[[%c(TUCallCenter) sharedInstance] currentCalls] count]) {
		AGALog(@"AOD not shown: call in progress");
		return NO;
	}

	SBLockScreenManager *lock = [%c(SBLockScreenManager) sharedInstance];
	if (![lock isUILocked]) [lock lockUIFromSource:1 withOptions:nil];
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
	agaWindow.hidden = NO;
	AGALog(@"window up: scene=%@ level=%.0f", scene, agaWindow.windowLevel);

	// "Dim screen" is how much to take off the current brightness
	NSNumber *dim = agaPref(@"dim");
	agaBrightness = UIScreen.mainScreen.brightness;
	UIScreen.mainScreen.brightness = agaBrightness * (1 - (dim ? dim.doubleValue : 20) / 100);
	AGALog(@"brightness %.2f -> %.2f (dim=%@)", agaBrightness, UIScreen.mainScreen.brightness, dim);

	if ([agaPref(@"lowPower") boolValue] && !NSProcessInfo.processInfo.lowPowerModeEnabled) {
		agaTurnedOnLowPower = YES;
		agaLowPower(YES);
	}
	agaKeepAwake(YES);
	// last, so it also covers links created while the window was set up
	NSNumber *hz = agaPref(@"lowerHz");
	agaSetCap(MIN(120, MAX(1, hz ? hz.floatValue : 1)));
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
		agaHide(@"screen blanked");
	});
}

// the power off and SOS sliders must stay reachable
%hook SBPowerDownViewController
- (void)viewWillAppear:(BOOL)animated {
	agaHide(@"power off screen");
	%orig;
}
%end

%hook SBHomeScreenViewController
- (void)viewDidAppear:(BOOL)animated {
	%orig;
	agaHome = self;
	AGALog(@"home screen appeared");
	agaScheduleCapture();
}
%end

%hook SpringBoard
- (void)frontDisplayDidChange:(id)display {
	%orig;
	AGALog(@"front display changed: %@", [display class]);
	agaScheduleCapture();
}
%end

%hook SBSleepWakeHardwareButtonInteraction
- (void)_performSleep {
	AGALog(@"sleep button: enabled=%d aodVisible=%d", enabled, agaWindow != nil);
	if (!enabled) {
		%orig; // normal behaviour
		return;
	}
	// second press wakes to the lock screen
	if (agaWindow) agaHide(@"sleep button");
	else if (!agaShow()) {
		AGALog(@"falling back to normal sleep");
		%orig;
	}
}
%end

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
	for (NSArray *hook in @[@[@"SBSleepWakeHardwareButtonInteraction", @"_performSleep"], @[@"SBPowerDownViewController", @"viewWillAppear:"], @[@"SBHomeScreenViewController", @"viewDidAppear:"], @[@"SpringBoard", @"frontDisplayDidChange:"]]) {
		if (![NSClassFromString(hook[0]) instancesRespondToSelector:NSSelectorFromString(hook[1])]) AGAError(@"hook target missing: -[%@ %@]", hook[0], hook[1]);
		else AGALog(@"hook target found: -[%@ %@]", hook[0], hook[1]);
	}

	%init;
}
