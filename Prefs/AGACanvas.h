#import "AGAShared.h"
#import "AGAGroups.h"
#import "AGAUnits.h"

#define AGA_MEDIA_DIR @"/var/mobile/Documents/agaodt_media"

static inline BOOL AGAIsPad(void) {
	return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
}

// The editor can preview a theme on another screen size, "canvas": [w, h]. The AOD always
// lays it out for the screen it is on
#define AGA_WALLPAPER_FILE @"/var/mobile/Documents/agaodt_wallpaper.jpg"

static inline CGSize AGACanvasSize(NSDictionary *theme, CGSize fallback) {
	NSArray *size = theme[@"canvas"];
	return size.count == 2 ? CGSizeMake([size[0] doubleValue], [size[1] doubleValue]) : fallback;
}

// Draws one theme. Elements are dictionaries: type, x (from the horizontal centre), y, w, h, plus text, image or points
// squares and circles keep width and height equal
static inline BOOL AGALocksAspect(NSDictionary *element) {
	return [element[@"shape"] isEqual:@"square"] || [element[@"shape"] isEqual:@"circle"];
}

// a null holds a size and nothing else. the Script object is built on a null but keeps its script
static inline BOOL AGAIsPlainNull(NSDictionary *element) {
	return [element[@"type"] isEqual:@"null"] && !element[@"script"] && !element[@"mark"] && ![element[@"name"] isEqual:@"Script"];
}

@interface AGACanvas : UIView
@property (nonatomic, strong) NSMutableDictionary *theme;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *elements;
@property (nonatomic, copy) NSString *tool;
@property (nonatomic, copy) void (^wantsText)(CGPoint point);
@property (nonatomic, copy) void (^changed)(NSDictionary *theme);
- (instancetype)initWithFrame:(CGRect)frame theme:(NSDictionary *)theme;
- (void)add:(NSString *)type frame:(CGRect)frame extra:(NSDictionary *)extra;
- (void)save;
// undo and redo, only the editor asks for them so the AOD keeps no copies
- (void)startHistory;
@property (nonatomic, readonly) BOOL canUndo, canRedo;
- (void)undo;
- (void)redo;
// linking: "parentID" names the layer this one follows
@property (nonatomic, strong) NSMutableDictionary *linking;
@property (nonatomic, copy) void (^linkingChanged)(void);
- (NSDictionary *)parentOf:(NSDictionary *)element;
// links "linking" to parent, NO when that would be a loop or it can't be linked
- (BOOL)linkTo:(NSMutableDictionary *)parent;
- (void)unlink:(NSMutableDictionary *)element;
// a text being typed right on the canvas, after a double tap
@property (nonatomic, readonly) BOOL typing;
@property (nonatomic, copy) void (^typingChanged)(void);
- (void)endTyping;
// pictures with a "frame" each, back to front, in a new group
- (void)addPictures:(NSArray<NSDictionary *> *)pictures group:(NSString *)name;
// the theme as it is saved, relative to this canvas
- (NSDictionary *)storedTheme;
// lays the theme out again for a canvas of another size
- (void)adaptFrom:(CGSize)from to:(CGSize)to;
// videos are silent until this is YES, so thumbnails stay quiet
@property (nonatomic) BOOL sound;
// pauses every video, for a canvas that is going away
- (void)stopMedia;
// starts them again
- (void)resumeMedia;
// Puts the clock and date back where they started
- (void)reset;
@property (nonatomic, strong) NSMutableDictionary *selected;
@property (nonatomic, copy) void (^saved)(void);
- (CGRect)frameOf:(NSDictionary *)element;
// the layer this one is clipped to ("clip"), nil when it isn't masked
- (NSDictionary *)maskOf:(NSDictionary *)element;
// one layer on a grey and white chequerboard, which marks what is transparent
- (UIImage *)thumbnailOf:(NSDictionary *)element side:(CGFloat)side;
- (void)setFrame:(CGRect)frame of:(NSMutableDictionary *)element;
// the value in use, including the default when the element has none of its own
- (double)value:(NSString *)key of:(NSDictionary *)element;
// the keys a script may set on this element
- (NSArray<NSString *> *)scriptPropertiesOf:(NSDictionary *)element;
// what a script of this element gets to see, for AGAScriptRunEvent. nil if it isn't on this canvas
- (NSDictionary *)scriptItemOf:(NSDictionary *)element script:(NSString *)script;
// plays what a script set, each change on its own "target". Only the picture changes, never the element or the theme
- (void)animate:(NSArray<NSDictionary *> *)changes;
// drops everything animate: changed
- (void)clearAnimations;
- (void)removeSelected;
// a capital A in the element's font, colour and effects, on a clear square
- (UIImage *)letterOf:(NSDictionary *)element side:(CGFloat)side;
- (void)duplicateSelected;
- (void)moveSelected:(NSInteger)step;
// YES when the layer is an invisible mask for another one
- (BOOL)isMatte:(NSDictionary *)element;
// makes mask the invisible mask of element, or releases element when mask is nil
- (void)maskLayer:(NSMutableDictionary *)element with:(NSMutableDictionary *)mask;
// a row of the layer list (AGALayerRows) was dragged
- (void)moveRow:(NSUInteger)from toRow:(NSUInteger)to;

@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *groups;
- (void)addGroup;
// nil takes the element out of its group
- (void)setGroup:(NSDictionary *)group of:(NSMutableDictionary *)element;
// layers are kept unless withLayers is YES
- (void)removeGroup:(NSMutableDictionary *)group withLayers:(BOOL)withLayers;
// hidden or locked, by itself or by its group
- (BOOL)flag:(NSString *)key of:(NSDictionary *)element;

#pragma mark Timeline. "start" and "duration" are seconds, no duration means forever
// the playhead, from 0 to length
@property (nonatomic) double time;
// timeline end: theme "length" when set by hand, otherwise follows the tracks
- (double)length;
// takes touches outside its own bounds too (the editor's grey area)
@property (nonatomic) BOOL reachesOutside;
// cuts elements off at the screen's edges, on unless the AOD itself turns it off
@property (nonatomic) BOOL clipsElements;
// burn-in shift in points, elements that cover the whole canvas don't move
@property (nonatomic) CGPoint drift;
- (NSMutableDictionary *)elementAt:(CGPoint)point;
@property (nonatomic, readonly) BOOL playing;
@property (nonatomic, copy) void (^ticked)(double time);
// runs after every save and after a tap that may have changed the selection
@property (nonatomic, copy) void (^edited)(void);
- (void)play;
- (void)pause;
// set on the AOD: the Loop section repeats and playback stops before the End section.
// The editor plays straight through both
@property (nonatomic) BOOL onAOD;
// plays the section marked End once, then calls done. NO when there is none
- (BOOL)playEnding:(void (^)(void))done;
// any element has a clip range or keyframes
- (BOOL)timed;
- (BOOL)onAir:(NSDictionary *)element;
// sets the value, and the keyframe at the playhead when the property is animated
- (void)set:(NSString *)key value:(id)value of:(NSMutableDictionary *)element;
- (id)read:(NSString *)key of:(NSDictionary *)element;
- (void)addKey:(NSString *)key of:(NSMutableDictionary *)element;
// the time of the keyframe nearest the playhead, nil when none is within tolerance seconds
- (NSNumber *)keyTimeOf:(NSDictionary *)element within:(double)tolerance;
// removes every property's keyframe at this time
- (void)removeKeysAt:(double)time of:(NSMutableDictionary *)element;
// easing between two keyframes, see AGAGraph.h. YES when some property has two
- (BOOL)hasTransition:(NSDictionary *)element;
// the curve of the transition at the playhead, nil when it is linear
- (NSDictionary *)graphOf:(NSDictionary *)element;
// sets it on every animated property, nil goes back to linear. Doesn't save
- (void)setGraph:(NSDictionary *)graph of:(NSMutableDictionary *)element;
- (void)splitSelected;
- (void)trimSelected:(BOOL)keepLater;

// how much bigger handles are drawn, for a canvas that is shown small
@property (nonatomic) CGFloat handleScale;
// the trackpad's pointer for the vector pen
@property (nonatomic) BOOL showsCursor;
@property (nonatomic) CGPoint cursor;
- (void)addAnchorAtCursor;
- (void)bendLastAnchor:(CGPoint)move;
- (void)moveNearestAnchor:(CGPoint)move;
// the layer blended over the ones below it
- (UIImage *)blendPreviewOf:(NSDictionary *)element mode:(CGBlendMode)mode side:(CGFloat)side;

// what the Shape tool draws: "rect", "square", "circle" or "star"
@property (nonatomic, copy) NSString *shape;
- (void)setShape:(NSString *)shape of:(NSMutableDictionary *)element;
// a layer was held, without a handler holding deletes it
@property (nonatomic, copy) void (^wantsMenu)(NSMutableDictionary *element, CGPoint point);

// "pencil" draws freehand, "vector" places bezier anchors
@property (nonatomic, copy) NSString *pen;
// number of anchors in the unfinished vector path
@property (nonatomic, copy) void (^pathChanged)(NSUInteger anchors);
- (void)finishPath;
@end
