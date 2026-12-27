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

#define AGA_KEY(name, key, low, high) @key,
#define AGA_RANGE(name, key, low, high) {low, high},

static NSArray<NSString *> *agaKeys(void) {
	return @[AGA_PROPERTIES(AGA_KEY)];
}

static NSArray<NSDictionary *> *agaChanges(const AGALuaChanges *all) {
	static const double ranges[][2] = {AGA_PROPERTIES(AGA_RANGE)};
	NSMutableArray *changes = [NSMutableArray array];
	for (int i = 0; i < AGA_PROPERTY_COUNT; i++) {
		const AGALuaChange *change = &all->change[i];
		if (!change->set) continue;
		id from, to;
		if (i == AGA_PROP_TEXT) {
			from = agaString(all->textFrom);
			to = agaString(all->textTo);
		} else if (i == AGA_PROP_SHAPE) {
			from = @(AGALuaShapes[(int)change->from]);
			to = @(AGALuaShapes[(int)change->to]);
		} else {
			from = @(change->from);
			to = @(change->to);
		}
		NSMutableDictionary *entry = [@{@"key": agaKeys()[i], @"to": to, @"seconds": @(change->seconds), @"min": @(ranges[i][0]), @"max": @(ranges[i][1]),
			@"curve": @[@(change->curve[0]), @(change->curve[1]), @(change->curve[2]), @(change->curve[3])]} mutableCopy];
		if (change->hasFrom) entry[@"from"] = from;
		[changes addObject:entry];
	}
	return changes;
}

NSString *AGAScriptRun(NSDictionary *item, NSString **error) {
	return AGAScriptRunEvent(item, @"run", 1, NULL, NULL, error);
}

NSString *AGAScriptRunEvent(NSDictionary *item, NSString *trigger, NSUInteger count, NSString **shown, NSArray<NSDictionary *> **changes, NSString **error) {
	if (shown) *shown = nil;
	if (changes) *changes = nil;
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
	unsigned properties = 0;
	for (NSString *key in item[@"properties"]) {
		NSUInteger index = [agaKeys() indexOfObject:key];
		if (index != NSNotFound) properties |= 1u << index;
	}
	AGALuaChanges set;
	char *output = AGALuaRunEvent(source.bytes, source.length, trigger.UTF8String, (unsigned)count, properties, &set, &text, &failure);
	if (changes && !failure) *changes = agaChanges(&set);
	if (shown && text) *shown = agaString(text);
	free(text);
	NSString *printed = failure ? nil : agaString(output ?: "");
	if (error) *error = failure ? agaString(failure) : nil;
	free(output);
	free(failure);
	return printed;
}
