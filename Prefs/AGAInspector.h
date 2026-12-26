#import "AGACanvas.h"

// Properties of the selected element, or the layer list when nothing is selected
@interface AGAInspector : UITableViewController
+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas;
@end

// Layer list: hide, lock, hold and drag to reorder, swipe to delete
@interface AGALayers : UITableViewController
// picked runs after a row is tapped, the canvas is then on the Move tool
+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas picked:(void (^)(void))picked;
@end
