#import "AGACanvas.h"

@interface AGAThemeController : UIViewController
// the theme's name, script permissions are tied to it
@property (nonatomic, copy) NSString *name;
- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *theme))changed;
@end
