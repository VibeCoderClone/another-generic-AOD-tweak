#import <UIKit/UIKit.h>

// Draws one theme. Elements are dictionaries: type, x (from the horizontal centre), y, w, h, plus text, image or points
@interface AGACanvas : UIView
@property (nonatomic, strong) NSMutableDictionary *theme;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *elements;
@property (nonatomic, copy) NSString *tool;
@property (nonatomic, copy) void (^wantsText)(CGPoint point);
@property (nonatomic, copy) void (^changed)(NSDictionary *theme);
- (instancetype)initWithFrame:(CGRect)frame theme:(NSDictionary *)theme;
- (void)add:(NSString *)type frame:(CGRect)frame extra:(NSDictionary *)extra;
- (void)save;
// Puts the clock, date and widgets back where they started
- (void)reset;
@end

@interface AGAThemeController : UIViewController
- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *theme))changed;
@end
