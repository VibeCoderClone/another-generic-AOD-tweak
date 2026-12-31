#import <UIKit/UIKit.h>

// Lucide's trophy: a cup still on the icon designer's drawing board,
// with the 24x24 grid, the pen tool handles and a glint of light
static inline UIImage *AGATrophyLucide(CGFloat side, UIColor *gold) {
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextScaleCTM(context.CGContext, side / 24, side / 24);

		// the grid
		UIBezierPath *grid = [UIBezierPath bezierPath];
		for (int i = 0; i <= 24; i += 3) {
			[grid moveToPoint:CGPointMake(i, 0)];
			[grid addLineToPoint:CGPointMake(i, 24)];
			[grid moveToPoint:CGPointMake(0, i)];
			[grid addLineToPoint:CGPointMake(24, i)];
		}
		grid.lineWidth = 0.05;
		[[UIColor colorWithWhite:1 alpha:0.18] setStroke];
		[grid stroke];

		// the cup, handles, stem and foot in one round 1.2 stroke
		UIBezierPath *cup = [UIBezierPath bezierPath];
		[cup moveToPoint:CGPointMake(7, 4)];
		[cup addLineToPoint:CGPointMake(17, 4)];
		[cup addLineToPoint:CGPointMake(17, 9)];
		[cup addCurveToPoint:CGPointMake(12, 14) controlPoint1:CGPointMake(17, 11.76) controlPoint2:CGPointMake(14.76, 14)];
		[cup addCurveToPoint:CGPointMake(7, 9) controlPoint1:CGPointMake(9.24, 14) controlPoint2:CGPointMake(7, 11.76)];
		[cup closePath];
		[cup moveToPoint:CGPointMake(7, 6)];
		[cup addCurveToPoint:CGPointMake(7.5, 11) controlPoint1:CGPointMake(3, 6) controlPoint2:CGPointMake(3.5, 10.5)];
		[cup moveToPoint:CGPointMake(17, 6)];
		[cup addCurveToPoint:CGPointMake(16.5, 11) controlPoint1:CGPointMake(21, 6) controlPoint2:CGPointMake(20.5, 10.5)];
		[cup moveToPoint:CGPointMake(12, 14)];
		[cup addLineToPoint:CGPointMake(12, 18)];
		[cup moveToPoint:CGPointMake(8, 21)];
		[cup addCurveToPoint:CGPointMake(16, 21) controlPoint1:CGPointMake(8, 17) controlPoint2:CGPointMake(16, 17)];
		[cup closePath];
		cup.lineWidth = 1.2;
		cup.lineCapStyle = kCGLineCapRound;
		cup.lineJoinStyle = kCGLineJoinRound;
		[gold setStroke];
		[cup stroke];

		// pen tool handles on the bottom curves of the bowl
		UIBezierPath *arms = [UIBezierPath bezierPath];
		[arms moveToPoint:CGPointMake(17, 9)];
		[arms addLineToPoint:CGPointMake(17, 11.76)];
		[arms moveToPoint:CGPointMake(9.24, 14)];
		[arms addLineToPoint:CGPointMake(14.76, 14)];
		[arms moveToPoint:CGPointMake(7, 9)];
		[arms addLineToPoint:CGPointMake(7, 11.76)];
		arms.lineWidth = 0.2;
		[UIColor.whiteColor setStroke];
		[arms stroke];

		[UIColor.whiteColor setFill];
		CGPoint knobs[] = {{17, 11.76}, {9.24, 14}, {14.76, 14}, {7, 11.76}};
		for (int i = 0; i < 4; i++)
			[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(knobs[i].x - 0.3, knobs[i].y - 0.3, 0.6, 0.6)] fill];
		CGPoint anchors[] = {{17, 9}, {12, 14}, {7, 9}};
		for (int i = 0; i < 3; i++) {
			UIBezierPath *box = [UIBezierPath bezierPathWithRect:CGRectMake(anchors[i].x - 0.4, anchors[i].y - 0.4, 0.8, 0.8)];
			box.lineWidth = 0.2;
			[UIColor.blackColor setFill];
			[box fill];
			[box stroke];
		}

		// the glint
		UIBezierPath *glint = [UIBezierPath bezierPath];
		[glint moveToPoint:CGPointMake(12, 6)];
		[glint addQuadCurveToPoint:CGPointMake(15, 9) controlPoint:CGPointMake(12.4, 8.6)];
		[glint addQuadCurveToPoint:CGPointMake(12, 12) controlPoint:CGPointMake(12.4, 9.4)];
		[glint addQuadCurveToPoint:CGPointMake(9, 9) controlPoint:CGPointMake(11.6, 9.4)];
		[glint addQuadCurveToPoint:CGPointMake(12, 6) controlPoint:CGPointMake(11.6, 8.6)];
		[gold setFill];
		[glint fill];
	}];
}
