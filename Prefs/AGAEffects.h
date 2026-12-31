#import <UIKit/UIKit.h>
#import <CoreImage/CoreImage.h>

// An element's effects are element[@"effects"], applied first to last, each one
// {name, hidden, settings...}. Settings are numbers, a missing one takes its default.
// The settings in points are dx, dy, radius, size and border, see AGAUnits.h.
// There are three families: picture effects (the pixels), transitions (how a clip
// appears and leaves) and sound effects. The tweak draws them too

typedef NS_ENUM(NSInteger, AGAParamKind) { AGAParamNumber, AGAParamChoice, AGAParamColor };

@interface AGAParam : NSObject
@property (nonatomic, copy) NSString *key, *label, *format;
@property (nonatomic) AGAParamKind kind;
@property (nonatomic) double min, max, step;
// nil for a colour that follows the element
@property (nonatomic, strong) NSNumber *fallback;
@property (nonatomic, copy) NSArray<NSString *> *choices;
@end

NSArray<AGAParam *> *AGAEffectParams(NSString *name);
// the setting in use, including the default
double AGAEffectValue(NSDictionary *effect, NSString *key);
// an effect with its defaults written out, so lengths scale with the screen
NSDictionary *AGANewEffect(NSString *name);

// includes the single "effect" older themes have
NSArray<NSDictionary *> *AGAEffectsOf(NSDictionary *element);
void AGASetEffects(NSMutableDictionary *element, NSArray<NSDictionary *> *effects);
// the ones that are switched on
NSArray<NSDictionary *> *AGAShownEffects(NSDictionary *element);

BOOL AGAIsTransition(NSString *name);
BOOL AGAIsSoundEffect(NSString *name);
BOOL AGAIsPictureEffect(NSString *name);
// changes when or where a layer is drawn, not its pixels
BOOL AGAIsMotionEffect(NSString *name);
// the first effect of this name, nil when there is none
NSDictionary *AGAEffectNamed(NSArray<NSDictionary *> *effects, NSString *name);
// the playhead as a layer with Time Quantize sees it
double AGAQuantizedTime(NSArray<NSDictionary *> *effects, double time);
NSArray<NSDictionary *> *AGAPictureEffects(NSArray<NSDictionary *> *effects);
// something that depends on the playhead
BOOL AGAHasTimedEffect(NSArray<NSDictionary *> *effects);

// room in points the picture effects need around an element of this size
CGFloat AGAEffectReach(NSArray<NSDictionary *> *effects, CGSize size);
// box is where the element is inside the image (pixels, y up), scale is pixels per point,
// color is the element's own
CIImage *AGAApplyEffects(CIImage *image, NSArray<NSDictionary *> *effects, CGRect box, CGFloat scale, uint32_t color);

// what the transitions do to a clip that began "since" seconds ago and ends in "left"
typedef struct {
	CGFloat alpha, scale, iris, wipe[4];
	// in lengths of the way off screen
	CGPoint slide;
} AGAMotion;
AGAMotion AGAMotionFor(NSArray<NSDictionary *> *effects, double since, double left);
// the volume's share under Crossfade, 0 to 1
double AGACrossfadeFor(NSArray<NSDictionary *> *effects, double since, double left);

CIContext *AGARenderContext(void);
// runs picture effects with their defaults over an image, for thumbnails
UIImage *AGAFiltered(UIImage *image, NSArray<NSString *> *names);
// a CoreImage result back as a UIImage, cut to the size it came from
UIImage *AGARendered(CIImage *output, UIImage *source);
