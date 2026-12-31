#import <AVFoundation/AVFoundation.h>

// Amplitude, Delay & Echo, Noise Reduction and Reverb on one video or sound layer,
// through an audio tap on each of the looper's items. Crossfade is only volume,
// the canvas does that itself
@interface AGAAudioFX : NSObject
- (instancetype)initWithPlayer:(AVQueuePlayer *)player looper:(AVPlayerLooper *)looper;
// the switched on effects, may be called as often as wanted
- (void)setEffects:(NSArray<NSDictionary *> *)effects;
@end
