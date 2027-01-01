#import "AGATimeline.h"
#import "AGAControls.h"
#import "AGADesignIcons.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <AVFoundation/AVFoundation.h>

// points per second before any pinch, and how far a pinch may go
#define AGA_SECOND 39.0
#define AGA_SECOND_MIN 10.0
#define AGA_SECOND_MAX 160.0
// how close in points the playhead has to be to a keyframe to remove it
#define AGA_KEY_REACH 7.0

@interface AGAClip : UIView
@property (nonatomic, strong) NSMutableDictionary *element;
// these slide along so they stay in view
@property (nonatomic, strong) UIImageView *icon;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIView *wave;
// measured once, update runs on every frame
@property (nonatomic) CGFloat nameWidth;
// the trim handles, only on the selected clip
@property (nonatomic, strong) UIView *first, *last;
// keyframe marks and their times, placed again on every zoom
@property (nonatomic, strong) NSArray<UIView *> *gems;
@property (nonatomic, strong) NSArray<NSNumber *> *keyTimes;
@end
@implementation AGAClip
@end

// min, max and RMS for every point of timeline, read once per file in the background
static void AGAPeaks(NSString *media, void (^done)(NSData *peaks)) {
	static NSCache *cache;
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSCache new];
		queue = dispatch_queue_create("aga.peaks", DISPATCH_QUEUE_SERIAL);
	});
	NSData *known = [cache objectForKey:media];
	if (known) {
		done(known);
		return;
	}
	dispatch_async(queue, ^{
		NSData *ready = [cache objectForKey:media];
		if (ready) {
			dispatch_async(dispatch_get_main_queue(), ^{ done(ready); });
			return;
		}
		AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[AGA_MEDIA_DIR stringByAppendingPathComponent:media]]];
		NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeAudio];
		if (!tracks.count) return;
		AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
		AVAssetReaderAudioMixOutput *output = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:tracks audioSettings:@{
			AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @8000, AVNumberOfChannelsKey: @1,
			AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO}];
		if (!reader || ![reader canAddOutput:output]) return;
		[reader addOutput:output];
		if (![reader startReading]) return;
		NSMutableData *peaks = [NSMutableData data];
		float low = 0, high = 0;
		double sum = 0;
		long long sample = 0, column = 0, count = 0;
		CMSampleBufferRef buffer;
		while ((buffer = [output copyNextSampleBuffer])) {
			CMBlockBufferRef block = CMSampleBufferGetDataBuffer(buffer);
			size_t bytes = block ? CMBlockBufferGetDataLength(block) : 0;
			NSMutableData *pcm = [NSMutableData dataWithLength:bytes];
			if (bytes && CMBlockBufferCopyDataBytes(block, 0, bytes, pcm.mutableBytes) == kCMBlockBufferNoErr) {
				const int16_t *values = (const int16_t *)pcm.bytes;
				for (size_t i = 0; i < bytes / 2; i++, sample++) {
					long long at = sample * (long long)AGA_SECOND / 8000;
					if (at != column && count) {
						float triple[3] = {low, high, (float)sqrt(sum / count)};
						[peaks appendBytes:triple length:sizeof(triple)];
						low = high = 0;
						sum = 0;
						count = 0;
						column = at;
					}
					float v = values[i] / 32768.0f;
					low = MIN(low, v);
					high = MAX(high, v);
					sum += v * v;
					count++;
				}
			}
			CFRelease(buffer);
		}
		if (!peaks.length) return;
		[cache setObject:peaks forKey:media];
		dispatch_async(dispatch_get_main_queue(), ^{ done(peaks); });
	});
}

// an Audacity style waveform, only as wide as the part of the clip on screen
@interface AGAWave : UIView
@property (nonatomic, strong) NSData *peaks;
// how far into the clip this view starts, and the playback speed in percent
@property (nonatomic) CGFloat offset, speed, zoom;
@end
@implementation AGAWave
- (void)drawRect:(CGRect)rect {
	CGFloat width = self.bounds.size.width, middle = self.bounds.size.height / 2, tall = middle - 2;
	[[UIColor colorWithWhite:1 alpha:0.4] setFill];
	UIRectFillUsingBlendMode(CGRectMake(0, middle, width, 1), kCGBlendModeNormal);
	const float *values = (const float *)self.peaks.bytes;
	long long count = self.peaks.length / (3 * sizeof(float));
	if (!count) return;
	// the peaks are stored at AGA_SECOND columns a second
	double rate = (self.speed > 0 ? self.speed / 100 : 1) / (self.zoom > 0 ? self.zoom : 1);
	for (CGFloat x = 0; x < width; x++) {
		long long from = (long long)((self.offset + x) * rate), to = MAX(from + 1, (long long)((self.offset + x + 1) * rate));
		float low = 0, high = 0, rms = 0;
		// a short sound loops, as it does in playback
		for (long long i = from; i < to && i < from + 16; i++) {
			const float *triple = values + (i % count) * 3;
			low = MIN(low, triple[0]);
			high = MAX(high, triple[1]);
			rms = MAX(rms, triple[2]);
		}
		[[UIColor colorWithWhite:1 alpha:0.55] setFill];
		UIRectFillUsingBlendMode(CGRectMake(x, middle - high * tall, 1, MAX(1, (high - low) * tall)), kCGBlendModeNormal);
		[UIColor.whiteColor setFill];
		UIRectFill(CGRectMake(x, middle - rms * tall, 1, rms * tall * 2));
	}
}
@end

// how far in from either end a touch trims instead of moving
static CGFloat AGAEdge(UIView *clip) {
	return MIN(30, clip.bounds.size.width / 3);
}

// begins at once on a trim handle, anywhere else once the finger has rested for 0.35 s
@interface AGAHold : UIGestureRecognizer
- (void)giveUp;
@end
@implementation AGAHold {
	CGPoint _anchor;
}
- (void)pickUp {
	if (self.state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateBegan;
}
// a pinch takes over
- (void)giveUp {
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(pickUp) object:nil];
	self.enabled = NO;
	self.enabled = YES;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (self.numberOfTouches > 1) return;
	_anchor = [touches.anyObject locationInView:nil];
	CGFloat x = [touches.anyObject locationInView:self.view].x;
	if (((AGAClip *)self.view).first && (x < AGAEdge(self.view) || x > self.view.bounds.size.width - AGAEdge(self.view))) {
		self.state = UIGestureRecognizerStateBegan;
		return;
	}
	[self performSelector:@selector(pickUp) withObject:nil afterDelay:0.35 inModes:@[NSRunLoopCommonModes]];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	if (self.state != UIGestureRecognizerStatePossible) {
		self.state = UIGestureRecognizerStateChanged;
		return;
	}
	CGPoint point = [touches.anyObject locationInView:nil];
	// a swipe scrolls the timeline, it never picks a clip up
	if (hypot(point.x - _anchor.x, point.y - _anchor.y) > 8) self.state = UIGestureRecognizerStateFailed;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}
- (void)reset {
	[super reset];
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(pickUp) object:nil];
}
// the scroll starting first must not stop the pick up, nor this another recognizer
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
@end

@interface AGATimeline ()
@end

@implementation AGATimeline {
	UIButton *_play, *_key, *_graph, *_undo, *_redo;
	__weak NSDictionary *_revealed;
	UILabel *_clock;
	UIView *_rows, *_head, *_dot;
	NSMutableArray<AGAClip *> *_clips;
	NSArray *_look;
	AGAMomentum *_momentum;
	BOOL _sideways;
	NSUInteger _count;
	CGFloat _scroll;
	double _from, _start, _length;
	// the dragged clip's keyframes and their marks, from before the drag
	NSDictionary *_keys;
	NSArray<NSNumber *> *_keyTimes;
	NSInteger _edge;
	UIPanGestureRecognizer *_scrub;
	double _width;
	// points per second, changed by pinching
	double _second;
	// picking up: where it started, 0 until the direction is known, 1 sideways, 2 up and down
	CGPoint _grab;
	NSInteger _axis, _rowFrom, _rowTo;
	id _lifted;
}

- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.opaque = NO;
		self.clipsToBounds = YES;
		self.contentMode = UIViewContentModeRedraw;
		_clips = [NSMutableArray array];
		_second = AGA_SECOND;
		_rows = [UIView new];
		[self addSubview:_rows];
		_play = [UIButton buttonWithType:UIButtonTypeCustom];
		_play.tintColor = AGAInk();
		_play.accessibilityLabel = @"Play";
		[_play addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
		[self addSubview:_play];
		_undo = [UIButton buttonWithType:UIButtonTypeCustom];
		_undo.accessibilityLabel = @"Undo";
		[_undo setImage:[UIImage systemImageNamed:@"arrow.uturn.backward"] forState:UIControlStateNormal];
		[_undo addTarget:self action:@selector(step:) forControlEvents:UIControlEventTouchUpInside];
		_redo = [UIButton buttonWithType:UIButtonTypeCustom];
		_redo.accessibilityLabel = @"Redo";
		[_redo setImage:[UIImage systemImageNamed:@"arrow.uturn.forward"] forState:UIControlStateNormal];
		[_redo addTarget:self action:@selector(step:) forControlEvents:UIControlEventTouchUpInside];
		for (UIButton *button in @[_undo, _redo]) {
			button.tintColor = AGAInk();
			[self addSubview:button];
		}
		_settings = [UIButton buttonWithType:UIButtonTypeCustom];
		_settings.tintColor = AGAInk();
		_settings.accessibilityLabel = @"Settings";
		[_settings setImage:[AGADesignIcon(@"settings", 22, UIColor.blackColor, 2) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
		[self addSubview:_settings];
		_key = [UIButton buttonWithType:UIButtonTypeCustom];
		_key.tintColor = AGAInk();
		_key.accessibilityLabel = @"Add keyframe";
		[_key setImage:[AGADesignIcon(@"gem", 24, UIColor.blackColor, 0) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
		[_key addTarget:self action:@selector(addKeyframe) forControlEvents:UIControlEventTouchUpInside];
		[self addSubview:_key];
		_graph = [UIButton buttonWithType:UIButtonTypeCustom];
		_graph.tintColor = AGAInk();
		_graph.accessibilityLabel = @"Graph";
		[_graph setImage:[AGADesignIcon(@"graph", 22, UIColor.blackColor, 2) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
		[_graph addTarget:self action:@selector(openGraph) forControlEvents:UIControlEventTouchUpInside];
		[self addSubview:_graph];
		_clock = AGAText(self, CGRectMake(8, 55, 92, 20), @"00:00", 12, AGAInk());
		_clock.textAlignment = NSTextAlignmentLeft;
		_head = [UIView new];
		_dot = [UIView new];
		for (UIView *view in @[_head, _dot]) {
			view.backgroundColor = AGAColor(AGA_PLAYHEAD);
			view.userInteractionEnabled = NO;
			[self addSubview:view];
		}
		_dot.layer.cornerRadius = 6;
		_scrub = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scrubbed:)];
		_scrub.maximumNumberOfTouches = 1;
		[self addGestureRecognizer:_scrub];
		[self addGestureRecognizer:[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)]];
	}
	return self;
}

- (void)toggle {
	[_momentum stop];
	if (_canvas.playing) [_canvas pause];
	else [_canvas play];
	[self update];
}

- (void)step:(UIButton *)button {
	[_momentum stop];
	if (self.stepped) self.stepped(button == _redo);
}

// the selected element's keyframe under the playhead, nil when it isn't on one
- (NSNumber *)keyUnderHead {
	if (!_canvas.selected || _canvas.playing) return nil;
	return [_canvas keyTimeOf:_canvas.selected within:AGA_KEY_REACH / _second];
}

- (void)openGraph {
	if (!_canvas.selected) return;
	[_momentum stop];
	[_canvas pause];
	if (self.graphed) self.graphed();
}

// on a keyframe it removes it, anywhere else it keys the selected element at the
// playhead, what gets keyed follows the open panel page
- (void)addKeyframe {
	NSMutableDictionary *element = _canvas.selected;
	if (!element) return;
	[_momentum stop];
	NSNumber *found = [self keyUnderHead];
	[_canvas pause];
	if (found) {
		[_canvas removeKeysAt:found.doubleValue of:element];
	} else if (self.keyframeKeys) {
		for (NSString *key in self.keyframeKeys()) [_canvas addKey:key of:element];
	}
	[self reload];
}

- (void)reveal {
	NSDictionary *selected = _canvas.selected;
	if (!selected) {
		_revealed = nil;
		if (self.covered <= 0 && _scroll > 0) [self scrollBy:CGPointZero];
		return;
	}
	if (selected == _revealed || self.covered <= 0) return;
	for (AGAClip *clip in _clips) {
		if (clip.element != selected) continue;
		_revealed = selected;
		[_momentum stop];
		// its row goes to the top, the only one the panel leaves in sight
		_scroll = MAX(0, round((clip.frame.origin.y - 2 + _scroll) / 44) * 44);
		// and the playhead to its start, if none of it is on screen
		if (CGRectGetMaxX(clip.frame) <= 0 || CGRectGetMinX(clip.frame) >= self.bounds.size.width) _canvas.time = [selected[@"start"] doubleValue];
		[self update];
		return;
	}
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat width = self.bounds.size.width;
	_play.frame = CGRectMake(width / 2 - 22, 8, 44, 44);
	_undo.frame = CGRectMake(width / 2 - 114, 8, 44, 44);
	_redo.frame = CGRectMake(width / 2 - 70, 8, 44, 44);
	_settings.frame = CGRectMake(width - 56, 8, 44, 44);
	_key.frame = CGRectMake(width - 104, 8, 44, 44);
	_graph.frame = CGRectMake(width - 148, 8, 44, 44);
	_head.frame = CGRectMake(width / 2 - 1, 54, 2, self.bounds.size.height - 54);
	_dot.frame = CGRectMake(width / 2 - 6, 50, 12, 12);
	[self update];
}

- (void)reload {
	// this runs after every tap and save, and building the clips is expensive
	NSMutableArray *look = [NSMutableArray arrayWithObject:[NSValue valueWithNonretainedObject:_canvas.selected]];
	for (NSDictionary *element in _canvas.elements) {
		[look addObject:@[[NSValue valueWithNonretainedObject:element], element[@"type"] ?: @"", element[@"name"] ?: @"", element[@"text"] ?: @"", element[@"keys"] ?: @{}, element[@"start"] ?: @0, element[@"track"] ?: @"", element[@"mark"] ?: @""]];
	}
	if ([look isEqual:_look]) {
		[self update];
		return;
	}
	_look = look;
	for (AGAClip *clip in _clips) [clip removeFromSuperview];
	[_clips removeAllObjects];
	NSDictionary *colors = @{@"text": @0x5b4bd6, @"time": @0x5b4bd6, @"date": @0x5b4bd6, @"shape": @0xa94a16, @"picture": @0x1f7260, @"audio": @0x2f5fb0, @"pen": @0x8a2f6b};
	NSDictionary *icons = @{@"text": @"clip-text", @"time": @"clip-text", @"date": @"clip-text", @"shape": @"clip-shape", @"picture": @"clip-photo", @"audio": @"tab-audio", @"pen": @"vector-pen"};
	for (NSMutableDictionary *element in _canvas.elements.reverseObjectEnumerator) {
		NSString *type = element[@"type"];
		AGAClip *clip = [AGAClip new];
		clip.element = element;
		NSString *mark = element[@"mark"];
		clip.backgroundColor = AGAColor(mark ? 0x8a6a10 : colors[type] ? [colors[type] unsignedIntValue] : 0x48484a);
		clip.layer.cornerRadius = 10;
		clip.clipsToBounds = YES;
		if (element == _canvas.selected) {
			clip.layer.borderWidth = 2;
			clip.layer.borderColor = AGAInk().CGColor;
		}
		// hand drawings and vector paths are both "pen"
		NSString *symbol = [type isEqual:@"pen"] && ![element[@"vector"] boolValue] ? @"hand-pen" : icons[type] ?: @"tab-object";
		if (mark) symbol = @"marker";
		UIImageView *icon = [[UIImageView alloc] initWithImage:AGADesignIcon(symbol, 16, UIColor.whiteColor, 2)];
		icon.frame = CGRectMake(10, 10, 16, 16);
		[clip addSubview:icon];
		NSString *name = mark.capitalizedString ?: element[@"name"] ?: element[@"text"] ?: @{@"picture": @"Photo"}[type] ?: type.capitalizedString;
		UILabel *label = AGAText(clip, CGRectMake(40, 8, 160, 20), name, 13, UIColor.whiteColor);
		clip.icon = icon;
		clip.label = label;
		clip.nameWidth = MIN(160, ceil(label.intrinsicContentSize.width));
		label.textAlignment = NSTextAlignmentLeft;
		label.numberOfLines = 1;
		clip.accessibilityLabel = name;
		[clip addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
		[clip addGestureRecognizer:[[AGAHold alloc] initWithTarget:self action:@selector(dragged:)]];
		if (element == _canvas.selected) {
			clip.first = [UIView new];
			clip.last = [UIView new];
			for (UIView *handle in @[clip.first, clip.last]) {
				handle.backgroundColor = UIColor.whiteColor;
				handle.layer.cornerRadius = 2.5;
				handle.userInteractionEnabled = NO;
				[clip addSubview:handle];
			}
		}
		if ([type isEqual:@"audio"]) {
			AGAWave *wave = [AGAWave new];
			wave.opaque = NO;
			wave.userInteractionEnabled = NO;
			wave.contentMode = UIViewContentModeRedraw;
			clip.wave = wave;
			// behind the icon and name
			[clip insertSubview:wave atIndex:0];
			__weak AGAWave *weakWave = wave;
			if ([element[@"media"] length]) AGAPeaks(element[@"media"], ^(NSData *peaks) {
				weakWave.peaks = peaks;
				[weakWave setNeedsDisplay];
			});
		}
		// a gem for every keyframe, dark with a light edge
		NSMutableSet *times = [NSMutableSet set];
		for (NSArray *track in [element[@"keys"] allValues]) {
			for (NSArray *key in track) [times addObject:key[0]];
		}
		NSMutableArray<UIView *> *gems = [NSMutableArray array];
		for (NSUInteger i = 0; i < times.count; i++) {
			UIView *gem = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 14)];
			gem.userInteractionEnabled = NO;
			UIBezierPath *diamond = [UIBezierPath bezierPath];
			[diamond moveToPoint:CGPointMake(4, 0)];
			[diamond addLineToPoint:CGPointMake(8, 7)];
			[diamond addLineToPoint:CGPointMake(4, 14)];
			[diamond addLineToPoint:CGPointMake(0, 7)];
			[diamond closePath];
			CAShapeLayer *shape = [CAShapeLayer layer];
			shape.path = diamond.CGPath;
			shape.fillColor = [UIColor colorWithWhite:0 alpha:0.75].CGColor;
			shape.strokeColor = UIColor.whiteColor.CGColor;
			shape.lineWidth = 1.2;
			[gem.layer addSublayer:shape];
			[clip insertSubview:gem belowSubview:label];
			[gems addObject:gem];
		}
		clip.gems = gems;
		clip.keyTimes = times.allObjects;
		[_rows addSubview:clip];
		[_clips addObject:clip];
	}
	[self update];
}

- (id)trackOf:(NSDictionary *)element {
	return element[@"track"] ?: [NSValue valueWithNonretainedObject:element];
}

// one for each row, top first
- (NSMutableArray *)tracks {
	NSMutableArray *tracks = [NSMutableArray array];
	for (AGAClip *clip in _clips) {
		id track = [self trackOf:clip.element];
		if (![tracks containsObject:track]) [tracks addObject:track];
	}
	return tracks;
}

// moves every layer of the lifted track to its new row
- (void)drop {
	NSMutableArray *tracks = [self tracks];
	[tracks removeObject:_lifted];
	[tracks insertObject:_lifted atIndex:MIN((NSUInteger)_rowTo, tracks.count)];
	// elements are stored back to front, the rows run front to back
	NSMutableArray *ordered = [NSMutableArray array];
	for (id track in tracks) {
		for (AGAClip *clip in _clips) {
			if ([[self trackOf:clip.element] isEqual:track]) [ordered insertObject:clip.element atIndex:0];
		}
	}
	[(NSMutableArray *)_canvas.elements setArray:ordered];
}

- (void)update {
	double now = _canvas.time, end = _canvas.length;
	int seconds = (int)now, total = (int)ceil(end);
	_clock.text = [NSString stringWithFormat:@"%02d:%02d / %02d:%02d", seconds / 60, seconds % 60, total / 60, total % 60];
	// drawn once, this runs on every frame of a scroll
	static UIImage *play, *pause;
	if (!play) {
		play = [AGADesignIcon(@"play", 20, UIColor.blackColor, 0) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
		pause = [UIImage systemImageNamed:@"pause.fill"];
	}
	UIImage *wanted = _canvas.playing ? pause : play;
	if ([_play imageForState:UIControlStateNormal] != wanted) [_play setImage:wanted forState:UIControlStateNormal];
	_undo.enabled = _canvas.canUndo;
	_undo.alpha = _undo.enabled ? 1 : 0.35;
	_redo.enabled = _canvas.canRedo;
	_redo.alpha = _redo.enabled ? 1 : 0.35;
	_key.enabled = _canvas.selected != nil;
	_key.alpha = _key.enabled ? 1 : 0.35;
	_graph.enabled = _key.enabled;
	_graph.alpha = _key.alpha;
	// orange while pressing it would remove a keyframe
	BOOL onKey = [self keyUnderHead] != nil;
	_key.tintColor = onKey ? AGAColor(AGA_PLAYHEAD) : AGAInk();
	_key.accessibilityLabel = onKey ? @"Remove keyframe" : @"Add keyframe";
	CGFloat width = self.bounds.size.width, origin = width / 2 - now * _second;
	_rows.frame = CGRectMake(0, 74, width, MAX(0, self.bounds.size.height - 74));
	_rows.clipsToBounds = YES;
	// the two halves of a split share a track, and so a row
	NSMutableArray *tracks = [self tracks];
	if (_lifted && [tracks containsObject:_lifted]) {
		[tracks removeObject:_lifted];
		[tracks insertObject:_lifted atIndex:MIN((NSUInteger)_rowTo, tracks.count)];
	}
	for (AGAClip *clip in _clips) {
		NSUInteger row = [tracks indexOfObject:[self trackOf:clip.element]];
		double start = [clip.element[@"start"] doubleValue], duration = [clip.element[@"duration"] doubleValue];
		CGFloat x = origin + start * _second;
		// no duration runs to the end of the timeline
		CGFloat length = duration > 0 ? duration * _second : (end - start) * _second;
		// nothing is drawn past the end
		length = MAX(0, MIN(length, (end - start) * _second));
		clip.frame = CGRectMake(x, 2 + row * 44.0 - _scroll, length, 36);
		// icon and name follow the left edge of the screen while the clip is under it
		CGFloat name = clip.nameWidth;
		CGFloat shift = MAX(0, MIN(-x, length - name - 50));
		clip.icon.frame = CGRectMake(10 + shift, 10, 16, 16);
		clip.label.frame = CGRectMake(40 + shift, 8, name, 20);
		clip.first.frame = CGRectMake(3, 8, 5, 20);
		clip.last.frame = CGRectMake(length - 8, 8, 5, 20);
		for (NSUInteger i = 0; i < clip.gems.count; i++) {
			clip.gems[i].center = CGPointMake((clip.keyTimes[i].doubleValue - start) * _second, 18);
		}
		if (clip.wave) {
			AGAWave *wave = (AGAWave *)clip.wave;
			CGFloat from = MAX(0, -x), to = MIN(length, width - x);
			CGRect seen = CGRectMake(from, 0, MAX(0, to - from), 36);
			double speed = [_canvas value:@"speed" of:clip.element];
			// only redrawn when what it shows has changed
			CGFloat zoom = _second / AGA_SECOND;
			if (!CGRectEqualToRect(wave.frame, seen) || wave.speed != speed || wave.zoom != zoom) {
				wave.zoom = zoom;
				wave.frame = seen;
				wave.offset = from;
				wave.speed = speed;
				[wave setNeedsDisplay];
			}
		}
	}
	_count = tracks.count;
	// only the ruler is drawn here
	[self setNeedsDisplayInRect:CGRectMake(0, 60, width, 10)];
}

// the ruler, a tick every third of a second, further apart when zoomed far out
- (void)drawRect:(CGRect)rect {
	CGFloat origin = self.bounds.size.width / 2 - _canvas.time * _second;
	CGFloat step = _second / 3;
	if (step < 8) step *= 3;
	[[AGAInk() colorWithAlphaComponent:0.3] setFill];
	for (CGFloat x = origin > 0 ? origin : fmod(origin, step); x <= MIN(self.bounds.size.width, origin + _canvas.length * _second); x += step) {
		// the clock sits at the left end of the ruler
		if (x > CGRectGetMaxX(_clock.frame)) UIRectFillUsingBlendMode(CGRectMake(x, 60, 1, 10), kCGBlendModeNormal);
	}
}

- (BOOL)scrollBy:(CGPoint)move {
	CGFloat scroll = _scroll;
	double time = _canvas.time;
	// with the panel open any row can be brought to the top
	double most = self.covered > 0 ? (_count ? (_count - 1) * 44.0 : 0) : MAX(0, _count * 44.0 - _rows.bounds.size.height + 90);
	_scroll = MIN(most, MAX(0, _scroll - move.y));
	// setting the time redraws everything, so only when it changes
	if (move.x) _canvas.time = time - move.x / _second;
	else [self update];
	return _scroll != scroll || _canvas.time != time;
}

- (void)scrubbed:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self], velocity = [pan velocityInView:self];
	[pan setTranslation:CGPointZero inView:self];
	// one direction per swipe, so scrolling the rows doesn't drift through time
	if (pan.state == UIGestureRecognizerStateBegan) {
		[_momentum stop];
		_sideways = fabs(velocity.x) >= fabs(velocity.y);
		[_canvas pause];
	}
	[self scrollBy:_sideways ? CGPointMake(move.x, 0) : CGPointMake(0, move.y)];
	if (pan.state != UIGestureRecognizerStateEnded) return;
	if (!_momentum) _momentum = [AGAMomentum new];
	__weak __typeof__(self) weakSelf = self;
	[_momentum start:_sideways ? CGPointMake(velocity.x, 0) : CGPointMake(0, velocity.y)
		step:^BOOL(CGPoint step) { return [weakSelf scrollBy:step]; } done:nil];
}

// two fingers zoom time around the playhead
- (void)pinched:(UIPinchGestureRecognizer *)pinch {
	if (pinch.state == UIGestureRecognizerStateBegan) {
		[_momentum stop];
		[_canvas pause];
		// a finger that was already scrolling, or resting on a clip, gives way
		_scrub.enabled = NO;
		_scrub.enabled = YES;
		for (AGAClip *clip in _clips) {
			for (UIGestureRecognizer *gesture in clip.gestureRecognizers) {
				if ([gesture isKindOfClass:AGAHold.class]) [(AGAHold *)gesture giveUp];
			}
		}
	}
	_second = MIN(AGA_SECOND_MAX, MAX(AGA_SECOND_MIN, _second * pinch.scale));
	pinch.scale = 1;
	[self update];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[super touchesBegan:touches withEvent:event];
	[_momentum stop];
}

- (void)willMoveToWindow:(UIWindow *)window {
	[super willMoveToWindow:window];
	if (!window) [_momentum stop];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
	if (self.picked) self.picked(((AGAClip *)tap.view).element);
}

- (void)menuFor:(AGAClip *)clip {
	NSMutableDictionary *element = clip.element;
	__weak AGACanvas *canvas = _canvas;
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	void (^action)(NSString *, UIAlertActionStyle, void (^)(void)) = ^(NSString *title, UIAlertActionStyle style, void (^run)(void)) {
		[sheet addAction:[UIAlertAction actionWithTitle:title style:style handler:^(UIAlertAction *ignored) {
			canvas.selected = element;
			run();
		}]];
	};
	__weak __typeof__(self) weakSelf = self;
	if (![element[@"type"] isEqual:@"audio"]) action(@"Link to…", UIAlertActionStyleDefault, ^{
		if (weakSelf.linkWanted) weakSelf.linkWanted(element);
	});
	if ([canvas parentOf:element]) action(@"Unlink", UIAlertActionStyleDefault, ^{ [canvas unlink:element]; });
	action(@"Duplicate", UIAlertActionStyleDefault, ^{ [canvas duplicateSelected]; });
	action(@"Bring forward", UIAlertActionStyleDefault, ^{ [canvas moveSelected:1]; });
	action(@"Send backward", UIAlertActionStyleDefault, ^{ [canvas moveSelected:-1]; });
	action(@"Show forever", UIAlertActionStyleDefault, ^{
		[element removeObjectForKey:@"duration"];
		[canvas save];
	});
	action(@"Delete", UIAlertActionStyleDestructive, ^{ [canvas removeSelected]; });
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	// iPad shows it as a popover, which needs somewhere to point
	sheet.popoverPresentationController.sourceView = clip;
	sheet.popoverPresentationController.sourceRect = clip.bounds;
	UIResponder *responder = self;
	while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
	[(UIViewController *)responder presentViewController:sheet animated:YES completion:nil];
}

// the middle moves the clip or its track, either end trims it
- (void)dragged:(AGAHold *)pan {
	AGAClip *clip = (AGAClip *)pan.view;
	NSMutableDictionary *element = clip.element;
	CGPoint point = [pan locationInView:nil];
	if (pan.state == UIGestureRecognizerStateBegan) {
		CGFloat x = [pan locationInView:clip].x;
		_edge = x < AGAEdge(clip) ? -1 : x > clip.bounds.size.width - AGAEdge(clip) ? 1 : 0;
		_start = [element[@"start"] doubleValue];
		_length = [element[@"duration"] doubleValue];
		// keyframes as they were, a move carries them along
		_keys = element[@"keys"];
		_keyTimes = clip.keyTimes;
		_grab = point;
		_axis = 0;
		_lifted = nil;
		// seconds on screen, which is the length of an open ended clip
		_width = clip.bounds.size.width / _second;
		// the clip is picked up, so the timeline stops scrolling
		_scrub.enabled = NO;
		_scrub.enabled = YES;
		[_momentum stop];
		[[UIImpactFeedbackGenerator new] impactOccurred];
		clip.alpha = 0.7;
		return;
	}
	BOOL done = pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled;
	if (done) clip.alpha = 1;
	CGFloat dx = point.x - _grab.x, dy = point.y - _grab.y;
	if (!_axis) {
		// a hold, or a little wobble, changes nothing
		if (hypot(dx, dy) < (_edge ? 4 : 12)) {
			// held and let go without moving opens the menu. Nothing competes with the drag
			if (pan.state == UIGestureRecognizerStateEnded && !_edge) [self menuFor:clip];
			return;
		}
		_axis = !_edge && fabs(dy) > fabs(dx) ? 2 : 1;
		if (_axis == 2) {
			_lifted = [self trackOf:element];
			_rowFrom = _rowTo = [[self tracks] indexOfObject:_lifted];
			if (self.lifting) self.lifting();
		} else if (!_edge) {
			// no jump once the direction is settled
			_from = point.x;
		}
		if (_edge) _from = _grab.x;
	}
	if (_axis == 2) {
		NSInteger rows = [self tracks].count;
		NSInteger row = MIN(rows - 1, MAX(0, _rowFrom + (NSInteger)lround(dy / 44)));
		if (row != _rowTo) {
			_rowTo = row;
			[[UISelectionFeedbackGenerator new] selectionChanged];
		}
		// follows the row when the list is taller than the screen
		CGFloat seen = _rows.bounds.size.height - 60;
		_scroll = MAX(0, MAX(row * 44.0 + 42 - seen, MIN(_scroll, row * 44.0)));
		if (done) {
			BOOL moved = pan.state == UIGestureRecognizerStateEnded && _rowTo != _rowFrom;
			if (moved) [self drop];
			_lifted = nil;
			if (moved) {
				[_canvas save];
				[_canvas setNeedsDisplay];
				[self reload];
				return;
			}
		}
		[self update];
		return;
	}
	double move = (point.x - _from) / _second;
	// a duration set by hand is the limit, on Auto the timeline grows with the clip
	double limit = [_canvas.theme[@"length"] doubleValue] ?: 3600;
	if (_edge > 0) {
		element[@"duration"] = @(MAX(0.2, MIN(limit - _start, (_length > 0 ? _length : _width) + move)));
	} else {
		double start = MAX(0, MIN(_start + move, limit - (_edge ? 0.2 : MAX(0.2, _length))));
		if (_edge < 0 && _length > 0) start = MIN(start, _start + _length - 0.2);
		element[@"start"] = @(start);
		if (_edge < 0 && _length > 0) element[@"duration"] = @(_length + _start - start);
		// keyframe times are on the timeline, so moving the clip moves them too. Trimming doesn't
		if (!_edge && _keys.count) {
			double shift = start - _start;
			NSMutableDictionary *keys = [NSMutableDictionary dictionary];
			for (NSString *name in _keys) {
				NSMutableArray *track = [NSMutableArray array];
				for (NSArray *frame in _keys[name]) {
					NSMutableArray *moved = [frame mutableCopy];
					moved[0] = @([frame[0] doubleValue] + shift);
					[track addObject:[moved copy]];
				}
				keys[name] = [track copy];
			}
			element[@"keys"] = [keys copy];
			NSMutableArray *times = [NSMutableArray array];
			for (NSNumber *time in _keyTimes) [times addObject:@(time.doubleValue + shift)];
			clip.keyTimes = times;
		}
	}
	[self update];
	[_canvas setNeedsDisplay];
	if (done) [_canvas save];
}

@end
