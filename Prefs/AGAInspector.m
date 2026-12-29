#import "AGAInspector.h"
#import "AGAScriptPage.h"

// half height and undimmed, so the canvas stays visible and usable
static void AGAPresentSheet(UIViewController *parent, UIViewController *content) {
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:content];
	navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	UISheetPresentationController *sheet = navigation.sheetPresentationController;
	sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
	sheet.largestUndimmedDetentIdentifier = UISheetPresentationControllerDetentIdentifierMedium;
	sheet.prefersGrabberVisible = YES;
	[parent presentViewController:navigation animated:YES completion:nil];
}

static NSString *AGAName(NSDictionary *element) {
	NSDictionary *names = @{@"time": @"Clock", @"date": @"Date", @"shape": @"Shape", @"pen": @"Drawing", @"text": @"Text", @"picture": @"Photo"};
	NSDictionary *shapes = @{@"rect": @"Rectangle", @"square": @"Square", @"circle": @"Circle", @"star": @"Star"};
	NSString *type = element[@"type"];
	if ([element[@"kind"] isEqual:@"video"]) return @"Video";
	if ([element[@"kind"] isEqual:@"gif"]) return @"GIF";
	if ([type isEqual:@"shape"]) return shapes[element[@"shape"] ?: @"rect"] ?: @"Shape";
	if ([element[@"vector"] boolValue]) return @"Vector path";
	if ([type isEqual:@"text"]) return [NSString stringWithFormat:@"Text: %@", element[@"text"]];
	if ([type isEqual:@"audio"]) return element[@"name"] ?: @"Audio";
	if ([type isEqual:@"null"]) return element[@"name"] ?: @"Null";
	return names[type] ?: @"Layer";
}

@implementation AGAInspector {
	AGACanvas *_canvas;
	// each group is @[title, rows] or @[title, rows, footer], each row a dictionary
	NSArray<NSArray *> *_groups;
}

+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas {
	AGAInspector *inspector = [[AGAInspector alloc] initWithStyle:UITableViewStyleInsetGrouped];
	inspector->_canvas = canvas;
	AGAPresentSheet(parent, inspector);
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
}

// also runs on the way back from the script page
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	__weak __typeof__(self) weakSelf = self;
	_canvas.saved = ^{ [weakSelf rebuild]; };
	[self rebuild];
}

- (void)close {
	_canvas.saved = nil;
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	_canvas.saved = nil;
}

static NSDictionary *AGANumber(NSString *title, NSString *key, double min, double max, double step) {
	return @{@"title": title, @"key": key, @"min": @(min), @"max": @(max), @"step": @(step)};
}

static NSDictionary *AGAAction(NSString *title, NSString *action) {
	return @{@"title": title, @"action": action};
}

- (void)rebuild {
	NSDictionary *element = _canvas.selected;
	NSString *type = element[@"type"];
	BOOL label = [type isEqual:@"time"] || [type isEqual:@"date"];
	NSMutableArray *groups = [NSMutableArray array];
	if (!element) {
		self.title = @"Properties";
		[groups addObject:@[@"Canvas", @[AGAAction(@"Reset clock and date", @"reset")]]];
	} else if (AGAIsPlainNull(element)) {
		self.title = AGAName(element);
		[groups addObject:@[@"Size", @[AGANumber(@"Width", @"w", 1, 1e15, 1), AGANumber(@"Height", @"h", 1, 1e15, 1)]]];
		[groups addObject:@[@"Order", @[AGAAction(@"Bring forward", @"up"), AGAAction(@"Send backward", @"down"), AGAAction(@"Duplicate", @"copy"), AGAAction(@"Delete", @"delete")]]];
	} else {
		self.title = AGAName(element);
		[groups addObject:@[@"Position", @[AGANumber(@"X", @"x", -1e15, 1e15, 1), AGANumber(@"Y", @"y", -1e15, 1e15, 1)]]];
		if (label) [groups addObject:@[@"Size", @[AGANumber(@"Font size", @"font", 1, 1e15, 1)]]];
		else [groups addObject:@[@"Size", @[AGANumber(@"Width", @"w", 1, 1e15, 1), AGANumber(@"Height", @"h", 1, 1e15, 1)]]];
		NSMutableArray *look = [NSMutableArray arrayWithArray:@[@{@"title": @"Hide element", @"toggle": @"hidden"}, @{@"title": @"Lock element", @"toggle": @"locked"}, AGANumber(@"Opacity %", @"alpha", 0, 100, 5), AGANumber(@"Rotation °", @"rot", -1e15, 1e15, 5)]];
		BOOL round = [element[@"shape"] isEqual:@"circle"] || [element[@"shape"] isEqual:@"star"];
		if (([type isEqual:@"shape"] && !round) || [type isEqual:@"picture"]) [look addObject:AGANumber(@"Corner radius", @"radius", 0, 1e15, 2)];
		[groups addObject:@[@"Appearance", look]];
		if (![type isEqual:@"picture"]) {
			NSMutableArray *colors = [NSMutableArray array];
			NSArray *names = @[@"Gray", @"White", @"Orange", @"Pink", @"Green", @"Blue"];
			NSArray *values = @[@AGA_CLOCK, @0xffffff, @AGA_ORANGE, @AGA_PINK, @AGA_GREEN, @AGA_BLUE_FILL];
			for (NSUInteger i = 0; i < names.count; i++) [colors addObject:@{@"title": names[i], @"color": values[i]}];
			[groups addObject:@[@"Color", colors]];
		}
		if ([type isEqual:@"text"]) [groups addObject:@[@"Text", @[AGAAction(@"Edit text", @"text"), AGANumber(@"Font size", @"font", 1, 1e15, 1)]]];
		if ([type isEqual:@"pen"]) [groups addObject:@[@"Stroke", @[AGANumber(@"Line width", @"line", 1, 1e15, 1)]]];
		if ([type isEqual:@"picture"]) {
			[groups addObject:@[@"Zoom inside frame", @[AGANumber(@"Zoom %", @"zoom", 1, 1e15, 10), AGANumber(@"Offset X", @"panX", -1e15, 1e15, 5), AGANumber(@"Offset Y", @"panY", -1e15, 1e15, 5)]]];
			if (element[@"media"]) {
				NSMutableArray *playback = [NSMutableArray arrayWithObject:AGANumber(@"Speed %", @"speed", 1, 1e15, 25)];
				if ([element[@"kind"] isEqual:@"video"]) [playback addObject:@{@"title": @"Volume", @"slider": @"volume"}];
				[groups addObject:@[@"Playback", playback]];
			}
		}
		if ([type isEqual:@"shape"]) {
			NSMutableArray *shapes = [NSMutableArray array];
			for (NSArray *choice in @[@[@"rect", @"Rectangle"], @[@"square", @"Square"], @[@"circle", @"Circle"], @[@"star", @"Star"]]) {
				[shapes addObject:@{@"title": choice[1], @"shape": choice[0]}];
			}
			[groups addObject:@[@"Shape", shapes]];
		}
		BOOL bottom = [_canvas.elements indexOfObjectIdenticalTo:(NSMutableDictionary *)element] == 0;
		[groups addObject:@[@"Masking", @[bottom ? @{@"title": @"Clip to layer below", @"detail": @"No layer below"} : @{@"title": @"Clip to layer below", @"toggle": @"clip"}],
			@"Shows this layer only inside the shape of the layer under it."]];
		// the keyframe system is not built yet, this is where it goes
		[groups addObject:@[@"Animation", @[@{@"title": @"Keyframes", @"detail": @"Coming soon"}]]];
		[groups addObject:@[@"Script", @[AGAAction(@"Edit and run script", @"script")], @"Lua, for this element only. Runs from here, or by itself on the AOD with a trigger."]];
		[groups addObject:@[@"Order", @[AGAAction(@"Bring forward", @"up"), AGAAction(@"Send backward", @"down"), AGAAction(@"Duplicate", @"copy"), AGAAction(@"Delete", @"delete")]]];
	}
	_groups = groups;
	[self.tableView reloadData];
}

- (double)current:(NSString *)key {
	NSMutableDictionary *element = _canvas.selected;
	CGRect frame = [_canvas frameOf:element];
	if ([key isEqual:@"x"]) return frame.origin.x;
	if ([key isEqual:@"y"]) return frame.origin.y;
	if ([key isEqual:@"w"]) return frame.size.width;
	if ([key isEqual:@"h"]) return frame.size.height;
	return [_canvas value:key of:element];
}

- (void)set:(NSString *)key to:(double)value {
	NSMutableDictionary *element = _canvas.selected;
	if (!element) return;
	if ([@[@"x", @"y", @"w", @"h"] containsObject:key]) {
		CGRect frame = [_canvas frameOf:element];
		if ([key isEqual:@"x"]) frame.origin.x = value;
		if ([key isEqual:@"y"]) frame.origin.y = value;
		if ([key isEqual:@"w"]) frame.size.width = value;
		if ([key isEqual:@"h"]) frame.size.height = value;
		[_canvas setFrame:frame of:element];
	} else if ([key isEqual:@"font"] && [element[@"type"] isEqual:@"text"]) {
		// text is sized by its box
		CGRect frame = [_canvas frameOf:element];
		double scale = value * 1.2 / MAX(frame.size.height, 1);
		frame.size = CGSizeMake(frame.size.width * scale, value * 1.2);
		[_canvas setFrame:frame of:element];
	} else if ([key isEqual:@"clip"] && !value) {
		[_canvas maskLayer:element with:nil];
	} else {
		element[key] = @(value);
	}
	if (AGALocksAspect(element) && ([key isEqual:@"w"] || [key isEqual:@"h"])) element[@"w"] = element[@"h"] = @(value);
	[_canvas save];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
	return _groups.count;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return [_groups[section][1] count];
}

- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
	return _groups[section][0];
}

- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
	return _groups[section].count > 2 ? _groups[section][2] : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
	return _groups[path.section][1][path.row][@"element"] ? 56 : UITableViewAutomaticDimension;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	NSDictionary *row = _groups[path.section][1][path.row];
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
	cell.textLabel.text = row[@"title"];
	if (row[@"element"]) {
		cell.imageView.image = [_canvas thumbnailOf:row[@"element"] side:44];
		if ([_canvas maskOf:row[@"element"]]) cell.indentationLevel = 2;
	} else if (row[@"slider"]) {
		NSString *key = row[@"slider"], *title = row[@"title"];
		NSMutableDictionary *element = _canvas.selected;
		UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 180, 34)];
		slider.maximumValue = 100;
		slider.value = [_canvas value:key of:element];
		slider.accessibilityLabel = title;
		cell.textLabel.text = [NSString stringWithFormat:@"%@ %.0f%%", title, slider.value];
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		cell.accessoryView = slider;
		__weak AGACanvas *canvas = _canvas;
		__weak UITableViewCell *weakCell = cell;
		// heard while dragging, saved on release, because saving rebuilds this table
		[slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
			UISlider *sender = (UISlider *)action.sender;
			element[key] = @(sender.value);
			weakCell.textLabel.text = [NSString stringWithFormat:@"%@ %ld%%", title, lroundf(sender.value)];
			[canvas setNeedsDisplay];
			if (!sender.isTracking) [canvas save];
		}] forControlEvents:UIControlEventValueChanged];
		[slider addAction:[UIAction actionWithHandler:^(UIAction *action) {
			UISlider *sender = (UISlider *)action.sender;
			// free while dragging, whole number once let go
			[sender setValue:roundf(sender.value) animated:YES];
			element[key] = @(lroundf(sender.value));
			[canvas save];
		}] forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
	} else if (row[@"detail"]) {
		cell.detailTextLabel.text = row[@"detail"];
		cell.textLabel.textColor = UIColor.secondaryLabelColor;
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
	} else if (row[@"shape"]) {
		if ([row[@"shape"] isEqual:_canvas.selected[@"shape"] ?: @"rect"]) cell.accessoryType = UITableViewCellAccessoryCheckmark;
	} else if (row[@"step"]) {
		double value = [self current:row[@"key"]];
		cell.textLabel.text = [NSString stringWithFormat:@"%@   %.0f", row[@"title"], value];
		UIStepper *stepper = [UIStepper new];
		stepper.minimumValue = [row[@"min"] doubleValue];
		stepper.maximumValue = [row[@"max"] doubleValue];
		stepper.stepValue = [row[@"step"] doubleValue];
		stepper.value = value;
		NSString *key = row[@"key"];
		__weak __typeof__(self) weakSelf = self;
		[stepper addAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf set:key to:((UIStepper *)action.sender).value]; }] forControlEvents:UIControlEventValueChanged];
		cell.accessoryView = stepper;
	} else if (row[@"toggle"]) {
		UISwitch *toggle = [UISwitch new];
		toggle.on = [row[@"toggle"] isEqual:@"clip"] ? [_canvas maskOf:_canvas.selected] != nil : [_canvas.selected[row[@"toggle"]] boolValue];
		NSString *key = row[@"toggle"];
		__weak __typeof__(self) weakSelf = self;
		[toggle addAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf set:key to:((UISwitch *)action.sender).on]; }] forControlEvents:UIControlEventValueChanged];
		cell.accessoryView = toggle;
	} else if (row[@"color"]) {
		UIView *swatch = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 28, 28)];
		swatch.backgroundColor = AGAColor([row[@"color"] unsignedIntValue]);
		swatch.layer.cornerRadius = 7;
		cell.accessoryView = swatch;
		if ((uint32_t)[_canvas value:@"color" of:_canvas.selected] == [row[@"color"] unsignedIntValue]) cell.textLabel.text = [row[@"title"] stringByAppendingString:@" ✓"];
	}
	return cell;
}

// tapping a number row lets you type an exact value
- (void)ask:(NSString *)title current:(NSString *)current done:(void (^)(NSString *))done {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.text = current;
		field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
	}];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		if (weakAlert.textFields.firstObject.text.length) done(weakAlert.textFields.firstObject.text);
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	NSDictionary *row = _groups[path.section][1][path.row];
	NSString *action = row[@"action"];
	if (row[@"element"]) {
		_canvas.tool = @"move";
		_canvas.selected = row[@"element"];
	} else if (row[@"shape"]) {
		[_canvas setShape:row[@"shape"] of:_canvas.selected];
	} else if (row[@"color"]) {
		[self set:@"color" to:[row[@"color"] doubleValue]];
	} else if (row[@"step"]) {
		[self ask:row[@"title"] current:[NSString stringWithFormat:@"%.0f", [self current:row[@"key"]]] done:^(NSString *text) {
			[self set:row[@"key"] to:MIN([row[@"max"] doubleValue], MAX([row[@"min"] doubleValue], text.doubleValue))];
		}];
	} else if ([action isEqual:@"text"]) {
		[self ask:@"Text" current:_canvas.selected[@"text"] done:^(NSString *text) {
			self->_canvas.selected[@"text"] = text;
			[self->_canvas save];
		}];
	} else if ([action isEqual:@"script"]) {
		[self.navigationController pushViewController:[[AGAScriptPage alloc] initWithCanvas:_canvas element:_canvas.selected] animated:YES];
		return;
	} else if ([action isEqual:@"reset"]) {
		[_canvas reset];
	} else if ([action isEqual:@"up"]) {
		[_canvas moveSelected:1];
	} else if ([action isEqual:@"down"]) {
		[_canvas moveSelected:-1];
	} else if ([action isEqual:@"copy"]) {
		[_canvas duplicateSelected];
	} else if ([action isEqual:@"delete"]) {
		[_canvas removeSelected];
	}
	[self rebuild];
}

@end
