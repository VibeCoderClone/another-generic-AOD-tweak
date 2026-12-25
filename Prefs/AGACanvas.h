#import "AGAShared.h"

#define AGA_MEDIA_DIR @"/var/mobile/Documents/agaodt_media"

static inline BOOL AGAIsPad(void) {
	return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
}

// Draws one theme. Elements are dictionaries: type, x (from the horizontal centre), y, w, h, plus text, image or points
@interface AGACanvas : UIView
@property (nonatomic, strong) NSMutableDictionary *theme;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *elements;
@property (nonatomic, copy) NSString *tool;
@property (nonatomic, copy) void (^wantsText)(CGPoint point);
@property (nonatomic, copy) void (^changed)(NSDictionary *theme);
- (instancetype)initWithFrame:(CGRect)frame theme:(NSDictionary *)theme;
- (void)add:(NSString *)type frame:(CGRect)frame extra:(NSDictionary *)extra;
- (void)save;
// videos are silent until this is YES, so thumbnails stay quiet
@property (nonatomic) BOOL sound;
// pauses every video, for a canvas that is going away
- (void)stopMedia;
// starts them again
- (void)resumeMedia;
// Puts the clock, date and widgets back where they started
- (void)reset;
@property (nonatomic, strong) NSMutableDictionary *selected;
@property (nonatomic, copy) void (^saved)(void);
- (CGRect)frameOf:(NSDictionary *)element;
- (void)setFrame:(CGRect)frame of:(NSMutableDictionary *)element;
// the value in use, including the default when the element has none of its own
- (double)value:(NSString *)key of:(NSDictionary *)element;
- (void)removeSelected;
- (void)duplicateSelected;
- (void)moveSelected:(NSInteger)step;
@end
