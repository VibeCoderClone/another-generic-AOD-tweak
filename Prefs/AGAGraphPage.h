#import "AGACanvas.h"

// The panel's graph page: how the selected element moves between the two
// keyframes around the playhead. 390 x 400 on the design grid
@interface AGAGraphPage : UIView
- (instancetype)initWithCanvas:(AGACanvas *)canvas;
// follows the playhead onto another keyframe transition
- (void)reload;
@end
