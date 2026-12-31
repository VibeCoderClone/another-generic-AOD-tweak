#import <UIKit/UIKit.h>

// The full screen "Add Effect" browser and its search
@interface AGAEffectsPage : UIViewController
// sound and picture say which kinds of effect the element can use
- (instancetype)initWithSound:(BOOL)sound picture:(BOOL)picture picked:(void (^)(NSString *name))picked;
@end

// The element's effects in the panel: tap one to open its settings, show or hide
// each, drag to reorder
@interface AGAEffectList : UIScrollView
// open is the row whose settings are showing, -1 for none. changed gets commit NO
// while a slider is being dragged, and name is the effect that was touched
- (instancetype)initWithFrame:(CGRect)frame effects:(NSArray<NSDictionary *> *)effects open:(NSInteger)open
	changed:(void (^)(NSArray<NSDictionary *> *effects, BOOL commit, NSString *name))changed opened:(void (^)(NSInteger open))opened;
@end
