#import "AGAAudioFX.h"
#import "AGAEffects.h"
#import "AGALog.h"
#import <MediaToolbox/MediaToolbox.h>
#import <os/lock.h>

#define AGA_SLOTS 6

typedef NS_ENUM(int, AGASound) { AGASoundNone, AGASoundGain, AGASoundEcho, AGASoundGate, AGASoundReverb };

typedef struct {
	AGASound type;
	float a, b, c;
} AGASlot;

typedef struct {
	int count;
	AGASlot slot[AGA_SLOTS];
} AGAChain;

// what one slot remembers for one channel
typedef struct {
	AGASound type;
	float *line, *comb[4], *pass[2];
	UInt32 lineSize, lineAt, combSize[4], combAt[4], passSize[2], passAt[2];
	float low[4], level, gain;
} AGAVoice;

// written on the main thread, read by the taps
@interface AGAChainBox : NSObject {
@public
	os_unfair_lock lock;
	AGAChain chain;
}
@end
@implementation AGAChainBox
@end

typedef struct {
	void *box;
	AGAChain chain;
	double rate;
	BOOL usable;
	AGAVoice voice[AGA_SLOTS][2];
} AGATap;

static void AGAFreeVoice(AGAVoice *voice) {
	free(voice->line);
	for (int i = 0; i < 4; i++) free(voice->comb[i]);
	for (int i = 0; i < 2; i++) free(voice->pass[i]);
	memset(voice, 0, sizeof(*voice));
}

static void AGAClearVoice(AGAVoice *voice, AGASound type) {
	if (voice->line) memset(voice->line, 0, voice->lineSize * sizeof(float));
	for (int i = 0; i < 4; i++) if (voice->comb[i]) memset(voice->comb[i], 0, voice->combSize[i] * sizeof(float));
	for (int i = 0; i < 2; i++) if (voice->pass[i]) memset(voice->pass[i], 0, voice->passSize[i] * sizeof(float));
	memset(voice->low, 0, sizeof(voice->low));
	voice->level = 0;
	voice->gain = 1;
	voice->type = type;
}

static float AGARun(AGAVoice *v, AGASlot slot, float x, double rate) {
	switch (slot.type) {
		case AGASoundGain:
			return x * slot.a;
		case AGASoundEcho: {
			UInt32 back = MIN(v->lineSize - 1, MAX(1, (UInt32)(slot.a * rate)));
			float heard = v->line[(v->lineAt + v->lineSize - back) % v->lineSize];
			v->line[v->lineAt] = x + heard * slot.b;
			v->lineAt = (v->lineAt + 1) % v->lineSize;
			return x + heard * slot.c;
		}
		case AGASoundGate: {
			// quieter than the threshold is taken for noise and turned down
			float loud = fabsf(x);
			v->level = loud > v->level ? loud : v->level * 0.999f;
			float wanted = v->level < slot.a ? slot.b : 1;
			v->gain += (wanted - v->gain) * (wanted > v->gain ? 0.02f : 0.001f);
			return x * v->gain;
		}
		case AGASoundReverb: {
			float feedback = 0.7f + slot.a * 0.28f, damp = slot.b * 0.4f, wet = 0;
			for (int i = 0; i < 4; i++) {
				float out = v->comb[i][v->combAt[i]];
				v->low[i] = out * (1 - damp) + v->low[i] * damp;
				v->comb[i][v->combAt[i]] = x * 0.045f + v->low[i] * feedback;
				v->combAt[i] = (v->combAt[i] + 1) % v->combSize[i];
				wet += out;
			}
			for (int i = 0; i < 2; i++) {
				float held = v->pass[i][v->passAt[i]];
				v->pass[i][v->passAt[i]] = wet + held * 0.5f;
				v->passAt[i] = (v->passAt[i] + 1) % v->passSize[i];
				wet = held - wet;
			}
			return x * (1 - slot.c * 0.5f) + wet * slot.c;
		}
		default:
			return x;
	}
}

#pragma mark - Tap

static void AGATapInit(MTAudioProcessingTapRef tap, void *box, void **storage) {
	AGATap *state = calloc(1, sizeof(AGATap));
	state->box = box; // already retained for us
	*storage = state;
}

static void AGATapFinalize(MTAudioProcessingTapRef tap) {
	AGATap *state = MTAudioProcessingTapGetStorage(tap);
	CFRelease(state->box);
	free(state);
}

static void AGATapUnprepare(MTAudioProcessingTapRef tap) {
	AGATap *state = MTAudioProcessingTapGetStorage(tap);
	for (int s = 0; s < AGA_SLOTS; s++) {
		for (int c = 0; c < 2; c++) AGAFreeVoice(&state->voice[s][c]);
	}
	state->usable = NO;
}

// everything is allocated here, the audio thread must not
static void AGATapPrepare(MTAudioProcessingTapRef tap, CMItemCount frames, const AudioStreamBasicDescription *format) {
	AGATap *state = MTAudioProcessingTapGetStorage(tap);
	state->rate = format->mSampleRate;
	state->usable = format->mFormatID == kAudioFormatLinearPCM && (format->mFormatFlags & kAudioFormatFlagIsFloat) && format->mBitsPerChannel == 32 && state->rate > 0;
	if (!state->usable) return;
	static const int combs[4] = {1116, 1188, 1277, 1356}, passes[2] = {556, 441};
	double stretch = state->rate / 44100;
	for (int s = 0; s < AGA_SLOTS; s++) {
		for (int c = 0; c < 2; c++) {
			AGAVoice *voice = &state->voice[s][c];
			voice->lineSize = (UInt32)state->rate + 1;
			voice->line = calloc(voice->lineSize, sizeof(float));
			for (int i = 0; i < 4; i++) {
				voice->combSize[i] = (UInt32)((combs[i] + c * 23) * stretch) + 1;
				voice->comb[i] = calloc(voice->combSize[i], sizeof(float));
			}
			for (int i = 0; i < 2; i++) {
				voice->passSize[i] = (UInt32)((passes[i] + c * 23) * stretch) + 1;
				voice->pass[i] = calloc(voice->passSize[i], sizeof(float));
			}
			voice->gain = 1;
		}
	}
}

static void AGATapProcess(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags flags,
		AudioBufferList *buffers, CMItemCount *framesOut, MTAudioProcessingTapFlags *flagsOut) {
	if (MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, NULL, framesOut) != noErr) return;
	AGATap *state = MTAudioProcessingTapGetStorage(tap);
	if (!state->usable) return;
	AGAChainBox *box = (__bridge AGAChainBox *)state->box;
	// never wait here, the last settings do for one more buffer
	if (os_unfair_lock_trylock(&box->lock)) {
		state->chain = box->chain;
		os_unfair_lock_unlock(&box->lock);
	}
	UInt32 channel = 0;
	for (UInt32 b = 0; b < buffers->mNumberBuffers; b++) {
		AudioBuffer buffer = buffers->mBuffers[b];
		UInt32 stride = MAX(1, buffer.mNumberChannels);
		for (UInt32 c = 0; c < stride && channel < 2; c++, channel++) {
			float *samples = (float *)buffer.mData + c;
			for (int s = 0; s < state->chain.count; s++) {
				AGASlot slot = state->chain.slot[s];
				AGAVoice *voice = &state->voice[s][channel];
				if (voice->type != slot.type) AGAClearVoice(voice, slot.type);
				for (CMItemCount i = 0; i < *framesOut; i++) {
					samples[i * stride] = MIN(1, MAX(-1, AGARun(voice, slot, samples[i * stride], state->rate)));
				}
			}
		}
	}
}

#pragma mark - Player

@implementation AGAAudioFX {
	AVQueuePlayer *_player;
	__weak AVPlayerLooper *_looper;
	AGAChainBox *_box;
	NSHashTable<AVPlayerItem *> *_tapped;
	NSArray *_effects;
	id _observer;
}

- (instancetype)initWithPlayer:(AVQueuePlayer *)player looper:(AVPlayerLooper *)looper {
	if ((self = [super init])) {
		_player = player;
		_looper = looper;
		_box = [AGAChainBox new];
		_box->lock = OS_UNFAIR_LOCK_INIT;
		_tapped = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
	}
	return self;
}

- (void)dealloc {
	if (_observer) [_player removeTimeObserver:_observer];
}

- (void)setEffects:(NSArray<NSDictionary *> *)effects {
	if ([effects isEqual:_effects]) return;
	_effects = [effects copy];
	AGAChain chain = {0};
	for (NSDictionary *effect in effects) {
		if (chain.count == AGA_SLOTS) break;
		NSString *name = effect[@"name"];
		double (^v)(NSString *) = ^(NSString *key) { return AGAEffectValue(effect, key); };
		AGASlot slot = {AGASoundNone, 0, 0, 0};
		if ([name isEqual:@"Amplitude"]) slot = (AGASlot){AGASoundGain, v(@"amount") / 100, 0, 0};
		else if ([name isEqual:@"Delay & Echo"]) slot = (AGASlot){AGASoundEcho, v(@"delay") / 1000, MIN(0.9, v(@"feedback") / 100), v(@"mix") / 100};
		else if ([name isEqual:@"Noise Reduction"]) slot = (AGASlot){AGASoundGate, pow(10, v(@"threshold") / 20), pow(10, -v(@"cut") / 20), 0};
		else if ([name isEqual:@"Reverb"]) slot = (AGASlot){AGASoundReverb, v(@"room") / 100, v(@"damping") / 100, v(@"mix") / 100};
		if (slot.type != AGASoundNone) chain.slot[chain.count++] = slot;
	}
	os_unfair_lock_lock(&_box->lock);
	_box->chain = chain;
	os_unfair_lock_unlock(&_box->lock);
	if (!chain.count || _observer) {
		[self attach];
		return;
	}
	// the looper makes its items in its own time, so keep looking while it plays
	__weak __typeof__(self) weakSelf = self;
	_observer = [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 4) queue:dispatch_get_main_queue() usingBlock:^(CMTime time) { [weakSelf attach]; }];
	[self attach];
}

- (void)attach {
	// taps are only added once there is something for them to do, then they stay
	if (!_observer) return;
	NSMutableArray<AVPlayerItem *> *items = [NSMutableArray arrayWithArray:_looper.loopingPlayerItems ?: @[]];
	if (_player.currentItem) [items addObject:_player.currentItem];
	for (AVPlayerItem *item in items) {
		if ([_tapped containsObject:item]) continue;
		[_tapped addObject:item];
		AVAsset *asset = item.asset;
		__weak __typeof__(self) weakSelf = self;
		__weak AVPlayerItem *weakItem = item;
		[asset loadValuesAsynchronouslyForKeys:@[@"tracks"] completionHandler:^{
			dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf tap:weakItem]; });
		}];
	}
}

- (void)tap:(AVPlayerItem *)item {
	AVAssetTrack *track = [item.asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
	// a silent video has nothing to work on
	if (!track) return;
	MTAudioProcessingTapCallbacks callbacks = {kMTAudioProcessingTapCallbacksVersion_0, (void *)CFBridgingRetain(_box),
		AGATapInit, AGATapFinalize, AGATapPrepare, AGATapUnprepare, AGATapProcess};
	MTAudioProcessingTapRef tap = NULL;
	OSStatus status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap);
	if (status != noErr || !tap) {
		CFRelease(callbacks.clientInfo);
		AGAError(@"cannot add sound effects: %d", (int)status);
		return;
	}
	AVMutableAudioMixInputParameters *input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
	input.audioTapProcessor = tap;
	CFRelease(tap);
	AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
	mix.inputParameters = @[input];
	item.audioMix = mix;
}

@end
