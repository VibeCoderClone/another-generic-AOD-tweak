#import <CommonCrypto/CommonDigest.h>
#import "AGAScript.h"
#import "AGALua.h"
#import "AGAShared.h"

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

// scripts can print any bytes, not only UTF-8
static NSString *agaString(const char *text) {
	return @(text) ?: [NSString stringWithCString:text encoding:NSISOLatin1StringEncoding];
}

BOOL AGAScriptHasTriggers(NSDictionary *data) {
	for (NSNumber *value in [data[@"triggers"] allValues]) {
		if (value.doubleValue > 0) return YES;
	}
	return NO;
}

NSString *AGAScriptRun(NSDictionary *item, NSString **error) {
	return AGAScriptRunEvent(item, @"run", 1, NULL, error);
}

NSString *AGAScriptRunEvent(NSDictionary *item, NSString *trigger, NSUInteger count, NSString **shown, NSString **error) {
	if (shown) *shown = nil;
	NSString *refused = nil;
	if (![AGAGet(@"scripting", @NO) boolValue]) refused = @"Scripting is turned off in Settings.";
	else if (!agaScriptOf(item)) refused = @"This theme has no script.";
	else if (!(AGAScriptPermissions(item) & AGAPermissionRun)) refused = @"This theme is not allowed to run.";
	if (refused) {
		if (error) *error = refused;
		return nil;
	}
	NSData *source = [agaScriptOf(item) dataUsingEncoding:NSUTF8StringEncoding];
	char *failure = NULL, *text = NULL;
	char *output = AGALuaRunEvent(source.bytes, source.length, trigger.UTF8String, (unsigned)count, &text, &failure);
	if (shown && text) *shown = agaString(text);
	free(text);
	NSString *printed = failure ? nil : agaString(output ?: "");
	if (error) *error = failure ? agaString(failure) : nil;
	free(output);
	free(failure);
	return printed;
}
