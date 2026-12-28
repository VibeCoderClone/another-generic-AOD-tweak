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
		self.title = @"Layers";
		NSMutableArray *layers = [NSMutableArray array];
		for (NSMutableDictionary *layer in _canvas.elements.reverseObjectEnumerator) {
			NSString *title = AGAName(layer);
			if ([_canvas flag:@"hidden" of:layer]) title = [title stringByAppendingString:@" (hidden)"];
			if ([_canvas maskOf:layer]) title = [title stringByAppendingString:@" (masked)"];
			[layers addObject:@{@"title": title, @"element": layer}];
		}
		[groups addObject:@[@"Tap one to edit it", layers]];
		[groups addObject:@[@"Canvas", @[AGAAction(@"Reset clock and date", @"reset")]]];
	} else if (AGAIsPlainNull(element)) {
		self.title = AGAName(element);
		[groups addObject:@[@"Size", @[AGANumber(@"Width", @"w", 10, 2000, 1), AGANumber(@"Height", @"h", 10, 2000, 1)]]];
		[groups addObject:@[@"Layer", @[AGAAction(@"Bring forward", @"up"), AGAAction(@"Send backward", @"down"), AGAAction(@"Duplicate", @"copy"), AGAAction(@"Delete", @"delete")]]];
		[groups addObject:@[@"", @[AGAAction(@"Show all layers", @"layers")]]];
	} else {
		self.title = AGAName(element);
		[groups addObject:@[@"Position", @[AGANumber(@"X", @"x", -1000, 2000, 1), AGANumber(@"Y", @"y", -1000, 2000, 1)]]];
		if (label) [groups addObject:@[@"Size", @[AGANumber(@"Font size", @"font", 8, 200, 1)]]];
		else [groups addObject:@[@"Size", @[AGANumber(@"Width", @"w", 10, 2000, 1), AGANumber(@"Height", @"h", 10, 2000, 1)]]];
		NSMutableArray *look = [NSMutableArray arrayWithArray:@[@{@"title": @"Hide element", @"toggle": @"hidden"}, AGANumber(@"Opacity %", @"alpha", 0, 100, 5), AGANumber(@"Rotation °", @"rot", -180, 180, 5)]];
		BOOL round = [element[@"shape"] isEqual:@"circle"] || [element[@"shape"] isEqual:@"star"];
		if (([type isEqual:@"shape"] && !round) || [type isEqual:@"picture"]) [look addObject:AGANumber(@"Corner radius", @"radius", 0, 200, 2)];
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
			if (element[@"media"]) {
				NSMutableArray *playback = [NSMutableArray arrayWithObject:AGANumber(@"Speed %", @"speed", 25, 200, 25)];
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
			element[key] = @(lroundf(sender.value));
			weakCell.textLabel.text = [NSString stringWithFormat:@"%@ %ld%%", title, lroundf(sender.value)];
			[canvas setNeedsDisplay];
			if (!sender.isTracking) [canvas save];
		}] forControlEvents:UIControlEventValueChanged];
		[slider addAction:[UIAction actionWithHandler:^(UIAction *action) { [canvas save]; }] forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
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
	} else if ([action isEqual:@"layers"]) {
		_canvas.selected = nil;
	}
	[self rebuild];
}

@end

#pragma mark - Layers

@interface AGALayers () <UITableViewDragDelegate>
@end

@implementation AGALayers {
	AGACanvas *_canvas;
	void (^_picked)(void);
	UISegmentedControl *_tabs;
}

+ (void)presentFrom:(UIViewController *)parent canvas:(AGACanvas *)canvas picked:(void (^)(void))picked {
	AGALayers *layers = [[AGALayers alloc] initWithStyle:UITableViewStyleInsetGrouped];
	layers->_canvas = canvas;
	layers->_picked = picked;
	AGAPresentSheet(parent, layers);
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Layers";
	_tabs = [[UISegmentedControl alloc] initWithItems:@[@"Layers", @"View"]];
	_tabs.selectedSegmentIndex = 0;
	__weak __typeof__(self) tabOwner = self;
	[_tabs addAction:[UIAction actionWithHandler:^(UIAction *action) {
		[tabOwner.tableView reloadData];
	}] forControlEvents:UIControlEventValueChanged];
	self.navigationItem.titleView = _tabs;
	self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
	UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addGroup)];
	add.accessibilityLabel = @"New group";
	self.navigationItem.rightBarButtonItem = add;
	self.tableView.dragDelegate = self;
	self.tableView.dragInteractionEnabled = YES;
	self.tableView.rowHeight = 56;
}

// set on every appearance: a cancelled swipe-down also runs viewWillDisappear
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	__weak __typeof__(self) weakSelf = self;
	_canvas.saved = ^{ [weakSelf.tableView reloadData]; };
	[self.tableView reloadData];
}

- (void)close {
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	_canvas.saved = nil;
}

- (void)addGroup {
	// show where it went
	_tabs.selectedSegmentIndex = 0;
	[_canvas addGroup];
	[self.tableView reloadData];
	// empty groups are listed first, the newest on top
	[self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
}

// front first, a row is either a layer or a group (no "type")
- (NSArray<NSMutableDictionary *> *)rows {
	return AGALayerRows(_canvas.elements, _canvas.groups);
}

- (NSMutableDictionary *)rowAt:(NSInteger)row {
	return [self rows][row];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	// the View tab is empty for now
	return _tabs.selectedSegmentIndex ? 0 : [self rows].count;
}

- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
	if (_tabs.selectedSegmentIndex) return nil;
	return @"Hold and drag to reorder, drag onto a group to add to it. Swipe left to delete, right to mask the layer below. Hold without moving for more. Tap a group to fold it.";
}

- (UIButton *)toggle:(NSString *)key of:(NSMutableDictionary *)element on:(NSString *)on off:(NSString *)off x:(CGFloat)x {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	button.frame = CGRectMake(x, 0, 44, 44);
	[button setImage:AGAMenuIcon([element[key] boolValue] ? on : off) forState:UIControlStateNormal];
	button.accessibilityLabel = key;
	button.tintColor = [element[key] boolValue] ? UIColor.systemOrangeColor : UIColor.systemGrayColor;
	__weak AGACanvas *canvas = _canvas;
	__weak __typeof__(self) weakSelf = self;
	[button addAction:[UIAction actionWithHandler:^(UIAction *action) {
		element[key] = @(![element[key] boolValue]);
		[canvas save];
		[weakSelf.tableView reloadData];
	}] forControlEvents:UIControlEventTouchUpInside];
	return button;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	NSMutableDictionary *element = [self rowAt:path.row];
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
	if (!element[@"type"]) {
		NSUInteger count = AGAMembers(_canvas.elements, element).count;
		BOOL folded = [element[@"collapsed"] boolValue];
		cell.textLabel.text = element[@"name"];
		cell.detailTextLabel.text = count ? [NSString stringWithFormat:@"%lu layer%@%@", (unsigned long)count, count == 1 ? @"" : @"s", folded ? @", folded" : @""] : @"Empty, drag a layer onto it";
		cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
		cell.imageView.image = AGAMenuIcon(folded || !count ? @"folder" : @"folder-open");
		cell.accessoryView = [self togglesFor:element];
		return cell;
	}
	cell.textLabel.text = AGAName(element);
	UIImage *thumbnail = [_canvas thumbnailOf:element side:44];
	if (AGAGroupOf(_canvas.groups, element)) {
		// indentation leaves the image where it is, so pad the image itself,
		// which pushes the text along with it
		thumbnail = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(68, 44)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
			[thumbnail drawAtPoint:CGPointMake(24, 0)];
		}];
	}
	cell.imageView.image = thumbnail;
	NSDictionary *mask = [_canvas maskOf:element];
	if (mask) {
		// name the mask, it may be anywhere in the list after reordering
		cell.detailTextLabel.text = [@"↳ Masked by " stringByAppendingString:AGAName(mask)];
		cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
	}
	if (element == _canvas.selected) cell.textLabel.textColor = self.view.tintColor;
	cell.accessoryView = [self togglesFor:element];
	return cell;
}

// lock and eye, the same for a layer and a group
- (UIView *)togglesFor:(NSMutableDictionary *)item {
	UIView *toggles = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 88, 44)];
	[toggles addSubview:[self toggle:@"locked" of:item on:@"lock" off:@"lock-open" x:0]];
	[toggles addSubview:[self toggle:@"hidden" of:item on:@"eye-off" off:@"eye" x:44]];
	return toggles;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	NSMutableDictionary *row = [self rowAt:path.row];
	if (!row[@"type"]) {
		// folding is only how the list looks, it is saved along with the next edit
		row[@"collapsed"] = @(![row[@"collapsed"] boolValue]);
		[table reloadData];
		return;
	}
	_canvas.tool = @"move";
	_canvas.selected = row;
	if (_picked) _picked();
	[table reloadData];
}

- (NSArray<UIDragItem *> *)tableView:(UITableView *)table itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)path {
	return @[[[UIDragItem alloc] initWithItemProvider:[NSItemProvider new]]];
}

- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path {
	// an empty group has no place in the stack to move
	NSDictionary *row = [self rowAt:path.row];
	return row[@"type"] || AGAMembers(_canvas.elements, row).count;
}

- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
	[_canvas moveRow:from.row toRow:to.row];
	// the rows may have regrouped, show them once UIKit has finished the drop
	dispatch_async(dispatch_get_main_queue(), ^{ [table reloadData]; });
}

// releases a mask or a masked layer, otherwise masks the layer below with this one
- (void)toggleMask:(NSMutableDictionary *)element {
	if ([_canvas isMatte:element]) {
		for (NSMutableDictionary *other in [_canvas.elements copy]) {
			if ([_canvas maskOf:other] == element) [_canvas maskLayer:other with:nil];
		}
	} else if ([_canvas maskOf:element]) {
		[_canvas maskLayer:element with:nil];
	} else {
		NSUInteger index = [_canvas.elements indexOfObjectIdenticalTo:element];
		if (index != NSNotFound && index) [_canvas maskLayer:_canvas.elements[index - 1] with:element];
	}
	[self.tableView reloadData];
}

// hold a layer for its menu
- (UIContextMenuConfiguration *)tableView:(UITableView *)table contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
	NSMutableDictionary *element = [self rowAt:path.row];
	if (!element[@"type"]) return [self menuForGroup:element];
	BOOL bottom = [_canvas.elements indexOfObjectIdenticalTo:element] == 0;
	BOOL masking = [_canvas isMatte:element] || [_canvas maskOf:element];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray<UIMenuElement *> *suggested) {
		UIAction *(^item)(NSString *, NSString *, void (^)(void)) = ^(NSString *title, NSString *icon, void (^run)(void)) {
			return [UIAction actionWithTitle:title image:AGAMenuIcon(icon) identifier:nil handler:^(UIAction *action) {
				run();
				[self.tableView reloadData];
			}];
		};
		void (^flip)(NSString *) = ^(NSString *key) {
			element[key] = @(![element[key] boolValue]);
			[self->_canvas save];
		};
		UIAction *mask = item(masking ? @"Remove mask" : @"Masking layer below", @"layers", ^{ [self toggleMask:element]; });
		if (bottom && !masking) mask.attributes = UIMenuElementAttributesDisabled;
		UIAction *remove = item(@"Delete", @"trash-2", ^{
			self->_canvas.selected = element;
			[self->_canvas removeSelected];
		});
		remove.attributes = UIMenuElementAttributesDestructive;
		NSDictionary *current = AGAGroupOf(self->_canvas.groups, element);
		NSMutableArray *targets = [NSMutableArray array];
		for (NSDictionary *group in self->_canvas.groups) {
			if (group != current) [targets addObject:item(group[@"name"], @"folder", ^{ [self->_canvas setGroup:group of:element]; })];
		}
		if (current) [targets addObject:item(@"Remove from group", @"folder-open", ^{ [self->_canvas setGroup:nil of:element]; })];
		UIMenu *move = [UIMenu menuWithTitle:@"Move to group" image:AGAMenuIcon(@"folder") identifier:nil options:0 children:targets];
		NSArray *first = targets.count ? @[mask, move] : @[mask];
		return [UIMenu menuWithChildren:[first arrayByAddingObjectsFromArray:@[
			item(@"Duplicate", @"square-plus", ^{
				self->_canvas.selected = element;
				[self->_canvas duplicateSelected];
			}),
			item([element[@"hidden"] boolValue] ? @"Show" : @"Hide", @"eye", ^{ flip(@"hidden"); }),
			item([element[@"locked"] boolValue] ? @"Unlock" : @"Lock", @"lock", ^{ flip(@"locked"); }),
			remove]]];
	}];
}

- (void)renameGroup:(NSMutableDictionary *)group {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rename group" message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = group[@"name"]; }];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		NSString *name = weakAlert.textFields.firstObject.text;
		if (!name.length) return;
		group[@"name"] = name;
		[self->_canvas save];
		[self.tableView reloadData];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (UIContextMenuConfiguration *)menuForGroup:(NSMutableDictionary *)group {
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray<UIMenuElement *> *suggested) {
		UIAction *(^item)(NSString *, NSString *, void (^)(void)) = ^(NSString *title, NSString *icon, void (^run)(void)) {
			return [UIAction actionWithTitle:title image:AGAMenuIcon(icon) identifier:nil handler:^(UIAction *action) {
				run();
				[self.tableView reloadData];
			}];
		};
		UIAction *remove = item(@"Delete group and layers", @"trash-2", ^{ [self->_canvas removeGroup:group withLayers:YES]; });
		remove.attributes = UIMenuElementAttributesDestructive;
		return [UIMenu menuWithChildren:@[
			item(@"Rename", @"type", ^{ [self renameGroup:group]; }),
			item(@"Ungroup", @"folder-open", ^{ [self->_canvas removeGroup:group withLayers:NO]; }),
			remove]];
	}];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)table leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
	NSMutableDictionary *element = [self rowAt:path.row];
	if (!element[@"type"]) return [UISwipeActionsConfiguration configurationWithActions:@[]];
	BOOL masking = [_canvas isMatte:element] || [_canvas maskOf:element];
	// the bottom layer has nothing under it to mask
	if (!masking && [_canvas.elements indexOfObjectIdenticalTo:element] == 0) return [UISwipeActionsConfiguration configurationWithActions:@[]];
	UIContextualAction *mask = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:masking ? @"Unmask" : @"Mask" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
		done(YES);
		[self toggleMask:element];
	}];
	mask.backgroundColor = AGAColor(AGA_BLUE_FILL);
	return [UISwipeActionsConfiguration configurationWithActions:@[mask]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
	NSMutableDictionary *element = [self rowAt:path.row];
	if (!element[@"type"]) {
		UIContextualAction *ungroup = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Ungroup" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
			done(YES);
			[self->_canvas removeGroup:element withLayers:NO];
			[self.tableView reloadData];
		}];
		return [UISwipeActionsConfiguration configurationWithActions:@[ungroup]];
	}
	UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
		self->_canvas.selected = element;
		done(YES);
		[self->_canvas removeSelected];
	}];
	return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}

@end
