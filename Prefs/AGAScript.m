#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import "AGAScript.h"
#import "AGALua.h"
#import "AGAShared.h"
#import "AGALog.h"

static NSString *const agaGrants = @"scriptPermissions";

static NSString *agaScriptOf(NSDictionary *item) {
	NSDictionary *data = item[@"data"];
	NSString *script = [data isKindOfClass:NSDictionary.class] ? data[@"script"] : nil;
	return [script isKindOfClass:NSString.class] && script.length ? script : nil;
}

static NSString *agaDigest(NSString *first, NSString *second) {
	NSData *bytes = [[NSString stringWithFormat:@"%@\n%@", first, second] dataUsingEncoding:NSUTF8StringEncoding];
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
	return [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
}

static NSString *agaGrantKey(NSDictionary *item) {
	return agaDigest(item[@"name"], agaScriptOf(item));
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

static NSString *agaHosts(NSDictionary *item) {
	NSData *source = [agaScriptOf(item) dataUsingEncoding:NSUTF8StringEncoding];
	char *list = AGALuaHosts(source.bytes, source.length);
	NSString *hosts = list ? @(list) : @"";
	free(list);
	return hosts ?: @"";
}

static BOOL agaUsesDevice(NSDictionary *item) {
	return [agaScriptOf(item) containsString:@"device"];
}

AGAPermission AGAScriptNeeds(NSDictionary *item, BOOL automatic) {
	return AGAPermissionRun | (automatic ? AGAPermissionAuto : 0) | (agaHosts(item).length ? AGAPermissionNetwork : 0) | (agaUsesDevice(item) ? AGAPermissionDevice : 0);
}

NSString *AGAScriptNotice(NSDictionary *item) {
	NSString *hosts = agaHosts(item);
	NSString *device = agaUsesDevice(item) ? @"It can read device status (battery, storage and so on) and change brightness, Low Power Mode and the torch.\n\n" : @"";
	if (!hosts.length) return [device stringByAppendingString:@"No web addresses were found in it, so it can't use the network."];
	return [device stringByAppendingFormat:@"It can contact these addresses, and send them anything it can read (element names, its saved storage, and device status if listed above):\n\n%@", hosts];
}

#pragma mark - Network

#define AGA_BODY (256 * 1024)
#define AGA_TIMEOUT 10

@interface AGAFetch : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableData *body;
@property (nonatomic, strong) NSHTTPURLResponse *response;
@property (nonatomic, copy) NSString *failure;
@property (nonatomic, strong) dispatch_semaphore_t done;
@end
@implementation AGAFetch
// never followed, or a server could send the request to a host nobody agreed to
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))handler {
	handler(nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
	self.response = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
	handler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
	// SpringBoard has little memory to spare
	if (self.body.length + data.length > AGA_BODY) {
		self.failure = @"response is larger than 256 KB";
		[task cancel];
		return;
	}
	[self.body appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
	if (error && !self.failure) self.failure = error.localizedDescription;
	dispatch_semaphore_signal(self.done);
}
@end

static void agaSend(const AGALuaRequest *request, AGALuaResponse *response) {
	@autoreleasepool {
		NSString *host = @(request->host);
		NSString *address = [NSString stringWithFormat:@"https://%@:%d%s", host, request->port, request->path];
		NSURL *url = [NSURL URLWithString:address];
		// what is contacted must be what was allowed
		NSString *bare = [host stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]];
		NSString *parsed = [url.host stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]];
		if (!url || [parsed caseInsensitiveCompare:bare] != NSOrderedSame) {
			response->error = strdup("bad address");
			return;
		}
		NSMutableURLRequest *out = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:AGA_TIMEOUT];
		out.HTTPMethod = @(request->method);
		for (size_t i = 0; i < request->headerCount; i++) {
			NSString *name = @(request->names[i]), *value = @(request->values[i]);
			if (name && value) [out setValue:value forHTTPHeaderField:name];
		}
		if (request->body) out.HTTPBody = [NSData dataWithBytes:request->body length:request->bodyLength];

		// no cookies, cache or saved passwords, and TLS 1.2 only
		NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
		configuration.TLSMinimumSupportedProtocolVersion = tls_protocol_version_TLSv12;
		configuration.TLSMaximumSupportedProtocolVersion = tls_protocol_version_TLSv12;
		configuration.HTTPShouldSetCookies = NO;
		configuration.URLCredentialStorage = nil;
		configuration.URLCache = nil;
		configuration.timeoutIntervalForResource = AGA_TIMEOUT;
		AGAFetch *fetch = [AGAFetch new];
		fetch.body = [NSMutableData data];
		fetch.done = dispatch_semaphore_create(0);
		NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:fetch delegateQueue:nil];
		AGALog(@"script request: %s %@", request->method, host);
		[[session dataTaskWithRequest:out] resume];
		// the resource timeout ends every task, so this returns
		dispatch_semaphore_wait(fetch.done, DISPATCH_TIME_FOREVER);
		[session finishTasksAndInvalidate];

		if (fetch.failure || !fetch.response) {
			response->error = strdup(fetch.failure.UTF8String ?: "no response");
			return;
		}
		response->status = (int)fetch.response.statusCode;
		response->bodyLength = fetch.body.length;
		response->body = malloc(fetch.body.length + 1);
		if (response->body) memcpy(response->body, fetch.body.bytes, fetch.body.length);
		else response->bodyLength = 0;
		NSDictionary *headers = fetch.response.allHeaderFields;
		response->names = calloc(headers.count + 1, sizeof(char *));
		response->values = calloc(headers.count + 1, sizeof(char *));
		if (!response->names || !response->values) return;
		for (NSString *name in headers) {
			response->names[response->headerCount] = strdup(name.lowercaseString.UTF8String ?: "");
			response->values[response->headerCount] = strdup([headers[name] description].UTF8String ?: "");
			response->headerCount++;
		}
	}
}

#pragma mark - Device

static void agaOnMain(dispatch_block_t block) {
	if (NSThread.isMainThread) block();
	else dispatch_sync(dispatch_get_main_queue(), block);
}

static BOOL agaSetLowPower(BOOL on) {
	id modern = [NSClassFromString(@"_PMLowPowerMode") performSelector:@selector(sharedInstance)];
	SEL set = NSSelectorFromString(@"setPowerMode:fromSource:");
	if ([modern respondsToSelector:set]) {
		((void (*)(id, SEL, long long, NSString *))[modern methodForSelector:set])(modern, set, on, @"SpringBoard");
		return YES;
	}
	Class saver = NSClassFromString(@"_CDBatterySaver");
	SEL shared = NSSelectorFromString(@"batterySaver");
	id old = [saver respondsToSelector:shared] ? ((id (*)(id, SEL))[saver methodForSelector:shared])(saver, shared) : nil;
	set = NSSelectorFromString(@"setPowerMode:error:");
	return [old respondsToSelector:set] && ((BOOL (*)(id, SEL, long long, NSError **))[old methodForSelector:set])(old, set, on, NULL);
}

static int agaDeviceGet(const char *name, AGALuaValue *value) {
	__block int ok = 1;
	agaOnMain(^{
		@autoreleasepool {
			NSString *stat = @(name);
			UIDevice *device = UIDevice.currentDevice;
			device.batteryMonitoringEnabled = YES;
			value->kind = 'n';
			if ([stat isEqual:@"brightness"]) value->number = round(AGAGetBrightness() * 100);
			else if ([stat isEqual:@"low_power"]) {
				value->kind = 'b';
				value->number = NSProcessInfo.processInfo.lowPowerModeEnabled;
			} else if ([stat isEqual:@"torch"]) {
				AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
				value->kind = 'b';
				value->number = camera.torchActive;
				ok = camera.hasTorch;
			} else if ([stat isEqual:@"battery"]) {
				ok = device.batteryLevel >= 0;
				value->number = round(device.batteryLevel * 100);
			} else if ([stat isEqual:@"charging"]) {
				value->kind = 'b';
				ok = device.batteryState != UIDeviceBatteryStateUnknown;
				value->number = device.batteryState == UIDeviceBatteryStateCharging || device.batteryState == UIDeviceBatteryStateFull;
			} else if ([stat isEqual:@"thermal"]) {
				static const char *const states[] = {"nominal", "fair", "serious", "critical"};
				NSInteger state = NSProcessInfo.processInfo.thermalState;
				value->kind = 's';
				ok = state >= 0 && state < 4;
				if (ok) strlcpy(value->text, states[state], sizeof(value->text));
			} else if ([stat isEqual:@"uptime"]) {
				value->number = floor(NSProcessInfo.processInfo.systemUptime);
			} else if ([stat isEqual:@"free_storage"]) {
				NSNumber *space = [NSFileManager.defaultManager attributesOfFileSystemForPath:NSHomeDirectory() error:NULL][NSFileSystemFreeSize];
				ok = space != nil;
				value->number = floor(space.doubleValue / 1048576);
			} else ok = 0;
		}
	});
	return ok;
}

static int agaDeviceSet(const char *name, double number) {
	__block int ok = 0;
	agaOnMain(^{
		@autoreleasepool {
			NSString *stat = @(name);
			AGALog(@"script sets %@ = %g", stat, number);
			if ([stat isEqual:@"brightness"]) {
				AGAPutBrightness(number / 100);
				ok = 1;
			} else if ([stat isEqual:@"low_power"]) {
				ok = agaSetLowPower(number != 0);
			} else if ([stat isEqual:@"torch"]) {
				AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
				AVCaptureTorchMode mode = number != 0 ? AVCaptureTorchModeOn : AVCaptureTorchModeOff;
				if (camera.hasTorch && [camera isTorchModeSupported:mode] && [camera lockForConfiguration:NULL]) {
					camera.torchMode = mode;
					[camera unlockForConfiguration];
					ok = 1;
				}
			}
		}
	});
	return ok;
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

#define AGA_KEY(name, field, key, kind, low, high) @key,
#define AGA_RANGE(name, field, key, kind, low, high) {low, high},

static NSArray<NSString *> *agaKeys(void) {
	return @[AGA_PROPERTIES(AGA_KEY)];
}

static NSArray<NSDictionary *> *agaChanges(const AGALuaResult *result, NSArray *targets) {
	static const double ranges[][2] = {AGA_PROPERTIES(AGA_RANGE)};
	NSMutableArray *changes = [NSMutableArray array];
	for (size_t n = 0; n < result->changeCount; n++) {
		const AGALuaChange *change = &result->changes[n];
		int i = change->property;
		if (change->element >= targets.count) continue;
		id from, to;
		if (i == AGA_PROP_TEXT) {
			from = agaString(change->textFrom ?: "");
			to = agaString(change->textTo ?: "");
		} else if (i == AGA_PROP_SHAPE) {
			from = @(AGALuaShapes[(int)change->from]);
			to = @(AGALuaShapes[(int)change->to]);
		} else {
			from = @(change->from);
			to = @(change->to);
		}
		NSMutableDictionary *entry = [@{@"target": targets[change->element], @"key": agaKeys()[i], @"to": to, @"seconds": @(change->seconds), @"min": @(ranges[i][0]), @"max": @(ranges[i][1]),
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
	AGA_PROFILE(AGAProfScript);
	if (shown) *shown = nil;
	if (changes) *changes = nil;
	NSString *refused = nil;
	AGAPermission granted = AGAScriptPermissions(item);
	if (![AGAGet(@"scripting", @NO) boolValue]) refused = @"Scripting is turned off in Settings.";
	else if (!agaScriptOf(item)) refused = @"This theme has no script.";
	else if (!(granted & AGAPermissionRun)) refused = @"This theme is not allowed to run.";
	if (refused) {
		if (error) *error = refused;
		return nil;
	}
	NSData *source = [agaScriptOf(item) dataUsingEncoding:NSUTF8StringEncoding];

	NSArray<NSDictionary *> *described = item[@"elements"];
	NSArray<NSString *> *names = item[@"groups"];
	AGALuaElement *elements = calloc(described.count + 1, sizeof(*elements));
	const char **groups = calloc(names.count + 1, sizeof(*groups));
	if (!elements || !groups) {
		free(elements);
		free(groups);
		if (error) *error = @"out of memory";
		return nil;
	}
	for (NSUInteger i = 0; i < described.count; i++) {
		NSDictionary *element = described[i];
		elements[i].name = [element[@"name"] UTF8String] ?: "";
		elements[i].type = [element[@"type"] UTF8String] ?: "";
		elements[i].group = [element[@"group"] intValue];
		for (NSString *key in element[@"properties"]) {
			NSUInteger index = [agaKeys() indexOfObject:key];
			if (index != NSNotFound) elements[i].properties |= UINT64_C(1) << index;
		}
	}
	for (NSUInteger i = 0; i < names.count; i++) groups[i] = names[i].UTF8String ?: "";

	// per element, or per version of the script for one that has no id yet
	NSString *store = [@"storage." stringByAppendingString:agaDigest(item[@"name"], item[@"uid"] ?: agaScriptOf(item))];
	NSData *saved = AGAGet(store, nil);
	if (![saved isKindOfClass:NSData.class]) saved = nil;
	NSString *hosts = granted & AGAPermissionNetwork ? agaHosts(item) : @"";

	AGALuaInput input = {.elements = elements, .count = described.count, .self = [item[@"self"] unsignedIntegerValue],
		.groups = groups, .groupCount = names.count, .trigger = trigger.UTF8String, .runs = (unsigned)count,
		.storage = saved.bytes, .storageLength = saved.length, .hosts = hosts.UTF8String, .send = agaSend};
	if (granted & AGAPermissionDevice) {
		input.deviceGet = agaDeviceGet;
		input.deviceSet = agaDeviceSet;
	}
	AGALuaResult result;
	AGALuaExecute(source.bytes, source.length, &input, &result);
	free(elements);
	free(groups);

	if (result.storageChanged) AGASet(store, result.storageLength ? [NSData dataWithBytes:result.storage length:result.storageLength] : nil);
	if (changes && !result.error) *changes = agaChanges(&result, item[@"targets"]);
	if (shown && result.shown) *shown = agaString(result.shown);
	NSString *printed = result.error ? nil : agaString(result.output ?: "");
	if (error) *error = result.error ? agaString(result.error) : nil;
	AGALuaFree(&result);
	return printed;
}
