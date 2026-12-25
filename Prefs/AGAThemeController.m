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
	UIButton *_done, *_fit;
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
	_canvas = [[AGACanvas alloc] initWithFrame:self.view.bounds theme:_initial];
	_canvas.changed = _changed;
	self.view.tintColor = AGAColor(AGA_BLUE);
	_zoom = 1;
	// two fingers zoom and pan, one finger keeps editing
	UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
	UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
	pan.minimumNumberOfTouches = 2;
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
	for (int i = 0; i < 3; i++) {
		UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(8, 13 + i * 7, 4, 4)];
		dot.backgroundColor = AGAColor(0x8e8e93);
		dot.layer.cornerRadius = 2;
		[grip addSubview:dot];
	}
	[grip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragToolbar:)]];
	[_toolbar addSubview:grip];
	_tools = [NSMutableArray array];
	NSArray *names = @[@"move", @"picture", @"shape", @"pen", @"text", @"sliders"];
	NSArray *labels = @[@"Move", @"Picture", @"Shape", @"Pen", @"Text", @"Property"];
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
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)first shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)second {
	return ![second isKindOfClass:UILongPressGestureRecognizer.class];
}

- (void)applyZoom {
	CGSize size = self.view.bounds.size;
	CGFloat x = size.width * (_zoom - 1) / 2, y = size.height * (_zoom - 1) / 2;
	_pan = CGPointMake(MIN(x, MAX(-x, _pan.x)), MIN(y, MAX(-y, _pan.y)));
	_canvas.transform = CGAffineTransformIdentity;
	_canvas.bounds = self.view.bounds;
	_canvas.center = CGPointMake(size.width / 2 + _pan.x, size.height / 2 + _pan.y);
	_canvas.transform = CGAffineTransformMakeScale(_zoom, _zoom);
	_fit.hidden = _zoom <= 1;
}

- (void)pinched:(UIPinchGestureRecognizer *)pinch {
	_zoom = MIN(5, MAX(1, _zoom * pinch.scale));
	pinch.scale = 1;
	[self applyZoom];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self.view];
	[pan setTranslation:CGPointZero inView:self.view];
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
	_toolbar.center = CGPointMake(size.width / 2 + _toolbarOffset.x, size.height - 58 + _toolbarOffset.y);
	_fit.frame = CGRectMake(size.width - 112, self.view.safeAreaInsets.top, 100, 44);
	[self applyZoom];
	[_canvas setNeedsDisplay];
}

- (void)dragToolbar:(UIPanGestureRecognizer *)pan {
	CGPoint move = [pan translationInView:self.view];
	[pan setTranslation:CGPointZero inView:self.view];
	CGSize size = self.view.bounds.size;
	CGFloat limit = MAX(0, (size.width - 332) / 2);
	_toolbarOffset.x = MIN(limit, MAX(-limit, _toolbarOffset.x + move.x));
	_toolbarOffset.y = MIN(0, MAX(130 - size.height, _toolbarOffset.y + move.y));
	[self.view setNeedsLayout];
}

- (void)pick:(UIButton *)button {
	NSString *name = button.accessibilityIdentifier;
	if ([name isEqualToString:@"sliders"]) {
		[AGAInspector presentFrom:self canvas:_canvas];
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
	for (UIButton *tool in _tools) tool.backgroundColor = tool == button ? [UIColor colorWithWhite:1 alpha:0.14] : UIColor.clearColor;
	_canvas.tool = name;
}

// shrunk, because photos and posters are stored in preferences
static NSData *AGAShrink(UIImage *image) {
	CGFloat scale = MIN(1, 800 / MAX(image.size.width, image.size.height));
	UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
	format.scale = 1;
	format.opaque = YES;
	CGSize size = CGSizeMake(floor(image.size.width * scale), floor(image.size.height * scale));
	return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] JPEGDataWithCompressionQuality:0.7 actions:^(UIGraphicsImageRendererContext *context) {
		[image drawInRect:(CGRect){CGPointZero, size}];
	}];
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
		[self->_canvas add:@"picture" frame:CGRectMake(self.view.bounds.size.width / 2 - width / 2, 300, width, height) extra:extra];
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
