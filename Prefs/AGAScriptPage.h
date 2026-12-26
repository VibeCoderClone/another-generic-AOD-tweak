#import "AGACanvas.h"

// Edits one element's script (element "script") and runs it
@interface AGAScriptPage : UIViewController
- (instancetype)initWithCanvas:(AGACanvas *)canvas element:(NSMutableDictionary *)element;
@end
