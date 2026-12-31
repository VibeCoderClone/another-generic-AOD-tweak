#import <UIKit/UIKit.h>
#import <CoreImage/CoreImage.h>

// An element's effects are element[@"effects"], applied first to last, each one
// {name, hidden}. The tweak draws them too. Shadow, Glow, Blur, Monochrome, Vivid
// and Brighten change the picture, the other names are only kept for now

// includes the single "effect" older themes have
NSArray<NSDictionary *> *AGAEffectsOf(NSDictionary *element);
void AGASetEffects(NSMutableDictionary *element, NSArray<NSDictionary *> *effects);
// the names that are switched on
NSArray<NSString *> *AGAShownEffects(NSDictionary *element);
BOOL AGAHasFilter(NSArray<NSString *> *names);
// runs the filters among the names, the others are skipped
UIImage *AGAFiltered(UIImage *image, NSArray<NSString *> *names);
// a CoreImage result back as a UIImage, cut to the size it came from
UIImage *AGARendered(CIImage *output, UIImage *source);
