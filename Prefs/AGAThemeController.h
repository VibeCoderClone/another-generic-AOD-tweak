#import "AGACanvas.h"

@interface AGAThemeController : UIViewController
- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *theme))changed;
@end
