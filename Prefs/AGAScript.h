#import <Foundation/Foundation.h>

// implemented by whoever runs scripts (Tweak.x and AGAShared.m), main thread only. 0 to 1
float AGAGetBrightness(void);
void AGAPutBrightness(float level);

// Theme scripts, run from the editor's script page and by triggers on the AOD
// Every element has its own script and triggers. They run as an item {name, data}:
// the theme's name, and data[@"script"] from the element

typedef NS_OPTIONS(NSUInteger, AGAPermission) {
	AGAPermissionNone = 0,
	AGAPermissionRun = 1 << 0,
	// run by itself, from a trigger
	AGAPermissionAuto = 1 << 1,
	// aga.https, only to the hosts written in the script
	AGAPermissionNetwork = 1 << 2,
	// aga.device
	AGAPermissionDevice = 1 << 3,
	// add one bit for each API a script can be given
};

// Grants are kept in the preferences, never in the theme, so an imported theme
// can't give itself any. Changing the script or the name drops the grant
AGAPermission AGAScriptPermissions(NSDictionary *item);
void AGAScriptSetPermissions(NSDictionary *item, AGAPermission permissions);

// what a script has to be granted before it runs, automatic when triggers will run it
AGAPermission AGAScriptNeeds(NSDictionary *item, BOOL automatic);
// which addresses the script can contact, for the question that grants it
NSString *AGAScriptNotice(NSDictionary *item);

// what the script printed, or nil with the reason in *error
NSString *AGAScriptRun(NSDictionary *item, NSString **error);
// with aga.trigger and aga.count set. *shown is the aga.show() text, nil if not called.
// item comes from -[AGACanvas scriptItemOf:script:],
// *changes is what the script set, for -[AGACanvas animate:]. Network calls block,
// so this must not run on the main thread
NSString *AGAScriptRunEvent(NSDictionary *item, NSString *trigger, NSUInteger count, NSString **shown, NSArray<NSDictionary *> **changes, NSString **error);

// element "triggers": once and tap are on or off, after and loop are seconds (0 is off)
BOOL AGAScriptHasTriggers(NSDictionary *data);
