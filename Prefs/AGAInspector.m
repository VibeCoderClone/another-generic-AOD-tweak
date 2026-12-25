#import "AGAInspector.h"

@implementation AGAInspector {
	AGACanvas *_canvas;
	// each group is @[title, rows], each row a dictionary
	NSArray<NSArray *> *_groups;
}

+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas {
	AGAInspector *inspector = [[AGAInspector alloc] initWithStyle:UITableViewStyleInsetGrouped];
	inspector->_canvas = canvas;
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:inspector];
	navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	// half height and undimmed, so the canvas stays visible and usable
	UISheetPresentationController *sheet = navigation.sheetPresentationController;
	sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
	sheet.largestUndimmedDetentIdentifier = UISheetPresentationControllerDetentIdentifierMedium;
	sheet.prefersGrabberVisible = YES;
	[parent presentViewController:navigation animated:YES completion:nil];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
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

- (NSString *)nameOf:(NSDictionary *)element {
	NSDictionary *names = @{@"time": @"Clock", @"date": @"Date", @"shape": @"Shape", @"pen": @"Drawing", @"text": @"Text", @"picture": @"Photo"};
	NSString *name = element[@"widget"] ? @"Widget" : ([element[@"kind"] isEqual:@"video"] ? @"Video" : ([element[@"kind"] isEqual:@"gif"] ? @"GIF" : names[element[@"type"]]));
	return [element[@"type"] isEqual:@"text"] ? [NSString stringWithFormat:@"%@: %@", name, element[@"text"]] : name;
}

- (void)rebuild {
	NSDictionary *element = _canvas.selected;
	NSString *type = element[@"type"];
	BOOL label = [type isEqual:@"time"] || [type isEqual:@"date"];
	NSMutableArray *groups = [NSMutableArray array];
	if (!element) {
		self.title = @"Layers";
		NSMutableArray *layers = [NSMutableArray array];
		for (NSMutableDictionary *layer in _canvas.elements.reverseObjectEnumerator) {
			NSString *title = [self nameOf:layer];
			if ([layer[@"hidden"] boolValue]) title = [title stringByAppendingString:@" (hidden)"];
			[layers addObject:@{@"title": title, @"element": layer}];
		}
		[groups addObject:@[@"Tap one to edit it", layers]];
		[groups addObject:@[@"Canvas", @[AGAAction(@"Reset clock, date and widgets", @"reset")]]];
	} else {
		self.title = [self nameOf:element];
		[groups addObject:@[@"Position", @[AGANumber(@"X", @"x", -1000, 2000, 1), AGANumber(@"Y", @"y", -1000, 2000, 1)]]];
		if (label) [groups addObject:@[@"Size", @[AGANumber(@"Font size", @"font", 8, 200, 1)]]];
		else [groups addObject:@[@"Size", @[AGANumber(@"Width", @"w", 10, 2000, 1), AGANumber(@"Height", @"h", 10, 2000, 1)]]];
		NSMutableArray *look = [NSMutableArray arrayWithArray:@[@{@"title": @"Hide element", @"toggle": @"hidden"}, AGANumber(@"Opacity %", @"alpha", 0, 100, 5), AGANumber(@"Rotation °", @"rot", -180, 180, 5)]];
		if ([type isEqual:@"shape"] || [type isEqual:@"picture"]) [look addObject:AGANumber(@"Corner radius", @"radius", 0, 200, 2)];
		[groups addObject:@[@"Appearance", look]];
		if (![type isEqual:@"picture"]) {
			NSMutableArray *colors = [NSMutableArray array];
			NSArray *names = @[@"Gray", @"White", @"Orange", @"Pink", @"Green", @"Blue"];
			NSArray *values = @[@AGA_CLOCK, @0xffffff, @AGA_ORANGE, @AGA_PINK, @AGA_GREEN, @AGA_BLUE_FILL];
			for (NSUInteger i = 0; i < names.count; i++) [colors addObject:@{@"title": names[i], @"color": values[i]}];
			[groups addObject:@[@"Color", colors]];
		}
		if ([type isEqual:@"text"]) [groups addObject:@[@"Text", @[AGAAction(@"Edit text", @"text"), AGANumber(@"Font size", @"font", 8, 200, 1)]]];
		if ([type isEqual:@"pen"]) [groups addObject:@[@"Stroke", @[AGANumber(@"Line width", @"line", 1, 40, 1)]]];
		if ([type isEqual:@"picture"]) {
			[groups addObject:@[@"Zoom inside frame", @[AGANumber(@"Zoom %", @"zoom", 100, 500, 10), AGANumber(@"Offset X", @"panX", -1000, 1000, 5), AGANumber(@"Offset Y", @"panY", -1000, 1000, 5)]]];
			if (element[@"media"]) [groups addObject:@[@"Playback", @[AGANumber(@"Speed %", @"speed", 25, 200, 25)]]];
		}
		[groups addObject:@[@"Layer", @[AGAAction(@"Bring forward", @"up"), AGAAction(@"Send backward", @"down"), AGAAction(@"Duplicate", @"copy"), AGAAction(@"Delete", @"delete")]]];
		[groups addObject:@[@"", @[AGAAction(@"Show all layers", @"layers")]]];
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
	} else {
		element[key] = @(value);
	}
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

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	NSDictionary *row = _groups[path.section][1][path.row];
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
	cell.textLabel.text = row[@"title"];
	if (row[@"step"]) {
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
		toggle.on = [_canvas.selected[row[@"toggle"]] boolValue];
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
	} else if ([action isEqual:@"layers"]) {
		_canvas.selected = nil;
	}
	[self rebuild];
}

@end
