#import <Foundation/Foundation.h>

// Frame for theme scripts. Nothing calls it yet, and it refuses to run anything.
// A theme item is {name, data}, its script is the string data[@"script"]

typedef NS_OPTIONS(NSUInteger, AGAPermission) {
	AGAPermissionNone = 0,
	AGAPermissionRun = 1 << 0,
	// add one bit for each API a script can be given
};

// Grants are kept in the preferences, never in the theme, so an imported theme
// can't give itself any. Changing the script or the name drops the grant
AGAPermission AGAScriptPermissions(NSDictionary *item);
void AGAScriptSetPermissions(NSDictionary *item, AGAPermission permissions);

// what the script printed, or nil with the reason in *error
NSString *AGAScriptRun(NSDictionary *item, NSString **error);
