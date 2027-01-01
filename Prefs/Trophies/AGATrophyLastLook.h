#import "AGATrophyAlightMotion.h"

static inline void AGATrophyShape(NSString *data, UIColor *fill, CGFloat width, UIColor *edge) {
	[fill setFill];
	[AGAParsePath(data) fill];
	if (width > 0) AGATrophyStroke(data, width, edge);
}

// a four pointed sparkle
static inline void AGATrophyStar(CGFloat x, CGFloat y, CGFloat r, UIColor *color) {
	CGFloat q = r * 0.22;
	UIBezierPath *star = [UIBezierPath bezierPath];
	[star moveToPoint:CGPointMake(x, y - r)];
	[star addQuadCurveToPoint:CGPointMake(x + r, y) controlPoint:CGPointMake(x + q, y - q)];
	[star addQuadCurveToPoint:CGPointMake(x, y + r) controlPoint:CGPointMake(x + q, y + q)];
	[star addQuadCurveToPoint:CGPointMake(x - r, y) controlPoint:CGPointMake(x - q, y + q)];
	[star addQuadCurveToPoint:CGPointMake(x, y - r) controlPoint:CGPointMake(x - q, y - q)];
	[color setFill];
	[star fill];
}

static inline void AGATrophyWords(NSString *words, CGFloat x, CGFloat baseline, CGFloat size, UIFontWeight weight, UIColor *color) {
	UIFont *font = [UIFont systemFontOfSize:size weight:weight];
	NSDictionary *style = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color};
	[words drawAtPoint:CGPointMake(x - [words sizeWithAttributes:style].width / 2, baseline - font.ascender) withAttributes:style];
}

// LastLook's trophy: one last sleepy look before the night, with a clock in the eye and one
// that stays on above, crescent handles, and a pillow to rest on
static inline UIImage *AGATrophyLastLook(CGFloat side, UIColor *violet) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextScaleCTM(context.CGContext, side / 24, side / 24);
		UIColor *dusk = AGAColor(0x2a1838), *moonlight = AGAColor(0xf1e4f8), *white = UIColor.whiteColor;

		// the always on clock, and sleep
		AGATrophyWords(@"23:59", 12, 4, 3.4, UIFontWeightThin, [moonlight colorWithAlphaComponent:0.8]);
		AGATrophyWords(@"z", 18.6, 6, 1.6, UIFontWeightBold, [moonlight colorWithAlphaComponent:0.6]);
		AGATrophyWords(@"Z", 20.2, 4.4, 2.1, UIFontWeightBold, [moonlight colorWithAlphaComponent:0.85]);
		AGATrophyStar(3.4, 3.6, 1, moonlight);
		AGATrophyStar(5.6, 1.7, 0.55, moonlight);
		AGATrophyStar(21, 17.2, 0.8, moonlight);
		AGATrophyStar(2.8, 17.8, 0.55, moonlight);

		// crescent moons to hold it by
		AGATrophyShape(@"M 6.5 7 C 1.5 6.5 1.5 13 7.6 13.2 C 4 12 3.4 8.6 6.5 8.4 Z", violet, 0.3, violet);
		AGATrophyShape(@"M 17.5 7 C 22.5 6.5 22.5 13 16.4 13.2 C 20 12 20.6 8.6 17.5 8.4 Z", violet, 0.3, violet);
		AGATrophyShape(@"M 6.5 6 L 17.5 6 L 17.5 10 C 17.5 13.3 15 15.5 12 15.5 C 9 15.5 6.5 13.3 6.5 10 Z", dusk, 0.55, violet);

		// the eye, its hands at three minutes to shut
		AGATrophyShape(@"M 7.8 10.6 C 10 7.4 14 7.4 16.2 10.6 C 14 13.8 10 13.8 7.8 10.6 Z", moonlight, 0, nil);
		[AGAColor(0x7b3fa0) setFill];
		[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9.95, 8.85, 4.1, 4.1)] fill];
		AGATrophyStroke(@"M 12 10.9 L 12 12.4 M 12 10.9 L 13.2 11.5", 0.3, white);
		[white setFill];
		[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(10.52, 10.82, 0.76, 0.76)] fill];
		// heavy lid and lashes
		AGATrophyShape(@"M 7.8 10.6 C 10 7.4 14 7.4 16.2 10.6 C 14 9.9 10 9.9 7.8 10.6 Z", AGAColor(0x8a55a8), 0.35, violet);
		AGATrophyStroke(@"M 9.4 8.8 L 8.8 7.8 M 14.6 8.8 L 15.2 7.8 M 12 8.2 L 12 7.1", 0.3, violet);

		// stem and pillow
		AGATrophyShape(@"M 11 15.6 C 11.4 16.8 11.2 17.6 10.4 18.8 L 13.6 18.8 C 12.8 17.6 12.6 16.8 13 15.6", dusk, 0.5, violet);
		AGATrophyShape(@"M 4.6 18.8 C 8 19.7 16 19.7 19.4 18.8 C 18.4 20.4 18.4 21.4 19.4 23 C 16 22.2 8 22.2 4.6 23 C 5.6 21.4 5.6 20.4 4.6 18.8 Z", AGAColor(0x5b3a72), 0.4, violet);
		AGATrophyStroke(@"M 7 20.3 C 10 20.9 14 20.9 17 20.3", 0.2, [moonlight colorWithAlphaComponent:0.5]);
	}];
}
