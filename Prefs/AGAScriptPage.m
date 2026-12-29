#import "AGAScriptPage.h"
#import "AGAScript.h"
#import "AGALog.h"

@implementation AGAScriptPage {
	AGACanvas *_canvas;
	NSMutableDictionary *_element;
	UITextView *_source, *_output;
	UIBarButtonItem *_triggers;
	BOOL _running;
	// so an older preview doesn't end a newer one
	NSUInteger _preview;
}

- (instancetype)initWithCanvas:(AGACanvas *)canvas element:(NSMutableDictionary *)element {
	if ((self = [super init])) {
		_canvas = canvas;
		_element = element;
	}
	return self;
}

- (UITextView *)textView {
	UITextView *view = [UITextView new];
	view.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
	view.backgroundColor = AGAColor(0x1c1c1e);
	view.layer.cornerRadius = 10;
	view.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:view];
	return view;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Script";
	self.view.backgroundColor = UIColor.systemBackgroundColor;
	UIBarButtonItem *run = [[UIBarButtonItem alloc] initWithImage:AGAMenuIcon(@"play") style:UIBarButtonItemStyleDone target:self action:@selector(run)];
	run.accessibilityLabel = @"Run";
	_triggers = [[UIBarButtonItem alloc] initWithTitle:@"Triggers" menu:[self triggerMenu]];
	UIBarButtonItem *name = [[UIBarButtonItem alloc] initWithTitle:@"Name" style:UIBarButtonItemStylePlain target:self action:@selector(rename)];
	self.navigationItem.rightBarButtonItems = @[run, _triggers, name];

	_source = [self textView];
	_source.text = _element[@"script"] ?: @"print(\"hello from aga\")";
	_source.accessibilityLabel = @"Lua script";
	// code must stay as typed
	_source.autocorrectionType = UITextAutocorrectionTypeNo;
	_source.autocapitalizationType = UITextAutocapitalizationTypeNone;
	_source.smartQuotesType = UITextSmartQuotesTypeNo;
	_source.smartDashesType = UITextSmartDashesTypeNo;
	_source.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
	_source.spellCheckingType = UITextSpellCheckingTypeNo;

	_output = [self textView];
	_output.editable = NO;
	_output.textColor = UIColor.secondaryLabelColor;
	_output.text = @"Output shows here.";
	_output.accessibilityLabel = @"Script output";

	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[_source.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
		[_source.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
		[_source.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
		[_output.topAnchor constraintEqualToAnchor:_source.bottomAnchor constant:8],
		[_output.leadingAnchor constraintEqualToAnchor:_source.leadingAnchor],
		[_output.trailingAnchor constraintEqualToAnchor:_source.trailingAnchor],
		[_output.heightAnchor constraintEqualToAnchor:_source.heightAnchor multiplier:0.6],
		// stays above the keyboard
		[_output.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-8],
	]];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	UISheetPresentationController *sheet = self.navigationController.sheetPresentationController;
	[sheet animateChanges:^{ sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge; }];
	if (AGAScriptHasTriggers(_element) && (AGAScriptPermissions([self item]) & [self needed]) != [self needed]) {
		_output.text = @"Triggers are on, but this version of the script isn't allowed yet. Tap ▶ to allow it.";
	}
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[_canvas clearAnimations];
	[self store];
}

// the untouched example is only saved if a trigger is going to run it
- (void)store {
	NSString *old = _element[@"script"], *text = _source.text;
	BOOL example = !old && [text isEqualToString:@"print(\"hello from aga\")"] && !AGAScriptHasTriggers(_element);
	if (example || text == old || [text isEqualToString:old]) return;
	_element[@"script"] = text.length ? [text copy] : nil;
	// keeps presistStorage with the element when its script is edited
	if (text.length && !_element[@"uid"]) _element[@"uid"] = NSUUID.UUID.UUIDString;
	[_canvas save];
}

// what aga:FindFirstChild looks for
- (void)rename {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Element name" message:@"Scripts find it with aga:FindFirstChild(name)." preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = self->_element[@"name"]; }];
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		NSString *name = weakAlert.textFields.firstObject.text;
		self->_element[@"name"] = name.length ? name : nil;
		[self->_canvas save];
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:alert animated:YES completion:nil];
}

- (NSDictionary *)item {
	return [_canvas scriptItemOf:_element script:_source.text];
}

- (AGAPermission)needed {
	return AGAScriptNeeds([self item], AGAScriptHasTriggers(_element));
}

// asks once for each version of the script, only when it could actually run
- (void)allow:(void (^)(void))then {
	NSDictionary *item = [self item];
	AGAPermission needed = [self needed];
	if (![AGAGet(@"scripting", @NO) boolValue] || !_source.text.length || (AGAScriptPermissions(item) & needed) == needed) {
		then();
		return;
	}
	BOOL automatic = needed & AGAPermissionAuto;
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:automatic ? @"Run this script automatically?" : @"Run this script?"
		message:[NSString stringWithFormat:@"%@Only allow scripts you trust. You are asked again when the script or theme name changes.\n\n%@",
			automatic ? @"Its triggers will run it on the AOD without asking again. " : @"", AGAScriptNotice(item)]
		preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Allow" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		// elements with the same script share a grant, so never take any away
		AGAScriptSetPermissions(item, needed | AGAScriptPermissions(item));
		then();
	}]];
	alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)run {
	[self.view endEditing:YES];
	[self store];
	[self allow:^{ [self show]; }];
}

// off the main thread, a script may be waiting for the network
- (void)show {
	if (_running) return;
	_running = YES;
	// every run starts from the theme's own values
	[_canvas clearAnimations];
	NSDictionary *item = [self item];
	_output.textColor = UIColor.secondaryLabelColor;
	_output.text = @"Running…";
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSString *error = nil, *shown = nil;
		NSArray<NSDictionary *> *changes = nil;
		NSString *printed = AGAScriptRunEvent(item, @"run", 1, &shown, &changes, &error);
		dispatch_async(dispatch_get_main_queue(), ^{
			[self finished:printed shown:shown changes:changes error:error];
		});
	});
}

- (void)finished:(NSString *)printed shown:(NSString *)shown changes:(NSArray<NSDictionary *> *)changes error:(NSString *)error {
	_running = NO;
	if (error) AGALog(@"script failed: %@", error);
	if (shown.length) printed = [printed stringByAppendingFormat:@"On the AOD this shows:\n%@", shown];
	_output.textColor = error ? AGAColor(AGA_RED) : UIColor.labelColor;
	_output.text = error ?: (printed.length ? printed : changes.count ? @"Playing on the canvas." : @"Done, nothing printed.");
	// not if the page was left meanwhile
	if (changes.count && self.view.window) [self preview:changes];
}

// half height shows the canvas. The theme itself is not changed
- (void)preview:(NSArray<NSDictionary *> *)changes {
	UISheetPresentationController *sheet = self.navigationController.sheetPresentationController;
	[sheet animateChanges:^{ sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierMedium; }];
	[_canvas animate:changes];
	double longest = 0;
	for (NSDictionary *change in changes) longest = MAX(longest, [change[@"seconds"] doubleValue]);
	NSUInteger preview = ++_preview;
	__weak __typeof__(self) weakSelf = self;
	// holds the result for a moment, then puts the element back
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((longest + 2) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		[weakSelf endPreview:preview];
	});
}

- (void)endPreview:(NSUInteger)preview {
	if (preview == _preview) [_canvas clearAnimations];
}

#pragma mark - Triggers

- (void)setTrigger:(NSString *)key to:(NSInteger)value {
	NSMutableDictionary *triggers = [NSMutableDictionary dictionaryWithDictionary:_element[@"triggers"] ?: @{}];
	triggers[key] = value ? @(value) : nil;
	_element[@"triggers"] = triggers.count ? [triggers copy] : nil;
	[self store];
	[_canvas save];
	_triggers.menu = [self triggerMenu];
	if (!value) return;
	[self.view endEditing:YES];
	if (![AGAGet(@"scripting", @NO) boolValue]) _output.text = @"Saved. Turn on Scripting (Lua) in Settings for triggers to run.";
	[self allow:^{}];
}

- (UIAction *)choice:(NSString *)title key:(NSString *)key value:(NSInteger)value on:(BOOL)on {
	__weak __typeof__(self) weakSelf = self;
	UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *ignored) {
		[weakSelf setTrigger:key to:value];
	}];
	action.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
	return action;
}

- (UIMenu *)times:(NSString *)title key:(NSString *)key values:(NSArray<NSNumber *> *)values {
	NSInteger current = [_element[@"triggers"][key] integerValue];
	NSMutableArray *choices = [NSMutableArray array];
	for (NSNumber *value in values) {
		NSInteger seconds = value.integerValue;
		NSString *name = !seconds ? @"Off" : seconds < 60 ? [NSString stringWithFormat:@"%ld s", (long)seconds] : [NSString stringWithFormat:@"%ld min", (long)seconds / 60];
		[choices addObject:[self choice:name key:key value:seconds on:seconds == current]];
	}
	return [UIMenu menuWithTitle:title children:choices];
}

- (UIMenu *)triggerMenu {
	NSDictionary *triggers = _element[@"triggers"];
	BOOL once = [triggers[@"once"] boolValue], tap = [triggers[@"tap"] boolValue];
	return [UIMenu menuWithTitle:@"Run on the AOD" children:@[
		[self choice:@"Once, when it appears" key:@"once" value:!once on:once],
		[self choice:@"On tap (double tap leaves)" key:@"tap" value:!tap on:tap],
		[self times:@"Once, after" key:@"after" values:@[@0, @5, @10, @30, @60, @300]],
		[self times:@"Repeat every" key:@"loop" values:@[@0, @1, @5, @10, @30, @60, @300]],
	]];
}

@end
