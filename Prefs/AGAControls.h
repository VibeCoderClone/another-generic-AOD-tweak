#import "AGAShared.h"

// The editor design's colours. The top bar and timeline follow the system, the panel is always dark
UIColor *AGAInk(void);
UIColor *AGAPaper(void);
#define AGA_PANEL 0x1c1c1e
#define AGA_TILE 0x2c2c2e
#define AGA_MUTED 0xa1a1a6
#define AGA_PLAYHEAD 0xff6a3d

UIFont *AGAFont(CGFloat size);
UILabel *AGAText(UIView *parent, CGRect frame, NSString *text, CGFloat size, UIColor *color);
UIButton *AGAButton(UIView *parent, CGRect frame, NSString *title, NSString *icon, void (^tap)(UIButton *button));

// carries on after a flick and slows down like a UIScrollView
@interface AGAMomentum : NSObject
// step gets the distance for one frame and returns NO at an end. done runs once, however it stops
- (void)start:(CGPoint)velocity step:(BOOL (^)(CGPoint move))step done:(void (^)(void))done;
- (void)stop;
@end

// a ruler that is dragged sideways. No limit unless min and max differ
@interface AGARuler : UIView
@property (nonatomic) double value, min, max, step;
@property (nonatomic) BOOL vertical;
@property (nonatomic, copy) void (^changed)(double value);
@property (nonatomic, copy) void (^ended)(void);
@end

// the rotation dial, degrees
@interface AGADial : AGARuler
@end

// a trackpad: reports how far the finger moved
@interface AGAPad : UIView
@property (nonatomic, copy) void (^moved)(CGPoint delta);
@property (nonatomic, copy) void (^ended)(void);
@end

// hue ring with a saturation and value triangle
@interface AGAWheel : UIView
@property (nonatomic) uint32_t rgb;
@property (nonatomic, copy) void (^picked)(uint32_t rgb);
@property (nonatomic, copy) void (^ended)(void);
@end

// two gradient points, which may be dragged outside the square
@interface AGAGradientPad : UIView
@property (nonatomic, copy) NSArray<NSNumber *> *colors, *points;
@property (nonatomic, copy) void (^moved)(NSArray<NSNumber *> *points);
@property (nonatomic, copy) void (^ended)(void);
// a point was tapped, to change its colour
@property (nonatomic, copy) void (^chosen)(NSUInteger index);
@end
