#import <PhotosUI/PhotosUI.h>
#import "AGAGraph.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "AGAThemeList.h"
#import "AGAThemeController.h"
#import "AGALog.h"

#pragma mark - Storage

static NSString *AGAThemeError(NSDictionary *theme);

// nil when there is nothing to convert
static NSDictionary *AGARelativeData(NSDictionary *data) {
	if (![data isKindOfClass:NSDictionary.class] || !data.count || AGAIsRelative(data) || AGAThemeError(@{@"data": data})) return nil;
	// older themes without their own canvas were drawn on this screen, upright
	CGSize screen = UIScreen.mainScreen.bounds.size;
	CGSize upright = CGSizeMake(MIN(screen.width, screen.height), MAX(screen.width, screen.height));
	return AGAStoreTheme(data, AGACanvasSize(data, upright));
}

// themes saved in points are converted once
static NSArray *AGAMigrated(NSArray *themes) {
	NSMutableArray *result = [NSMutableArray array];
	BOOL changed = NO;
	for (NSDictionary *item in themes) {
		NSDictionary *data = AGARelativeData(item[@"data"]);
		if (!data) {
			[result addObject:item];
			continue;
		}
		NSMutableDictionary *copy = [item mutableCopy];
		copy[@"data"] = data;
		[result addObject:copy];
		changed = YES;
	}
	if (!changed) return themes;
	AGASet(@"themes", result);
	NSDictionary *applied = AGARelativeData(AGAGet(@"theme", nil));
	if (applied) AGASet(@"theme", applied);
	return result;
}

// "themes": [{id, name, description, icon, data}]. "theme" is the applied data, "activeTheme" its id
static NSArray *AGAThemes(void) {
	NSArray *themes = AGAGet(@"themes", nil);
	if (themes) return AGAMigrated(themes);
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
	return AGAMigrated(themes);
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

// finite and small enough that no view can be asked for an absurd size
static BOOL AGASaneNumber(id value, double limit) {
	return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]) && fabs([value doubleValue]) <= limit;
}

// an array of exactly count sane numbers
static BOOL AGASaneNumbers(id value, NSUInteger count, double limit) {
	if (![value isKindOfClass:NSArray.class] || [value count] != count) return NO;
	for (id number in value) {
		if (!AGASaneNumber(number, limit)) return NO;
	}
	return YES;
}

// for the "script" and "triggers" of an element, or of an older theme
static NSString *AGAScriptError(NSDictionary *owner) {
	id script = owner[@"script"];
	if (script && (![script isKindOfClass:NSString.class] || [script length] > 64 * 1024)) return @"A script is damaged or too long.";
	id triggers = owner[@"triggers"] ?: @{};
	if (![triggers isKindOfClass:NSDictionary.class]) return @"Script triggers are damaged.";
	for (NSString *key in triggers) {
		if (!AGASaneNumber(triggers[key], 3600)) return @"Script triggers are damaged.";
	}
	return nil;
}

// nil when the theme can be drawn safely
static NSString *AGAThemeError(NSDictionary *theme) {
	NSDictionary *data = theme[@"data"];
	if (![data isKindOfClass:NSDictionary.class]) return @"Theme data is missing.";
	for (NSString *key in @[@"color", @"time", @"date", @"hasClock", @"units"]) {
		if (data[key] && !AGASaneNumber(data[key], [key isEqual:@"color"] ? 0xffffff : 1000)) return [NSString stringWithFormat:@"Bad value for %@.", key];
	}
	NSArray *canvas = data[@"canvas"];
	if (canvas && (![canvas isKindOfClass:NSArray.class] || canvas.count != 2 || !AGASaneNumber(canvas[0], 4000) || !AGASaneNumber(canvas[1], 4000) || [canvas[0] doubleValue] < 100 || [canvas[1] doubleValue] < 100)) return @"Bad canvas size.";
	// older themes keep one script here
	NSString *scriptError = AGAScriptError(data);
	if (scriptError) return scriptError;
	id groups = data[@"groups"] ?: @[];
	if (![groups isKindOfClass:NSArray.class]) return @"Group list is damaged.";
	for (NSDictionary *group in groups) {
		if (![group isKindOfClass:NSDictionary.class] || ![group[@"uid"] isKindOfClass:NSString.class] || ![group[@"name"] isKindOfClass:NSString.class]) return @"A group is damaged.";
		for (NSString *key in @[@"hidden", @"locked", @"collapsed"]) {
			if (group[key] && !AGASaneNumber(group[key], 1)) return @"A group has a bad setting.";
		}
	}
	id elements = data[@"elements"] ?: @[];
	if (![elements isKindOfClass:NSArray.class]) return @"Element list is damaged.";
	NSDictionary *needs = @{@"shape": NSNull.class, @"picture": NSData.class, @"text": NSString.class, @"pen": NSArray.class, @"time": NSNull.class, @"date": NSNull.class, @"audio": NSNull.class, @"null": NSNull.class};
	NSDictionary *fields = @{@"picture": @"image", @"text": @"text", @"pen": @"points"};
	for (NSDictionary *element in elements) {
		if (![element isKindOfClass:NSDictionary.class] || !needs[element[@"type"]]) return @"Unknown element type.";
		for (NSString *key in @[@"x", @"y", @"w", @"h"]) {
			if (!AGASaneNumber(element[key], 1e15)) return @"An element has no position.";
		}
		for (NSString *key in @[@"alpha", @"rot", @"radius", @"line", @"font", @"zoom", @"panX", @"panY", @"speed", @"hidden", @"locked", @"vector", @"closed", @"clip", @"matte", @"stencil", @"volume"]) {
			if (element[key] && !AGASaneNumber(element[key], 1e15)) return @"An element has a bad setting.";
		}
		if (element[@"color"] && !AGASaneNumber(element[@"color"], 0xffffff)) return @"An element has a bad color.";
		for (NSString *key in @[@"shape", @"media", @"kind", @"uid", @"maskID", @"group", @"track", @"name"]) {
			if (element[key] && ![element[key] isKindOfClass:NSString.class]) return @"An element is damaged.";
		}
		// the canvas reads these without checking their types again
		for (NSString *key in @[@"z", @"scale", @"skewX", @"strokeWidth", @"borderWidth", @"outlineWidth", @"padding", @"bgX", @"bgY", @"bgRadius", @"fillAlpha", @"bg", @"bgCorners", @"bgInner", @"strokeInner", @"borderInner", @"outlineInner", @"exclude", @"stretch"]) {
			if (element[key] && !AGASaneNumber(element[key], 1e15)) return @"An element has a bad setting.";
		}
		for (NSString *key in @[@"start", @"duration"]) {
			if (element[key] && !AGASaneNumber(element[key], 1e15)) return @"An element has bad timing.";
		}
		for (NSString *key in @[@"bgColor", @"strokeColor", @"borderColor", @"outlineColor"]) {
			if (element[key] && !AGASaneNumber(element[key], 0xffffff)) return @"An element has a bad color.";
		}
		for (NSString *key in @[@"family", @"effect", @"blend", @"overflow", @"fill"]) {
			if (element[key] && ![element[key] isKindOfClass:NSString.class]) return @"An element is damaged.";
		}
		id effects = element[@"effects"] ?: @[];
		if (![effects isKindOfClass:NSArray.class]) return @"An element is damaged.";
		for (id effect in effects) {
			if (![effect isKindOfClass:NSDictionary.class] || ![effect[@"name"] isKindOfClass:NSString.class]) return @"An element has a bad effect.";
			// "hidden" and every setting are numbers
			for (id key in effect) {
				if (![key isEqual:@"name"] && !AGASaneNumber(effect[key], 1e15)) return @"An element has a bad effect.";
			}
		}
		if (element[@"fillImage"] && ![element[@"fillImage"] isKindOfClass:NSData.class]) return @"An element is damaged.";
		if (element[@"grad"] && !AGASaneNumbers(element[@"grad"], 2, 0xffffff)) return @"A gradient is damaged.";
		if (element[@"gradPoints"] && !AGASaneNumbers(element[@"gradPoints"], 4, 1e15)) return @"A gradient is damaged.";
		// keyframes: property name -> list of [time, value] or [time, value, curve]
		id keys = element[@"keys"] ?: @{};
		if (![keys isKindOfClass:NSDictionary.class]) return @"An animation is damaged.";
		for (id key in keys) {
			id track = keys[key];
			if (![track isKindOfClass:NSArray.class]) return @"An animation is damaged.";
			for (id frame in track) {
				BOOL curved = [frame isKindOfClass:NSArray.class] && [frame count] == 3;
				if (curved && !AGAGraphValid(frame[2])) return @"An animation is damaged.";
				if (!AGASaneNumbers(curved ? [frame subarrayWithRange:NSMakeRange(0, 2)] : frame, 2, 0xffffff)) return @"An animation is damaged.";
			}
		}
		NSString *elementError = AGAScriptError(element);
		if (elementError) return elementError;
		NSString *field = fields[element[@"type"]];
		if (field && ![element[field] isKindOfClass:needs[element[@"type"]]]) return @"An element has no content.";
		if ([element[@"type"] isEqual:@"pen"]) {
			// pencil points are x, y. Vector anchors add the handle
			NSUInteger size = [element[@"vector"] boolValue] ? 4 : 2;
			for (NSArray *point in element[@"points"]) {
				if (![point isKindOfClass:NSArray.class] || point.count != size) return @"A drawing is damaged.";
				for (id number in point) {
					if (!AGASaneNumber(number, 10000)) return @"A drawing is damaged.";
				}
			}
		}
	}
	return nil;
}

#pragma mark - Export and import

// a theme file is a binary property list, with its videos and GIFs inside
static NSString *const AGAFormat = @"aga-theme";
static const unsigned long long AGAMaxFile = 200 * 1024 * 1024;

static NSError *AGAFail(NSString *reason) {
	return [NSError errorWithDomain:AGAFormat code:1 userInfo:@{NSLocalizedDescriptionKey: reason}];
}

static NSURL *AGAExport(NSDictionary *theme, NSError **error) {
	NSMutableDictionary *media = [NSMutableDictionary dictionary];
	for (NSDictionary *element in theme[@"data"][@"elements"]) {
		NSString *name = element[@"media"];
		if (!name || media[name]) continue;
		NSData *file = [NSData dataWithContentsOfFile:[AGA_MEDIA_DIR stringByAppendingPathComponent:name] options:NSDataReadingMappedIfSafe error:error];
		if (!file) return nil;
		media[name] = file;
	}
	NSMutableDictionary *package = [theme mutableCopy];
	[package removeObjectForKey:@"id"];
	[package addEntriesFromDictionary:@{@"format": AGAFormat, @"version": @2, @"media": media}];
	NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:package format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
	if (!bytes) return nil;
	if (bytes.length > AGAMaxFile) {
		if (error) *error = AGAFail(@"This theme is larger than 200 MB.");
		return nil;
	}
	NSString *name = [[theme[@"name"] componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:"]] componentsJoinedByString:@"-"];
	if (name.length > 60) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:60].location];
	NSURL *target = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[(name.length ? name : @"Theme") stringByAppendingPathExtension:@"agatheme"]]];
	return [bytes writeToURL:target options:NSDataWritingAtomic error:error] ? target : nil;
}

// adds the theme in the file to the list, without applying it
static BOOL AGAImport(NSURL *url, NSError **error) {
	NSNumber *size = nil;
	[url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
	if (size.unsignedLongLongValue > AGAMaxFile) {
		if (error) *error = AGAFail(@"The file is larger than 200 MB.");
		return NO;
	}
	NSData *bytes = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
	if (!bytes) return NO;
	NSDictionary *package = [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable format:NULL error:nil];
	if (![package isKindOfClass:NSDictionary.class] || ![package[@"format"] isEqual:AGAFormat] || ![@[@1, @2] containsObject:package[@"version"] ?: @0]) {
		if (error) *error = AGAFail(@"This is not a theme file, or it needs a newer version of the tweak.");
		return NO;
	}
	NSString *problem = AGAThemeError(package);
	NSDictionary *media = package[@"media"];
	if (!problem && ![media isKindOfClass:NSDictionary.class]) problem = @"The media list is damaged.";
	if (problem) {
		if (error) *error = AGAFail(problem);
		return NO;
	}

	NSFileManager *files = NSFileManager.defaultManager;
	[files createDirectoryAtPath:AGA_MEDIA_DIR withIntermediateDirectories:YES attributes:nil error:nil];
	// media get new names, so nothing in the file can pick where it is written
	NSMutableDictionary *renamed = [NSMutableDictionary dictionary];
	NSMutableArray *written = [NSMutableArray array], *elements = [NSMutableArray array];
	for (NSDictionary *element in package[@"data"][@"elements"]) {
		NSString *old = element[@"media"];
		if (!old) {
			[elements addObject:element];
			continue;
		}
		NSData *file = media[old];
		if (!renamed[old] && [file isKindOfClass:NSData.class]) {
			NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:[element[@"kind"] isEqual:@"gif"] ? @"gif" : @"mov"];
			NSString *path = [AGA_MEDIA_DIR stringByAppendingPathComponent:name];
			if ([file writeToFile:path options:NSDataWritingAtomic error:nil]) {
				renamed[old] = name;
				[written addObject:path];
			}
		}
		if (!renamed[old]) {
			for (NSString *path in written) [files removeItemAtPath:path error:nil];
			if (error) *error = AGAFail(@"A video or GIF is missing or could not be saved.");
			return NO;
		}
		NSMutableDictionary *copy = [element mutableCopy];
		copy[@"media"] = renamed[old];
		[elements addObject:copy];
	}
	NSMutableDictionary *data = [package[@"data"] mutableCopy];
	data[@"elements"] = elements;
	NSString *name = [package[@"name"] isKindOfClass:NSString.class] ? package[@"name"] : @"Imported theme";
	NSString *about = [package[@"description"] isKindOfClass:NSString.class] ? package[@"description"] : @"";
	NSMutableDictionary *theme = [@{@"id": NSUUID.UUID.UUIDString, @"name": name, @"description": about, @"data": data} mutableCopy];
	if ([package[@"author"] isKindOfClass:NSString.class]) theme[@"author"] = package[@"author"];
	if ([package[@"icon"] isKindOfClass:NSData.class]) theme[@"icon"] = package[@"icon"];
	AGASet(@"themes", [AGAThemes() arrayByAddingObject:theme]);
	return YES;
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
			[AGAColor(AGA_GRAY) setFill];
			UIRectFill(bounds);
			[AGAIcon(@"brush", 38, AGAColor(AGA_TEXT), 2) drawAtPoint:CGPointMake((size - 38) / 2, (size - 38) / 2)];
		}
	}];
}

#pragma mark - New theme popover

@interface AGANewTheme : UIViewController <PHPickerViewControllerDelegate>
@property (nonatomic, copy) void (^create)(NSDictionary *theme);
// the theme whose name, description, author and icon are edited, nil to make a new one
@property (nonatomic, copy) NSDictionary *theme;
@end

@implementation AGANewTheme {
	UITextField *_name, *_about, *_author;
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
	self.view.tintColor = AGAColor(AGA_TEXT);
	_name = [self field:@"Project name"];
	_about = [self field:@"Description"];
	_author = [self field:@"Author"];

	_preview = [[UIImageView alloc] initWithImage:[AGAIcon(@"picture", 34, AGAColor(AGA_TEXT), 1.6) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]];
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
	done.backgroundColor = AGAColor(AGA_GRAY);
	done.layer.cornerRadius = 10;
	[done.heightAnchor constraintEqualToConstant:44].active = YES;
	[done addTarget:self action:@selector(finish) forControlEvents:UIControlEventTouchUpInside];

	if (self.theme) {
		_name.text = self.theme[@"name"];
		_about.text = self.theme[@"description"];
		_author.text = self.theme[@"author"];
		_icon = self.theme[@"icon"];
		if (_icon) {
			_preview.contentMode = UIViewContentModeScaleAspectFill;
			_preview.image = [UIImage imageWithData:_icon];
			_file.text = @"Change image";
		}
		[done setTitle:@"Save" forState:UIControlStateNormal];
	}

	UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[[self caption:@"Project name"], _name, [self caption:@"Description"], _about, [self caption:@"Author"], _author, icon, done]];
	all.axis = UILayoutConstraintAxisVertical;
	all.spacing = 12;
	[all setCustomSpacing:6 afterView:all.arrangedSubviews[0]];
	[all setCustomSpacing:6 afterView:all.arrangedSubviews[2]];
	[all setCustomSpacing:6 afterView:all.arrangedSubviews[4]];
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
	if (!name.length) name = self.theme[@"name"] ?: [NSString stringWithFormat:@"Theme %lu", (unsigned long)AGAThemes().count + 1];
	NSMutableDictionary *theme = [self.theme mutableCopy] ?: [@{@"id": NSUUID.UUID.UUIDString, @"data": @{}} mutableCopy];
	theme[@"name"] = name;
	theme[@"description"] = _about.text ?: @"";
	theme[@"author"] = [_author.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	if (_icon) theme[@"icon"] = _icon;
	self.create(theme);
}
@end

#pragma mark - Preview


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
	NSString *by = [theme[@"author"] length] ? [@"by " stringByAppendingString:theme[@"author"]] : @"";
	for (NSString *line in @[by, about ?: @"", error ? [@"⚠\uFE0E " stringByAppendingString:error] : @""]) {
		if (!line.length) continue;
		UILabel *label = [UILabel new];
		label.text = line;
		label.numberOfLines = 0;
		label.font = [UIFont systemFontOfSize:15];
		label.textColor = [line hasPrefix:@"⚠"] ? UIColor.labelColor : UIColor.secondaryLabelColor;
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

@interface AGAThemeList () <UIPopoverPresentationControllerDelegate, UIDocumentPickerDelegate>
@end

@implementation AGAThemeList {
	UITableView *_table;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.navigationItem.title = @"";
	self.navigationItem.backButtonTitle = @"Back";
	// no action of its own, so touching + opens the menu
	UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithImage:AGAMenuIcon(@"plus") style:UIBarButtonItemStylePlain target:nil action:nil];
	add.accessibilityLabel = @"Add theme";
	__weak __typeof__(self) weakSelf = self;
	add.menu = [UIMenu menuWithChildren:@[
		[UIAction actionWithTitle:@"Create" image:AGAMenuIcon(@"square-plus") identifier:nil handler:^(UIAction *action) { [weakSelf create]; }],
		[UIAction actionWithTitle:@"Import" image:AGAMenuIcon(@"download") identifier:nil handler:^(UIAction *action) { [weakSelf pickTheme]; }],
	]];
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
		empty.text = @"No themes yet. Tap + to make or import one.";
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
- (void)pickTheme {
	UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
	picker.delegate = self;
	picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
	NSError *error = nil;
	if (urls.firstObject && !AGAImport(urls.firstObject, &error)) [self report:@"Couldn't import theme" error:error];
	// the picker handed over a copy of the file
	if (urls.firstObject) [NSFileManager.defaultManager removeItemAtURL:urls.firstObject error:nil];
	[self reload];
}
- (void)report:(NSString *)title error:(NSError *)error {
	AGAError(@"%@: %@", title, error);
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	alert.view.tintColor = AGAColor(AGA_TEXT);
	// the file picker may still be on its way out
	dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:alert animated:YES completion:nil]; });
}
- (void)export:(NSDictionary *)theme from:(UIView *)source {
	NSError *error = nil;
	NSURL *file = AGAExport(theme, &error);
	if (!file) {
		[self report:@"Couldn't export theme" error:error];
		return;
	}
	UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
	share.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	share.popoverPresentationController.sourceView = source;
	share.popoverPresentationController.sourceRect = source.bounds;
	[self presentViewController:share animated:YES completion:nil];
}
- (void)create {
	AGANewTheme *form = [AGANewTheme new];
	__weak __typeof__(self) weakSelf = self;
	form.create = ^(NSDictionary *theme) {
		AGASet(@"themes", [AGAThemes() arrayByAddingObject:theme]);
		[weakSelf dismissViewControllerAnimated:YES completion:^{ [weakSelf edit:theme]; }];
	};
	form.modalPresentationStyle = UIModalPresentationPopover;
	form.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
	[self presentForm:form];
}
- (void)presentForm:(AGANewTheme *)form {
	form.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	form.popoverPresentationController.delegate = self;
	[self presentViewController:form animated:YES completion:nil];
}
- (void)editMetadata:(NSDictionary *)theme from:(UIView *)source {
	AGANewTheme *form = [AGANewTheme new];
	form.theme = theme;
	__weak __typeof__(self) weakSelf = self;
	form.create = ^(NSDictionary *edited) {
		NSMutableArray *themes = [AGAThemes() mutableCopy];
		for (NSUInteger i = 0; i < themes.count; i++) {
			if (![themes[i][@"id"] isEqual:edited[@"id"]]) continue;
			// only the metadata, the drawing is left as it is now
			NSMutableDictionary *copy = [themes[i] mutableCopy];
			for (NSString *key in @[@"name", @"description", @"author", @"icon"]) copy[key] = edited[key];
			themes[i] = copy;
		}
		AGASet(@"themes", themes);
		[weakSelf dismissViewControllerAnimated:YES completion:^{ [weakSelf reload]; }];
	};
	form.modalPresentationStyle = UIModalPresentationPopover;
	form.popoverPresentationController.sourceView = source;
	form.popoverPresentationController.sourceRect = source.bounds;
	[self presentForm:form];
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
	editor.name = theme[@"name"];
	editor.apply = ^(NSDictionary *data) {
		AGASet(@"theme", data);
		AGASet(@"activeTheme", identifier);
	};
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
	[self open:AGAThemes()[path.row]];
}
- (void)open:(NSDictionary *)theme {
	if (AGAThemeError(theme)) return;
	[self edit:theme];
}
- (void)remove:(NSDictionary *)theme {
	NSMutableArray *themes = [AGAThemes() mutableCopy];
	[themes removeObject:theme];
	AGASet(@"themes", themes);
	if ([AGAGet(@"activeTheme", @"") isEqual:theme[@"id"]]) {
		AGASet(@"activeTheme", nil);
		AGASet(@"theme", nil);
	}
	[self reload];
}
- (void)apply:(NSDictionary *)theme {
	AGALog(@"applying theme %@ from menu", theme[@"id"]);
	AGASet(@"theme", theme[@"data"]);
	AGASet(@"activeTheme", theme[@"id"]);
	[self reload];
}
// hold a theme (3D Touch / long press) for a preview and a drop down menu
- (UIContextMenuConfiguration *)tableView:(UITableView *)table contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
	NSDictionary *theme = AGAThemes()[path.row];
	__weak __typeof__(self) weakSelf = self;
	__weak UITableView *weakTable = table;
	return [UIContextMenuConfiguration configurationWithIdentifier:theme[@"id"] previewProvider:nil actionProvider:^(NSArray<UIMenuElement *> *suggested) {
		NSMutableArray *actions = [NSMutableArray array];
		if (!AGAThemeError(theme)) {
			[actions addObject:[UIAction actionWithTitle:@"Apply" image:AGAMenuIcon(@"check") identifier:nil handler:^(UIAction *action) { [weakSelf apply:theme]; }]];
			[actions addObject:[UIAction actionWithTitle:@"Edit Metadata" image:AGAMenuIcon(@"pencil") identifier:nil handler:^(UIAction *action) {
				[weakSelf editMetadata:theme from:[weakTable cellForRowAtIndexPath:path] ?: weakTable];
			}]];
			[actions addObject:[UIAction actionWithTitle:@"Export" image:AGAMenuIcon(@"share") identifier:nil handler:^(UIAction *action) {
				[weakSelf export:theme from:[weakTable cellForRowAtIndexPath:path] ?: weakTable];
			}]];
		}
		UIAction *remove = [UIAction actionWithTitle:@"Delete" image:AGAMenuIcon(@"trash-2") identifier:nil handler:^(UIAction *action) { [weakSelf remove:theme]; }];
		[actions addObject:remove];
		return [UIMenu menuWithChildren:actions];
	}];
}
// swipe a theme to edit, export or delete it
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
	NSDictionary *theme = AGAThemes()[path.row];
	UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Delete" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
		done(YES);
		[self remove:theme];
	}];
	remove.backgroundColor = AGAColor(0x636366);
	NSMutableArray *actions = [NSMutableArray arrayWithObject:remove];
	if (!AGAThemeError(theme)) {
		UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Edit" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
			done(YES);
			[self edit:theme];
		}];
		edit.backgroundColor = AGAColor(AGA_GRAY);
		[actions addObject:edit];
		UIContextualAction *send = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Export" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
			done(YES);
			[self export:theme from:[table cellForRowAtIndexPath:path] ?: table];
		}];
		send.backgroundColor = AGAColor(0x3a3a3c);
		[actions addObject:send];
	}
	return [UISwipeActionsConfiguration configurationWithActions:actions];
}
@end
