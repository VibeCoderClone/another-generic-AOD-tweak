#import <UIKit/UIKit.h>
#import <Preferences/PSViewController.h>

// Muted palette: every accent in the bundle comes from here
#define AGA_BLUE 0x3a78c2
#define AGA_BLUE_FILL 0x0a4a8f
#define AGA_PURPLE 0x512468
#define AGA_GRAY 0x48484a
#define AGA_GREEN 0x1f6b35
#define AGA_RED 0xc45a52
#define AGA_ORANGE 0x8a5708
#define AGA_PINK 0x8c2039
#define AGA_TEXT 0xd1d1d6
#define AGA_CLOCK 0xa1a1a6

// A page that stays dark, navigation bar included
@interface AGAPage : PSViewController
@end

// Footer credits on the main page
#define AGA_DEVELOPER @"Maberu Studio"
#define AGA_DESIGNER @"[DESIGNER]"
#define AGA_TITLE @"tada"
#define AGA_LOG_PATH @"/var/mobile/Documents/agaodt_presist.log"

id AGAGet(NSString *key, id fallback);
void AGASet(NSString *key, id value);
UIColor *AGAColor(uint32_t rgb);
// Lucide icons, drawn on their 24x24 grid
UIImage *AGAIcon(NSString *name, CGFloat size, UIColor *color, CGFloat stroke);
// the same, tinted by whatever shows it (menus, bar and row buttons)
UIImage *AGAMenuIcon(NSString *name);
// Light icon on a 29pt rounded tile
UIImage *AGATile(NSString *name, uint32_t rgb);
