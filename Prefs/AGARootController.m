#import <Preferences/PSViewController.h>
#import <sys/utsname.h>
#import "AGALog.h"
#import "AGAShared.h"
#import "AGAThemeList.h"
#import "AGALua.h"

#pragma mark - Banner

@interface AGABannerView : UIView
@end

@implementation AGABannerView {
	CAGradientLayer *_fade;
}
- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = AGAColor(0x1f1e45);
		self.isAccessibilityElement = YES;
		self.accessibilityLabel = @"Preview banner";
		_fade = [CAGradientLayer layer];
		[self.layer addSublayer:_fade];
	}
	return self;
}
- (void)layoutSubviews {
	[super layoutSubviews];
	UIColor *page = [UIColor.systemGroupedBackgroundColor resolvedColorWithTraitCollection:self.traitCollection];
	_fade.colors = @[(id)[page colorWithAlphaComponent:0].CGColor, (id)page.CGColor];
	_fade.frame = CGRectMake(0, self.bounds.size.height * 0.55, self.bounds.size.width, self.bounds.size.height * 0.45);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
	[super traitCollectionDidChange:previous];
	[self setNeedsLayout];
}
@end

#pragma mark - Slider cell

@interface AGASliderCell : UITableViewCell
@end

@implementation AGASliderCell {
	UILabel *_value;
	NSString *_key, *_format;
}
- (instancetype)initWithTitle:(NSString *)title subtitle:(NSString *)subtitle key:(NSString *)key format:(NSString *)format min:(float)min max:(float)max fallback:(int)fallback {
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
		slider.minimumTrackTintColor = AGAColor(AGA_BLUE_FILL);
		slider.thumbTintColor = AGAColor(AGA_CLOCK);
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
		UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
		[NSLayoutConstraint activateConstraints:@[
			[all.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
			[all.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
			[all.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:8],
			[all.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
		]];
	}
	return self;
}
- (void)changed:(UISlider *)slider {
	_value.text = [NSString stringWithFormat:_format, (int)lroundf(slider.value)];
	if (!slider.isTracking) [self save:slider];
}
- (void)save:(UISlider *)slider {
	AGASet(_key, @(lroundf(slider.value)));
}
@end

#pragma mark - Scripting page

// a place to try Lua. Themes don't run scripts yet
@interface AGAScriptingController : AGAPage
@end

@implementation AGAScriptingController {
	UITextView *_source, *_output;
}
- (UITextView *)textView:(BOOL)editable {
	UITextView *view = [UITextView new];
	view.editable = editable;
	view.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
	view.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
	view.layer.cornerRadius = 10;
	view.autocorrectionType = UITextAutocorrectionTypeNo;
	view.autocapitalizationType = UITextAutocapitalizationTypeNone;
	view.smartQuotesType = UITextSmartQuotesTypeNo;
	view.smartDashesType = UITextSmartDashesTypeNo;
	view.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:view];
	return view;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Scripting (Lua)";
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Run" style:UIBarButtonItemStyleDone target:self action:@selector(run)];
	_source = [self textView:YES];
	_source.text = AGAGet(@"script", @"print(\"Hello from LuaJIT, API \" .. aga.api)");
	_source.accessibilityLabel = @"Script";
	_output = [self textView:NO];
	_output.accessibilityLabel = @"Output";
	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[_source.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
		[_source.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
		[_source.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
		[_output.topAnchor constraintEqualToAnchor:_source.bottomAnchor constant:12],
		[_output.leadingAnchor constraintEqualToAnchor:_source.leadingAnchor],
		[_output.trailingAnchor constraintEqualToAnchor:_source.trailingAnchor],
		[_output.heightAnchor constraintEqualToAnchor:_source.heightAnchor multiplier:0.5],
		// stays above the keyboard
		[_output.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-12],
	]];
}
- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	AGASet(@"script", _source.text);
}
- (void)run {
	AGASet(@"script", _source.text);
	NSData *source = [_source.text dataUsingEncoding:NSUTF8StringEncoding];
	self.navigationItem.rightBarButtonItem.enabled = NO;
	// off the main thread, so a slow script doesn't freeze the page
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		char *error = NULL;
		char *printed = AGALuaRun(source.bytes, source.length, &error);
		// a script may print bytes that aren't UTF-8, Latin-1 always decodes
		NSString *text = [NSString stringWithUTF8String:printed] ?: [NSString stringWithCString:printed encoding:NSISOLatin1StringEncoding];
		if (error) text = [text stringByAppendingFormat:@"Error: %s", error];
		free(printed);
		free(error);
		dispatch_async(dispatch_get_main_queue(), ^{
			self->_output.text = text;
			self.navigationItem.rightBarButtonItem.enabled = YES;
		});
	});
}
@end

#pragma mark - Settings page

@interface AGASettingsController : AGAPage <UITableViewDataSource, UITableViewDelegate>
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
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
	return 4;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return [@[@1, @12, @1, @5][section] integerValue];
}
- (NSString *)headerForSection:(NSInteger)section {
	return @[@"", @"Performance", @"Experimental", @"Get help"][section];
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
- (UITableViewCell *)switchCell:(NSString *)title subtitle:(NSString *)subtitle key:(NSString *)key fallback:(BOOL)fallback {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	cell.textLabel.text = title;
	cell.detailTextLabel.text = subtitle;
	cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
	cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
	UISwitch *toggle = [UISwitch new];
	toggle.on = [AGAGet(key, @(fallback)) boolValue];
	toggle.accessibilityLabel = title;
	toggle.accessibilityIdentifier = key;
	toggle.onTintColor = AGAColor(AGA_GREEN);
	toggle.thumbTintColor = AGAColor(AGA_TEXT);
	[toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
	cell.accessoryView = toggle;
	return cell;
}
- (void)toggled:(UISwitch *)toggle {
	AGASet(toggle.accessibilityIdentifier, @(toggle.on));
}
// a boxed time on the right, tapping it opens the hour and minute wheels.
// The hour is stored under key (as before), the minutes under key + "Minute"
- (UITableViewCell *)timeCell:(NSString *)title key:(NSString *)key fallback:(int)hour {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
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
	[picker sizeToFit];
	cell.accessoryView = picker;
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
	if (path.section == 0) return [self switchCell:@"Enabled" subtitle:nil key:@"enabled" fallback:YES];
	if (path.section == 1) {
		switch (path.row) {
			case 0: {
				// a 60 Hz panel can't slow down, there this only limits how often it is redrawn
				BOOL proMotion = UIScreen.mainScreen.maximumFramesPerSecond > 60;
				return [[AGASliderCell alloc] initWithTitle:@"Lower Hz" subtitle:proMotion ? @"Cap on AOD, screen minimum applies" : @"Redraw cap, panel stays 60 Hz, 60 is off" key:@"lowerHz" format:@"%d Hz" min:1 max:proMotion ? 120 : 60 fallback:proMotion ? 1 : 60];
			}
			case 1: return [[AGASliderCell alloc] initWithTitle:@"Lower FPS" subtitle:@"Redraw limit on AOD, 60 is off" key:@"lowerFps" format:@"%d fps" min:1 max:60 fallback:60];
			case 2: return [self switchCell:@"Turn on Low Power Mode" subtitle:@"When on AOD" key:@"lowPower" fallback:NO];
			case 3: return [self switchCell:@"Stop Face ID scanning" subtitle:@"When on AOD" key:@"disableFaceID" fallback:NO];
			case 4: return [self switchCell:@"Hide AssistiveTouch" subtitle:@"When on AOD" key:@"hideAssistiveTouch" fallback:YES];
			case 5: return [self switchCell:@"Anti Burn-in™" subtitle:nil key:@"antiBurnIn" fallback:NO];
			case 6: return [[AGASliderCell alloc] initWithTitle:@"Dim screen" subtitle:nil key:@"dim" format:@"%d%%" min:0 max:100 fallback:20];
			case 7: return [self switchCell:@"Pocket detection" subtitle:@"Screen off when covered or face down" key:@"pocketDetection" fallback:NO];
			case 8: return [[AGASliderCell alloc] initWithTitle:@"Low battery cutoff" subtitle:@"No AOD below this level, 0 is off" key:@"batteryCutoff" format:@"%d%%" min:0 max:100 fallback:0];
			case 9: return [self switchCell:@"Quiet hours" subtitle:@"No AOD during these hours" key:@"quietHours" fallback:NO];
			case 10: return [self timeCell:@"Quiet from" key:@"quietStart" fallback:23];
			default: return [self timeCell:@"Quiet until" key:@"quietEnd" fallback:7];
		}
	}
	if (path.section == 2) {
		UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
		cell.textLabel.text = @"Scripting (Lua)";
		cell.detailTextLabel.text = @"Try LuaJIT scripts";
		cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
		cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
		cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
		return cell;
	}
	if (path.row == 4) return [self switchCell:@"Enable Logging" subtitle:@"Verbose, for bug reports" key:@"logging" fallback:NO];
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.textLabel.text = @[@"Dump log", @"Dump sysinfo", @"View verbose log", @"Wipe log"][path.row];
	cell.textLabel.textColor = path.row == 3 ? UIColor.systemRedColor : AGAColor(AGA_BLUE);
	cell.accessibilityTraits = UIAccessibilityTraitButton;
	return cell;
}
- (BOOL)tableView:(UITableView *)table shouldHighlightRowAtIndexPath:(NSIndexPath *)path {
	return path.section == 2 || (path.section == 3 && path.row < 4);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	if (path.section == 2) {
		AGAScriptingController *scripting = [AGAScriptingController new];
		scripting.rootController = self.rootController;
		scripting.parentController = self;
		[self pushController:scripting];
		return;
	}
	if (path.section != 3 || path.row > 3) return;
	if (path.row == 3) {
		[self confirmWipeLog];
		return;
	}
	UIView *source = [table cellForRowAtIndexPath:path];
	if (path.row == 1) {
		struct utsname system;
		uname(&system);
		NSString *info = [NSString stringWithFormat:@"Device: %s\niOS: %@\nTweak: %@\nEnabled: %@\nLower Hz: %@\nLow Power Mode: %@\nAnti Burn-in: %@\nDim: %@%%\nScreen max: %ld Hz\nLower FPS: %@\nStop Face ID: %@\nHide AssistiveTouch: %@\nPocket detection: %@\nBattery cutoff: %@%%\nQuiet hours: %@ (%02d:%02d to %02d:%02d)\n",
			system.machine, NSProcessInfo.processInfo.operatingSystemVersionString,
			[[NSBundle bundleForClass:self.class] objectForInfoDictionaryKey:@"CFBundleShortVersionString"], AGAGet(@"enabled", @YES), AGAGet(@"lowerHz", UIScreen.mainScreen.maximumFramesPerSecond > 60 ? @1 : @60),
			AGAGet(@"lowPower", @NO), AGAGet(@"antiBurnIn", @NO), AGAGet(@"dim", @20), (long)UIScreen.mainScreen.maximumFramesPerSecond,
			AGAGet(@"lowerFps", @60), AGAGet(@"disableFaceID", @NO), AGAGet(@"hideAssistiveTouch", @YES),
			AGAGet(@"pocketDetection", @NO), AGAGet(@"batteryCutoff", @0), AGAGet(@"quietHours", @NO),
			[AGAGet(@"quietStart", @23) intValue], [AGAGet(@"quietStartMinute", @0) intValue], [AGAGet(@"quietEnd", @7) intValue], [AGAGet(@"quietEndMinute", @0) intValue]];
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
		[self presentViewController:alert animated:YES completion:nil];
	} else if (path.row == 0) {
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
- (void)confirmWipeLog {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Wipe log?" message:@"This deletes the verbose log, including the older rotated copy." preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Wipe" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
		// a file that isn't there is already wiped
		for (NSString *file in @[AGA_LOG_PATH, [AGA_LOG_PATH stringByAppendingString:@".old"]]) {
			NSError *error = nil;
			if (![NSFileManager.defaultManager removeItemAtPath:file error:&error] && error.code != NSFileNoSuchFileError) AGAError(@"could not wipe %@: %@", file, error.localizedDescription);
		}
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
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
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = AGA_TITLE;
	_table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
	_table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	_table.dataSource = self;
	_table.delegate = self;
	[self.view addSubview:_table];

	CGFloat height = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? 280 : 202;
	UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, height + 8)];
	AGABannerView *banner = [[AGABannerView alloc] initWithFrame:CGRectMake(0, 8, header.bounds.size.width, height)];
	banner.autoresizingMask = UIViewAutoresizingFlexibleWidth;
	[header addSubview:banner];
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
	CGFloat above = CGRectGetMaxY([_table rectForSection:0]);
	CGFloat visible = _table.bounds.size.height - _table.adjustedContentInset.top - _table.adjustedContentInset.bottom;
	CGRect frame = CGRectMake(0, 0, width, MAX(needed, visible - above));
	if (!CGSizeEqualToSize(frame.size, _footer.frame.size) || !_table.tableFooterView) {
		_footer.frame = frame;
		_table.tableFooterView = _footer;
	}
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return 2;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
	return @"idk";
}
- (void)tableView:(UITableView *)table willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
	// keep the text lowercase
	UILabel *label = ((UITableViewHeaderFooterView *)view).textLabel;
	label.text = @"idk";
	label.font = [UIFont systemFontOfSize:13];
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
	return 35;
}
- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
	return CGFLOAT_MIN;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.textLabel.text = path.row == 0 ? @"Theme" : @"Settings";
	cell.imageView.image = path.row == 0 ? AGATile(@"brush", AGA_PURPLE) : AGATile(@"sliders", AGA_GRAY);
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	if (path.row == 0) {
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
@end
