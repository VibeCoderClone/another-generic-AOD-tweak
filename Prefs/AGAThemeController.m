#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "AGAThemeController.h"
#import "AGAShared.h"
#import "AGAControls.h"
#import "AGAPanel.h"
#import "AGATimeline.h"
#import "AGAInspector.h"
#import "AGADesignIcons.h"
#import "AGALog.h"
#import <AVFoundation/AVFoundation.h>

#pragma mark - Editor

// the widest the bottom panel gets
static const CGFloat AGAPanelWide = 500;

#import "AGAPSD.h"

static NSData *AGAShrink(UIImage *image);

@interface AGAThemeController () <PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UIGestureRecognizerDelegate>
@end

@interface AGAThemeController (Selection)
- (void)select:(NSMutableDictionary *)element;
@end

@implementation AGAThemeController {
	AGACanvas *_canvas;
	AGATimeline *_timeline;
	AGAPanel *_panel;
	UIView *_stage;
	UIImageView *_wallpaper;
	// what was last laid out, to tell a change of height from any other layout
	CGFloat _laidPanel, _laidStage;
	BOOL _keepingAwake, _idleWasDisabled;
	CGSize _laidSize;
	UIButton *_back, *_applyButton, *_add, *_shrink, *_linkBanner;
	CGFloat _zoom, _keyboard;
	CGPoint _pan;
	NSDictionary *_initial;
	void (^_changed)(NSDictionary *);
	// what is being imported: "picture", "fill" or "audio"
	NSString *_purpose;
	NSMutableDictionary *_shown;
	NSUInteger _count;
	BOOL _full;
}

- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *))changed {
	if ((self = [super init])) {
		_initial = theme;
		_changed = changed;
		_purpose = @"picture";
		self.modalPresentationStyle = UIModalPresentationFullScreen;
	}
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = AGAPaper();
	self.view.tintColor = AGAColor(AGA_BLUE);
	__weak __typeof__(self) weakSelf = self;

	_stage = [UIView new];
	_stage.backgroundColor = [AGAInk() colorWithAlphaComponent:0.14];
	_stage.clipsToBounds = YES;
	[self.view addSubview:_stage];
	_canvas = [[AGACanvas alloc] initWithFrame:(CGRect){CGPointZero, AGACanvasSize(_initial, UIScreen.mainScreen.bounds.size)} theme:_initial];
	_canvas.changed = _changed;
	_canvas.name = self.name;
	_zoom = 1;
	// two fingers zoom and pan, one finger keeps editing
	UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
	UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
	pan.minimumNumberOfTouches = 2;
	pan.maximumNumberOfTouches = 2;
	for (UIGestureRecognizer *gesture in @[pinch, pan]) {
		gesture.delegate = self;
		[_canvas addGestureRecognizer:gesture];
	}
	// the tweak leaves a copy of the wallpaper here once the AOD has been shown
	_wallpaper = [[UIImageView alloc] initWithImage:[UIImage imageWithContentsOfFile:AGA_WALLPAPER_FILE]];
	_wallpaper.backgroundColor = UIColor.blackColor;
	_wallpaper.contentMode = UIViewContentModeScaleAspectFill;
	_wallpaper.clipsToBounds = YES;
	[_stage addSubview:_wallpaper];
	[_stage addSubview:_canvas];
	_canvas.reachesOutside = YES;
	// a tap outside the panel closes it
	UITapGestureRecognizer *outside = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tappedOutside)];
	outside.cancelsTouchesInView = NO;
	outside.delegate = self;
	[self.view addGestureRecognizer:outside];

	_back = [UIButton buttonWithType:UIButtonTypeCustom];
	_back.tintColor = AGAInk();
	_back.accessibilityLabel = @"Back";
	[_back setImage:[AGADesignIcon(@"back", 24, UIColor.blackColor, 2) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
	[_back addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
	_applyButton = [UIButton buttonWithType:UIButtonTypeCustom];
	_applyButton.backgroundColor = AGAInk();
	_applyButton.layer.cornerRadius = 22;
	_applyButton.titleLabel.font = AGAFont(15);
	[_applyButton setTitle:@"Apply" forState:UIControlStateNormal];
	[_applyButton setTitleColor:AGAPaper() forState:UIControlStateNormal];
	[_applyButton addTarget:self action:@selector(applyTheme) forControlEvents:UIControlEventTouchUpInside];

	_timeline = [AGATimeline new];
	_timeline.canvas = _canvas;
	_timeline.keyframeKeys = ^NSArray<NSString *> *{
		__typeof__(self) me = weakSelf;
		return me ? [me->_panel keyframeKeys] : @[];
	};
	_timeline.picked = ^(NSMutableDictionary *element) { [weakSelf pick:element]; };
	_timeline.linkWanted = ^(NSMutableDictionary *element) { [weakSelf startLinking:element]; };
	_timeline.stepped = ^(BOOL redo) { [weakSelf step:redo]; };
	[_canvas startHistory];
	_linkBanner = [UIButton buttonWithType:UIButtonTypeCustom];
	_linkBanner.backgroundColor = AGAInk();
	_linkBanner.layer.cornerRadius = 22;
	_linkBanner.titleLabel.font = AGAFont(14);
	_linkBanner.hidden = YES;
	[_linkBanner setTitle:@"Tap a layer · Cancel" forState:UIControlStateNormal];
	[_linkBanner setTitleColor:AGAPaper() forState:UIControlStateNormal];
	[_linkBanner addTarget:self action:@selector(cancelLinking) forControlEvents:UIControlEventTouchUpInside];
	_timeline.graphed = ^{ [weakSelf showGraph]; };
	_timeline.settings.menu = [self settingsMenu];
	_timeline.settings.showsMenuAsPrimaryAction = YES;

	_add = [UIButton buttonWithType:UIButtonTypeCustom];
	_add.backgroundColor = AGAInk();
	_add.tintColor = AGAPaper();
	_add.layer.cornerRadius = 28;
	_add.accessibilityLabel = @"Add";
	[_add setImage:[AGADesignIcon(@"add", 26, UIColor.blackColor, 2.5) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
	[_add addTarget:self action:@selector(showAdd) forControlEvents:UIControlEventTouchUpInside];

	_shrink = [UIButton buttonWithType:UIButtonTypeSystem];
	[_shrink setTitle:@"Exit full screen" forState:UIControlStateNormal];
	_shrink.hidden = YES;
	[_shrink addTarget:self action:@selector(toggleFull) forControlEvents:UIControlEventTouchUpInside];

	_panel = [AGAPanel new];
	_panel.canvas = _canvas;
	_panel.host = self;
	_panel.hidden = YES;
	_panel.request = ^(NSString *what) { [weakSelf request:what]; };
	_canvas.typingChanged = ^{ [weakSelf.view setNeedsLayout]; };
	_panel.closed = ^{ [weakSelf.view setNeedsLayout]; };
	_panel.stepAside = ^(double seconds) { [weakSelf stepAside:seconds]; };
	for (UIView *view in @[_timeline, _back, _applyButton, _add, _shrink, _panel, _linkBanner]) [self.view addSubview:view];
	// the other rows must be in sight while a track is moved
	__weak AGAPanel *panel = _panel;
	_timeline.lifting = ^{ if (!panel.hidden) [panel dismiss]; };

	_canvas.edited = ^{ [weakSelf edited]; };
	_canvas.ticked = ^(double time) { [weakSelf ticked]; };
	_canvas.wantsMenu = ^(NSMutableDictionary *element, CGPoint point) { [weakSelf menuFor:element at:point]; };
	_canvas.linkingChanged = ^{
		__typeof__(self) me = weakSelf;
		if (me) me->_linkBanner.hidden = !me->_canvas.linking;
	};
	[_timeline reload];
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
	if (gesture.view != self.view) return YES;
	if (_panel.hidden || [touch.view isDescendantOfView:_panel]) return NO;
	// buttons and clips do their own thing
	for (UIView *view = touch.view; view && view != self.view; view = view.superview) {
		if ([view isKindOfClass:UIControl.class] || [NSStringFromClass(view.class) isEqualToString:@"AGAClip"]) return NO;
	}
	// in the preview only an empty spot counts, and not while drawing
	if ([touch.view isDescendantOfView:_stage]) {
		return !_canvas.selected && [_canvas.tool isEqualToString:@"move"] && ![_canvas elementAt:[touch locationInView:_canvas]];
	}
	return YES;
}

- (void)tappedOutside {
	[_canvas finishPath];
	_canvas.selected = nil;
	_shown = nil;
	[_panel dismiss];
	[_canvas setNeedsDisplay];
	[_timeline reload];
}

- (void)setSetting:(NSString *)key value:(id)value {
	CGSize screen = UIScreen.mainScreen.bounds.size, from = AGACanvasSize(_canvas.theme, screen);
	_canvas.theme[key] = value;
	if (!value) [_canvas.theme removeObjectForKey:key];
	// another preview size: the theme is relative, so it is laid out again
	if ([key isEqual:@"canvas"]) {
		CGSize to = AGACanvasSize(_canvas.theme, screen);
		[_canvas adaptFrom:from to:to];
		_canvas.bounds = (CGRect){CGPointZero, to};
	}
	[_canvas save];
	// clamps the playhead to a shorter timeline
	_canvas.time = _canvas.time;
	_timeline.settings.menu = [self settingsMenu];
	[self fit];
	[self.view setNeedsLayout];
}

- (UIMenu *)viewMenu {
	__weak __typeof__(self) weakSelf = self;
	NSArray *current = _canvas.theme[@"canvas"];
	UIAction *own = [UIAction actionWithTitle:@"This device" image:nil identifier:nil handler:^(UIAction *ignored) { [weakSelf setSetting:@"canvas" value:nil]; }];
	own.state = current ? UIMenuElementStateOff : UIMenuElementStateOn;
	NSMutableArray *items = [NSMutableArray arrayWithObject:own];
	for (NSArray *view in @[@[@"iPhone (vertical)", @390, @844], @[@"iPhone (horizontal)", @844, @390],
			@[@"iPad (vertical)", @820, @1180], @[@"iPad (horizontal)", @1180, @820]]) {
		NSArray *size = @[view[1], view[2]];
		UIAction *item = [UIAction actionWithTitle:view[0] image:nil identifier:nil handler:^(UIAction *ignored) { [weakSelf setSetting:@"canvas" value:size]; }];
		item.state = [current isEqual:size] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[items addObject:item];
	}
	return [UIMenu menuWithTitle:@"View" children:items];
}

- (UIMenu *)lengthMenu {
	__weak __typeof__(self) weakSelf = self;
	double current = [_canvas.theme[@"length"] doubleValue];
	NSMutableArray *items = [NSMutableArray array];
	for (NSNumber *seconds in @[@0, @5, @10, @15, @30, @60]) {
		NSString *title = seconds.intValue ? [NSString stringWithFormat:@"%@ s", seconds] : @"Auto (follow tracks)";
		UIAction *item = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *ignored) {
			[weakSelf setSetting:@"length" value:seconds.intValue ? seconds : nil];
		}];
		item.state = current == seconds.doubleValue ? UIMenuElementStateOn : UIMenuElementStateOff;
		[items addObject:item];
	}
	[items addObject:[UIAction actionWithTitle:@"Custom…" image:nil identifier:nil handler:^(UIAction *ignored) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Timeline duration (seconds)" message:nil preferredStyle:UIAlertControllerStyleAlert];
		[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.keyboardType = UIKeyboardTypeDecimalPad; }];
		__weak UIAlertController *weakAlert = alert;
		[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:@"Set" style:UIAlertActionStyleDefault handler:^(UIAlertAction *set) {
			double value = [[weakAlert.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
			if (value > 0) [weakSelf setSetting:@"length" value:@(MIN(value, 3600))];
		}]];
		[weakSelf presentViewController:alert animated:YES completion:nil];
	}]];
	return [UIMenu menuWithTitle:[NSString stringWithFormat:@"Timeline duration: %@", current > 0 ? [NSString stringWithFormat:@"%g s", current] : @"Auto"] children:items];
}

- (UIMenu *)settingsMenu {
	__weak __typeof__(self) weakSelf = self;
	__weak AGACanvas *canvas = _canvas;
	UIAction *(^action)(NSString *, void (^)(void)) = ^(NSString *title, void (^run)(void)) {
		return [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *ignored) { run(); }];
	};
	BOOL loops = [_canvas.theme[@"loop"] boolValue];
	UIAction *loop = action(@"Loop playback", ^{ [weakSelf setSetting:@"loop" value:loops ? nil : @YES]; });
	loop.state = loops ? UIMenuElementStateOn : UIMenuElementStateOff;
	return [UIMenu menuWithChildren:@[
		loop,
		[self lengthMenu],
		[self viewMenu],
		action(@"Properties", ^{ [AGAInspector presentFrom:weakSelf canvas:canvas]; }),
		action(@"Full screen canvas", ^{ [weakSelf toggleFull]; }),
		action(@"Reset zoom", ^{ [weakSelf fit]; }),
		action(@"Go to start", ^{ canvas.time = 0; }),
		action(@"Reset clock and date", ^{ [canvas reset]; }),
	]];
}

// rebuilding the clips on every save is only needed when something changed shape
- (void)edited {
	[_timeline reload];
	[_panel timeChanged];
	if (_canvas.selected != _shown || _canvas.elements.count != _count) {
		_shown = _canvas.selected;
		_count = _canvas.elements.count;
		// the pen and hand pages keep the panel while they draw
		if (_canvas.showsCursor || [_canvas.tool isEqual:@"pen"]) return;
		if (_shown && _panel.hidden) [_panel show:@"select"];
		else if (!_shown && !_panel.hidden) [_panel dismiss];
		[self.view setNeedsLayout];
	}
}

- (void)ticked {
	[_panel timeChanged];
	[_timeline update];
}

- (void)select:(NSMutableDictionary *)element {
	_canvas.selected = element;
	_shown = element;
	[_panel show:@"select"];
	[_timeline reload];
	[self.view setNeedsLayout];
}

- (void)pick:(NSMutableDictionary *)element {
	if (_canvas.linking) [_canvas linkTo:element];
	else [self select:element];
}

- (void)startLinking:(NSMutableDictionary *)element {
	_canvas.selected = element;
	_shown = element;
	[_panel dismiss];
	_canvas.linking = element;
	[_timeline reload];
}

- (void)cancelLinking {
	_canvas.linking = nil;
}

// holding a layer on the canvas
- (void)menuFor:(NSMutableDictionary *)element at:(CGPoint)point {
	__weak __typeof__(self) weakSelf = self;
	__weak AGACanvas *canvas = _canvas;
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	void (^action)(NSString *, UIAlertActionStyle, void (^)(void)) = ^(NSString *title, UIAlertActionStyle style, void (^run)(void)) {
		[sheet addAction:[UIAlertAction actionWithTitle:title style:style handler:^(UIAlertAction *ignored) { run(); }]];
	};
	action(@"Link to…", UIAlertActionStyleDefault, ^{ [weakSelf startLinking:element]; });
	NSDictionary *parent = [_canvas parentOf:element];
	if (parent) {
		NSString *name = parent[@"name"] ?: parent[@"text"] ?: [parent[@"type"] capitalizedString];
		action([@"Unlink from " stringByAppendingString:name], UIAlertActionStyleDefault, ^{ [canvas unlink:element]; });
	}
	action(@"Edit", UIAlertActionStyleDefault, ^{ [weakSelf select:element]; });
	action(@"Delete", UIAlertActionStyleDestructive, ^{
		canvas.selected = element;
		[canvas removeSelected];
	});
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	// iPad shows it as a popover, which needs somewhere to point
	sheet.popoverPresentationController.sourceView = _canvas;
	sheet.popoverPresentationController.sourceRect = CGRectMake(point.x, point.y, 1, 1);
	[self presentViewController:sheet animated:YES completion:nil];
	[_timeline reload];
}

- (void)step:(BOOL)redo {
	_canvas.linking = nil;
	// the pen pages stay open, any other page may be showing what is about to go
	BOOL open = !_panel.hidden && ![_canvas.tool isEqual:@"pen"];
	if (open && _canvas.selected) [_panel show:@"select"];
	if (redo) [_canvas redo];
	else [_canvas undo];
	_shown = _canvas.selected;
	_count = _canvas.elements.count;
	if (open && _shown) [_panel show:@"select"];
	else if (open) [_panel dismiss];
	// loop, length and preview size may have changed
	_timeline.settings.menu = [self settingsMenu];
	_canvas.time = _canvas.time;
	[self applyZoom];
	[_timeline reload];
	[self.view setNeedsLayout];
}

- (void)showGraph {
	[_panel show:@"graph"];
	[self.view setNeedsLayout];
}

- (void)showAdd {
	_canvas.selected = nil;
	_shown = nil;
	[_panel show:@"add"];
	[self.view setNeedsLayout];
}

- (void)stepAside:(double)seconds {
	_panel.hidden = YES;
	__weak __typeof__(self) weakSelf = self;
	UIControl *cancel = [[UIControl alloc] initWithFrame:self.view.bounds];
	__weak UIControl *weakCancel = cancel;
	void (^restore)(void) = ^{
		__typeof__(self) me = weakSelf;
		if (!me || !weakCancel) return;
		[weakCancel removeFromSuperview];
		[me->_canvas clearAnimations];
		me->_panel.hidden = NO;
	};
	[cancel addAction:[UIAction actionWithHandler:^(UIAction *action) { restore(); }] forControlEvents:UIControlEventTouchUpInside];
	[self.view addSubview:cancel];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), restore);
}

- (void)keyboard:(NSNotification *)note {
	CGRect frame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
	_keyboard = MAX(0, self.view.bounds.size.height - [self.view convertRect:frame fromView:nil].origin.y);
	[self.view setNeedsLayout];
}

- (void)toggleFull {
	_full = !_full;
	[self fit];
	[self.view setNeedsLayout];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)first shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)second {
	return ![second isKindOfClass:UILongPressGestureRecognizer.class];
}

- (void)applyZoom {
	CGSize size = _stage.bounds.size;
	CGSize design = AGACanvasSize(_canvas.theme, UIScreen.mainScreen.bounds.size);
	CGFloat scale = _zoom * MIN(size.width / design.width, size.height / design.height);
	if (scale <= 0) return;
	CGFloat x = MAX(0, (design.width * scale - size.width) / 2), y = MAX(0, (design.height * scale - size.height) / 2);
	_pan = CGPointMake(MIN(x, MAX(-x, _pan.x)), MIN(y, MAX(-y, _pan.y)));
	// no reset to identity first: inside an animation that makes the elements wobble
	_canvas.bounds = (CGRect){CGPointZero, design};
	_canvas.center = CGPointMake(size.width / 2 + _pan.x, size.height / 2 + _pan.y);
	_canvas.transform = CGAffineTransformMakeScale(scale, scale);
	_canvas.handleScale = 1 / scale;
	_wallpaper.frame = _canvas.frame;
	[_canvas setNeedsDisplay];
}

// zooms around the point between the fingers, not the middle of the preview
- (void)pinched:(UIPinchGestureRecognizer *)pinch {
	CGFloat factor = pinch.scale;
	pinch.scale = 1;
	// with one finger lifted the location jumps
	if (pinch.numberOfTouches < 2) return;
	CGFloat zoom = MIN(8, MAX(1, _zoom * factor)), change = zoom / _zoom;
	CGPoint focus = [pinch locationInView:_stage];
	CGPoint middle = CGPointMake(CGRectGetMidX(_stage.bounds), CGRectGetMidY(_stage.bounds));
	_pan = CGPointMake(focus.x - (focus.x - middle.x - _pan.x) * change - middle.x, focus.y - (focus.y - middle.y - _pan.y) * change - middle.y);
	_zoom = zoom;
	[self applyZoom];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:_stage];
	[pan setTranslation:CGPointZero inView:_stage];
	if (pan.numberOfTouches < 2) return;
	_pan = CGPointMake(_pan.x + move.x, _pan.y + move.y);
	[self applyZoom];
}

- (void)fit {
	_zoom = 1;
	_pan = CGPointZero;
	[self applyZoom];
}

- (void)arrange {
	CGSize size = self.view.bounds.size;
	UIEdgeInsets safe = self.view.safeAreaInsets;
	_back.frame = CGRectMake(12, safe.top, 44, 44);
	_linkBanner.frame = CGRectMake(64, safe.top, MAX(0, size.width - 178), 44);
	CGFloat apply = 90;
	_applyButton.frame = CGRectMake(size.width - 12 - apply, safe.top, apply, 44);
	CGSize design = AGACanvasSize(_canvas.theme, UIScreen.mainScreen.bounds.size);
	CGFloat panelWidth = MIN(size.width, AGAPanelWide);
	// vertical frames get more of the screen
	CGFloat share = design.height > design.width ? 0.44 : 0.28;
	CGFloat top = safe.top + 52, height = _full ? size.height - top - safe.bottom - 52 : MAX(220, size.height * share);
	// room is kept for the tallest panel page (400) and the transport row (56), open or
	// not, so the preview stays put while moving between pages
	if (!_full) height = MIN(height, MAX(180, size.height - top - safe.bottom - panelWidth / 390 * 400 - 56));
	// while typing, the whole preview fits above the keyboard
	if (_canvas.typing && _keyboard > 0) height = MAX(120, size.height - _keyboard - top);
	_panel.alpha = _canvas.typing ? 0 : 1;
	CGFloat width = panelWidth, tall = width / 390 * _panel.pageHeight;
	// the background still reaches the bottom edge, only the controls move above the home indicator
	CGFloat inset = _keyboard > 0 ? 0 : safe.bottom;
	CGFloat panel = _panel.hidden ? 0 : tall + inset;
	// only a new height glides, not the first layout or a rotation
	BOOL glide = CGSizeEqualToSize(size, _laidSize) && (panel != _laidPanel || height != _laidStage);
	// a panel that is just opening already slides in, it takes its size at once
	BOOL opening = _laidPanel == 0;
	_laidSize = size;
	_laidPanel = panel;
	_laidStage = height;
	// bounds and center, because a frame can't be set while the opening animation transforms the panel
	void (^sizePanel)(void) = ^{
		self->_panel.bounds = CGRectMake(0, 0, width, tall + inset);
		self->_panel.center = CGPointMake(size.width / 2, size.height - self->_keyboard - (tall + inset) / 2);
		[self->_panel layoutIfNeeded];
	};
	if (opening) [UIView performWithoutAnimation:sizePanel];
	void (^place)(void) = ^{
		if (!opening) sizePanel();
		self->_stage.frame = CGRectMake(0, top, size.width, height);
		self->_timeline.frame = CGRectMake(0, top + height, size.width, MAX(0, size.height - top - height));
		self->_timeline.hidden = self->_add.hidden = self->_full;
		self->_shrink.hidden = !self->_full;
		self->_shrink.frame = CGRectMake(size.width / 2 - 80, size.height - safe.bottom - 48, 160, 44);
		self->_add.frame = CGRectMake(20, size.height - MAX(safe.bottom, 20) - 56, 56, 56);
		[self applyZoom];
		self->_timeline.covered = self->_panel.hidden ? 0 : tall + inset;
		[self->_timeline reveal];
	};
	if (glide) [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:place completion:nil];
	else place();
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	[self arrange];
}

#pragma mark - Importing

// every PSD layer becomes a picture of its own, together in one group. Not for the main thread
- (void)importPSD:(NSURL *)source {
	NSData *data = [NSData dataWithContentsOfURL:source options:NSDataReadingMappedIfSafe error:nil];
	__block CGSize canvas;
	dispatch_sync(dispatch_get_main_queue(), ^{ canvas = self->_canvas.bounds.size; });
	NSMutableArray *layers = [NSMutableArray array];
	NSUInteger skipped = 0;
	aga_psd psd;
	if (data && aga_psd_open(data.bytes, data.length, &psd) == 0) {
		CGFloat scale = MIN(canvas.width / psd.width, canvas.height / psd.height);
		CGPoint origin = CGPointMake((canvas.width - psd.width * scale) / 2, (canvas.height - psd.height * scale) / 2);
		NSDictionary *blends = @{@"mul ": @"multiplyBlendMode", @"scrn": @"screenBlendMode", @"over": @"overlayBlendMode", @"dark": @"darkenBlendMode", @"lite": @"lightenBlendMode", @"diff": @"differenceBlendMode", @"lddg": @"plusL"};
		for (int i = 0; i < psd.count; i++) {
			@autoreleasepool {
				aga_psd_layer *l = &psd.layers[i];
				// folders and adjustment layers have no pixels
				if (l->folder || l->width < 1 || l->height < 1) continue;
				// themes live in preferences, so there is a limit
				uint8_t *pixels = layers.count < 50 ? aga_psd_pixels(&psd, i) : NULL;
				if (!pixels) { skipped++; continue; }
				NSData *raw = [NSData dataWithBytesNoCopy:pixels length:(NSUInteger)l->width * l->height * 4 freeWhenDone:YES];
				CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)raw);
				CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
				CGImageRef image = CGImageCreate(l->width, l->height, 8, 32, (size_t)l->width * 4, space, (CGBitmapInfo)kCGImageAlphaLast, provider, NULL, true, kCGRenderingIntentDefault);
				if (image) {
					NSMutableDictionary *layer = [@{@"image": AGAShrink([UIImage imageWithCGImage:image]), @"alpha": @(round(l->opacity * 100))} mutableCopy];
					layer[@"name"] = [NSString stringWithUTF8String:l->name] ?: @"Layer";
					if (l->hidden) layer[@"hidden"] = @YES;
					layer[@"blend"] = blends[[NSString stringWithFormat:@"%.4s", l->blend]];
					layer[@"frame"] = [NSValue valueWithCGRect:CGRectMake(origin.x + l->left * scale, origin.y + l->top * scale, l->width * scale, l->height * scale)];
					[layers addObject:layer];
				} else skipped++;
				CGImageRelease(image);
				CGColorSpaceRelease(space);
				CGDataProviderRelease(provider);
			}
		}
		aga_psd_close(&psd);
	}
	// flattened or unsupported: the merged picture, if iOS can read it
	if (!layers.count) {
		[self addPicture:data ? [UIImage imageWithData:data] : nil media:nil kind:@"photo"];
		return;
	}
	NSString *name = source.lastPathComponent.stringByDeletingPathExtension;
	dispatch_async(dispatch_get_main_queue(), ^{
		[self->_canvas addPictures:layers group:name];
		AGALog(@"PSD: %lu layers added, %lu skipped", (unsigned long)layers.count, (unsigned long)skipped);
		if (!skipped) return;
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%lu layers skipped", (unsigned long)skipped] message:@"Only 50 layers, with raw or RLE data, can be imported." preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
		[self presentViewController:alert animated:YES completion:nil];
	});
}

- (void)request:(NSString *)what {
	_purpose = [what hasPrefix:@"fill-"] ? @"fill" : [what hasPrefix:@"audio-"] ? @"audio" : @"picture";
	if ([what hasSuffix:@"gallery"]) {
		PHPickerConfiguration *configuration = [PHPickerConfiguration new];
		configuration.filter = [_purpose isEqual:@"fill"] ? PHPickerFilter.imagesFilter : [PHPickerFilter anyFilterMatchingSubfilters:@[PHPickerFilter.imagesFilter, PHPickerFilter.videosFilter]];
		// hand over the original file, not a converted copy
		configuration.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
		PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
		picker.delegate = self;
		picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		[self presentViewController:picker animated:YES completion:nil];
	} else if ([what hasSuffix:@"files"]) {
		NSArray *types = [_purpose isEqual:@"audio"] ? @[UTTypeAudio] : [_purpose isEqual:@"fill"] ? @[UTTypeImage] : @[UTTypeImage, UTTypeMovie];
		UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
		picker.delegate = self;
		[self presentViewController:picker animated:YES completion:nil];
	} else {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Absolute path" message:nil preferredStyle:UIAlertControllerStyleAlert];
		[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
			field.placeholder = @"/var/mobile/…";
			field.autocorrectionType = UITextAutocorrectionTypeNo;
			field.autocapitalizationType = UITextAutocapitalizationTypeNone;
		}];
		__weak UIAlertController *weakAlert = alert;
		[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:@"Import" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			[self importFile:[NSURL fileURLWithPath:weakAlert.textFields.firstObject.text ?: @""]];
		}]];
		[self presentViewController:alert animated:YES completion:nil];
	}
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
	if (urls.firstObject) [self importFile:urls.firstObject];
}

// copies the file into the media folder, then treats it like a gallery pick
- (void)importFile:(NSURL *)source {
	NSFileManager *files = NSFileManager.defaultManager;
	[files createDirectoryAtPath:AGA_MEDIA_DIR withIntermediateDirectories:YES attributes:nil error:nil];
	NSString *extension = source.pathExtension.lowercaseString;
	UTType *type = [UTType typeWithFilenameExtension:extension];
	BOOL gif = [extension isEqual:@"gif"], movie = [type conformsToType:UTTypeMovie], audio = [_purpose isEqual:@"audio"];
	NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:extension.length ? extension : @"bin"];
	NSString *path = movie && !audio ? [NSTemporaryDirectory() stringByAppendingPathComponent:name] : [AGA_MEDIA_DIR stringByAppendingPathComponent:name];
	if ([extension isEqual:@"psd"] && [_purpose isEqual:@"picture"]) {
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [self importPSD:source]; });
		return;
	}
	if (![_purpose isEqual:@"fill"] && (audio || gif || movie)) {
		[files copyItemAtPath:source.path toPath:path error:nil];
		if (audio) {
			[_canvas add:@"audio" frame:CGRectMake(0, 0, 1, 1) extra:@{@"media": name, @"kind": @"audio", @"name": source.lastPathComponent}];
			_canvas.sound = YES;
		} else if (gif) {
			[self addPicture:[UIImage imageWithContentsOfFile:path] media:name kind:@"gif"];
		} else {
			[self importVideo:[NSURL fileURLWithPath:path]];
		}
		return;
	}
	[self addPicture:[UIImage imageWithContentsOfFile:source.path] media:nil kind:@"photo"];
}

// whether any pixel is really see-through, many PNGs only claim an alpha channel
static BOOL AGAHasAlpha(UIImage *image) {
	uint8_t pixels[64 * 64] = {0};
	CGContextRef context = CGBitmapContextCreate(pixels, 64, 64, 8, 64, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
	if (!context) return NO;
	CGContextDrawImage(context, CGRectMake(0, 0, 64, 64), image.CGImage);
	CGContextRelease(context);
	for (int i = 0; i < 64 * 64; i++) {
		if (pixels[i] < 250) return YES;
	}
	return NO;
}

// shrunk, because photos and posters are stored in preferences
static NSData *AGAShrink(UIImage *image) {
	BOOL alpha = AGAHasAlpha(image);
	// PNG is much bigger than JPEG, so see-through pictures are kept smaller
	CGFloat scale = MIN(1, (alpha ? 600 : 800) / MAX(image.size.width, image.size.height));
	UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
	format.scale = 1;
	format.opaque = !alpha;
	CGSize size = CGSizeMake(floor(image.size.width * scale), floor(image.size.height * scale));
	UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[image drawInRect:(CGRect){CGPointZero, size}];
	}];
	return alpha ? UIImagePNGRepresentation(small) : UIImageJPEGRepresentation(small, 0.7);
}

- (void)addPicture:(UIImage *)image media:(NSString *)media kind:(NSString *)kind {
	dispatch_async(dispatch_get_main_queue(), ^{
		if (!image) {
			AGAError(@"import failed, kind=%@", kind);
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Couldn't import that file" message:nil preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
			[self presentViewController:alert animated:YES completion:nil];
			return;
		}
		if ([self->_purpose isEqual:@"fill"]) {
			self->_canvas.selected[@"fillImage"] = AGAShrink(image);
			self->_canvas.selected[@"fill"] = @"media";
			[self->_canvas save];
			return;
		}
		NSMutableDictionary *extra = [NSMutableDictionary dictionaryWithObject:AGAShrink(image) forKey:@"image"];
		if (media) [extra addEntriesFromDictionary:@{@"media": media, @"kind": kind}];
		CGFloat width = 180, height = width * image.size.height / MAX(image.size.width, 1);
		[self->_canvas add:@"picture" frame:CGRectMake(self->_canvas.bounds.size.width / 2 - width / 2, 300, width, height) extra:extra];
		if ([kind isEqualToString:@"video"]) self->_canvas.sound = YES;
		AGALog(@"added %@ %@", kind, media);
	});
}

// at most 30 s, with sound, at the source resolution
- (void)importVideo:(NSURL *)source {
	AVURLAsset *asset = [AVURLAsset assetWithURL:source];
	AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
	AVMutableComposition *composition = [AVMutableComposition composition];
	AVMutableCompositionTrack *video = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
	CMTimeRange range = CMTimeRangeMake(kCMTimeZero, CMTimeMinimum(asset.duration, CMTimeMake(30, 1)));
	NSError *error = nil;
	if (!track || ![video insertTimeRange:range ofTrack:track atTime:kCMTimeZero error:&error]) {
		AGAError(@"cannot read video: %@", error);
		[NSFileManager.defaultManager removeItemAtURL:source error:nil];
		[self addPicture:nil media:nil kind:@"video"];
		return;
	}
	video.preferredTransform = track.preferredTransform;
	// first audio track only, a video without sound is still fine
	AVAssetTrack *sound = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
	if (sound) {
		AVMutableCompositionTrack *audio = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
		CMTimeRange part = CMTimeRangeGetIntersection(range, sound.timeRange);
		if (![audio insertTimeRange:part ofTrack:sound atTime:part.start error:&error]) {
			AGAError(@"cannot read audio: %@", error);
			[composition removeTrack:audio];
		}
	}
	// passthrough copies the streams untouched, re-encoding is only the fallback
	[self export:composition source:source preset:AVAssetExportPresetPassthrough];
}

- (void)export:(AVAsset *)composition source:(NSURL *)source preset:(NSString *)preset {
	NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mov"];
	NSURL *target = [NSURL fileURLWithPath:[AGA_MEDIA_DIR stringByAppendingPathComponent:name]];
	AVAssetExportSession *export = [AVAssetExportSession exportSessionWithAsset:composition presetName:preset];
	export.outputURL = target;
	export.outputFileType = AVFileTypeQuickTimeMovie;
	[export exportAsynchronouslyWithCompletionHandler:^{
		UIImage *poster = nil;
		if (export.status == AVAssetExportSessionStatusCompleted) {
			AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset assetWithURL:target]];
			generator.appliesPreferredTrackTransform = YES;
			CGImageRef frame = [generator copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
			if (frame) poster = [UIImage imageWithCGImage:frame];
			CGImageRelease(frame);
		} else {
			AGAError(@"video export failed, preset=%@: %@", preset, export.error);
			[NSFileManager.defaultManager removeItemAtURL:target error:nil];
			if ([preset isEqualToString:AVAssetExportPresetPassthrough]) {
				[self export:composition source:source preset:AVAssetExportPresetHighestQuality];
				return;
			}
		}
		// the composition reads from the source, so it goes only after the last try
		[NSFileManager.defaultManager removeItemAtURL:source error:nil];
		[self addPicture:poster media:name kind:@"video"];
	}];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	[picker dismissViewControllerAnimated:YES completion:nil];
	NSItemProvider *item = results.firstObject.itemProvider;
	if (!item) return;
	NSFileManager *files = NSFileManager.defaultManager;
	[files createDirectoryAtPath:AGA_MEDIA_DIR withIntermediateDirectories:YES attributes:nil error:nil];
	if ([_purpose isEqual:@"picture"] && [item hasItemConformingToTypeIdentifier:@"com.adobe.photoshop-image"]) {
		[item loadFileRepresentationForTypeIdentifier:@"com.adobe.photoshop-image" completionHandler:^(NSURL *url, NSError *error) {
			// the file is gone when this block returns, this thread does all the reading
			if (url) [self importPSD:url];
			else [self addPicture:nil media:nil kind:@"psd"];
		}];
		return;
	}
	BOOL gif = [item hasItemConformingToTypeIdentifier:@"com.compuserve.gif"];
	if (gif || [item hasItemConformingToTypeIdentifier:@"public.movie"]) {
		[item loadFileRepresentationForTypeIdentifier:gif ? @"com.compuserve.gif" : @"public.movie" completionHandler:^(NSURL *url, NSError *error) {
			// the file is gone when this block returns, so copy it now
			NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:gif ? @"gif" : @"mov"];
			NSString *path = gif ? [AGA_MEDIA_DIR stringByAppendingPathComponent:name] : [NSTemporaryDirectory() stringByAppendingPathComponent:name];
			if (!url || ![files copyItemAtPath:url.path toPath:path error:&error]) {
				AGAError(@"cannot copy media: %@", error);
				[self addPicture:nil media:nil kind:@"file"];
			} else if (gif) {
				[self addPicture:[UIImage imageWithContentsOfFile:path] media:name kind:@"gif"];
			} else {
				[self importVideo:[NSURL fileURLWithPath:path]];
			}
		}];
		return;
	}
	[item loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
		[self addPicture:(UIImage *)object media:nil kind:@"photo"];
	}];
}

- (void)applyTheme {
	[_canvas endTyping];
	[_canvas finishPath];
	[_canvas save];
	// the saved theme is what gets applied, not the one the editor opened with
	if (self.apply) self.apply([_canvas storedTheme]);
	[_applyButton setTitle:@"Applied" forState:UIControlStateNormal];
	__weak UIButton *button = _applyButton;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		[button setTitle:@"Apply" forState:UIControlStateNormal];
	});
}

- (void)close {
	[_canvas endTyping];
	[_canvas finishPath];
	[_canvas pause];
	// from the presenter, so an open property sheet goes away too
	[self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

// no Auto-Lock while editing. The old setting comes back on leaving
- (void)keepAwake:(BOOL)awake {
	if (awake == _keepingAwake) return;
	UIApplication *app = UIApplication.sharedApplication;
	if (awake) _idleWasDisabled = app.idleTimerDisabled;
	app.idleTimerDisabled = awake ? YES : _idleWasDisabled;
	_keepingAwake = awake;
}

- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];
	_canvas.sound = YES;
	[self keepAwake:YES];
}

- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	_canvas.sound = NO;
	// covered by one of the editor's own pages still counts as editing
	if (!self.presentedViewController) [self keepAwake:NO];
}

@end
