#import "AGAHUD.h"
#import <Preferences/PSViewController.h>
#import <sys/utsname.h>
#import <AVFoundation/AVFoundation.h>
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import "AGALog.h"
#import "AGAShared.h"
#import "AGALua.h"
#import "AGAThemeList.h"
#import "AGACredits.h"

#pragma mark - Banner

#define AGA_BANNER_DIR @"/var/mobile/Documents"

// the photo or video picked in Settings, nil for the plain grey banner
static NSString *AGABannerPath(void) {
	NSString *name = AGAGet(@"banner", nil);
	if (!name.length) return nil;
	NSString *path = [AGA_BANNER_DIR stringByAppendingPathComponent:name];
	return [NSFileManager.defaultManager fileExistsAtPath:path] ? path : nil;
}

static BOOL AGAIsMovie(NSString *path) {
	return [@[@"mov", @"mp4", @"m4v"] containsObject:path.pathExtension.lowercaseString];
}

static CGFloat AGABannerHeight(void) {
	return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? 280 : 202;
}

@interface AGABannerView : UIView
- (void)reload;
- (void)pause;
// moving and resizing the media, only kept after save
- (void)dragBy:(CGPoint)move;
- (void)zoomBy:(CGFloat)factor around:(CGPoint)point;
- (void)reset;
- (void)save;
@end

@implementation AGABannerView {
	CAGradientLayer *_fade;
	UIImageView *_picture;
	AVPlayerLayer *_movie;
	AVQueuePlayer *_player;
	AVPlayerLooper *_looper;
	NSString *_shown;
	CGSize _media;
	// 1 fills the banner
	CGFloat _zoom;
	// like CSS object-position, 0 to 1 on each axis
	CGPoint _focus;
}
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = AGAColor(0x2a2a2a);
		self.isAccessibilityElement = YES;
		self.accessibilityLabel = @"Preview banner";
		self.clipsToBounds = YES;
		_picture = [UIImageView new];
		_picture.contentMode = UIViewContentModeScaleAspectFill;
		[self addSubview:_picture];
		_movie = [AVPlayerLayer new];
		_movie.videoGravity = AVLayerVideoGravityResizeAspectFill;
		[self.layer addSublayer:_movie];
		_fade = [CAGradientLayer layer];
		[self.layer addSublayer:_fade];
		// video stops when Settings goes to the background
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resume) name:UIApplicationDidBecomeActiveNotification object:nil];
	}
	return self;
}
- (void)reload {
	_zoom = [AGAGet(@"bannerZoom", @1) doubleValue];
	_focus = CGPointMake([AGAGet(@"bannerX", @0.5) doubleValue], [AGAGet(@"bannerY", @0.5) doubleValue]);
	[self setNeedsLayout];
	NSString *path = AGABannerPath();
	if (path == _shown || [path isEqual:_shown]) {
		[self resume];
		return;
	}
	_shown = path;
	[_player pause];
	_looper = nil;
	_player = nil;
	_movie.player = nil;
	_picture.image = nil;
	_media = CGSizeZero;
	if (!path) return;
	if (!AGAIsMovie(path)) {
		_picture.image = [UIImage imageWithContentsOfFile:path];
		_media = _picture.image.size;
		return;
	}
	// only the picture track, so it can never interrupt music
	AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
	AVAssetTrack *video = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
	if (!video) return;
	AVMutableComposition *silent = [AVMutableComposition composition];
	AVMutableCompositionTrack *track = [silent addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
	NSError *error = nil;
	if (![track insertTimeRange:video.timeRange ofTrack:video atTime:kCMTimeZero error:&error]) {
		AGAError(@"cannot play banner: %@", error);
		return;
	}
	track.preferredTransform = video.preferredTransform;
	// phone videos are often stored rotated
	CGSize turned = CGSizeApplyAffineTransform(video.naturalSize, video.preferredTransform);
	_media = CGSizeMake(fabs(turned.width), fabs(turned.height));
	_player = [AVQueuePlayer new];
	_player.muted = YES;
	_player.preventsDisplaySleepDuringVideoPlayback = NO;
	_looper = [AVPlayerLooper playerLooperWithPlayer:_player templateItem:[AVPlayerItem playerItemWithAsset:silent]];
	_movie.player = _player;
	[_player play];
}
- (CGRect)mediaRect {
	CGSize box = self.bounds.size;
	if (_media.width <= 0 || _media.height <= 0) return self.bounds;
	CGFloat scale = MAX(box.width / _media.width, box.height / _media.height) * _zoom;
	CGSize size = CGSizeMake(_media.width * scale, _media.height * scale);
	return CGRectMake((box.width - size.width) * _focus.x, (box.height - size.height) * _focus.y, size.width, size.height);
}
// puts the media's top left corner as close to origin as it may go: no gaps while
// it is bigger than the banner, fully inside while it is smaller
- (void)place:(CGPoint)origin {
	CGRect media = [self mediaRect];
	CGFloat x = self.bounds.size.width - media.size.width, y = self.bounds.size.height - media.size.height;
	_focus.x = fabs(x) < 0.5 ? 0.5 : MIN(MAX(origin.x, MIN(0, x)), MAX(0, x)) / x;
	_focus.y = fabs(y) < 0.5 ? 0.5 : MIN(MAX(origin.y, MIN(0, y)), MAX(0, y)) / y;
	[self setNeedsLayout];
	[self layoutIfNeeded];
}
- (void)dragBy:(CGPoint)move {
	CGPoint origin = [self mediaRect].origin;
	[self place:CGPointMake(origin.x + move.x, origin.y + move.y)];
}
- (void)zoomBy:(CGFloat)factor around:(CGPoint)point {
	if (_media.width <= 0 || _media.height <= 0 || CGRectIsEmpty(self.bounds)) return;
	CGPoint origin = [self mediaRect].origin;
	CGFloat wide = self.bounds.size.width / _media.width, tall = self.bounds.size.height / _media.height;
	// smallest shows the whole picture
	CGFloat zoom = MIN(MAX(_zoom * factor, MIN(wide, tall) / MAX(wide, tall)), 5);
	CGFloat grow = zoom / _zoom;
	_zoom = zoom;
	// what is under the fingers stays there
	[self place:CGPointMake(point.x - (point.x - origin.x) * grow, point.y - (point.y - origin.y) * grow)];
}
- (void)reset {
	_zoom = 1;
	_focus = CGPointMake(0.5, 0.5);
	[self setNeedsLayout];
}
- (void)save {
	AGASet(@"bannerZoom", @(_zoom));
	AGASet(@"bannerX", @(_focus.x));
	AGASet(@"bannerY", @(_focus.y));
}
- (void)pause {
	[_player pause];
}
- (void)resume {
	if (self.window) [_player play];
}
- (void)didMoveToWindow {
	[super didMoveToWindow];
	[self resume];
}
- (void)layoutSubviews {
	[super layoutSubviews];
	CGRect media = [self mediaRect];
	// layers animate a new frame by default, which lags behind the fingers
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	_picture.frame = media;
	_movie.frame = media;
	[CATransaction commit];
	UIColor *page = [UIColor.systemGroupedBackgroundColor resolvedColorWithTraitCollection:self.traitCollection];
	_fade.colors = @[(id)[page colorWithAlphaComponent:0].CGColor, (id)page.CGColor];
	_fade.frame = CGRectMake(0, self.bounds.size.height * 0.55, self.bounds.size.width, self.bounds.size.height * 0.45);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
	[super traitCollectionDidChange:previous];
	[self setNeedsLayout];
}
@end

#pragma mark - Banner editor

@interface AGABannerEditor : AGAPage <UIGestureRecognizerDelegate>
// as wide as the page that opened it, so the preview matches
@property (nonatomic) CGFloat bannerWidth;
// a new picture has to be placed, so there is no Cancel
@property (nonatomic) BOOL required;
@end

@implementation AGABannerEditor {
	AGABannerView *_banner;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Move and resize";
	if (!self.required) self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
	_banner = [AGABannerView new];
	[_banner reload];
	UILabel *hint = [UILabel new];
	hint.text = @"Drag to move, pinch to resize";
	hint.font = [UIFont systemFontOfSize:13];
	hint.textColor = UIColor.secondaryLabelColor;
	UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
	[reset setTitle:@"Reset" forState:UIControlStateNormal];
	[reset addTarget:_banner action:@selector(reset) forControlEvents:UIControlEventTouchUpInside];
	for (UIView *view in @[_banner, hint, reset]) {
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[self.view addSubview:view];
	}
	[NSLayoutConstraint activateConstraints:@[
		[_banner.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
		[_banner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
		[_banner.widthAnchor constraintEqualToConstant:self.bannerWidth],
		[_banner.heightAnchor constraintEqualToConstant:AGABannerHeight()],
		[hint.topAnchor constraintEqualToAnchor:_banner.bottomAnchor constant:12],
		[hint.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
		[reset.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:12],
		[reset.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
	]];
	// on the whole page, the banner alone is a small target for two fingers
	UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
	UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
	for (UIGestureRecognizer *gesture in @[pan, pinch]) {
		gesture.delegate = self;
		[self.view addGestureRecognizer:gesture];
	}
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
	return YES;
}
- (void)dragged:(UIPanGestureRecognizer *)pan {
	[_banner dragBy:[pan translationInView:self.view]];
	[pan setTranslation:CGPointZero inView:self.view];
}
- (void)pinched:(UIPinchGestureRecognizer *)pinch {
	if (pinch.numberOfTouches < 2) return;
	[_banner zoomBy:pinch.scale around:[pinch locationInView:_banner]];
	pinch.scale = 1;
}
- (void)close {
	[self dismissViewControllerAnimated:YES completion:nil];
}
- (void)done {
	[_banner save];
	[self close];
}
@end

#pragma mark - Row icon

#define AGA_ROW_ICON 24
#define AGA_ROW_GAP 12

// a bare glyph, coloured by the tintColor of the image view showing it
static UIImage *AGARowIcon(NSString *name) {
	return [AGAIcon(name, AGA_ROW_ICON, UIColor.blackColor, 1.8) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - Icon cell

// the built-in cell, with the title closer to its icon
@interface AGACell : UITableViewCell
@end
@implementation AGACell
- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat left = CGRectGetMaxX(self.imageView.frame) + AGA_ROW_GAP;
	for (UILabel *label in @[self.textLabel ?: (UILabel *)[UILabel new], self.detailTextLabel ?: (UILabel *)[UILabel new]]) {
		CGRect frame = label.frame;
		CGFloat move = frame.origin.x - left;
		// only ever moves towards the icon, so right to left layouts stay as they are
		if (!self.imageView.image || move <= 0 || CGRectIsEmpty(frame) || self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) continue;
		frame.origin.x = left;
		frame.size.width += move;
		label.frame = frame;
	}
	if (self.imageView.image) self.separatorInset = UIEdgeInsetsMake(0, self.contentView.directionalLayoutMargins.leading + AGA_ROW_ICON + AGA_ROW_GAP, 0, 0);
}
@end

#pragma mark - Slider cell

@interface AGASliderCell : UITableViewCell
@end

@implementation AGASliderCell {
	UILabel *_value;
	NSString *_key, *_format;
	UIImageView *_icon;
	NSLayoutConstraint *_gap;
}
- (instancetype)initWithIcon:(UIImage *)icon title:(NSString *)title subtitle:(NSString *)subtitle key:(NSString *)key format:(NSString *)format min:(float)min max:(float)max fallback:(int)fallback {
	if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) {
		_key = key;
		_format = format;
		self.selectionStyle = UITableViewCellSelectionStyleNone;

		UILabel *name = [UILabel new];
		name.text = title;
		name.font = [UIFont systemFontOfSize:17];
		UIStackView *names = [[UIStackView alloc] initWithArrangedSubviews:@[name]];
		names.axis = UILayoutConstraintAxisVertical;
		if (subtitle) {
			UILabel *detail = [UILabel new];
			detail.text = subtitle;
			detail.font = [UIFont systemFontOfSize:13];
			detail.textColor = UIColor.secondaryLabelColor;
			detail.numberOfLines = 0;
			[names addArrangedSubview:detail];
		}
		_value = [UILabel new];
		_value.font = [UIFont systemFontOfSize:17];
		_value.textColor = UIColor.secondaryLabelColor;
		_value.textAlignment = NSTextAlignmentRight;

		UISlider *slider = [UISlider new];
		slider.minimumValue = min;
		slider.maximumValue = max;
		slider.value = [AGAGet(key, @(fallback)) intValue];
		slider.accessibilityLabel = title;
		slider.minimumTrackTintColor = AGAColor(AGA_CLOCK);
		[slider addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
		[slider addTarget:self action:@selector(save:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
		_value.text = [NSString stringWithFormat:_format, (int)slider.value];

		UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[names, _value]];
		top.alignment = UIStackViewAlignmentCenter;
		UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[top, slider]];
		all.axis = UILayoutConstraintAxisVertical;
		all.spacing = 4;
		all.translatesAutoresizingMaskIntoConstraints = NO;
		[self.contentView addSubview:all];
		_icon = [[UIImageView alloc] initWithImage:icon];
		_icon.tintColor = UIColor.labelColor;
		_icon.translatesAutoresizingMaskIntoConstraints = NO;
		[self.contentView addSubview:_icon];
		_gap = [all.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:AGA_ROW_GAP];
		UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
		[NSLayoutConstraint activateConstraints:@[
			[_icon.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
			[_icon.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
			_gap,
			// fixed size, or the stack view's layout can stretch the glyph
			[_icon.widthAnchor constraintEqualToConstant:AGA_ROW_ICON],
			[_icon.heightAnchor constraintEqualToConstant:AGA_ROW_ICON],
			[all.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
			[all.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:8],
			[all.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
		]];
	}
	return self;
}
// line the text and separator up with the rows that use the built-in image view
- (void)layoutSubviews {
	CGFloat margin = self.contentView.directionalLayoutMargins.leading;
	_gap.constant = AGA_ROW_GAP;
	self.separatorInset = UIEdgeInsetsMake(0, margin + AGA_ROW_GAP + AGA_ROW_ICON, 0, 0);
	[super layoutSubviews];
}
- (void)changed:(UISlider *)slider {
	_value.text = [NSString stringWithFormat:_format, (int)lroundf(slider.value)];
	if (!slider.isTracking) [self save:slider];
}
- (void)save:(UISlider *)slider {
	if (!slider.isTracking) [slider setValue:roundf(slider.value) animated:YES];
	AGASet(_key, @(lroundf(slider.value)));
}
@end

#pragma mark - Settings page

@interface AGASettingsController : AGAPage <UITableViewDataSource, UITableViewDelegate, PHPickerViewControllerDelegate>
@end

@implementation AGASettingsController {
	UITableView *_table;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = AGA_TITLE;
	_table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
	_table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	_table.dataSource = self;
	_table.delegate = self;
	[self.view addSubview:_table];
}
// every section as its header and rows, move a row by moving its name
- (NSArray<NSArray *> *)sections {
	return @[
		@[@"", @[@"enabled"]],
		@[@"Appearance", @[@"banner", @"fadeToAOD", @"dim", @"antiBurnIn", @"hideAssistiveTouch"]],
		@[@"Timing", @[@"returnAfter", @"turnOffAfter", @"quietHours", @"quietStart", @"quietEnd"]],
		@[@"Power saving", @[@"lowerHz", @"lowerFps", @"lowPower", @"disableFaceID", @"pocketDetection", @"batteryCutoff"]],
		@[@"Experimental", @[@"scripting", @"luaTest"]],
		@[@"Get help", @[@"logging", @"viewLog", @"shareLog", @"sysinfo", @"wipeLog", @"cpuProfiler"]],
	];
}
- (NSString *)rowAt:(NSIndexPath *)path {
	return [self sections][path.section][1][path.row];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
	return [self sections].count;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return [[self sections][section][1] count];
}
- (NSString *)headerForSection:(NSInteger)section {
	return [self sections][section][0];
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
	return section == 0 ? nil : [self headerForSection:section];
}
- (void)tableView:(UITableView *)table willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
	// keep sentence case, as designed
	UILabel *label = ((UITableViewHeaderFooterView *)view).textLabel;
	label.text = [self headerForSection:section];
	label.font = [UIFont systemFontOfSize:13];
}
- (UITableViewCell *)switchCell:(NSString *)title icon:(UIImage *)icon subtitle:(NSString *)subtitle key:(NSString *)key fallback:(BOOL)fallback {
	UITableViewCell *cell = [[AGACell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	cell.imageView.image = icon;
	cell.imageView.tintColor = UIColor.labelColor;
	cell.textLabel.text = title;
	cell.textLabel.numberOfLines = 0;
	cell.detailTextLabel.text = subtitle;
	cell.detailTextLabel.numberOfLines = 0;
	cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
	cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
	UISwitch *toggle = [UISwitch new];
	toggle.on = [AGAGet(key, @(fallback)) boolValue];
	toggle.accessibilityLabel = title;
	toggle.accessibilityIdentifier = key;
	toggle.onTintColor = AGAColor(0x8e8e93);
	[toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
	cell.accessoryView = toggle;
	return cell;
}
- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];
	[self showProfiler];
}
- (void)toggled:(UISwitch *)toggle {
	AGASet(toggle.accessibilityIdentifier, @(toggle.on));
	if ([toggle.accessibilityIdentifier isEqual:@"cpuProfiler"]) [self showProfiler];
}
// on the window, so it stays over the editor too
- (void)showProfiler {
	UIWindow *window = self.view.window;
	UIView *shown = [window viewWithTag:AGA_HUD_TAG];
	if (![AGAGet(@"cpuProfiler", @NO) boolValue]) [shown removeFromSuperview];
	else if (!shown) [window addSubview:[[AGAHUD alloc] initWithFrame:CGRectMake(8, window.safeAreaInsets.top + 48, 0, 0)]];
}
// a boxed time on the right, tapping it opens the hour and minute wheels.
// The hour is stored under key (as before), the minutes under key + "Minute"
- (UITableViewCell *)timeCell:(NSString *)title icon:(UIImage *)icon key:(NSString *)key fallback:(int)hour {
	UITableViewCell *cell = [[AGACell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	cell.imageView.image = icon;
	cell.imageView.tintColor = UIColor.labelColor;
	cell.textLabel.text = title;
	UIDatePicker *picker = [UIDatePicker new];
	picker.datePickerMode = UIDatePickerModeTime;
	picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
	// a plain clock time, so keep time zones and daylight saving out of it
	picker.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
	NSInteger minutes = [AGAGet(key, @(hour)) integerValue] * 60 + [AGAGet([key stringByAppendingString:@"Minute"], @0) integerValue];
	picker.date = [NSDate dateWithTimeIntervalSince1970:minutes * 60];
	picker.accessibilityLabel = title;
	picker.accessibilityIdentifier = key;
	[picker addTarget:self action:@selector(timeChanged:) forControlEvents:UIControlEventValueChanged];
	// an accessory view sized with sizeToFit leaves the time box well short of the right edge,
	// so pin it to the edge and align the box inside the picker to that side too
	picker.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
	picker.translatesAutoresizingMaskIntoConstraints = NO;
	[cell.contentView addSubview:picker];
	[NSLayoutConstraint activateConstraints:@[
		[picker.trailingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.trailingAnchor],
		[picker.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
	]];
	return cell;
}
- (void)timeChanged:(UIDatePicker *)picker {
	long total = (long)floor(picker.date.timeIntervalSince1970 / 60);
	long minutes = ((total % 1440) + 1440) % 1440;
	NSString *key = picker.accessibilityIdentifier;
	AGASet(key, @(minutes / 60));
	AGASet([key stringByAppendingString:@"Minute"], @(minutes % 60));
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	NSString *row = [self rowAt:path];
	if ([row isEqual:@"banner"]) return [self bannerCell];
	if ([row isEqual:@"lowerHz"]) {
		// a 60 Hz panel can't slow down, there this only limits how often it is redrawn
		BOOL proMotion = UIScreen.mainScreen.maximumFramesPerSecond > 60;
		return [[AGASliderCell alloc] initWithIcon:AGARowIcon(@"activity") title:@"Lower Hz" subtitle:proMotion ? @"Cap on AOD, screen minimum applies" : @"Redraw cap, panel stays 60 Hz, 60 is off" key:@"lowerHz" format:@"%d Hz" min:1 max:proMotion ? 120 : 60 fallback:proMotion ? 1 : 60];
	}
	if ([row isEqual:@"enabled"]) return [self switchCell:@"Enabled" icon:AGARowIcon(@"power") subtitle:nil key:@"enabled" fallback:YES];
	if ([row isEqual:@"fadeToAOD"]) return [self switchCell:@"Fade into AOD" icon:AGARowIcon(@"moon") subtitle:@"Lock screen clock and widgets fade out" key:@"fadeToAOD" fallback:YES];
	if ([row isEqual:@"dim"]) return [[AGASliderCell alloc] initWithIcon:AGARowIcon(@"sun-dim") title:@"Dim screen" subtitle:nil key:@"dim" format:@"%d%%" min:0 max:100 fallback:20];
	if ([row isEqual:@"antiBurnIn"]) return [self switchCell:@"Anti Burn-in™" icon:AGARowIcon(@"shield") subtitle:nil key:@"antiBurnIn" fallback:NO];
	if ([row isEqual:@"hideAssistiveTouch"]) return [self switchCell:@"Hide AssistiveTouch" icon:AGARowIcon(@"circle-dot") subtitle:@"When on AOD" key:@"hideAssistiveTouch" fallback:YES];
	if ([row isEqual:@"returnAfter"]) return [[AGASliderCell alloc] initWithIcon:AGARowIcon(@"moon") title:@"Return to AOD after" subtitle:@"Idle time on the lock screen" key:@"returnAfter" format:@"%d s" min:5 max:300 fallback:10];
	if ([row isEqual:@"turnOffAfter"]) return [[AGASliderCell alloc] initWithIcon:AGARowIcon(@"power") title:@"Turn off AOD after" subtitle:@"Screen off after this long, 0 is never" key:@"turnOffAfter" format:@"%d min" min:0 max:180 fallback:0];
	if ([row isEqual:@"quietHours"]) return [self switchCell:@"Quiet hours" icon:AGARowIcon(@"moon") subtitle:@"No AOD during these hours" key:@"quietHours" fallback:NO];
	if ([row isEqual:@"quietStart"]) return [self timeCell:@"Quiet from" icon:AGARowIcon(@"sunset") key:@"quietStart" fallback:23];
	if ([row isEqual:@"quietEnd"]) return [self timeCell:@"Quiet until" icon:AGARowIcon(@"sunrise") key:@"quietEnd" fallback:7];
	if ([row isEqual:@"lowerFps"]) return [[AGASliderCell alloc] initWithIcon:AGARowIcon(@"film") title:@"Lower FPS" subtitle:@"Redraw limit on AOD, 60 is off" key:@"lowerFps" format:@"%d fps" min:1 max:60 fallback:60];
	if ([row isEqual:@"lowPower"]) return [self switchCell:@"Turn on Low Power Mode" icon:AGARowIcon(@"zap") subtitle:@"When on AOD" key:@"lowPower" fallback:NO];
	if ([row isEqual:@"disableFaceID"]) return [self switchCell:@"Stop Face ID scanning" icon:AGARowIcon(@"scan-face") subtitle:@"When on AOD" key:@"disableFaceID" fallback:NO];
	if ([row isEqual:@"pocketDetection"]) return [self switchCell:@"Pocket detection" icon:AGARowIcon(@"smartphone") subtitle:@"Screen off when covered or face down" key:@"pocketDetection" fallback:NO];
	if ([row isEqual:@"batteryCutoff"]) return [[AGASliderCell alloc] initWithIcon:AGARowIcon(@"battery-low") title:@"Low battery cutoff" subtitle:@"No AOD below this level, 0 is off" key:@"batteryCutoff" format:@"%d%%" min:0 max:100 fallback:0];
	if ([row isEqual:@"scripting"]) return [self switchCell:@"Scripting (Lua)" icon:AGARowIcon(@"code") subtitle:@"Run theme scripts from Property" key:@"scripting" fallback:NO];
	if ([row isEqual:@"logging"]) return [self switchCell:@"Enable Logging" icon:AGARowIcon(@"scroll-text") subtitle:@"Verbose, for bug reports" key:@"logging" fallback:NO];
	if ([row isEqual:@"cpuProfiler"]) return [self switchCell:@"CPU profiler" icon:AGARowIcon(@"cpu") subtitle:@"CPU and memory overlay, also on AOD" key:@"cpuProfiler" fallback:NO];
	// what is left are the rows that do something when tapped
	NSDictionary *actions = @{@"luaTest": @[@"Run Lua quick test", @"activity"], @"viewLog": @[@"View verbose log", @"file-text"], @"shareLog": @[@"Dump log", @"share"], @"sysinfo": @[@"Dump sysinfo", @"cpu"], @"wipeLog": @[@"Wipe log", @"trash-2"]};
	UITableViewCell *cell = [[AGACell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.textLabel.text = actions[row][0];
	cell.textLabel.textColor = UIColor.labelColor;
	cell.imageView.image = AGARowIcon(actions[row][1]);
	cell.imageView.tintColor = UIColor.labelColor;
	cell.accessibilityTraits = UIAccessibilityTraitButton;
	return cell;
}
- (BOOL)tableView:(UITableView *)table shouldHighlightRowAtIndexPath:(NSIndexPath *)path {
	return [@[@"banner", @"luaTest", @"viewLog", @"shareLog", @"sysinfo", @"wipeLog"] containsObject:[self rowAt:path]];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	if (![self tableView:table shouldHighlightRowAtIndexPath:path]) return;
	NSString *row = [self rowAt:path];
	if ([row isEqual:@"banner"]) {
		[self chooseBanner:[table cellForRowAtIndexPath:path]];
		return;
	}
	if ([row isEqual:@"luaTest"]) {
		[self runLuaTest];
		return;
	}
	if ([row isEqual:@"wipeLog"]) {
		[self confirmWipeLog];
		return;
	}
	UIView *source = [table cellForRowAtIndexPath:path];
	if ([row isEqual:@"sysinfo"]) {
		struct utsname system;
		uname(&system);
		NSString *info = [NSString stringWithFormat:@"Device: %s\niOS: %@\nTweak: %@\nEnabled: %@\nLower Hz: %@\nLow Power Mode: %@\nAnti Burn-in: %@\nDim: %@%%\nScreen max: %ld Hz\nLower FPS: %@\nStop Face ID: %@\nHide AssistiveTouch: %@\nPocket detection: %@\nBattery cutoff: %@%%\nQuiet hours: %@ (%02d:%02d to %02d:%02d)\nTurn off AOD after: %@ min\n",
			system.machine, NSProcessInfo.processInfo.operatingSystemVersionString,
			[[NSBundle bundleForClass:self.class] objectForInfoDictionaryKey:@"CFBundleShortVersionString"], AGAGet(@"enabled", @YES), AGAGet(@"lowerHz", UIScreen.mainScreen.maximumFramesPerSecond > 60 ? @1 : @60),
			AGAGet(@"lowPower", @NO), AGAGet(@"antiBurnIn", @NO), AGAGet(@"dim", @20), (long)UIScreen.mainScreen.maximumFramesPerSecond,
			AGAGet(@"lowerFps", @60), AGAGet(@"disableFaceID", @NO), AGAGet(@"hideAssistiveTouch", @YES),
			AGAGet(@"pocketDetection", @NO), AGAGet(@"batteryCutoff", @0), AGAGet(@"quietHours", @NO),
			[AGAGet(@"quietStart", @23) intValue], [AGAGet(@"quietStartMinute", @0) intValue], [AGAGet(@"quietEnd", @7) intValue], [AGAGet(@"quietEndMinute", @0) intValue], AGAGet(@"turnOffAfter", @0)];
		NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:@"agaodt_sysinfo.txt"];
		[info writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
		[self share:file from:source];
		return;
	}
	NSString *log = [NSString stringWithContentsOfFile:AGA_LOG_PATH encoding:NSUTF8StringEncoding error:nil];
	if (!log.length) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"No log to show" message:@"Turn on Enable Logging, reproduce the problem, then try again." preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
		alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		alert.view.tintColor = AGAColor(AGA_TEXT);
		[self presentViewController:alert animated:YES completion:nil];
	} else if ([row isEqual:@"shareLog"]) {
		[self share:AGA_LOG_PATH from:source];
	} else {
		AGAPage *viewer = [AGAPage new];
		viewer.title = @"Log";
		UITextView *text = [UITextView new];
		text.editable = NO;
		text.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
		text.text = log;
		viewer.view = text;
		[self.navigationController pushViewController:viewer animated:YES];
	}
}
- (UITableViewCell *)bannerCell {
	UITableViewCell *cell = [[AGACell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
	NSString *path = AGABannerPath();
	cell.textLabel.text = @"Banner";
	cell.detailTextLabel.text = !path ? @"Default, tap to pick a photo or video" : AGAIsMovie(path) ? @"Your video, tap to move or change" : @"Your photo, tap to move or change";
	cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
	cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
	cell.imageView.image = AGARowIcon(@"image");
	cell.imageView.tintColor = UIColor.labelColor;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.accessibilityTraits = UIAccessibilityTraitButton;
	return cell;
}
- (void)chooseBanner:(UIView *)source {
	if (!AGABannerPath()) {
		[self pickBanner];
		return;
	}
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Move and resize" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		[self editBanner:NO];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Choose photo or video" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		[self pickBanner];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Use default" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
		[self saveBanner:nil];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	sheet.view.tintColor = AGAColor(AGA_TEXT);
	sheet.popoverPresentationController.sourceView = source;
	sheet.popoverPresentationController.sourceRect = source.bounds;
	[self presentViewController:sheet animated:YES completion:nil];
}
- (void)editBanner:(BOOL)required {
	AGABannerEditor *editor = [AGABannerEditor new];
	editor.required = required;
	editor.bannerWidth = self.view.bounds.size.width;
	// full screen, so no swipe to go back or to dismiss fights the dragging
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:editor];
	navigation.modalPresentationStyle = UIModalPresentationFullScreen;
	navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:navigation animated:YES completion:nil];
}
- (void)pickBanner {
	PHPickerConfiguration *configuration = [PHPickerConfiguration new];
	configuration.filter = [PHPickerFilter anyFilterMatchingSubfilters:@[PHPickerFilter.imagesFilter, PHPickerFilter.videosFilter]];
	PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
	picker.delegate = self;
	picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	NSItemProvider *item = results.firstObject.itemProvider;
	// the picker has to be gone before the editor can open, so wait for it
	[picker dismissViewControllerAnimated:YES completion:^{
		if (item) [self importBanner:item];
	}];
}
- (void)importBanner:(NSItemProvider *)item {
	BOOL movie = [item hasItemConformingToTypeIdentifier:@"public.movie"];
	[item loadFileRepresentationForTypeIdentifier:movie ? @"public.movie" : @"public.image" completionHandler:^(NSURL *url, NSError *error) {
		// the file is gone once this block returns, so copy it here
		NSString *name = nil;
		NSError *failed = error;
		if (url) {
			NSString *extension = url.pathExtension.length ? url.pathExtension : movie ? @"mov" : @"jpg";
			NSString *wanted = [NSString stringWithFormat:@"agaodt_banner_%@.%@", NSUUID.UUID.UUIDString, extension];
			NSURL *target = [NSURL fileURLWithPath:[AGA_BANNER_DIR stringByAppendingPathComponent:wanted]];
			if ([NSFileManager.defaultManager copyItemAtURL:url toURL:target error:&failed]) name = wanted;
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			if (name) {
				[self saveBanner:name];
				// not if the page was left while a big video was still loading
				if (self.view.window) [self editBanner:YES];
				return;
			}
			AGAError(@"cannot save banner: %@", failed);
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Couldn't set banner" message:failed.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
			[self presentViewController:alert animated:YES completion:nil];
		});
	}];
}
// nil goes back to the default, the old file is removed either way
- (void)saveBanner:(NSString *)name {
	NSString *old = AGABannerPath();
	AGASet(@"banner", name);
	// a new picture starts centred
	for (NSString *key in @[@"bannerZoom", @"bannerX", @"bannerY"]) AGASet(key, nil);
	if (old) [NSFileManager.defaultManager removeItemAtPath:old error:nil];
	[_table reloadData];
}
// built in scripts only, so it runs even with Scripting off
- (void)runLuaTest {
	char *report = AGALuaSelfTest();
	NSString *result = report ? @(report) : nil;
	free(report);
	AGALog(@"lua quick test:\n%@", result);
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Lua quick test" message:result ?: @"The test could not run." preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	alert.view.tintColor = AGAColor(AGA_TEXT);
	[self presentViewController:alert animated:YES completion:nil];
}
- (void)confirmWipeLog {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Wipe log?" message:@"This deletes the verbose log, including the older rotated copy." preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Wipe" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		// a file that isn't there is already wiped
		for (NSString *file in @[AGA_LOG_PATH, [AGA_LOG_PATH stringByAppendingString:@".old"]]) {
			NSError *error = nil;
			if (![NSFileManager.defaultManager removeItemAtPath:file error:&error] && error.code != NSFileNoSuchFileError) AGAError(@"could not wipe %@: %@", file, error.localizedDescription);
		}
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	alert.view.tintColor = AGAColor(AGA_TEXT);
	[self presentViewController:alert animated:YES completion:nil];
}
- (void)share:(NSString *)file from:(UIView *)source {
	UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:file]] applicationActivities:nil];
	share.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	share.popoverPresentationController.sourceView = source;
	share.popoverPresentationController.sourceRect = source.bounds;
	[self presentViewController:share animated:YES completion:nil];
}
@end

#pragma mark - Main page

@interface AGARootController : AGAPage <UITableViewDataSource, UITableViewDelegate>
@end

@implementation AGARootController {
	UITableView *_table;
	UIView *_footer;
	UIStackView *_credits;
	AGABannerView *_banner;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = AGA_TITLE;
	_table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
	_table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	_table.dataSource = self;
	_table.delegate = self;
	[self.view addSubview:_table];

	CGFloat height = AGABannerHeight();
	UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, height + 8)];
	_banner = [[AGABannerView alloc] initWithFrame:CGRectMake(0, 8, header.bounds.size.width, height)];
	_banner.autoresizingMask = UIViewAutoresizingFlexibleWidth;
	[header addSubview:_banner];
	_table.tableHeaderView = header;

	UILabel *notice = [self footerLabel:@"(AI) Please notice that AI is heavily used while development this tweak, so if you are not comfortable with it. Im sowwy"];
	notice.numberOfLines = 0;
	notice.textAlignment = NSTextAlignmentCenter;
	[notice.widthAnchor constraintLessThanOrEqualToConstant:292].active = YES;
	_credits = [[UIStackView alloc] initWithArrangedSubviews:@[
		[self credit:@"Developed by " AGA_DEVELOPER icon:@"code"],
		[self credit:@"Designed by " AGA_DESIGNER icon:@"brush"],
		notice,
	]];
	_credits.axis = UILayoutConstraintAxisVertical;
	_credits.alignment = UIStackViewAlignmentCenter;
	_credits.spacing = 10;
	_credits.translatesAutoresizingMaskIntoConstraints = NO;
	_footer = [UIView new];
	[_footer addSubview:_credits];
	[NSLayoutConstraint activateConstraints:@[
		[_credits.centerXAnchor constraintEqualToAnchor:_footer.centerXAnchor],
		[_credits.widthAnchor constraintLessThanOrEqualToAnchor:_footer.widthAnchor constant:-32],
		[_credits.bottomAnchor constraintEqualToAnchor:_footer.bottomAnchor constant:-18],
	]];
}
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	self.navigationItem.backButtonTitle = nil;
	[_banner reload];
}
- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	[_banner pause];
}
- (UILabel *)footerLabel:(NSString *)text {
	UILabel *label = [UILabel new];
	label.text = text;
	label.font = [UIFont systemFontOfSize:13];
	label.textColor = UIColor.secondaryLabelColor;
	return label;
}
- (UIView *)credit:(NSString *)text icon:(NSString *)icon {
	UIImageView *image = [[UIImageView alloc] initWithImage:[AGAIcon(icon, 14, UIColor.blackColor, 2) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
	image.tintColor = UIColor.secondaryLabelColor;
	UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[image, [self footerLabel:text]]];
	row.alignment = UIStackViewAlignmentCenter;
	row.spacing = 6;
	return row;
}
// Pins the credits to the bottom of the screen, or lets them scroll if there is no room
- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	[_table layoutIfNeeded];
	CGFloat width = _table.bounds.size.width;
	CGFloat needed = [_credits systemLayoutSizeFittingSize:CGSizeMake(MIN(width - 32, 292), 0)].height + 36;
	CGFloat above = CGRectGetMaxY([_table rectForSection:1]);
	CGFloat visible = _table.bounds.size.height - _table.adjustedContentInset.top - _table.adjustedContentInset.bottom;
	CGRect frame = CGRectMake(0, 0, width, MAX(needed, visible - above));
	if (!CGSizeEqualToSize(frame.size, _footer.frame.size) || !_table.tableFooterView) {
		_footer.frame = frame;
		_table.tableFooterView = _footer;
	}
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
	return 2;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return 2;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
	return section ? nil : @"Customize";
}
- (void)tableView:(UITableView *)table willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
	// keep sentence case
	UILabel *label = ((UITableViewHeaderFooterView *)view).textLabel;
	label.text = section ? nil : @"Customize";
	label.font = [UIFont systemFontOfSize:13];
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
	return section ? 18 : 35;
}
- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
	return CGFLOAT_MIN;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	UITableViewCell *cell = [[AGACell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	if (path.section) {
		cell.textLabel.text = path.row == 0 ? @"What’s new" : @"Credits";
		cell.imageView.image = path.row == 0 ? AGATile(@"zap", AGA_GRAY) : AGATile(@"code", AGA_GRAY);
	} else {
		cell.textLabel.text = path.row == 0 ? @"Theme" : @"Settings";
		cell.imageView.image = path.row == 0 ? AGATile(@"brush", AGA_GRAY) : AGATile(@"sliders", AGA_GRAY);
	}
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	if (path.section && path.row == 1) {
		AGACreditsController *credits = [AGACreditsController new];
		credits.rootController = self.rootController;
		credits.parentController = self;
		[self pushController:credits];
	} else if (path.section) {
		[self showWhatsNew];
	} else if (path.row == 0) {
		AGAThemeList *themes = [AGAThemeList new];
		themes.rootController = self.rootController;
		themes.parentController = self;
		self.navigationItem.backButtonTitle = @"Back";
		[self pushController:themes];
	} else {
		AGASettingsController *settings = [AGASettingsController new];
		settings.rootController = self.rootController;
		settings.parentController = self;
		[self pushController:settings];
	}
}
- (void)showWhatsNew {
	[UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://www.youtube.com/watch?v=dQw4w9WgXcQ"] options:@{} completionHandler:nil];
}
@end
