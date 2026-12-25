#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSUserDefaults+Private.h>
#import "Prefs/AGACanvas.h"

static NSString * nsDomainString = @"org.maberu-studio.another-generic-aod-tweak";
static NSString * nsNotificationString = @"org.maberu-studio.another-generic-aod-tweak/preferences.changed";
static BOOL enabled;
static BOOL logging;

static void notificationCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	NSNumber * enabledValue = (NSNumber *)[[NSUserDefaults standardUserDefaults] objectForKey:@"enabled" inDomain:nsDomainString];
	enabled = (enabledValue)? [enabledValue boolValue] : YES;
	logging = [[[NSUserDefaults standardUserDefaults] objectForKey:@"logging" inDomain:nsDomainString] boolValue];
}

static void agaLog(NSString *str) {
	NSLog(@"[AGAODT] %@", str);
	if (!logging) return;

	// in case someone fucked up something and we doesn't know.
	NSString *path = @"/var/mobile/Documents/agaodt_presist.log";
	NSFileManager *fm = [NSFileManager defaultManager];
	if (![fm fileExistsAtPath:path]) {
		[fm createFileAtPath:path contents:nil attributes:nil];
	}

	NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
	[handle seekToEndOfFile];
	[handle writeData:[[NSString stringWithFormat:@"%@ %@\n", [NSDate date], str] dataUsingEncoding:NSUTF8StringEncoding]];
	[handle closeFile];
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
	if (!enabled || !agaHome) return;
	if ([UIApplication.sharedApplication _accessibilityFrontMostApplication]) return;
	if ([[%c(SBLockScreenManager) sharedInstance] isUILocked]) return;

	// returns a +1 object
	void *(*screenImage)(void) = (void *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
	if (!screenImage) return;
	UIImage *image = (__bridge_transfer UIImage *)screenImage();
	if (!image) return;

	NSMutableArray *widgets = [NSMutableArray array];
	agaFindWidgets(agaHome.view, widgets);
	[UIImageJPEGRepresentation(image, 0.85) writeToFile:@"/var/mobile/Documents/agaodt_home.jpg" atomically:YES];
	[@{@"width": @(UIScreen.mainScreen.bounds.size.width), @"widgets": widgets} writeToFile:@"/var/mobile/Documents/agaodt_home.plist" atomically:YES];
	agaLog(@"home screen captured");
}

// waits for the animation to settle, only the latest request runs
static void agaScheduleCapture(void) {
	NSUInteger request = ++agaRequest;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (request == agaRequest) agaCapture();
	});
}

#pragma mark - Always On Display

static void agaHide(void);

static id agaPref(NSString *key) {
	return [[NSUserDefaults standardUserDefaults] objectForKey:key inDomain:nsDomainString];
}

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
}
- (void)tapped {
	agaHide();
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
		agaLog(@"no idle timer controller");
		return;
	}
	id provider = nil;
	@try {
		provider = [[controller idleTimerController] valueForKey:@"_dashBoardIdleTimerProvider"];
	} @catch (NSException *exception) {
		agaLog(exception.reason);
	}
	if (![provider respondsToSelector:@selector(addDisabledIdleTimerAssertionReason:)]) {
		agaLog(@"no idle timer provider");
		return;
	}
	if (awake) [provider addDisabledIdleTimerAssertionReason:@"AGAODTweak"];
	else [provider removeDisabledIdleTimerAssertionReason:@"AGAODTweak"];
}

// _PMLowPowerMode is iOS 16 and up, _CDBatterySaver is older
static void agaLowPower(BOOL on) {
	id modern = [%c(_PMLowPowerMode) sharedInstance];
	if ([modern respondsToSelector:@selector(setPowerMode:fromSource:)]) [modern setPowerMode:on fromSource:@"SpringBoard"];
	else [[%c(_CDBatterySaver) sharedInstance] setPowerMode:on error:nil];
}

static void agaHide(void) {
	if (!agaWindow) return;
	[(AGAAODController *)agaWindow.rootViewController stop];
	agaWindow.hidden = YES;
	agaWindow = nil;
	UIScreen.mainScreen.brightness = agaBrightness;
	if (agaTurnedOnLowPower) agaLowPower(NO);
	agaTurnedOnLowPower = NO;
	agaKeepAwake(NO);
	agaLog(@"AOD hidden");
}

static BOOL agaShow(void) {
	// leave the button alone during calls
	if ([[[%c(TUCallCenter) sharedInstance] currentCalls] count]) return NO;

	SBLockScreenManager *lock = [%c(SBLockScreenManager) sharedInstance];
	if (![lock isUILocked]) [lock lockUIFromSource:1 withOptions:nil];
	// never cover an unlocked phone
	if (![lock isUILocked]) return NO;

	UIWindowScene *scene = agaCoverSheet().view.window.windowScene;
	if (!scene) scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
	agaWindow = [[AGAWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	agaWindow.windowScene = scene;
	agaWindow.windowLevel = 2050;
	agaWindow.rootViewController = [AGAAODController new];
	agaWindow.hidden = NO;

	// "Dim screen" is how much to take off the current brightness
	NSNumber *dim = agaPref(@"dim");
	agaBrightness = UIScreen.mainScreen.brightness;
	UIScreen.mainScreen.brightness = agaBrightness * (1 - (dim ? dim.doubleValue : 20) / 100);

	if ([agaPref(@"lowPower") boolValue] && !NSProcessInfo.processInfo.lowPowerModeEnabled) {
		agaTurnedOnLowPower = YES;
		agaLowPower(YES);
	}
	agaKeepAwake(YES);
	agaLog(@"AOD shown");
	return YES;
}

// get out of the way of calls and of a display that was switched off by something else
static void agaDismiss(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	dispatch_async(dispatch_get_main_queue(), ^{
		agaHide();
	});
}

// the power off and SOS sliders must stay reachable
%hook SBPowerDownViewController
- (void)viewWillAppear:(BOOL)animated {
	agaHide();
	%orig;
}
%end

%hook SBHomeScreenViewController
- (void)viewDidAppear:(BOOL)animated {
	%orig;
	agaHome = self;
	agaScheduleCapture();
}
%end

%hook SpringBoard
- (void)frontDisplayDidChange:(id)display {
	%orig;
	agaScheduleCapture();
}
%end

%hook SBSleepWakeHardwareButtonInteraction
- (void)_performSleep {
	if (!enabled) {
		%orig; // normal behaviour
		return;
	}
	agaLog(@"sleep intercepted");
	// second press wakes to the lock screen
	if (agaWindow) agaHide();
	else if (!agaShow()) %orig;
}
%end

%ctor {
	// Set variables on start up
	notificationCallback(NULL, NULL, NULL, NULL, NULL);

	// Register for 'PostNotification' notifications
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, notificationCallback, (CFStringRef)nsNotificationString, NULL, CFNotificationSuspensionBehaviorCoalesce);

	// Add any personal initializations
	[[NSNotificationCenter defaultCenter] addObserverForName:@"TUCallCenterCallStatusChangedNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		agaHide();
	}];
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, agaDismiss, CFSTR("com.apple.springboard.hasBlankedScreen"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
	agaLog(@"loaded");

	%init;
}
