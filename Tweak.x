#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSUserDefaults+Private.h>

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
@end

@interface UIApplication (AGA)
- (id)_accessibilityFrontMostApplication;
@end

@interface SBHomeScreenViewController : UIViewController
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
	// your instructions here
}
%end

%ctor {
	// Set variables on start up
	notificationCallback(NULL, NULL, NULL, NULL, NULL);

	// Register for 'PostNotification' notifications
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, notificationCallback, (CFStringRef)nsNotificationString, NULL, CFNotificationSuspensionBehaviorCoalesce);

	// Add any personal initializations
	agaLog(@"loaded");

	%init;
}
