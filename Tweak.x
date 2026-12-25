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
