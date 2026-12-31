#import "AGAEffects.h"

NSArray<NSDictionary *> *AGAEffectsOf(NSDictionary *element) {
	NSArray *effects = element[@"effects"];
	if (effects) return effects;
	NSString *old = element[@"effect"];
	if ([old isEqual:@"shadow"]) return @[@{@"name": @"Shadow"}];
	if ([old isEqual:@"glow"]) return @[@{@"name": @"Glow"}];
	return @[];
}

void AGASetEffects(NSMutableDictionary *element, NSArray<NSDictionary *> *effects) {
	element[@"effects"] = effects.count ? [effects copy] : nil;
	[element removeObjectForKey:@"effect"];
}

NSArray<NSString *> *AGAShownEffects(NSDictionary *element) {
	NSMutableArray *names = [NSMutableArray array];
	for (NSDictionary *effect in AGAEffectsOf(element)) {
		if (![effect[@"hidden"] boolValue]) [names addObject:effect[@"name"]];
	}
	return names;
}

BOOL AGAHasFilter(NSArray<NSString *> *names) {
	for (NSString *name in @[@"Blur", @"Monochrome", @"Vivid", @"Brighten"]) {
		if ([names containsObject:name]) return YES;
	}
	return NO;
}

UIImage *AGARendered(CIImage *output, UIImage *source) {
	static CIContext *context;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ context = [CIContext context]; });
	CGImageRef result = [context createCGImage:output fromRect:CGRectMake(0, 0, CGImageGetWidth(source.CGImage), CGImageGetHeight(source.CGImage))];
	if (!result) return source;
	UIImage *image = [UIImage imageWithCGImage:result scale:source.scale orientation:UIImageOrientationUp];
	CGImageRelease(result);
	return image;
}

UIImage *AGAFiltered(UIImage *image, NSArray<NSString *> *names) {
	if (!image.CGImage || !AGAHasFilter(names)) return image;
	CIImage *output = [CIImage imageWithCGImage:image.CGImage];
	for (NSString *name in names) {
		if ([name isEqual:@"Blur"]) output = [output imageByApplyingFilter:@"CIGaussianBlur" withInputParameters:@{@"inputRadius": @(6 * image.scale)}];
		else if ([name isEqual:@"Monochrome"]) output = [output imageByApplyingFilter:@"CIColorControls" withInputParameters:@{@"inputSaturation": @0}];
		else if ([name isEqual:@"Vivid"]) output = [output imageByApplyingFilter:@"CIColorControls" withInputParameters:@{@"inputSaturation": @2}];
		else if ([name isEqual:@"Brighten"]) output = [output imageByApplyingFilter:@"CIExposureAdjust" withInputParameters:@{@"inputEV": @0.43}];
	}
	return AGARendered(output, image);
}
