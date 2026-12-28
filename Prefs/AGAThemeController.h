#import "AGACanvas.h"

@interface AGAThemeController : UIViewController
// the theme's name, script permissions are tied to it
@property (nonatomic, copy) NSString *name;
- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *theme))changed;
// Apply was tapped, with the theme as it is now
@property (nonatomic, copy) void (^apply)(NSDictionary *theme);
@end
