#import "AGAScriptPage.h"
#import "AGAScript.h"
#import "AGALog.h"

@implementation AGAScriptPage {
	AGACanvas *_canvas;
	UITextView *_source, *_output;
}

- (instancetype)initWithCanvas:(AGACanvas *)canvas {
	if ((self = [super init])) _canvas = canvas;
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
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Run" style:UIBarButtonItemStyleDone target:self action:@selector(run)];

	_source = [self textView];
	_source.text = _canvas.theme[@"script"] ?: @"print(\"hello from aga\")";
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
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self store];
}

// the untouched example is not saved
- (void)store {
	NSString *old = _canvas.theme[@"script"], *text = _source.text;
	if (text == old || [text isEqualToString:old ?: @"print(\"hello from aga\")"]) return;
	_canvas.theme[@"script"] = text.length ? [text copy] : nil;
	[_canvas save];
}

- (NSDictionary *)item {
	return @{@"name": _canvas.name ?: @"", @"data": @{@"script": [_source.text copy]}};
}

- (void)run {
	[self.view endEditing:YES];
	[self store];
	NSDictionary *item = [self item];
	// ask once for each version of the script, only when it could actually run
	if ([AGAGet(@"scripting", @NO) boolValue] && _source.text.length && !(AGAScriptPermissions(item) & AGAPermissionRun)) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Run this script?" message:@"Only allow scripts you trust. You are asked again when the script or theme name changes." preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:@"Allow" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			AGAScriptSetPermissions(item, AGAPermissionRun);
			[self show:item];
		}]];
		alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}
	[self show:item];
}

- (void)show:(NSDictionary *)item {
	NSString *error = nil;
	NSString *printed = AGAScriptRun(item, &error);
	if (error) AGALog(@"script failed: %@", error);
	_output.textColor = error ? AGAColor(AGA_RED) : UIColor.labelColor;
	_output.text = error ?: (printed.length ? printed : @"Done, nothing printed.");
}

@end
