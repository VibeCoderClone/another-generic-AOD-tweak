#import "AGAPresetsPage.h"
#import "AGAControls.h"
#import "AGAShared.h"
#import "AGAGraph.h"
#import "AGADesignIcons.h"

#define AGA_PREVIEW 0x2c2c2f
#define AGA_SELECTED 0x636366
#define AGA_RAIL 0x48484a
#define AGA_EMPTY 0x8e8e93

static NSString *const kPresets = @"animationPresets";

#pragma mark - Presets

static NSDictionary *AGAMakePreset(NSString *name, NSString *key, NSString *mode, double from, double to) {
	return @{@"name": name, @"duration": @1, @"tracks": @{key: @{@"mode": mode, @"frames": @[@[@0, @(from)], @[@1, @(to)]]}}};
}

// the starting list, only until the person changes it. An emptied list stays empty
static NSArray<NSDictionary *> *AGAPresets(void) {
	return AGAGet(kPresets, @[
		AGAMakePreset(@"Fade in", @"alpha", @"*", 0, 1),
		AGAMakePreset(@"Fade out", @"alpha", @"*", 1, 0),
		AGAMakePreset(@"Slide up", @"y", @"+", 80, 0),
		AGAMakePreset(@"Pop", @"scale", @"*", 0.2, 1),
		AGAMakePreset(@"Spin", @"rot", @"+", 0, 360),
	]);
}

static BOOL AGAIsPositionKey(NSString *key) {
	return [@[@"x", @"y", @"w", @"h"] containsObject:key];
}

static double AGABase(AGACanvas *canvas, NSDictionary *element, NSString *key) {
	return AGAIsPositionKey(key) ? [[canvas read:key of:element] doubleValue] : [canvas value:key of:element];
}

// the element's keyframes as a preset, nil when nothing moves
static NSDictionary *AGACapture(NSDictionary *element, NSString *name) {
	double first = INFINITY, last = -INFINITY;
	NSDictionary *keys = element[@"keys"];
	for (NSArray<NSArray *> *track in keys.allValues) {
		if (track.count < 2) continue;
		first = MIN(first, [track.firstObject[0] doubleValue]);
		last = MAX(last, [track.lastObject[0] doubleValue]);
	}
	if (!(last > first)) return nil;
	// where the element rests: at the end, unless it fades away
	NSArray<NSArray *> *alpha = keys[@"alpha"];
	BOOL leaving = alpha.count > 1 && [alpha.lastObject[1] doubleValue] < [alpha.firstObject[1] doubleValue];
	NSSet *added = [NSSet setWithArray:@[@"x", @"y", @"z", @"rot", @"skewX", @"bgX", @"bgY", @"panX", @"panY"]];
	// colours and fonts can't be scaled from another element's
	NSSet *scaled = [NSSet setWithArray:@[@"w", @"h", @"scale", @"alpha", @"zoom", @"volume", @"speed", @"padding", @"radius", @"bgRadius", @"line"]];
	NSMutableDictionary *tracks = [NSMutableDictionary dictionary];
	for (NSString *key in keys) {
		NSArray<NSArray *> *track = keys[key];
		if (track.count < 2) continue;
		double rest = [(leaving ? track.firstObject : track.lastObject)[1] doubleValue];
		NSString *mode = [added containsObject:key] ? @"+" : [scaled containsObject:key] && rest != 0 ? @"*" : @"=";
		NSMutableArray *frames = [NSMutableArray array];
		for (NSArray *frame in track) {
			double at = ([frame[0] doubleValue] - first) / (last - first);
			id value = frame[1];
			if ([mode isEqual:@"+"]) value = @([value doubleValue] - rest);
			else if ([mode isEqual:@"*"]) value = @([value doubleValue] / rest);
			[frames addObject:frame.count > 2 ? @[@(at), value, frame[2]] : @[@(at), value]];
		}
		tracks[key] = @{@"mode": mode, @"frames": frames};
	}
	return @{@"name": name, @"duration": @(round((last - first) * 10) / 10), @"tracks": tracks};
}

// a track's value at progress u, eased like playback
static double AGASample(NSArray<NSArray *> *frames, double u) {
	if (u <= [frames.firstObject[0] doubleValue]) return [frames.firstObject[1] doubleValue];
	for (NSUInteger i = 1; i < frames.count; i++) {
		double from = [frames[i - 1][0] doubleValue], to = [frames[i][0] doubleValue];
		if (u > to) continue;
		double progress = (u - from) / MAX(to - from, 0.001);
		NSDictionary *graph = frames[i - 1].count > 2 ? frames[i - 1][2] : nil;
		if (graph && u < to) progress = AGAGraphProgress(graph[@"d"], progress);
		double a = [frames[i - 1][1] doubleValue], b = [frames[i][1] doubleValue];
		return a + (b - a) * progress;
	}
	return [frames.lastObject[1] doubleValue];
}

#pragma mark - Empty state

// one half of the broken square, on the design's -8 -4 136 128 box
static void AGAStrokeHalf(NSString *d, double degrees, CGPoint around, CGPoint shift) {
	UIBezierPath *path = AGAParsePath(d);
	CGAffineTransform t = CGAffineTransformMakeTranslation(shift.x, shift.y);
	t = CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(-around.x, -around.y));
	t = CGAffineTransformConcat(t, CGAffineTransformMakeRotation(degrees * M_PI / 180));
	t = CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(around.x, around.y));
	[path applyTransform:t];
	path.lineWidth = 5;
	path.lineCapStyle = kCGLineCapRound;
	path.lineJoinStyle = kCGLineJoinRound;
	[path stroke];
}

static UIImage *AGABrokenImage(void) {
	CGFloat scale = 120.0 / 136;
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(120, 128 * scale)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGContextScaleCTM(context.CGContext, scale, scale);
		CGContextTranslateCTM(context.CGContext, 8, 4);
		[AGAColor(AGA_EMPTY) setStroke];
		AGAStrokeHalf(@"M 54 14 L 36 14 C 24 14 14 24 14 36 L 14 84 C 14 96 24 106 36 106 L 50 106 L 62 86 L 48 68 L 64 48 L 48 32 Z", -7, CGPointMake(35, 100), CGPointMake(-4, 0));
		AGAStrokeHalf(@"M 66 14 L 84 14 C 96 14 106 24 106 36 L 106 84 C 106 96 96 106 84 106 L 62 106 L 74 86 L 60 68 L 76 48 L 60 32 Z", 9, CGPointMake(85, 100), CGPointMake(6, 4));
	}];
}

#pragma mark - Page

@implementation AGAPresetsPage {
	AGACanvas *_canvas;
	NSMutableDictionary *_element;
	void (^_applied)(void);
	NSMutableArray<NSDictionary *> *_presets;
	NSInteger _chosen;
	double _seconds;
	UIView *_column, *_mover;
	UIScrollView *_list;
	UIButton *_apply;
	UISlider *_slider;
	UILabel *_time;
	CADisplayLink *_link;
	CFTimeInterval _began;
	CGSize _size;
}

- (instancetype)initWithCanvas:(AGACanvas *)canvas element:(NSMutableDictionary *)element applied:(void (^)(void))applied {
	if ((self = [super init])) {
		_canvas = canvas;
		_element = element;
		_applied = [applied copy];
		_presets = [AGAPresets() mutableCopy];
		_chosen = -1;
		_seconds = 1.6;
		self.modalPresentationStyle = UIModalPresentationOverFullScreen;
		self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	}
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = AGAColor(AGA_PANEL);
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	if (CGSizeEqualToSize(_size, self.view.bounds.size)) return;
	_size = self.view.bounds.size;
	[self build];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	_began = CACurrentMediaTime();
	_link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
	[_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

// the display link would keep the page alive
- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	[_link invalidate];
	_link = nil;
}

- (void)build {
	__weak __typeof__(self) weakSelf = self;
	[_column removeFromSuperview];
	CGFloat width = MIN(_size.width, 500), inner = width - 32;
	CGFloat top = MAX(self.view.safeAreaInsets.top, 24), bottom = MAX(self.view.safeAreaInsets.bottom, 12);
	_column = [[UIView alloc] initWithFrame:CGRectMake((_size.width - width) / 2, 0, width, _size.height)];
	[self.view addSubview:_column];

	UIButton *back = AGAButton(_column, CGRectMake(16, top, 44, 44), nil, nil, ^(UIButton *sender) { [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
	[back setImage:AGADesignIcon(@"left", 22, UIColor.whiteColor, 2) forState:UIControlStateNormal];
	back.accessibilityLabel = @"Back";
	_apply = AGAButton(_column, CGRectMake(width - 104, top, 88, 44), @"Apply", nil, ^(UIButton *sender) { [weakSelf apply]; });
	_apply.backgroundColor = UIColor.whiteColor;
	_apply.layer.cornerRadius = 22;
	[_apply setTitleColor:AGAColor(AGA_PANEL) forState:UIControlStateNormal];

	UIView *preview = [[UIView alloc] initWithFrame:CGRectMake(16, top + 64, inner, 220)];
	preview.backgroundColor = AGAColor(AGA_PREVIEW);
	preview.layer.cornerRadius = 16;
	preview.clipsToBounds = YES;
	preview.accessibilityLabel = @"Preview";
	[_column addSubview:preview];
	_mover = [[UIView alloc] initWithFrame:CGRectMake(inner / 2 - 28, 82, 56, 56)];
	_mover.backgroundColor = AGAColor(AGA_PLAYHEAD);
	_mover.layer.cornerRadius = 14;
	[preview addSubview:_mover];

	_slider = [[UISlider alloc] initWithFrame:CGRectMake(16, top + 294, inner - 60, 44)];
	_slider.minimumValue = 0.2;
	_slider.maximumValue = MAX(4, _seconds);
	_slider.value = _seconds;
	_slider.minimumTrackTintColor = UIColor.whiteColor;
	_slider.maximumTrackTintColor = AGAColor(AGA_RAIL);
	_slider.accessibilityLabel = @"Duration";
	[_slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
		[weakSelf setSeconds:round(((UISlider *)action.sender).value * 10) / 10];
	}] forControlEvents:UIControlEventValueChanged];
	[_column addSubview:_slider];
	_time = AGAText(_column, CGRectMake(width - 64, top + 294, 48, 44), @"", 13, UIColor.whiteColor);
	_time.textAlignment = NSTextAlignmentRight;
	[self setSeconds:_seconds];

	CGFloat listTop = top + 348, footer = _size.height - bottom - 44;
	_list = [[UIScrollView alloc] initWithFrame:CGRectMake(16, listTop, inner, MAX(44, footer - listTop - 8))];
	[_column addSubview:_list];
	CGFloat half = (inner - 8) / 2;
	UIButton *save = AGAButton(_column, CGRectMake(16, footer, half, 44), @"+ Save animation", nil, ^(UIButton *sender) { [weakSelf saveCurrent]; });
	UIButton *clear = AGAButton(_column, CGRectMake(24 + half, footer, half, 44), @"Clear animation", nil, ^(UIButton *sender) { [weakSelf clear]; });
	for (UIButton *button in @[save, clear]) {
		button.backgroundColor = AGAColor(AGA_TILE);
		button.layer.cornerRadius = 12;
		button.titleLabel.font = AGAFont(13);
	}
	// only an element with two keyframes has something to save
	save.enabled = [_canvas hasTransition:_element];
	save.alpha = save.enabled ? 1 : 0.4;
	clear.enabled = [_element[@"keys"] count] > 0;
	clear.alpha = clear.enabled ? 1 : 0.4;
	[self showList];
}

- (void)setSeconds:(double)seconds {
	_seconds = seconds;
	_time.text = [NSString stringWithFormat:@"%.1f s", seconds];
}

- (void)showList {
	__weak __typeof__(self) weakSelf = self;
	[_list.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
	CGFloat width = _list.bounds.size.width;
	_apply.enabled = _chosen >= 0;
	_apply.alpha = _chosen >= 0 ? 1 : 0.4;
	if (!_presets.count) {
		UIImageView *broken = [[UIImageView alloc] initWithImage:AGABrokenImage()];
		broken.center = CGPointMake(width / 2, 116);
		[_list addSubview:broken];
		AGAText(_list, CGRectMake(0, 192, width, 24), @"No preset yet :(", 15, AGAColor(0xaeaeb2));
		_list.contentSize = CGSizeMake(width, 216);
		return;
	}
	for (NSInteger i = 0; i < (NSInteger)_presets.count; i++) {
		NSString *name = _presets[i][@"name"];
		UIButton *row = AGAButton(_list, CGRectMake(0, i * 48, width, 44), nil, nil, ^(UIButton *sender) { [weakSelf choose:i]; });
		row.backgroundColor = i == _chosen ? AGAColor(AGA_SELECTED) : UIColor.clearColor;
		row.layer.cornerRadius = 12;
		row.selected = i == _chosen;
		row.accessibilityLabel = name;
		UILabel *label = AGAText(row, CGRectMake(14, 0, width - 62, 44), name, 13, UIColor.whiteColor);
		label.textAlignment = NSTextAlignmentLeft;
		label.numberOfLines = 1;
		UIButton *more = AGAButton(_list, CGRectMake(width - 48, i * 48, 44, 44), nil, nil, nil);
		[more setImage:[UIImage systemImageNamed:@"ellipsis"] forState:UIControlStateNormal];
		more.tintColor = UIColor.whiteColor;
		more.accessibilityLabel = [NSString stringWithFormat:@"Options for %@", name];
		more.showsMenuAsPrimaryAction = YES;
		UIAction *rename = [UIAction actionWithTitle:@"Rename" image:AGAMenuIcon(@"pencil") identifier:nil handler:^(UIAction *action) { [weakSelf renamePreset:i]; }];
		UIAction *remove = [UIAction actionWithTitle:@"Delete" image:AGAMenuIcon(@"trash-2") identifier:nil handler:^(UIAction *action) { [weakSelf removePreset:i]; }];
		remove.attributes = UIMenuElementAttributesDestructive;
		more.menu = [UIMenu menuWithChildren:@[rename, remove]];
	}
	_list.contentSize = CGSizeMake(width, _presets.count * 48);
}

#pragma mark Actions

- (void)choose:(NSInteger)i {
	_chosen = i;
	[self setSeconds:MAX(0.2, [_presets[i][@"duration"] doubleValue])];
	_slider.maximumValue = MAX(4, _seconds);
	_slider.value = _seconds;
	_began = CACurrentMediaTime();
	[self showList];
}

- (void)store {
	AGASet(kPresets, [_presets copy]);
	[self showList];
}

- (void)ask:(NSString *)title current:(NSString *)current done:(void (^)(NSString *name))done {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = current; }];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		NSString *name = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
		if (name.length) done(name);
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)renamePreset:(NSInteger)i {
	__weak __typeof__(self) weakSelf = self;
	[self ask:@"Rename preset" current:_presets[i][@"name"] done:^(NSString *name) {
		__typeof__(self) me = weakSelf;
		if (!me) return;
		NSMutableDictionary *preset = [me->_presets[i] mutableCopy];
		preset[@"name"] = name;
		me->_presets[i] = preset;
		[me store];
	}];
}

- (void)removePreset:(NSInteger)i {
	[_presets removeObjectAtIndex:i];
	if (_chosen == i) _chosen = -1;
	else if (_chosen > i) _chosen--;
	[self store];
}

- (void)saveCurrent {
	__weak __typeof__(self) weakSelf = self;
	NSString *suggested = [NSString stringWithFormat:@"Preset %lu", (unsigned long)_presets.count + 1];
	[self ask:@"Save preset" current:suggested done:^(NSString *name) {
		__typeof__(self) me = weakSelf;
		NSDictionary *preset = me ? AGACapture(me->_element, name) : nil;
		if (!preset) return;
		[me->_presets addObject:preset];
		me->_chosen = me->_presets.count - 1;
		[me store];
		[me choose:me->_chosen];
	}];
}

- (void)clear {
	[_element removeObjectForKey:@"keys"];
	[_canvas save];
	[self dismissViewControllerAnimated:YES completion:nil];
}

// keyframes from the playhead on. Only the properties the preset holds are replaced
- (void)apply {
	if (_chosen < 0) return;
	NSDictionary *tracks = _presets[_chosen][@"tracks"];
	NSMutableDictionary *keys = [NSMutableDictionary dictionaryWithDictionary:_element[@"keys"] ?: @{}];
	double now = _canvas.time;
	for (NSString *key in tracks) {
		NSString *mode = tracks[key][@"mode"];
		double base = AGABase(_canvas, _element, key);
		NSMutableArray *track = [NSMutableArray array];
		for (NSArray *frame in tracks[key][@"frames"]) {
			id value = frame[1];
			if ([mode isEqual:@"+"]) value = @(base + [value doubleValue]);
			else if ([mode isEqual:@"*"]) value = @(base * [value doubleValue]);
			if ([key isEqual:@"alpha"] || [key isEqual:@"volume"]) value = @(MIN(100, [value doubleValue]));
			NSNumber *at = @(now + [frame[0] doubleValue] * _seconds);
			[track addObject:frame.count > 2 ? @[at, value, frame[2]] : @[at, value]];
		}
		keys[key] = [track copy];
	}
	_element[@"keys"] = [keys copy];
	[_canvas save];
	void (^applied)(void) = _applied;
	[self dismissViewControllerAnimated:YES completion:applied];
}

#pragma mark Preview

// runs the chosen preset on the square, then holds for a third as long
- (void)tick {
	_mover.transform = CGAffineTransformIdentity;
	_mover.alpha = 1;
	if (_chosen < 0 || UIAccessibilityIsReduceMotionEnabled()) return;
	double u = MIN(1, fmod(CACurrentMediaTime() - _began, _seconds * 4 / 3) / _seconds);
	NSDictionary *tracks = _presets[_chosen][@"tracks"];
	double x = 0, y = 0, turn = 0, wide = 1, tall = 1, alpha = 1;
	for (NSString *key in tracks) {
		NSString *mode = tracks[key][@"mode"];
		double v = AGASample(tracks[key][@"frames"], u);
		// the preview is small, moves are shown at half size
		if ([key isEqual:@"x"] && [mode isEqual:@"+"]) x = v / 2;
		else if ([key isEqual:@"y"] && [mode isEqual:@"+"]) y = v / 2;
		else if ([key isEqual:@"rot"] && [mode isEqual:@"+"]) turn = v * M_PI / 180;
		else if ([key isEqual:@"scale"] && [mode isEqual:@"*"]) { wide *= v; tall *= v; }
		else if ([key isEqual:@"w"] && [mode isEqual:@"*"]) wide *= v;
		else if ([key isEqual:@"h"] && [mode isEqual:@"*"]) tall *= v;
		else if ([key isEqual:@"alpha"]) alpha = [mode isEqual:@"="] ? v / 100 : v;
	}
	CGAffineTransform t = CGAffineTransformScale(CGAffineTransformMakeRotation(turn), wide, tall);
	_mover.transform = CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(x, y));
	_mover.alpha = MAX(0, MIN(1, alpha));
}

@end
