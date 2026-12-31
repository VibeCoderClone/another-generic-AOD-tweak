#import <UIKit/UIKit.h>

// The full screen "Add Effect" browser and its search
@interface AGAEffectsPage : UIViewController
- (instancetype)initWithPicked:(void (^)(NSString *name))picked;
@end

// The element's effects in the panel: show or hide each, drag to reorder
@interface AGAEffectList : UIScrollView
- (instancetype)initWithFrame:(CGRect)frame effects:(NSArray<NSDictionary *> *)effects changed:(void (^)(NSArray<NSDictionary *> *effects))changed;
@end
