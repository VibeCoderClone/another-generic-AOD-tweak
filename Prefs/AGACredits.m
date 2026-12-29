#import "AGACredits.h"

// Every library shipped in the package: name, licence, text file in Resources. Add new ones here
static NSArray<NSArray<NSString *> *> *AGALibraries(void) {
	return @[
		@[@"Lucide", @"ISC, MIT", @"LUCIDE-LICENSE"],
		@[@"LuaJIT", @"MIT", @"LUAJIT-LICENSE"],
	];
}

#pragma mark - Text page

@interface AGATextPage : AGAPage
@property (nonatomic, copy) NSString *body;
@end

@implementation AGATextPage
- (void)viewDidLoad {
	[super viewDidLoad];
	UITextView *text = [[UITextView alloc] initWithFrame:self.view.bounds];
	text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	text.editable = NO;
	text.backgroundColor = UIColor.clearColor;
	text.textColor = UIColor.labelColor;
	text.font = [UIFont systemFontOfSize:15];
	text.textContainerInset = UIEdgeInsetsMake(16, 12, 16, 12);
	text.text = self.body;
	// the confession goes in small print
	NSRange tiny = [self.body rangeOfString:@"(that i -steal- from)"];
	if (tiny.location != NSNotFound) {
		NSMutableAttributedString *styled = [text.attributedText mutableCopy];
		[styled addAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10], NSForegroundColorAttributeName: UIColor.secondaryLabelColor} range:tiny];
		text.attributedText = styled;
	}
	[self.view addSubview:text];
}
@end

// a licence file from the bundle
static NSString *AGALicenseText(NSString *file) {
	NSString *path = [[NSBundle bundleForClass:AGATextPage.class] pathForResource:file ofType:@"txt"];
	NSString *text = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
	if (!text) return @"The license file is missing from this install.";
	// the files are hard wrapped for wide screens: join those lines and shorten the ===== rules
	text = [text stringByReplacingOccurrencesOfString:@"(?<=[^\\n=]{60})\\n(?=\\S)" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
	return [text stringByReplacingOccurrencesOfString:@"={20,}" withString:@"———" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
}

#pragma mark - Lists

@interface AGACreditsController () <UITableViewDataSource, UITableViewDelegate>
// NO: the Credits page, YES: the list of libraries under License
@property (nonatomic) BOOL licenses;
@end

@implementation AGACreditsController
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = self.licenses ? @"License" : @"Credits";
	UITableView *table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
	table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	table.dataSource = self;
	table.delegate = self;
	[self.view addSubview:table];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return self.licenses ? AGALibraries().count : 2;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	if (self.licenses) {
		cell.textLabel.text = AGALibraries()[path.row][0];
		cell.detailTextLabel.text = AGALibraries()[path.row][1];
	} else {
		cell.textLabel.text = path.row == 0 ? @"License" : @"Thank you";
		cell.imageView.image = path.row == 0 ? AGATile(@"scroll-text", AGA_GRAY) : AGATile(@"star", AGA_GRAY);
	}
	return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	if (!self.licenses && path.row == 0) {
		AGACreditsController *list = [AGACreditsController new];
		list.licenses = YES;
		[self.navigationController pushViewController:list animated:YES];
		return;
	}
	AGATextPage *page = [AGATextPage new];
	if (self.licenses) {
		page.title = AGALibraries()[path.row][0];
		page.body = AGALicenseText(AGALibraries()[path.row][2]);
	} else {
		page.title = @"Thank you";
		page.body = @"Big thank you to :\n"
			@"Lucide - for the amazing icon.\n"
			@"LuaJIT - for blazingly fast lua execution\n"
			@"Alight Motion, LastLook and AlwaysLit - for the amazing design. (that i -steal- from)\n"
			@"Claude - for helping out with the design and code.\n"
			@"And YOU - thank you for using this dogshit tweak :)";
	}
	[self.navigationController pushViewController:page animated:YES];
}
@end
