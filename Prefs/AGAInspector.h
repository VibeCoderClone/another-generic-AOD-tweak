#import "AGACanvas.h"

// Properties of the selected element, or the layer list when nothing is selected
@interface AGAInspector : UITableViewController
+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas;
@end
