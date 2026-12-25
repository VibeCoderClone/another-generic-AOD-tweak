#import <PhotosUI/PhotosUI.h>
#import "AGAThemeList.h"
#import "AGAThemeController.h"
#import "AGALog.h"

#pragma mark - Storage

// "themes": [{id, name, description, icon, data}]. "theme" is the applied data, "activeTheme" its id
static NSArray *AGAThemes(void) {
	NSArray *themes = AGAGet(@"themes", nil);
	if (themes) return themes;
	// first run: keep the canvas made before themes existed, with its bright colours toned down
	NSMutableDictionary *old = [AGAGet(@"theme", @{}) mutableCopy];
	if (!old.count) return @[];
	NSDictionary *darker = @{@0xffffff: @AGA_CLOCK, @0xff9f0a: @AGA_ORANGE, @0xff375f: @AGA_PINK, @0x30d158: @AGA_GREEN, @0x0d99ff: @AGA_BLUE_FILL};
	if (old[@"color"]) old[@"color"] = darker[old[@"color"]] ?: old[@"color"];
	NSString *identifier = NSUUID.UUID.UUIDString;
	themes = @[@{@"id": identifier, @"name": @"Theme 1", @"description": @"", @"data": old}];
	AGASet(@"themes", themes);
	AGASet(@"theme", old);
	AGASet(@"activeTheme", identifier);
	return themes;
}

// live also updates what the AOD shows, otherwise that waits for Apply
static void AGAUpdate(NSString *identifier, NSDictionary *data, BOOL live) {
	AGALog(@"theme %@ edited, live=%d elements=%lu", identifier, live, (unsigned long)[data[@"elements"] count]);
	NSMutableArray *themes = [AGAThemes() mutableCopy];
	for (NSUInteger i = 0; i < themes.count; i++) {
		if (![themes[i][@"id"] isEqual:identifier]) continue;
		NSMutableDictionary *theme = [themes[i] mutableCopy];
		theme[@"data"] = data;
		themes[i] = theme;
	}
	AGASet(@"themes", themes);
	if (live && [AGAGet(@"activeTheme", @"") isEqual:identifier]) AGASet(@"theme", data);
}

// nil when the theme can be drawn safely
static NSString *AGAThemeError(NSDictionary *theme) {
	NSDictionary *data = theme[@"data"];
	if (![data isKindOfClass:NSDictionary.class]) return @"Theme data is missing.";
	for (NSString *key in @[@"color", @"time", @"date"]) {
		if (data[key] && ![data[key] isKindOfClass:NSNumber.class]) return [NSString stringWithFormat:@"Bad value for %@.", key];
	}
	id elements = data[@"elements"] ?: @[];
	if (![elements isKindOfClass:NSArray.class]) return @"Element list is damaged.";
	NSDictionary *needs = @{@"shape": NSNull.class, @"picture": NSData.class, @"text": NSString.class, @"pen": NSArray.class, @"time": NSNull.class, @"date": NSNull.class};
	NSDictionary *fields = @{@"picture": @"image", @"text": @"text", @"pen": @"points"};
	for (NSDictionary *element in elements) {
		if (![element isKindOfClass:NSDictionary.class] || !needs[element[@"type"]]) return @"Unknown element type.";
		for (NSString *key in @[@"x", @"y", @"w", @"h"]) {
			if (![element[key] isKindOfClass:NSNumber.class]) return @"An element has no position.";
		}
		NSString *field = fields[element[@"type"]];
		if (field && ![element[field] isKindOfClass:needs[element[@"type"]]]) return @"An element has no content.";
		if ([element[@"type"] isEqual:@"pen"]) {
			for (NSArray *point in element[@"points"]) {
				if (![point isKindOfClass:NSArray.class] || point.count != 2) return @"A drawing is damaged.";
			}
		}
	}
	return nil;
}

static UIImage *AGAThemeIcon(NSData *data, CGFloat size) {
	UIImage *image = data ? [UIImage imageWithData:data] : nil;
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGRect bounds = CGRectMake(0, 0, size, size);
		[[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:14] addClip];
		if (image) {
			CGFloat scale = size / MIN(image.size.width, image.size.height);
			CGFloat w = image.size.width * scale, h = image.size.height * scale;
			[image drawInRect:CGRectMake((size - w) / 2, (size - h) / 2, w, h)];
		} else {
			[AGAColor(AGA_PURPLE) setFill];
			UIRectFill(bounds);
			[AGAIcon(@"brush", 38, AGAColor(AGA_TEXT), 2) drawAtPoint:CGPointMake((size - 38) / 2, (size - 38) / 2)];
		}
	}];
}

#pragma mark - New theme popover

@interface AGANewTheme : UIViewController <PHPickerViewControllerDelegate>
@property (nonatomic, copy) void (^create)(NSDictionary *theme);
@end

@implementation AGANewTheme {
	UITextField *_name, *_about;
	UIImageView *_preview;
	UILabel *_file;
	NSData *_icon;
}
- (UILabel *)caption:(NSString *)text {
	UILabel *label = [UILabel new];
	label.text = text;
	label.font = [UIFont systemFontOfSize:13];
	label.textColor = UIColor.secondaryLabelColor;
	return label;
}
- (UITextField *)field:(NSString *)name {
	UITextField *field = [UITextField new];
	field.backgroundColor = UIColor.tertiarySystemFillColor;
	field.layer.cornerRadius = 8;
	field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 44)];
	field.leftViewMode = UITextFieldViewModeAlways;
	field.accessibilityLabel = name;
	[field.heightAnchor constraintEqualToConstant:44].active = YES;
	return field;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.secondarySystemBackgroundColor;
	self.view.tintColor = AGAColor(AGA_BLUE);
	_name = [self field:@"Project name"];
	_about = [self field:@"Description"];

	_preview = [[UIImageView alloc] initWithImage:[AGAIcon(@"picture", 34, AGAColor(AGA_BLUE), 1.6) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]];
	_preview.contentMode = UIViewContentModeCenter;
	_preview.backgroundColor = UIColor.tertiarySystemFillColor;
	_preview.layer.cornerRadius = 14;
	_preview.clipsToBounds = YES;
	[_preview.widthAnchor constraintEqualToConstant:64].active = YES;
	[_preview.heightAnchor constraintEqualToConstant:64].active = YES;
	_file = [self caption:@"Choose an image"];
	UIStackView *icon = [[UIStackView alloc] initWithArrangedSubviews:@[_preview, _file]];
	icon.spacing = 12;
	icon.alignment = UIStackViewAlignmentCenter;
	icon.isAccessibilityElement = YES;
	icon.accessibilityLabel = @"Choose icon image";
	icon.accessibilityTraits = UIAccessibilityTraitButton;
	[icon addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pickIcon)]];

	UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
	[done setTitle:@"Create" forState:UIControlStateNormal];
	[done setTitleColor:AGAColor(AGA_TEXT) forState:UIControlStateNormal];
	done.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
	done.backgroundColor = AGAColor(AGA_BLUE_FILL);
	done.layer.cornerRadius = 10;
	[done.heightAnchor constraintEqualToConstant:44].active = YES;
	[done addTarget:self action:@selector(finish) forControlEvents:UIControlEventTouchUpInside];

	UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[[self caption:@"Project name"], _name, [self caption:@"Description"], _about, icon, done]];
	all.axis = UILayoutConstraintAxisVertical;
	all.spacing = 12;
	[all setCustomSpacing:6 afterView:all.arrangedSubviews[0]];
	[all setCustomSpacing:6 afterView:all.arrangedSubviews[2]];
	all.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:all];
	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[all.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
		[all.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
		[all.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
	]];
	self.preferredContentSize = CGSizeMake(280, [all systemLayoutSizeFittingSize:CGSizeMake(248, 0)].height + 32);
}
- (void)pickIcon {
	PHPickerConfiguration *configuration = [PHPickerConfiguration new];
	configuration.filter = [PHPickerFilter imagesFilter];
	PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
	picker.delegate = self;
	picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	[picker dismissViewControllerAnimated:YES completion:nil];
	NSItemProvider *provider = results.firstObject.itemProvider;
	NSString *name = provider.suggestedName ?: @"image";
	[provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
		UIImage *image = (UIImage *)object;
		if (!image) return;
		dispatch_async(dispatch_get_main_queue(), ^{
			// small copy, it lives in preferences
			CGFloat scale = 180 / MAX(1, MIN(image.size.width, image.size.height));
			CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale);
			UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
			format.scale = 1;
			self->_icon = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] JPEGDataWithCompressionQuality:0.8 actions:^(UIGraphicsImageRendererContext *context) {
				[image drawInRect:(CGRect){CGPointZero, size}];
			}];
			self->_preview.contentMode = UIViewContentModeScaleAspectFill;
			self->_preview.image = [UIImage imageWithData:self->_icon];
			self->_file.text = name;
		});
	}];
}
- (void)finish {
	NSString *name = [_name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	if (!name.length) name = [NSString stringWithFormat:@"Theme %lu", (unsigned long)AGAThemes().count + 1];
	NSMutableDictionary *theme = [@{@"id": NSUUID.UUID.UUIDString, @"name": name, @"description": _about.text ?: @"", @"data": @{}} mutableCopy];
	if (_icon) theme[@"icon"] = _icon;
	self.create(theme);
}
@end

#pragma mark - Preview

@interface AGAPreview : AGAPage
@property (nonatomic, strong) NSDictionary *item;
@end

@implementation AGAPreview {
	AGACanvas *_canvas;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	UIButton *apply = [UIButton buttonWithType:UIButtonTypeSystem];
	[apply setTitle:@"Apply" forState:UIControlStateNormal];
	[apply setTitleColor:AGAColor(AGA_TEXT) forState:UIControlStateNormal];
	apply.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
	apply.backgroundColor = AGAColor(AGA_BLUE_FILL);
	apply.layer.cornerRadius = 16;
	[apply.widthAnchor constraintEqualToConstant:82].active = YES;
	[apply.heightAnchor constraintEqualToConstant:32].active = YES;
	[apply addTarget:self action:@selector(apply) forControlEvents:UIControlEventTouchUpInside];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:apply];

	UILabel *hint = [UILabel new];
	hint.text = @"Tap the preview to change it";
	hint.font = [UIFont systemFontOfSize:13];
	hint.textColor = UIColor.secondaryLabelColor;
	self.navigationItem.titleView = hint;
	[self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(edit)]];
}
// rebuilt on every appearance, so it shows what the editor just saved
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[_canvas removeFromSuperview];
	// a screen-sized canvas, scaled down to fit under the bar
	_canvas = [[AGACanvas alloc] initWithFrame:UIScreen.mainScreen.bounds theme:self.item[@"data"]];
	_canvas.userInteractionEnabled = NO;
	_canvas.layer.cornerRadius = 36;
	_canvas.layer.borderWidth = 2;
	_canvas.layer.borderColor = AGAColor(AGA_GRAY).CGColor;
	_canvas.clipsToBounds = YES;
	_canvas.isAccessibilityElement = YES;
	_canvas.accessibilityLabel = @"Edit theme";
	_canvas.accessibilityTraits = UIAccessibilityTraitButton;
	[self.view addSubview:_canvas];
	[self.view setNeedsLayout];
}
- (void)edit {
	__weak __typeof__(self) weakSelf = self;
	NSString *identifier = self.item[@"id"];
	AGALog(@"editing theme %@ from preview", identifier);
	AGAThemeController *editor = [[AGAThemeController alloc] initWithTheme:self.item[@"data"] changed:^(NSDictionary *data) {
		NSMutableDictionary *item = [weakSelf.item mutableCopy];
		item[@"data"] = data;
		weakSelf.item = item;
		AGAUpdate(identifier, data, NO);
	}];
	[self presentViewController:editor animated:YES completion:nil];
}
- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGRect area = CGRectInset(UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets), 24, 16);
	CGFloat scale = MIN(area.size.width / _canvas.bounds.size.width, area.size.height / _canvas.bounds.size.height);
	_canvas.transform = CGAffineTransformMakeScale(scale, scale);
	_canvas.center = CGPointMake(CGRectGetMidX(area), CGRectGetMidY(area));
}
- (void)apply {
	AGALog(@"applying theme %@", self.item[@"id"]);
	AGASet(@"theme", self.item[@"data"]);
	AGASet(@"activeTheme", self.item[@"id"]);
	[self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Cell

static UITableViewCell *AGAThemeCell(NSDictionary *theme, BOOL active) {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);

	UIImageView *icon = [[UIImageView alloc] initWithImage:AGAThemeIcon(theme[@"icon"], 60)];
	UILabel *name = [UILabel new];
	name.text = theme[@"name"];
	name.font = [UIFont systemFontOfSize:20];
	UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[name]];
	text.axis = UILayoutConstraintAxisVertical;

	NSString *about = theme[@"description"];
	if (active) {
		NSString *state = [AGAGet(@"theme", @{}) isEqual:theme[@"data"]] ? @"Applied" : @"Edited, not applied yet";
		about = about.length ? [NSString stringWithFormat:@"%@ · %@", state, about] : state;
	}
	NSString *error = AGAThemeError(theme);
	for (NSString *line in @[about ?: @"", error ? [@"⚠\uFE0E " stringByAppendingString:error] : @""]) {
		if (!line.length) continue;
		UILabel *label = [UILabel new];
		label.text = line;
		label.numberOfLines = 0;
		label.font = [UIFont systemFontOfSize:15];
		label.textColor = [line hasPrefix:@"⚠"] ? AGAColor(AGA_RED) : UIColor.secondaryLabelColor;
		[text addArrangedSubview:label];
	}

	UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text]];
	row.spacing = 14;
	row.alignment = UIStackViewAlignmentCenter;
	row.translatesAutoresizingMaskIntoConstraints = NO;
	[cell.contentView addSubview:row];
	[NSLayoutConstraint activateConstraints:@[
		[icon.widthAnchor constraintEqualToConstant:60],
		[icon.heightAnchor constraintEqualToConstant:60],
		[row.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
		[row.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-8],
		[row.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:14],
		[row.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-14],
	]];
	return cell;
}

#pragma mark - List

@interface AGAThemeList () <UIPopoverPresentationControllerDelegate>
@end

@implementation AGAThemeList {
	UITableView *_table;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.navigationItem.title = @"";
	self.navigationItem.backButtonTitle = @"Back";
	UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add:)];
	self.navigationItem.rightBarButtonItem = add;

	// edge to edge on iPhone, inset card on iPad
	BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
	_table = [[UITableView alloc] initWithFrame:self.view.bounds style:pad ? UITableViewStyleInsetGrouped : UITableViewStyleGrouped];
	_table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	_table.dataSource = self;
	_table.delegate = self;
	_table.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, pad ? 12 : CGFLOAT_MIN)];
	_table.sectionHeaderTopPadding = 0;
	[self.view addSubview:_table];
}
- (void)reload {
	UILabel *empty = nil;
	if (!AGAThemes().count) {
		empty = [UILabel new];
		empty.text = @"No themes yet. Tap + to make one.";
		empty.textColor = UIColor.secondaryLabelColor;
		empty.textAlignment = NSTextAlignmentCenter;
	}
	_table.backgroundView = empty;
	[_table reloadData];
}
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self reload];
}
- (void)add:(UIBarButtonItem *)button {
	AGANewTheme *form = [AGANewTheme new];
	__weak __typeof__(self) weakSelf = self;
	form.create = ^(NSDictionary *theme) {
		AGASet(@"themes", [AGAThemes() arrayByAddingObject:theme]);
		[weakSelf dismissViewControllerAnimated:YES completion:^{ [weakSelf edit:theme]; }];
	};
	form.modalPresentationStyle = UIModalPresentationPopover;
	form.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	form.popoverPresentationController.barButtonItem = button;
	form.popoverPresentationController.delegate = self;
	[self presentViewController:form animated:YES completion:nil];
}
// keep it a popover on iPhone too
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traits {
	return UIModalPresentationNone;
}
- (void)edit:(NSDictionary *)theme {
	NSString *identifier = theme[@"id"];
	AGAThemeController *editor = [[AGAThemeController alloc] initWithTheme:theme[@"data"] changed:^(NSDictionary *data) {
		AGAUpdate(identifier, data, YES);
	}];
	[self presentViewController:editor animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return AGAThemes().count;
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
	return CGFLOAT_MIN;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	NSDictionary *theme = AGAThemes()[path.row];
	return AGAThemeCell(theme, [AGAGet(@"activeTheme", @"") isEqual:theme[@"id"]]);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	NSDictionary *theme = AGAThemes()[path.row];
	if (AGAThemeError(theme)) return;
	AGAPreview *preview = [AGAPreview new];
	preview.item = theme;
	preview.rootController = self.rootController;
	preview.parentController = self;
	[self pushController:preview];
}
// swipe a theme to edit or delete it
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
	NSDictionary *theme = AGAThemes()[path.row];
	UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Delete" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
		NSMutableArray *themes = [AGAThemes() mutableCopy];
		[themes removeObject:theme];
		AGASet(@"themes", themes);
		if ([AGAGet(@"activeTheme", @"") isEqual:theme[@"id"]]) {
			AGASet(@"activeTheme", nil);
			AGASet(@"theme", nil);
		}
		done(YES);
		[self reload];
	}];
	remove.backgroundColor = AGAColor(AGA_PINK);
	NSMutableArray *actions = [NSMutableArray arrayWithObject:remove];
	if (!AGAThemeError(theme)) {
		UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Edit" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
			done(YES);
			[self edit:theme];
		}];
		edit.backgroundColor = AGAColor(AGA_BLUE_FILL);
		[actions addObject:edit];
	}
	return [UISwipeActionsConfiguration configurationWithActions:actions];
}
@end
