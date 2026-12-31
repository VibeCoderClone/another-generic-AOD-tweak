#import "AGAPresetsPage.h"
#import "AGAControls.h"
#import "AGAShared.h"
#import "AGAGraph.h"
#import "AGADesignIcons.h"

#define AGA_PREVIEW 0x2c2c2f
#define AGA_SELECTED 0x636366
#define AGA_RAIL 0x48484a
#define AGA_EMPTY 0x8e8e93

static NSString *const kPresets = @"savedAnimationPresets";

#pragma mark - Presets

// nothing is built in
static NSArray<NSDictionary *> *AGAPresets(void) {
	return AGAGet(kPresets, @[]);
}

static BOOL AGAIsPositionKey(NSString *key) {
	return [@[@"x", @"y", @"w", @"h"] containsObject:key];
}

static double AGABase(AGACanvas *canvas, NSDictionary *element, NSString *key) {
	return AGAIsPositionKey(key) ? [[canvas read:key of:element] doubleValue] : [canvas value:key of:element];
}

// puts the preset's keyframes on the element, from the canvas' playhead on.
// Only the properties the preset holds are replaced
static void AGAPutPreset(AGACanvas *canvas, NSMutableDictionary *element, NSDictionary *tracks, double seconds) {
	NSMutableDictionary *keys = [NSMutableDictionary dictionaryWithDictionary:element[@"keys"] ?: @{}];
	double now = canvas.time;
	for (NSString *key in tracks) {
		NSString *mode = tracks[key][@"mode"];
		double base = AGABase(canvas, element, key);
		NSMutableArray *track = [NSMutableArray array];
		for (NSArray *frame in tracks[key][@"frames"]) {
			id value = frame[1];
			if ([mode isEqual:@"+"]) value = @(base + [value doubleValue]);
			else if ([mode isEqual:@"*"]) value = @(base * [value doubleValue]);
			if ([key isEqual:@"alpha"] || [key isEqual:@"volume"]) value = @(MIN(100, [value doubleValue]));
			NSNumber *at = @(now + [frame[0] doubleValue] * seconds);
			[track addObject:frame.count > 2 ? @[at, value, frame[2]] : @[at, value]];
		}
		keys[key] = [track copy];
	}
	element[@"keys"] = [keys copy];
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
	UIView *_column;
	// a copy of the whole screen, the editor's own stays untouched until Apply
	AGACanvas *_screen;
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
		_seconds = 0;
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
	[_screen stopMedia];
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

	// as tall as the list below can spare
	CGFloat tall = MIN(440, MAX(220, _size.height - top - bottom - 348));
	UIView *preview = [[UIView alloc] initWithFrame:CGRectMake(16, top + 64, inner, tall)];
	preview.backgroundColor = AGAColor(AGA_PREVIEW);
	preview.layer.cornerRadius = 16;
	preview.clipsToBounds = YES;
	preview.userInteractionEnabled = NO;
	preview.accessibilityLabel = @"Preview";
	[_column addSubview:preview];
	[self showScreen:preview];

	_slider = [[UISlider alloc] initWithFrame:CGRectMake(16, top + tall + 74, inner - 60, 44)];
	_slider.minimumValue = 0;
	_slider.maximumValue = MAX(4, _seconds);
	_slider.value = _seconds;
	_slider.minimumTrackTintColor = UIColor.whiteColor;
	_slider.maximumTrackTintColor = AGAColor(AGA_RAIL);
	_slider.accessibilityLabel = @"Duration";
	// only the bar shows, it is dragged without a knob
	UIImage *none = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 44)] imageWithActions:^(UIGraphicsImageRendererContext *context) {}];
	[_slider setThumbImage:none forState:UIControlStateNormal];
	[_slider setThumbImage:none forState:UIControlStateHighlighted];
	[_slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
		[weakSelf setSeconds:round(((UISlider *)action.sender).value * 10) / 10];
	}] forControlEvents:UIControlEventValueChanged];
	[_column addSubview:_slider];
	_time = AGAText(_column, CGRectMake(width - 64, top + tall + 74, 48, 44), @"", 13, UIColor.whiteColor);
	_time.textAlignment = NSTextAlignmentRight;
	[self setSeconds:_seconds];

	CGFloat listTop = top + tall + 128;
	_list = [[UIScrollView alloc] initWithFrame:CGRectMake(16, listTop, inner, MAX(44, _size.height - bottom - listTop))];
	[_column addSubview:_list];
	[self showList];
}

// the whole screen, wallpaper and every layer, fitted into the preview
- (void)showScreen:(UIView *)preview {
	[_screen stopMedia];
	CGSize full = _canvas.bounds.size;
	CGRect all = (CGRect){CGPointZero, full};
	UIView *screen = [[UIView alloc] initWithFrame:all];
	screen.clipsToBounds = YES;
	UIImageView *wallpaper = [[UIImageView alloc] initWithImage:[UIImage imageWithContentsOfFile:AGA_WALLPAPER_FILE]];
	wallpaper.frame = all;
	wallpaper.backgroundColor = UIColor.blackColor;
	wallpaper.contentMode = UIViewContentModeScaleAspectFill;
	wallpaper.clipsToBounds = YES;
	[screen addSubview:wallpaper];
	_screen = [[AGACanvas alloc] initWithFrame:all theme:[_canvas storedTheme]];
	[screen addSubview:_screen];
	CGFloat scale = full.width > 0 && full.height > 0 ? MIN(preview.bounds.size.width / full.width, preview.bounds.size.height / full.height) : 1;
	screen.center = CGPointMake(preview.bounds.size.width / 2, preview.bounds.size.height / 2);
	screen.transform = CGAffineTransformMakeScale(scale, scale);
	[preview addSubview:screen];
	[self animateScreen];
}

// puts the chosen preset on the copy's layer, or takes it off again
- (void)animateScreen {
	NSUInteger index = [_canvas.elements indexOfObjectIdenticalTo:_element];
	if (index >= _screen.elements.count) return;
	NSMutableDictionary *layer = _screen.elements[index];
	layer[@"keys"] = _element[@"keys"];
	// the playhead first, the preset is measured from it
	_screen.time = _canvas.time;
	if (_chosen >= 0 && _seconds > 0) AGAPutPreset(_screen, layer, _presets[_chosen][@"tracks"], _seconds);
	_screen.time = _canvas.time;
	[_screen setNeedsDisplay];
	_began = CACurrentMediaTime();
}

- (void)setSeconds:(double)seconds {
	_seconds = seconds;
	_time.text = [NSString stringWithFormat:@"%.1f s", seconds];
	[self updateApply];
	[self animateScreen];
}

// nothing to apply without a preset and some time to run it in
- (void)updateApply {
	_apply.enabled = _chosen >= 0 && _seconds > 0;
	_apply.alpha = _apply.enabled ? 1 : 0.4;
}

- (void)showList {
	__weak __typeof__(self) weakSelf = self;
	[_list.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
	CGFloat width = _list.bounds.size.width;
	[self updateApply];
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
	[self animateScreen];
	[self showList];
}

- (void)store {
	AGASet(kPresets, [_presets copy]);
	[self animateScreen];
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

- (void)apply {
	if (_chosen < 0 || _seconds <= 0) return;
	AGAPutPreset(_canvas, _element, _presets[_chosen][@"tracks"], _seconds);
	[_canvas save];
	void (^applied)(void) = _applied;
	[self dismissViewControllerAnimated:YES completion:applied];
}

#pragma mark Preview

// plays the copy from the playhead, then holds for a third as long
- (void)tick {
	if (_chosen < 0 || _seconds <= 0 || UIAccessibilityIsReduceMotionEnabled()) return;
	_screen.time = _canvas.time + MIN(_seconds, fmod(CACurrentMediaTime() - _began, _seconds * 4 / 3));
}

@end
