#import <UIKit/UIKit.h>
#import "../AGADesignIcons.h"
#import "../AGALucide.h"

// Lucide's trophy: a lantern, with the tweak's own Lucide icons rising out of it like sparks
static inline UIImage *AGATrophyLucide(CGFloat side, UIColor *gold) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextRef ctx = context.CGContext;
		CGContextScaleCTM(ctx, side / 24, side / 24);

		// the glow
		CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
		NSArray *colors = @[(id)[gold colorWithAlphaComponent:0.45].CGColor, (id)[gold colorWithAlphaComponent:0].CGColor];
		CGGradientRef glow = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
		CGContextDrawRadialGradient(ctx, glow, CGPointMake(12, 17.5), 0, CGPointMake(12, 17.5), 9, 0);
		CGGradientRelease(glow);
		CGColorSpaceRelease(space);

		// the flame
		[[UIColor colorWithRed:1 green:0.48 blue:0.16 alpha:1] setFill];
		[AGAParsePath(@"M 12.3 14.8 C 12.6 16.4 14.4 17 14.4 18.8 C 14.4 20.2 13.3 21 12 21 C 10.7 21 9.6 20.2 9.6 18.8 C 9.6 17.8 10.2 17.1 10.8 16.6 C 10.8 17.4 11.1 17.8 11.6 18 C 11.3 16.8 11.6 15.6 12.3 14.8 Z") fill];
		[[UIColor colorWithRed:1 green:0.87 blue:0.42 alpha:1] setFill];
		[AGAParsePath(@"M 12.1 17.6 C 12.4 18.6 13.2 19 13.2 19.8 C 13.2 20.5 12.7 21 12 21 C 11.3 21 10.8 20.5 10.8 19.8 C 10.8 19 11.8 18.6 12.1 17.6 Z") fill];

		// the lantern: ring, cap, glass and base
		UIBezierPath *lantern = AGAParsePath(@"M 12 9.6 C 12.66 9.6 13.2 10.14 13.2 10.8 C 13.2 11.46 12.66 12 12 12 C 11.34 12 10.8 11.46 10.8 10.8 C 10.8 10.14 11.34 9.6 12 9.6 Z "
			@"M 8.4 14 L 10.6 12 L 13.4 12 L 15.6 14 Z "
			@"M 9 14 C 7.4 16.6 7.6 19.2 9 21.6 M 15 14 C 16.6 16.6 16.4 19.2 15 21.6 "
			@"M 8 21.6 L 16 21.6 L 16.6 23.2 L 7.4 23.2 Z");
		lantern.lineWidth = 0.6;
		lantern.lineCapStyle = kCGLineCapRound;
		lantern.lineJoinStyle = kCGLineJoinRound;
		[gold setStroke];
		[lantern stroke];

		// the sparks: icon, center x, center y, size, tilt in degrees, opacity
		NSArray<NSArray *> *sparks = @[
			@[@"star", @12, @4.6, @4.4, @0, @1],
			@[@"zap", @6.8, @7, @3.2, @-18, @0.95],
			@[@"moon", @17.3, @6.8, @3.2, @16, @0.95],
			@[@"pen-tool", @20.3, @12.4, @2.8, @14, @0.75],
			@[@"eye", @3.7, @12.4, @2.8, @-12, @0.75],
			@[@"layers", @7.4, @2.2, @2.2, @-10, @0.55],
			@[@"play", @17, @2.2, @2, @12, @0.55],
		];
		for (NSArray *spark in sparks) {
			CGFloat size = [spark[3] doubleValue];
			CGContextSaveGState(ctx);
			CGContextTranslateCTM(ctx, [spark[1] doubleValue], [spark[2] doubleValue]);
			CGContextRotateCTM(ctx, [spark[4] doubleValue] * M_PI / 180);
			CGContextScaleCTM(ctx, size / 24, size / 24);
			CGContextTranslateCTM(ctx, -12, -12);
			UIBezierPath *icon = AGAParsePath(AGALucidePaths()[spark[0]]);
			icon.lineWidth = 2;
			icon.lineCapStyle = kCGLineCapRound;
			icon.lineJoinStyle = kCGLineJoinRound;
			[[gold colorWithAlphaComponent:[spark[5] doubleValue]] setStroke];
			[icon stroke];
			CGContextRestoreGState(ctx);
		}
	}];
}
