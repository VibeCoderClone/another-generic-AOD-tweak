#import "AGAShared.h"
#import "AGALog.h"
#import <Foundation/NSUserDefaults+Private.h>

static NSString *const kDomain = @"org.maberu-studio.another-generic-aod-tweak";
static CFStringRef const kChanged = CFSTR("org.maberu-studio.another-generic-aod-tweak/preferences.changed");

id AGAGet(NSString *key, id fallback) {
	return [[NSUserDefaults standardUserDefaults] objectForKey:key inDomain:kDomain] ?: fallback;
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
	self.view.tintColor = AGAColor(AGA_BLUE);
}
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	self.navigationController.navigationBar.tintColor = AGAColor(AGA_BLUE);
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
	// ';' separates strokes, each stroke is a list of x,y points
	NSDictionary *lines = @{
		@"layers": @"12,4 21,9 12,14 3,9 12,4;3,14 12,19 21,14",
		@"sliders": @"4,7 14,7;18,7 20,7;4,17 6,17;10,17 20,17;14,5 14,9;10,15 10,19",
		@"brush": @"10,14 20,4",
		@"code": @"8,7 3,12 8,17;16,7 21,12 16,17",
		@"move": @"5,3 19,11 13,13 10,19 5,3",
		@"picture": @"4,18 9,13 13,17 16,14 20,18",
		@"shape": @"5,5 19,5 19,19 5,19 5,5",
		@"pen": @"4,20 7,10 15,4 20,9 14,17 4,20 11,13",
		@"text": @"5,6 5,4 19,4 19,6;12,4 12,20;9,20 15,20",
	};
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
	return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextScaleCTM(context.CGContext, size / 24, size / 24);
		UIBezierPath *path = [UIBezierPath bezierPath];
		for (NSString *line in [lines[name] componentsSeparatedByString:@";"]) {
			BOOL first = YES;
			for (NSString *pair in [line componentsSeparatedByString:@" "]) {
				NSArray *xy = [pair componentsSeparatedByString:@","];
				CGPoint p = CGPointMake([xy[0] doubleValue], [xy[1] doubleValue]);
				if (first) [path moveToPoint:p]; else [path addLineToPoint:p];
				first = NO;
			}
		}
		if ([name isEqualToString:@"brush"]) {
			[path moveToPoint:CGPointMake(4, 20)];
			[path addCurveToPoint:CGPointMake(10, 16) controlPoint1:CGPointMake(8, 20) controlPoint2:CGPointMake(10, 19)];
			[path addArcWithCenter:CGPointMake(7, 16) radius:3 startAngle:0 endAngle:M_PI clockwise:NO];
		} else if ([name isEqualToString:@"picture"]) {
			[path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 4, 18, 16) cornerRadius:2]];
			[path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(7.4, 8.4, 3.2, 3.2)]];
		}
		path.lineWidth = stroke;
		path.lineCapStyle = kCGLineCapRound;
		path.lineJoinStyle = kCGLineJoinRound;
		[color setStroke];
		[path stroke];
	}];
}

UIImage *AGATile(NSString *name, uint32_t rgb) {
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
	return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[AGAColor(rgb) setFill];
		[[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:7] fill];
		[AGAIcon(name, 18, AGAColor(AGA_TEXT), 2) drawAtPoint:CGPointMake(5.5, 5.5)];
	}];
}
