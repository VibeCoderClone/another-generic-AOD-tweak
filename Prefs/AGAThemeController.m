#import <PhotosUI/PhotosUI.h>
#import "AGAThemeController.h"
#import "AGAShared.h"

#pragma mark - Editor

@interface AGAThemeController () <PHPickerViewControllerDelegate>
@end

@implementation AGAThemeController {
	AGACanvas *_canvas;
	UIView *_toolbar, *_panel;
	UIButton *_done;
	UILabel *_timeLabel, *_dateLabel;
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
	_canvas.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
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
	[self buildPanel];
}

- (void)buildPanel {
	_panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 312, 274)];
	_panel.backgroundColor = AGAColor(0x1c1c1e);
	_panel.layer.cornerRadius = 16;
	_panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
	_panel.hidden = YES;
	[self label:CGRectMake(20, 20, 200, 24) text:@"Property" color:AGAColor(AGA_TEXT) in:_panel].font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

	NSArray *colors = @[@AGA_ORANGE, @AGA_PINK, @AGA_GREEN, @AGA_BLUE_FILL];
	NSArray *colorNames = @[@"Orange", @"Pink", @"Green", @"Blue"];
	for (NSUInteger i = 0; i < colors.count; i++) {
		UIButton *swatch = [self button:CGRectMake(20 + i * 60, 58, 44, 44) title:nil in:_panel action:@selector(pickColor:)];
		swatch.backgroundColor = AGAColor([colors[i] unsignedIntValue]);
		swatch.layer.cornerRadius = 12;
		swatch.tag = [colors[i] integerValue];
		swatch.accessibilityLabel = colorNames[i];
	}

	for (int row = 0; row < 2; row++) {
		CGFloat y = 116 + row * 58;
		NSString *name = row ? @"Date size" : @"Time size";
		[self label:CGRectMake(20, y, 100, 44) text:name color:AGAColor(0x8e8e93) in:_panel];
		UILabel *value = [self label:CGRectMake(204, y, 32, 44) text:nil color:AGAColor(AGA_TEXT) in:_panel];
		value.textAlignment = NSTextAlignmentCenter;
		value.adjustsFontSizeToFitWidth = YES;
		if (row) _dateLabel = value; else _timeLabel = value;
		for (int side = 0; side < 2; side++) {
			UIButton *step = [self button:CGRectMake(side ? 248 : 148, y, 44, 44) title:side ? @"+" : @"−" in:_panel action:@selector(step:)];
			step.backgroundColor = AGAColor(0x2c2c2e);
			step.layer.cornerRadius = 10;
			step.tag = (side ? 1 : -1) * (row + 1);
			step.accessibilityLabel = [name stringByAppendingString:side ? @" larger" : @" smaller"];
		}
	}
	UIButton *reset = [self button:CGRectMake(20, 226, 272, 40) title:@"Reset clock, date and widgets" in:_panel action:@selector(reset)];
	reset.titleLabel.font = [UIFont systemFontOfSize:15];
	reset.backgroundColor = AGAColor(0x2c2c2e);
	reset.layer.cornerRadius = 10;
	[self refreshValues];
	[self.view addSubview:_panel];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGSize size = self.view.bounds.size;
	_done.frame = CGRectMake(12, self.view.safeAreaInsets.top, 64, 44);
	_toolbar.center = CGPointMake(size.width / 2 + _toolbarOffset.x, size.height - 58 + _toolbarOffset.y);
	_panel.center = CGPointMake(size.width / 2, size.height - 88 - 137);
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
		BOOL show = _panel.hidden;
		_panel.hidden = !show;
		if (show) {
			_panel.alpha = 0;
			_panel.transform = CGAffineTransformMakeTranslation(0, 8);
			[UIView animateWithDuration:0.25 animations:^{
				self->_panel.alpha = 1;
				self->_panel.transform = CGAffineTransformIdentity;
			}];
		}
		return;
	}
	_panel.hidden = YES;
	if ([name isEqualToString:@"picture"]) {
		PHPickerConfiguration *configuration = [PHPickerConfiguration new];
		configuration.filter = [PHPickerFilter imagesFilter];
		PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
		picker.delegate = self;
		picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		[self presentViewController:picker animated:YES completion:nil];
		return;
	}
	for (UIButton *tool in _tools) tool.backgroundColor = tool == button ? [UIColor colorWithWhite:1 alpha:0.14] : UIColor.clearColor;
	_canvas.tool = name;
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	[picker dismissViewControllerAnimated:YES completion:nil];
	[results.firstObject.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
		UIImage *image = (UIImage *)object;
		if (!image) return;
		dispatch_async(dispatch_get_main_queue(), ^{
			// shrink before storing in preferences
			CGFloat scale = MIN(1, 800 / MAX(image.size.width, image.size.height));
			UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
			format.scale = 1;
			format.opaque = YES;
			CGSize size = CGSizeMake(floor(image.size.width * scale), floor(image.size.height * scale));
			NSData *data = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] JPEGDataWithCompressionQuality:0.7 actions:^(UIGraphicsImageRendererContext *context) {
				[image drawInRect:(CGRect){CGPointZero, size}];
			}];
			CGFloat width = 180, height = width * size.height / MAX(size.width, 1);
			[self->_canvas add:@"picture" frame:CGRectMake(self.view.bounds.size.width / 2 - width / 2, 300, width, height) extra:@{@"image": data}];
		});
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

- (void)pickColor:(UIButton *)swatch {
	_canvas.theme[@"color"] = @(swatch.tag);
	[_canvas save];
}

- (void)step:(UIButton *)button {
	BOOL isDate = labs((long)button.tag) == 2;
	NSString *key = isDate ? @"date" : @"time";
	int delta = (button.tag > 0 ? 1 : -1) * (isDate ? 1 : 8);
	int low = isDate ? 12 : (AGAIsPad() ? 80 : 48);
	int high = isDate ? 24 : (AGAIsPad() ? 176 : 96);
	_canvas.theme[key] = @(MIN(high, MAX(low, [_canvas.theme[key] intValue] + delta)));
	[_canvas save];
	[self refreshValues];
}

- (void)reset {
	[_canvas reset];
}

- (void)refreshValues {
	_timeLabel.text = [_canvas.theme[@"time"] stringValue];
	_dateLabel.text = [_canvas.theme[@"date"] stringValue];
}

- (void)close {
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
	return UIStatusBarStyleLightContent;
}

@end
