#import <CommonCrypto/CommonDigest.h>
#import "AGAScript.h"
#import "AGALua.h"
#import "AGAShared.h"

// the master lock, keep it NO until there is a permission prompt
static const BOOL agaScriptsAvailable = NO;
static NSString *const agaGrants = @"scriptPermissions";

static NSString *agaScriptOf(NSDictionary *item) {
	NSDictionary *data = item[@"data"];
	NSString *script = [data isKindOfClass:NSDictionary.class] ? data[@"script"] : nil;
	return [script isKindOfClass:NSString.class] && script.length ? script : nil;
}

static NSString *agaGrantKey(NSDictionary *item) {
	NSData *bytes = [[NSString stringWithFormat:@"%@\n%@", item[@"name"], agaScriptOf(item)] dataUsingEncoding:NSUTF8StringEncoding];
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
	return [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
}

AGAPermission AGAScriptPermissions(NSDictionary *item) {
	if (!agaScriptOf(item)) return AGAPermissionNone;
	NSDictionary *grants = AGAGet(agaGrants, @{});
	return [grants[agaGrantKey(item)] unsignedIntegerValue];
}

void AGAScriptSetPermissions(NSDictionary *item, AGAPermission permissions) {
	if (!agaScriptOf(item)) return;
	NSMutableDictionary *grants = [AGAGet(agaGrants, @{}) mutableCopy];
	grants[agaGrantKey(item)] = permissions ? @(permissions) : nil;
	AGASet(agaGrants, grants);
}

NSString *AGAScriptRun(NSDictionary *item, NSString **error) {
	NSString *refused = nil;
	if (!agaScriptsAvailable) refused = @"Scripting is not available yet.";
	else if (![AGAGet(@"scripting", @NO) boolValue]) refused = @"Scripting is turned off in Settings.";
	else if (!agaScriptOf(item)) refused = @"This theme has no script.";
	else if (!(AGAScriptPermissions(item) & AGAPermissionRun)) refused = @"This theme is not allowed to run.";
	if (refused) {
		if (error) *error = refused;
		return nil;
	}
	NSData *source = [agaScriptOf(item) dataUsingEncoding:NSUTF8StringEncoding];
	char *failure = NULL;
	char *output = AGALuaRun(source.bytes, source.length, &failure);
	NSString *printed = failure ? nil : @(output ?: "");
	if (error) *error = failure ? @(failure) : nil;
	free(output);
	free(failure);
	return printed;
}
