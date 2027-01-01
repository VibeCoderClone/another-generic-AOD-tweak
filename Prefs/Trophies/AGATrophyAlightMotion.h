#import <UIKit/UIKit.h>
#import "../AGADesignIcons.h"

static inline void AGATrophyStroke(NSString *data, CGFloat width, UIColor *color) {
	UIBezierPath *path = AGAParsePath(data);
	path.lineWidth = width;
	path.lineCapStyle = kCGLineCapRound;
	path.lineJoinStyle = kCGLineJoinRound;
	[color setStroke];
	[path stroke];
}

// a keyframe
static inline void AGATrophyKey(CGFloat x, CGFloat y, CGFloat r, UIColor *color) {
	UIBezierPath *key = [UIBezierPath bezierPath];
	[key moveToPoint:CGPointMake(x, y - r)];
	[key addLineToPoint:CGPointMake(x + r, y)];
	[key addLineToPoint:CGPointMake(x, y + r)];
	[key addLineToPoint:CGPointMake(x - r, y)];
	[key closePath];
	[color setFill];
	[key fill];
}

// Alight Motion's trophy: curve editor handles hold an ease curve, a keyframe bounces out,
// a playhead makes the stem, a timeline the foot, and what was "borrowed" is tagged
static inline UIImage *AGATrophyAlightMotion(CGFloat side, UIColor *green) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextRef ctx = context.CGContext;
		CGContextScaleCTM(ctx, side / 24, side / 24);
		UIColor *white = UIColor.whiteColor, *red = [UIColor colorWithRed:1 green:0.37 blue:0.34 alpha:1];

		// cup and handles
		NSString *cup = @"M 6.5 6 L 17.5 6 L 17.5 10 C 17.5 13.3 15 15.5 12 15.5 C 9 15.5 6.5 13.3 6.5 10 Z";
		[[UIColor colorWithRed:0.09 green:0.25 blue:0.17 alpha:1] setFill];
		[AGAParsePath(cup) fill];
		AGATrophyStroke(cup, 0.55, green);
		AGATrophyStroke(@"M 6.5 7.3 C 2.5 6.5 2.5 12 7.3 12.6 M 17.5 7.3 C 21.5 6.5 21.5 12 16.7 12.6", 0.7, green);
		// the handles' own bezier handles
		AGATrophyStroke(@"M 6.5 7.3 L 2.5 6.5 M 7.3 12.6 L 2.5 12 M 17.5 7.3 L 21.5 6.5 M 16.7 12.6 L 21.5 12", 0.15, [white colorWithAlphaComponent:0.6]);
		[white setFill];
		for (NSValue *knob in @[@(CGPointMake(2.5, 6.5)), @(CGPointMake(2.5, 12)), @(CGPointMake(21.5, 6.5)), @(CGPointMake(21.5, 12))]) {
			CGPoint at = knob.CGPointValue;
			[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(at.x - 0.45, at.y - 0.45, 0.9, 0.9)] fill];
		}

		// ease in, ease out
		AGATrophyStroke(@"M 8.7 12.4 C 12.5 12.4 11.5 8.2 15.3 8.2", 0.5, white);
		AGATrophyKey(8.7, 12.4, 0.85, green);
		AGATrophyKey(15.3, 8.2, 0.85, green);

		// a keyframe jumping out, with onion skins
		AGATrophyStroke(@"M 8.6 5 C 9.5 1.2 13 0.8 15 2.8", 0.18, [white colorWithAlphaComponent:0.5]);
		AGATrophyKey(8.6, 4.6, 0.7, [green colorWithAlphaComponent:0.25]);
		AGATrophyKey(10.6, 2.3, 0.85, [green colorWithAlphaComponent:0.55]);
		AGATrophyKey(15, 3, 1.15, white);
		AGATrophyStroke(@"M 16.8 1.6 L 17.8 0.9 M 17.3 3.4 L 18.6 3.4", 0.25, green);

		// playhead and timeline
		NSString *head = @"M 11 16 L 13 16 L 13 16.9 L 12 17.9 L 11 16.9 Z";
		[red setFill];
		[AGAParsePath(head) fill];
		AGATrophyStroke(head, 0.3, red);
		AGATrophyStroke(@"M 12 17.9 L 12 19.2", 0.25, red);
		UIBezierPath *foot = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.5, 19.2, 15, 3.4) cornerRadius:0.8];
		foot.lineWidth = 0.35;
		[green setStroke];
		[foot stroke];
		CGRect clips[] = {{{5.3, 19.9}, {5, 0.8}}, {{8, 21.1}, {7.5, 0.8}}, {{13.5, 19.9}, {5, 0.8}}};
		uint32_t tints[] = {0x6f9ceb, 0xc58be0, 0xf2b35b};
		for (int i = 0; i < 3; i++) {
			[AGAColor(tints[i]) setFill];
			[[UIBezierPath bezierPathWithRoundedRect:clips[i] cornerRadius:0.4] fill];
		}
		AGATrophyStroke(@"M 12 19.4 L 12 22.4", 0.25, red);

		// the price of borrowing
		AGATrophyStroke(@"M 19.6 11.2 C 20.5 12.5 19.4 13.4 19.8 14.6", 0.15, white);
		CGContextTranslateCTM(ctx, 20.4, 15.6);
		CGContextRotateCTM(ctx, 12 * M_PI / 180);
		[[UIColor colorWithRed:0.96 green:0.89 blue:0.7 alpha:1] setFill];
		[AGAParsePath(@"M -2.8 0 L -1.9 -1.1 L 3 -1.1 L 3 1.1 L -1.9 1.1 Z") fill];
		[UIColor.blackColor setFill];
		[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-2.08, -0.28, 0.56, 0.56)] fill];
		[@"ON LOAN" drawAtPoint:CGPointMake(-1.35, -0.55) withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:0.9 weight:UIFontWeightHeavy], NSForegroundColorAttributeName: [UIColor colorWithRed:0.35 green:0.26 blue:0.06 alpha:1]}];
	}];
}
