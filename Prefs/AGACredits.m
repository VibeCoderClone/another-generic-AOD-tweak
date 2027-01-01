#import "AGACredits.h"
#import "AGADesignIcons.h"
#import "Trophies/AGATrophyAlightMotion.h"
#import "Trophies/AGATrophyLastLook.h"
#import "Trophies/AGATrophyLucide.h"
#import "Trophies/AGATrophyLuaJIT.h"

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

#pragma mark - Thank you

// a cup with handles, a stem and a foot, each thank you puts its own thing on the cup
#define AGA_CUP @"M 7 3 L 17 3 L 17 9 C 17 11.76 14.76 14 12 14 C 9.24 14 7 11.76 7 9 Z "

// name, icon file in Resources, what it is thanked for, trophy color, trophy path on a 24x24 grid
// (an empty path: that trophy has its own file in Trophies)
static NSArray<NSArray *> *AGAThanks(void) {
	return @[
		@[@"Lucide", @"thanks-lucide", @"For every crisp little icon in this tweak", @0xf2b35b,
			@""],
		@[@"LuaJIT", @"thanks-luajit", @"For running your scripts blazingly fast", @0x6f9ceb,
			@""],
		@[@"Alight Motion", @"thanks-alightmotion", @"For the timeline and keyframe ideas I happily \u201cborrowed\u201d", @0x5fc48a,
			@""],
		@[@"LastLook", @"thanks-lastlook", @"For showing what an Always On Display could look like", @0xc58be0,
			@""],
		// code brackets for handles and a pen nib for a stem
		@[@"Claude", @"thanks-claude", @"For helping with the design, the code and that screenshot bug", @0xd97757,
			AGA_CUP @"M 5 5 L 1.5 8.5 L 5 12 M 19 5 L 22.5 8.5 L 19 12 M 10.5 14 L 10.5 18 L 12 20 L 13.5 18 L 13.5 14 M 10.5 18 L 13.5 18 M 7 20 L 10.5 20 M 13.5 20 L 17 20 L 17 22 L 7 22 L 7 20"],
	];
}

// the icon from Resources, cut to a rounded square
static UIImage *AGAThanksIcon(NSString *file, CGFloat side) {
	UIImage *icon = [UIImage imageNamed:file inBundle:[NSBundle bundleForClass:AGATextPage.class] compatibleWithTraitCollection:nil];
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGRect all = CGRectMake(0, 0, side, side);
		[[UIBezierPath bezierPathWithRoundedRect:all cornerRadius:side / 4] addClip];
		[icon drawInRect:all];
	}];
}

// each name in a font that suits it, all of them already on iOS
static UIFont *AGAThanksFont(NSString *name, CGFloat size) {
	NSString *own = @{@"Alight Motion": @"AvenirNext-DemiBold", @"LuaJIT": @"Verdana-Bold"}[name];
	UIFont *system = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
	if (own) return [UIFont fontWithName:own size:size] ?: system;
	if (![name isEqualToString:@"Claude"]) return system; // SF Pro
	UIFontDescriptor *serif = [system.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignSerif]; // New York
	return serif ? [UIFont fontWithDescriptor:serif size:size] : system;
}

// one thank you: icon and name, a trophy, what it is for
@interface AGAThanksPage : AGAPage
@property (nonatomic, strong) NSArray *entry;
@end

@implementation AGAThanksPage
- (UILabel *)label:(NSString *)text size:(CGFloat)size {
	UILabel *label = [UILabel new];
	UIFont *font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
	UIFontDescriptor *serif = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignSerif];
	label.font = serif ? [UIFont fontWithDescriptor:serif size:size] : font;
	label.text = text;
	label.textColor = UIColor.whiteColor;
	label.textAlignment = NSTextAlignmentCenter;
	label.numberOfLines = 0;
	return label;
}
- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.blackColor;

	UIImageView *icon = [[UIImageView alloc] initWithImage:AGAThanksIcon(self.entry[1], 56)];
	UILabel *name = [self label:self.entry[0] size:34];
	name.font = AGAThanksFont(self.entry[0], 34);
	UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[icon, name]];
	header.spacing = 12;
	header.alignment = UIStackViewAlignmentCenter;

	UIColor *color = AGAColor([self.entry[3] unsignedIntValue]);
	UIImage *cup;
	if ([self.entry[0] isEqualToString:@"Lucide"]) {
		cup = AGATrophyLucide(220, color);
	} else if ([self.entry[0] isEqualToString:@"Alight Motion"]) {
		cup = AGATrophyAlightMotion(220, color);
	} else if ([self.entry[0] isEqualToString:@"LastLook"]) {
		cup = AGATrophyLastLook(220, color);
	} else if ([self.entry[0] isEqualToString:@"LuaJIT"]) {
		cup = AGATrophyLuaJIT(220, color);
	} else {
		cup = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(200, 200)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
			CGContextScaleCTM(context.CGContext, 200.0 / 24, 200.0 / 24);
			UIBezierPath *path = AGAParsePath(self.entry[4]);
			path.lineWidth = 1;
			path.lineCapStyle = kCGLineCapRound;
			path.lineJoinStyle = kCGLineJoinRound;
			[color setStroke];
			[path stroke];
		}];
	}
	UIImageView *trophy = [[UIImageView alloc] initWithImage:cup];

	UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, trophy, [self label:self.entry[2] size:18]]];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.alignment = UIStackViewAlignmentCenter;
	stack.spacing = 24;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:stack];
	[NSLayoutConstraint activateConstraints:@[
		[stack.centerYAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerYAnchor],
		[stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:32],
		[stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-32],
	]];
}
@end

#pragma mark - Lists

@interface AGACreditsController () <UITableViewDataSource, UITableViewDelegate>
// neither: the Credits page. Otherwise the list under License or under Thank you
@property (nonatomic) BOOL licenses, thanks;
@end

@implementation AGACreditsController
- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = self.licenses ? @"License" : self.thanks ? @"Thank you" : @"Credits";
	UITableView *table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
	table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	table.dataSource = self;
	table.delegate = self;
	[self.view addSubview:table];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
	return self.licenses ? AGALibraries().count : self.thanks ? AGAThanks().count : 2;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	if (self.licenses) {
		cell.textLabel.text = AGALibraries()[path.row][0];
		cell.detailTextLabel.text = AGALibraries()[path.row][1];
	} else if (self.thanks) {
		cell.textLabel.text = AGAThanks()[path.row][0];
		cell.textLabel.font = AGAThanksFont(AGAThanks()[path.row][0], 17);
		cell.imageView.image = AGAThanksIcon(AGAThanks()[path.row][1], 28);
	} else {
		cell.textLabel.text = path.row == 0 ? @"License" : @"Thank you";
		cell.imageView.image = path.row == 0 ? AGATile(@"scroll-text", AGA_GRAY) : AGATile(@"star", AGA_GRAY);
	}
	return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
	[table deselectRowAtIndexPath:path animated:YES];
	if (self.thanks) {
		AGAThanksPage *page = [AGAThanksPage new];
		page.title = @"Thank you";
		page.entry = AGAThanks()[path.row];
		[self.navigationController pushViewController:page animated:YES];
	} else if (self.licenses) {
		AGATextPage *page = [AGATextPage new];
		page.title = AGALibraries()[path.row][0];
		page.body = AGALicenseText(AGALibraries()[path.row][2]);
		[self.navigationController pushViewController:page animated:YES];
	} else {
		AGACreditsController *list = [AGACreditsController new];
		list.licenses = path.row == 0;
		list.thanks = path.row == 1;
		[self.navigationController pushViewController:list animated:YES];
	}
}
@end
