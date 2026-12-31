#import "AGACanvas.h"

// The full screen animation presets: a preview, how long it takes, and the list.
// A preset is {"name", "duration", "tracks": {key: {"mode", "frames": [[0..1, value, graph?]]}}}.
// "mode" says what a value is measured from: "+" added to the element's own,
// "*" a share of it, "=" taken as it is
@interface AGAPresetsPage : UIViewController
// applied runs after the preset was put on the element
- (instancetype)initWithCanvas:(AGACanvas *)canvas element:(NSMutableDictionary *)element applied:(void (^)(void))applied;
@end
