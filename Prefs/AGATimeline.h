#import "AGACanvas.h"

// Transport row, ruler, playhead and one clip for each element. The playhead
// stays in the middle and time runs under it, without an end
@interface AGATimeline : UIView
@property (nonatomic, weak) AGACanvas *canvas;
@property (nonatomic, strong) UIButton *settings;
@property (nonatomic, copy) void (^picked)(NSMutableDictionary *element);
// a track is being moved up or down
@property (nonatomic, copy) void (^lifting)(void);
// the properties the keyframe button keys right now
@property (nonatomic, copy) NSArray<NSString *> *(^keyframeKeys)(void);
// the graph button beside the keyframe button was tapped
@property (nonatomic, copy) void (^graphed)(void);
- (void)reload;
// the undo or redo button was tapped
@property (nonatomic, copy) void (^stepped)(BOOL redo);
// "Link to…" in a clip's menu
@property (nonatomic, copy) void (^linkWanted)(NSMutableDictionary *element);
- (void)update;
// how much of the bottom the panel hides
@property (nonatomic) CGFloat covered;
// scrolls to the selected element's track, once for each new selection
- (void)reveal;
@end
