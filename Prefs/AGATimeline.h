#import "AGACanvas.h"

// Transport row, ruler, playhead and one clip for each element. The playhead
// stays in the middle and time runs under it, without an end
@interface AGATimeline : UIView
@property (nonatomic, weak) AGACanvas *canvas;
@property (nonatomic, strong) UIButton *settings;
@property (nonatomic, copy) void (^picked)(NSMutableDictionary *element);
- (void)reload;
- (void)update;
@end
