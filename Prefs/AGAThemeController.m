#import <PhotosUI/PhotosUI.h>
#import "AGAThemeController.h"
#import "AGAShared.h"
#import "AGAInspector.h"
#import "AGALog.h"
#import <AVFoundation/AVFoundation.h>

#pragma mark - Editor

@interface AGAThemeController () <PHPickerViewControllerDelegate, UIGestureRecognizerDelegate>
@end

@implementation AGAThemeController {
	AGACanvas *_canvas;
	UIView *_toolbar;
	UIButton *_done, *_fit, *_finish;
	CGFloat _zoom;
	CGPoint _pan;
	NSMutableArray<UIButton *> *_tools;
	CGPoint _toolbarOffset;
	NSDictionary *_initial;
	void (^_changed)(NSDictionary *);
}

- (instancetype)initWithTheme:(NSDictionary *)theme changed:(void (^)(NSDictionary *))changed {
	if ((self = [super init])) {
		_initial = theme;
		_changed = changed;
		self.modalPresentationStyle = UIModalPresentationFullScreen;
		self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	}
	return self;
}

- (UIButton *)button:(CGRect)frame title:(NSString *)title in:(UIView *)parent action:(SEL)action {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
	button.frame = frame;
	[button setTitle:title forState:UIControlStateNormal];
	[button setTitleColor:AGAColor(AGA_TEXT) forState:UIControlStateNormal];
	button.titleLabel.font = [UIFont systemFontOfSize:22];
	[button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
	[parent addSubview:button];
	return button;
}

- (UILabel *)label:(CGRect)frame text:(NSString *)text color:(UIColor *)color in:(UIView *)parent {
	UILabel *label = [[UILabel alloc] initWithFrame:frame];
	label.text = text;
	label.textColor = color;
	label.font = [UIFont systemFontOfSize:17];
	[parent addSubview:label];
	return label;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	_canvas = [[AGACanvas alloc] initWithFrame:(CGRect){CGPointZero, AGACanvasSize(_initial, self.view.bounds.size)} theme:_initial];
	if (_initial[@"canvas"]) {
		_canvas.layer.borderWidth = 2;
		_canvas.layer.borderColor = AGAColor(AGA_GRAY).CGColor;
	}
	_canvas.changed = _changed;
	_canvas.name = self.name;
	self.view.tintColor = AGAColor(AGA_BLUE);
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
	__weak __typeof__(self) weakSelf = self;
	_canvas.wantsText = ^(CGPoint point) { [weakSelf askTextAt:point]; };
	[self.view addSubview:_canvas];

	_done = [self button:CGRectMake(12, 0, 64, 44) title:@"Done" in:self.view action:@selector(close)];
	_done.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

	_toolbar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 332, 60)];
	_toolbar.backgroundColor = AGAColor(0x1c1c1e);
	_toolbar.layer.cornerRadius = 16;
	_toolbar.layer.shadowOpacity = 0.25;
	_toolbar.layer.shadowRadius = 12;
	_toolbar.layer.shadowOffset = CGSizeMake(0, 8);
	UIView *grip = [[UIView alloc] initWithFrame:CGRectMake(4, 8, 20, 44)];
	grip.accessibilityLabel = @"Drag to move toolbar";
	UIImageView *dots = [[UIImageView alloc] initWithImage:AGAIcon(@"grip-vertical", 20, AGAColor(0x8e8e93), 2)];
	dots.center = CGPointMake(10, 22);
	[grip addSubview:dots];
	[grip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragToolbar:)]];
	[_toolbar addSubview:grip];
	_tools = [NSMutableArray array];
	NSArray *names = @[@"move", @"picture", @"shape", @"pen", @"text", @"layers", @"sliders"];
	NSArray *labels = @[@"Move", @"Picture", @"Shape", @"Pen", @"Text", @"Layers", @"Property"];
	for (NSUInteger i = 0; i < names.count; i++) {
		UIButton *button = [self button:CGRectMake(30 + i * 50, 8, 44, 44) title:nil in:_toolbar action:@selector(pick:)];
		[button setImage:AGAIcon(names[i], 22, AGAColor(AGA_TEXT), 1.8) forState:UIControlStateNormal];
		button.accessibilityLabel = labels[i];
		button.accessibilityIdentifier = names[i];
		button.layer.cornerRadius = 9;
		[_tools addObject:button];
	}
	_tools.firstObject.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
	[self.view addSubview:_toolbar];
	_fit = [self button:CGRectZero title:@"Reset zoom" in:self.view action:@selector(fit)];
	_fit.titleLabel.font = [UIFont systemFontOfSize:15];
	_fit.hidden = YES;

	_finish = [self button:CGRectZero title:@"Finish path" in:self.view action:@selector(finishPath)];
	_finish.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
	_finish.hidden = YES;
	_canvas.pathChanged = ^(NSUInteger anchors) { [weakSelf showFinish:anchors > 0]; };
	_canvas.wantsShapeMenu = ^(NSMutableDictionary *element, CGPoint point) { [weakSelf askShapeOf:element at:point]; };
	[self buildToolMenus];
}

- (void)showFinish:(BOOL)show {
	_finish.hidden = !show;
}

- (void)finishPath {
	[_canvas finishPath];
}

static NSArray<NSArray *> *AGAShapeChoices(void) {
	return @[@[@"rect", @"Rectangle", @"rectangle-horizontal"], @[@"square", @"Square", @"square"], @[@"circle", @"Circle", @"circle"], @[@"star", @"Star", @"star"]];
}

// holding the Shape or Pen button lists its variants, a tap still just picks the tool
- (void)buildToolMenus {
	__weak __typeof__(self) weakSelf = self;
	__weak AGACanvas *canvas = _canvas;
	for (UIButton *button in _tools) {
		BOOL shape = [button.accessibilityIdentifier isEqualToString:@"shape"];
		if (!shape && ![button.accessibilityIdentifier isEqualToString:@"pen"]) continue;
		NSMutableArray *actions = [NSMutableArray array];
		__weak UIButton *weakButton = button;
		for (NSArray *choice in shape ? AGAShapeChoices() : @[@[@"pencil", @"Pencil", @"pencil"], @[@"vector", @"Vector pen", @"spline"]]) {
			UIAction *action = [UIAction actionWithTitle:choice[1] image:AGAMenuIcon(choice[2]) identifier:nil handler:^(UIAction *ignored) {
				[weakSelf choose:choice[0] shape:shape from:weakButton];
			}];
			action.state = [choice[0] isEqual:shape ? canvas.shape : canvas.pen] ? UIMenuElementStateOn : UIMenuElementStateOff;
			[actions addObject:action];
		}
		button.menu = [UIMenu menuWithTitle:shape ? @"Shape" : @"Pen" children:actions];
		button.showsMenuAsPrimaryAction = NO;
	}
}

- (void)choose:(NSString *)name shape:(BOOL)shape from:(UIButton *)button {
	NSMutableDictionary *selected = _canvas.selected;
	if (shape) {
		_canvas.shape = name;
		// a selected shape is changed in place, otherwise this is what gets drawn next
		if ([selected[@"type"] isEqual:@"shape"] && ![_canvas flag:@"locked" of:selected]) [_canvas setShape:name of:selected];
		else [self pick:button];
	} else {
		_canvas.pen = name;
		[self pick:button];
	}
	[self buildToolMenus];
}

- (void)askShapeOf:(NSMutableDictionary *)element at:(CGPoint)point {
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Change shape" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	for (NSArray *choice in AGAShapeChoices()) {
		[sheet addAction:[UIAlertAction actionWithTitle:choice[1] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			[self->_canvas setShape:choice[0] of:element];
		}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
		self->_canvas.selected = element;
		[self->_canvas removeSelected];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	sheet.popoverPresentationController.sourceView = _canvas;
	sheet.popoverPresentationController.sourceRect = (CGRect){point, {1, 1}};
	// the property or layer sheet may be open above the canvas
	[(self.presentedViewController ?: self) presentViewController:sheet animated:YES completion:nil];
}

- (void)highlight:(NSString *)name {
	for (UIButton *tool in _tools) tool.backgroundColor = [tool.accessibilityIdentifier isEqualToString:name] ? [UIColor colorWithWhite:1 alpha:0.14] : UIColor.clearColor;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)first shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)second {
	return ![second isKindOfClass:UILongPressGestureRecognizer.class];
}

- (void)applyZoom {
	CGSize size = self.view.bounds.size;
	CGSize design = AGACanvasSize(_initial, size);
	// an iPad canvas is first shrunk to fit this screen
	CGFloat scale = _zoom * MIN(size.width / design.width, size.height / design.height);
	CGFloat x = MAX(0, (design.width * scale - size.width) / 2), y = MAX(0, (design.height * scale - size.height) / 2);
	_pan = CGPointMake(MIN(x, MAX(-x, _pan.x)), MIN(y, MAX(-y, _pan.y)));
	_canvas.transform = CGAffineTransformIdentity;
	_canvas.bounds = (CGRect){CGPointZero, design};
	_canvas.center = CGPointMake(size.width / 2 + _pan.x, size.height / 2 + _pan.y);
	_canvas.transform = CGAffineTransformMakeScale(scale, scale);
	_fit.hidden = _zoom <= 1;
}

// zooms around the point between the fingers, not the middle of the screen
- (void)pinched:(UIPinchGestureRecognizer *)pinch {
	CGFloat factor = pinch.scale;
	pinch.scale = 1;
	// with one finger lifted the location jumps
	if (pinch.numberOfTouches < 2) return;
	CGFloat zoom = MIN(5, MAX(1, _zoom * factor)), change = zoom / _zoom;
	CGPoint focus = [pinch locationInView:self.view];
	CGPoint middle = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
	_pan = CGPointMake(focus.x - (focus.x - middle.x - _pan.x) * change - middle.x, focus.y - (focus.y - middle.y - _pan.y) * change - middle.y);
	_zoom = zoom;
	[self applyZoom];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self.view];
	[pan setTranslation:CGPointZero inView:self.view];
	if (pan.numberOfTouches < 2) return;
	_pan = CGPointMake(_pan.x + move.x, _pan.y + move.y);
	[self applyZoom];
}

- (void)fit {
	_zoom = 1;
	[self applyZoom];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGSize size = self.view.bounds.size;
	_done.frame = CGRectMake(12, self.view.safeAreaInsets.top, 64, 44);
	// narrower buttons on small screens, so all of them fit
	CGFloat step = MIN(50, floor((size.width - 48) / _tools.count));
	_toolbar.bounds = CGRectMake(0, 0, 32 + step * _tools.count, 60);
	[_tools enumerateObjectsUsingBlock:^(UIButton *button, NSUInteger i, BOOL *stop) {
		button.frame = CGRectMake(30 + i * step, 8, MIN(44, step), 44);
	}];
	_toolbar.center = CGPointMake(size.width / 2 + _toolbarOffset.x, size.height - 58 + _toolbarOffset.y);
	_finish.frame = CGRectMake(size.width / 2 - 60, self.view.safeAreaInsets.top, 120, 44);
	_fit.frame = CGRectMake(size.width - 112, self.view.safeAreaInsets.top, 100, 44);
	[self applyZoom];
	[_canvas setNeedsDisplay];
}

- (void)dragToolbar:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self.view];
	[pan setTranslation:CGPointZero inView:self.view];
	CGSize size = self.view.bounds.size;
	CGFloat limit = MAX(0, (size.width - _toolbar.bounds.size.width) / 2);
	_toolbarOffset.x = MIN(limit, MAX(-limit, _toolbarOffset.x + move.x));
	_toolbarOffset.y = MIN(0, MAX(130 - size.height, _toolbarOffset.y + move.y));
	[self.view setNeedsLayout];
}

- (void)pick:(UIButton *)button {
	NSString *name = button.accessibilityIdentifier;
	if ([name isEqualToString:@"sliders"] || [name isEqualToString:@"layers"]) {
		[_canvas finishPath];
		void (^show)(void) = ^{
			if ([name isEqualToString:@"layers"]) {
				__weak __typeof__(self) weakSelf = self;
				[AGALayers presentFrom:self canvas:self->_canvas picked:^{ [weakSelf highlight:@"move"]; }];
			} else {
				[AGAInspector presentFrom:self canvas:self->_canvas];
			}
		};
		if (self.presentedViewController) [self dismissViewControllerAnimated:YES completion:show];
		else show();
		return;
	}
	if ([name isEqualToString:@"picture"]) {
		PHPickerConfiguration *configuration = [PHPickerConfiguration new];
		configuration.filter = [PHPickerFilter anyFilterMatchingSubfilters:@[PHPickerFilter.imagesFilter, PHPickerFilter.videosFilter]];
		// hand over the original file, not a converted copy
		configuration.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
		PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
		picker.delegate = self;
		picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		[self presentViewController:picker animated:YES completion:nil];
		return;
	}
	[self highlight:name];
	_canvas.tool = name;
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

- (void)askTextAt:(CGPoint)point {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Add text" message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"Hello"; }];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		NSString *text = weakAlert.textFields.firstObject.text;
		if (!text.length) return;
		CGSize size = [text sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:34 weight:UIFontWeightSemibold]}];
		[self->_canvas add:@"text" frame:CGRectMake(point.x, point.y, ceil(size.width) + 2, 40.8) extra:@{@"text": text}];
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)close {
	[_canvas finishPath];
	// from the presenter, so an open property sheet goes away too
	[self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];
	_canvas.sound = YES;
}

- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	_canvas.sound = NO;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
	return UIStatusBarStyleLightContent;
}

@end
