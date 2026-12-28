#import "AGACanvas.h"

// Properties of the selected element, or of the canvas when nothing is
@interface AGAInspector : UITableViewController
+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas;
@end
