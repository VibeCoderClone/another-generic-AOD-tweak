#import "AGAShared.h"
#import "AGAScript.h"
#import "AGALog.h"
#import "AGALucide.h"
#import <Foundation/NSUserDefaults+Private.h>

static NSString *const kDomain = @"org.maberu-studio.another-generic-aod-tweak";
static CFStringRef const kChanged = CFSTR("org.maberu-studio.another-generic-aod-tweak/preferences.changed");

id AGAGet(NSString *key, id fallback) {
	return [[NSUserDefaults standardUserDefaults] objectForKey:key inDomain:kDomain] ?: fallback;
}

float AGAGetBrightness(void) {
	return UIScreen.mainScreen.brightness;
}

void AGAPutBrightness(float level) {
	UIScreen.mainScreen.brightness = level;
}

void AGASet(NSString *key, id value) {
	[[NSUserDefaults standardUserDefaults] setObject:value forKey:key inDomain:kDomain];
	BOOL plain = !value || [value isKindOfClass:NSNumber.class];
	AGALog(@"set %@ = %@", key, plain ? value : [NSString stringWithFormat:@"<%@, %lu entries>", [value class], (unsigned long)([value respondsToSelector:@selector(count)] ? [value count] : [value length])]);
	CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), kChanged, NULL, NULL, YES);
}

@implementation AGAPage
- (void)viewDidLoad {
	[super viewDidLoad];
	self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
	self.view.tintColor = AGAColor(AGA_TEXT);
}
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	self.navigationController.navigationBar.tintColor = AGAColor(AGA_TEXT);
}
- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	// hand the bar back to Settings when leaving the tweak
	if (![self.navigationController.topViewController isKindOfClass:AGAPage.class]) {
		self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
		self.navigationController.navigationBar.tintColor = nil;
	}
}
@end

UIImage *AGAIcon(NSString *name, CGFloat size, UIColor *color, CGFloat stroke) {
	// the tool names used by the editor, everything else is already a Lucide name
	NSDictionary *aliases = @{@"sliders": @"sliders-horizontal", @"move": @"mouse-pointer-2", @"picture": @"image", @"shape": @"shapes", @"pen": @"pen-tool", @"text": @"type"};
	NSString *data = AGALucidePaths()[aliases[name] ?: name];
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
	return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextScaleCTM(context.CGContext, size / 24, size / 24);
		UIBezierPath *path = [UIBezierPath bezierPath];
		NSScanner *scanner = [NSScanner scannerWithString:data ?: @""];
		NSCharacterSet *commands = [NSCharacterSet characterSetWithCharactersInString:@"MLCZ"];
		NSString *command = nil;
		while ([scanner scanCharactersFromSet:commands intoString:&command]) {
			// closing takes no numbers
			if ([command isEqualToString:@"Z"]) {
				[path closePath];
				continue;
			}
			double v[6] = {0};
			int count = [command isEqualToString:@"C"] ? 6 : 2;
			for (int i = 0; i < count; i++) [scanner scanDouble:&v[i]];
			if ([command isEqualToString:@"M"]) [path moveToPoint:CGPointMake(v[0], v[1])];
			else if ([command isEqualToString:@"L"]) [path addLineToPoint:CGPointMake(v[0], v[1])];
			else [path addCurveToPoint:CGPointMake(v[4], v[5]) controlPoint1:CGPointMake(v[0], v[1]) controlPoint2:CGPointMake(v[2], v[3])];
		}
		path.lineWidth = stroke;
		path.lineCapStyle = kCGLineCapRound;
		path.lineJoinStyle = kCGLineJoinRound;
		[color setStroke];
		[path stroke];
	}];
}

UIImage *AGAMenuIcon(NSString *name) {
	return [AGAIcon(name, 20, UIColor.blackColor, 2) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

UIImage *AGATile(NSString *name, uint32_t rgb) {
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
	return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[AGAColor(rgb) setFill];
		[[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:7] fill];
		[AGAIcon(name, 18, AGAColor(AGA_TEXT), 2) drawAtPoint:CGPointMake(5.5, 5.5)];
	}];
}
