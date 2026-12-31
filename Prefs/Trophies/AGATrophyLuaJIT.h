#import <UIKit/UIKit.h>
#import "../AGADesignIcons.h"
#import "../AGALucide.h"

// LuaJIT's trophy: a moon (lua) flying so fast it burns blue, trailing bits of script
static inline UIImage *AGATrophyLuaJIT(CGFloat side, UIColor *blue) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextRef ctx = context.CGContext;
		CGContextScaleCTM(ctx, side / 24, side / 24);

		// the tail, drawn pointing right from the moon and then turned down to the left
		CGContextSaveGState(ctx);
		CGContextTranslateCTM(ctx, 16, 8);
		CGContextRotateCTM(ctx, 3 * M_PI / 4);

		UIBezierPath *outer = AGAParsePath(@"M 0 -4.1 C 6 -5 9 -2.6 18 -3.6 C 15 -2.4 13 -1.8 11.5 -1.4 C 15 -1.2 18 -0.4 21.5 0.2 C 17 0.6 14 1 12 1.6 C 14 2.2 15 2.8 17 4 C 10 3 6 5 0 4.8 Z");
		UIBezierPath *inner = AGAParsePath(@"M 0 -3.2 C 4 -3.2 7 -1.2 12 -1.6 C 10 -0.8 9 -0.5 8 -0.2 C 10 0 12 0.4 14 1 C 9 1.2 5 3.2 0 3.2 Z");
		CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
		NSArray *flames = @[
			@[outer, blue, @21.5],
			@[inner, [UIColor colorWithRed:0.82 green:0.93 blue:1 alpha:1], @14],
		];
		for (NSArray *flame in flames) {
			UIColor *color = flame[1];
			NSArray *colors = @[(id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
			CGGradientRef fade = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
			CGContextSaveGState(ctx);
			[(UIBezierPath *)flame[0] addClip];
			CGContextDrawLinearGradient(ctx, fade, CGPointZero, CGPointMake([flame[2] doubleValue], 0), kCGGradientDrawsBeforeStartLocation);
			CGContextRestoreGState(ctx);
			CGGradientRelease(fade);
		}
		CGColorSpaceRelease(space);

		// the script left behind, in editor colors
		UIBezierPath *keywords = AGAParsePath(@"M 9 -6 L 12 -6 M 15.6 -5.4 L 16.4 -5.4 M 11 5.6 L 12.2 5.6");
		UIBezierPath *names = AGAParsePath(@"M 13.2 -6 L 15 -6 M 8 6.6 L 9.6 6.6 M 14 5.6 L 16.4 5.6");
		keywords.lineWidth = names.lineWidth = 0.6;
		keywords.lineCapStyle = names.lineCapStyle = kCGLineCapRound;
		[[UIColor colorWithRed:0.78 green:0.56 blue:0.95 alpha:1] setStroke];
		[keywords stroke];
		[[UIColor colorWithRed:0.45 green:0.86 blue:0.66 alpha:1] setStroke];
		[names stroke];
		CGContextRestoreGState(ctx);

		// the moon, from the tweak's own icons
		CGContextSaveGState(ctx);
		CGContextTranslateCTM(ctx, 16, 8);
		CGContextScaleCTM(ctx, 11.0 / 24, 11.0 / 24);
		CGContextTranslateCTM(ctx, -12, -12);
		UIBezierPath *moon = AGAParsePath(AGALucidePaths()[@"moon"]);
		moon.lineWidth = 1.6;
		moon.lineJoinStyle = kCGLineJoinRound;
		[[UIColor colorWithRed:0.93 green:0.97 blue:1 alpha:1] setFill];
		[moon fill];
		[blue setStroke];
		[moon stroke];
		CGContextRestoreGState(ctx);

		// a few stars rushing past
		UIBezierPath *stars = AGAParsePath(@"M 3.4 6.8 L 6.2 4 M 8 3.4 L 9 2.4 M 19.6 19.4 L 22 17 M 16 21.8 L 17 20.8");
		stars.lineWidth = 0.3;
		stars.lineCapStyle = kCGLineCapRound;
		[[UIColor colorWithWhite:1 alpha:0.55] setStroke];
		[stars stroke];
	}];
}
