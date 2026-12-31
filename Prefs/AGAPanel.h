#import "AGACanvas.h"

// The dark sheet at the bottom of the editor. Every page is laid out on the
// design's 390 x 380 grid and scaled to the screen
@interface AGAPanel : UIView
@property (nonatomic, weak) AGACanvas *canvas;
@property (nonatomic, weak) UIViewController *host;
// "gallery", "files", "path", "audio-files", "audio-path", "fill-gallery", "fill-files", "fill-path"
@property (nonatomic, copy) void (^request)(NSString *what);
@property (nonatomic, copy) void (^closed)(void);
// hides the panel while a script plays, for this many seconds or until a tap
@property (nonatomic, copy) void (^stepAside)(double seconds);
// "add", "select", "text", "script", "pen", "graph"
- (void)show:(NSString *)page;
// the current page's height on the 390 wide design grid
- (CGFloat)pageHeight;
- (void)dismiss;
// what a keyframe should hold on the current page, empty when there is nothing to key
- (NSArray<NSString *> *)keyframeKeys;
// the page that suits the selected element
- (void)showSpecial;
// the playhead moved or the keyframes changed
- (void)timeChanged;
@end
