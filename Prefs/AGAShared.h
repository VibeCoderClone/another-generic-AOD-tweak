#import <UIKit/UIKit.h>

// Footer credits on the main page
#define AGA_DEVELOPER @"Maberu Studio"
#define AGA_DESIGNER @"[DESIGNER]"
#define AGA_TITLE @"tada"
#define AGA_LOG_PATH @"/var/mobile/Documents/agaodt_presist.log"

id AGAGet(NSString *key, id fallback);
void AGASet(NSString *key, id value);
UIColor *AGAColor(uint32_t rgb);
// Icons from the design, drawn on its 24x24 grid
UIImage *AGAIcon(NSString *name, CGFloat size, UIColor *color, CGFloat stroke);
// White icon on a 29pt rounded tile
UIImage *AGATile(NSString *name, uint32_t rgb);
