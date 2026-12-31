#import "AGAEffects.h"

@implementation AGAParam
@end

#pragma mark - Settings

static AGAParam *AGANumber(NSString *key, NSString *label, NSString *format, double min, double max, double step, double fallback) {
	AGAParam *param = [AGAParam new];
	param.key = key;
	param.label = label;
	param.format = format;
	param.min = min;
	param.max = max;
	param.step = step;
	param.fallback = @(fallback);
	return param;
}

static AGAParam *AGAChoice(NSString *key, NSString *label, NSArray<NSString *> *choices, NSInteger fallback) {
	AGAParam *param = AGANumber(key, label, nil, 0, choices.count - 1, 1, fallback);
	param.kind = AGAParamChoice;
	param.choices = choices;
	return param;
}

static AGAParam *AGAColorParam(NSString *key, NSString *label, NSNumber *fallback) {
	AGAParam *param = AGANumber(key, label, nil, 0, 0xffffff, 1, 0);
	param.kind = AGAParamColor;
	param.fallback = fallback;
	return param;
}

static NSDictionary<NSString *, NSArray<AGAParam *> *> *AGAAllParams(void) {
	static NSDictionary *all;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		AGAParam *seconds = AGANumber(@"seconds", @"Duration", @"%.1f s", 0.1, 5, 0.1, 1);
		AGAParam *when = AGAChoice(@"when", @"When", @[@"In", @"Out", @"Both"], 0);
		NSArray *sides = @[@"Left", @"Right", @"Top", @"Bottom"];
		NSArray *amount = @[AGANumber(@"amount", @"Strength", @"%.0f%%", 0, 100, 1, 100)];
		all = @{
			@"Bevel Edges": @[AGANumber(@"size", @"Size", @"%.0f px", 1, 30, 1, 6),
				AGANumber(@"amount", @"Strength", @"%.0f%%", 0, 100, 1, 70),
				AGANumber(@"angle", @"Light angle", @"%.0f°", 0, 360, 5, 135)],
			@"Mosaics": @[AGANumber(@"size", @"Tile size", @"%.0f px", 2, 80, 1, 12)],
			@"PiPs": @[AGANumber(@"share", @"Size", @"%.0f%%", 10, 90, 1, 35),
				AGAChoice(@"corner", @"Corner", @[@"↖", @"↗", @"↙", @"↘"], 3),
				AGANumber(@"border", @"Border", @"%.0f px", 0, 12, 1, 2)],
			@"Shadow": @[AGANumber(@"dx", @"Offset X", @"%.0f px", -60, 60, 1, 0),
				AGANumber(@"dy", @"Offset Y", @"%.0f px", -60, 60, 1, 6),
				AGANumber(@"radius", @"Softness", @"%.0f px", 0, 60, 1, 10),
				AGANumber(@"amount", @"Opacity", @"%.0f%%", 0, 100, 1, 60),
				AGAColorParam(@"color", @"Color", @0)],
			@"Glow": @[AGANumber(@"radius", @"Radius", @"%.0f px", 1, 60, 1, 18),
				AGANumber(@"amount", @"Strength", @"%.0f%%", 0, 300, 5, 150),
				AGAColorParam(@"color", @"Color", nil)],
			@"Cinematic": @[AGANumber(@"amount", @"Grade", @"%.0f%%", 0, 100, 1, 70),
				AGANumber(@"bars", @"Black bars", @"%.0f%%", 0, 30, 1, 12)],
			@"Monochrome": amount,
			@"Technical": amount,
			@"Blur": @[AGANumber(@"radius", @"Radius", @"%.0f px", 0, 50, 1, 6)],
			@"Vivid": @[AGANumber(@"amount", @"Saturation", @"%.0f%%", 100, 300, 5, 200)],
			@"Brighten": @[AGANumber(@"exposure", @"Exposure", @"%.2f EV", -2, 2, 0.01, 0.43)],
			@"Adjust": @[AGANumber(@"brightness", @"Brightness", @"%.0f", -100, 100, 1, 10),
				AGANumber(@"contrast", @"Contrast", @"%.0f%%", 0, 200, 1, 100),
				AGANumber(@"saturation", @"Saturation", @"%.0f%%", 0, 200, 1, 100),
				AGANumber(@"exposure", @"Exposure", @"%.2f EV", -2, 2, 0.01, 0)],
			@"Blur & Sharpen": @[AGANumber(@"radius", @"Blur", @"%.0f px", 0, 30, 1, 3),
				AGANumber(@"amount", @"Sharpen", @"%.0f%%", 0, 200, 5, 0)],
			@"Color Correction": @[AGANumber(@"warmth", @"Temperature", @"%.0f", -100, 100, 1, 30),
				AGANumber(@"tint", @"Tint", @"%.0f", -100, 100, 1, 0),
				AGANumber(@"hue", @"Hue", @"%.0f°", -180, 180, 1, 0),
				AGANumber(@"gamma", @"Gamma", @"%.0f%%", 20, 300, 5, 100)],
			@"Distort": @[AGAChoice(@"style", @"Type", @[@"Twirl", @"Bump", @"Pinch"], 0),
				AGANumber(@"amount", @"Amount", @"%.0f%%", -100, 100, 1, 50),
				AGANumber(@"reach", @"Area", @"%.0f%%", 10, 150, 1, 80)],
			@"Keying": @[AGAColorParam(@"color", @"Color to remove", @0x00ff00),
				AGANumber(@"tolerance", @"Tolerance", @"%.0f%%", 0, 100, 1, 30),
				AGANumber(@"softness", @"Softness", @"%.0f%%", 0, 100, 1, 10)],
			@"Stylize": @[AGAChoice(@"style", @"Style", @[@"Poster", @"Invert", @"Sepia", @"Edges"], 0),
				AGANumber(@"amount", @"Strength", @"%.0f%%", 0, 100, 1, 100),
				AGANumber(@"levels", @"Poster levels", @"%.0f", 2, 12, 1, 4)],
			@"Transform": @[AGANumber(@"zoom", @"Zoom", @"%.0f%%", 10, 300, 1, 100),
				AGANumber(@"turn", @"Rotate", @"%.0f°", -180, 180, 1, -8),
				AGANumber(@"dx", @"Move X", @"%.0f px", -200, 200, 1, 0),
				AGANumber(@"dy", @"Move Y", @"%.0f px", -200, 200, 1, 0),
				AGAChoice(@"flip", @"Flip", @[@"None", @"Horiz.", @"Vert.", @"Both"], 0)],
			@"Time Quantize": @[AGANumber(@"fps", @"Frame rate", @"%.0f fps", 1, 30, 1, 8)],
			@"Parenting Helper": @[AGAChoice(@"parent", @"Parent", @[@"Below", @"Above"], 0),
				AGAChoice(@"move", @"Position", @[@"Off", @"On"], 1),
				AGAChoice(@"spin", @"Rotation", @[@"Off", @"On"], 1),
				AGAChoice(@"grow", @"Scale", @[@"Off", @"On"], 1),
				AGAChoice(@"fade", @"Opacity", @[@"Off", @"On"], 0)],
			@"Dissolve": @[seconds, when],
			@"Iris": @[seconds, when],
			@"Slide": @[seconds, when, AGAChoice(@"side", @"From", sides, 0)],
			@"Wipe": @[seconds, when, AGAChoice(@"side", @"From", sides, 0)],
			@"Zoom": @[seconds, when, AGANumber(@"from", @"Start size", @"%.0f%%", 0, 300, 5, 20)],
			@"Amplitude": @[AGANumber(@"amount", @"Gain", @"%.0f%%", 0, 400, 5, 150)],
			@"Delay & Echo": @[AGANumber(@"delay", @"Delay", @"%.0f ms", 20, 1000, 10, 250),
				AGANumber(@"feedback", @"Repeats", @"%.0f%%", 0, 90, 1, 35),
				AGANumber(@"mix", @"Echo level", @"%.0f%%", 0, 100, 1, 40)],
			@"Noise Reduction": @[AGANumber(@"threshold", @"Threshold", @"%.0f dB", -80, -10, 1, -45),
				AGANumber(@"cut", @"Reduction", @"%.0f dB", 0, 60, 1, 24)],
			@"Reverb": @[AGANumber(@"room", @"Room size", @"%.0f%%", 0, 100, 1, 60),
				AGANumber(@"damping", @"Damping", @"%.0f%%", 0, 100, 1, 40),
				AGANumber(@"mix", @"Reverb level", @"%.0f%%", 0, 100, 1, 30)],
			@"Crossfade": @[seconds, AGAChoice(@"when", @"When", @[@"In", @"Out", @"Both"], 2)],
		};
	});
	return all;
}

NSArray<AGAParam *> *AGAEffectParams(NSString *name) {
	return AGAAllParams()[name] ?: @[];
}

double AGAEffectValue(NSDictionary *effect, NSString *key) {
	NSNumber *own = effect[key];
	if (own) return own.doubleValue;
	for (AGAParam *param in AGAEffectParams(effect[@"name"])) {
		if ([param.key isEqual:key]) return param.fallback.doubleValue;
	}
	return 0;
}

NSDictionary *AGANewEffect(NSString *name) {
	NSMutableDictionary *effect = [NSMutableDictionary dictionaryWithObject:name forKey:@"name"];
	for (AGAParam *param in AGAEffectParams(name)) {
		if (param.fallback) effect[param.key] = param.fallback;
	}
	return [effect copy];
}

#pragma mark - The list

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

NSArray<NSDictionary *> *AGAShownEffects(NSDictionary *element) {
	NSArray *effects = AGAEffectsOf(element);
	if (!effects.count) return effects;
	NSMutableArray *shown = [NSMutableArray array];
	for (NSDictionary *effect in effects) {
		if (![effect[@"hidden"] boolValue]) [shown addObject:effect];
	}
	return shown;
}

BOOL AGAIsTransition(NSString *name) {
	return [@[@"Dissolve", @"Iris", @"Slide", @"Wipe", @"Zoom"] containsObject:name];
}

BOOL AGAIsSoundEffect(NSString *name) {
	return [@[@"Amplitude", @"Delay & Echo", @"Noise Reduction", @"Reverb", @"Crossfade"] containsObject:name];
}

BOOL AGAIsPictureEffect(NSString *name) {
	return AGAAllParams()[name] && !AGAIsTransition(name) && !AGAIsSoundEffect(name) && !AGAIsMotionEffect(name);
}

BOOL AGAIsMotionEffect(NSString *name) {
	return [@[@"Time Quantize", @"Parenting Helper"] containsObject:name];
}

NSDictionary *AGAEffectNamed(NSArray<NSDictionary *> *effects, NSString *name) {
	for (NSDictionary *effect in effects) {
		if ([effect[@"name"] isEqual:name]) return effect;
	}
	return nil;
}

double AGAQuantizedTime(NSArray<NSDictionary *> *effects, double time) {
	NSDictionary *effect = AGAEffectNamed(effects, @"Time Quantize");
	if (!effect) return time;
	double fps = MAX(1, AGAEffectValue(effect, @"fps"));
	// the small extra keeps a time right on a step from falling to the one before
	return floor(time * fps + 1e-6) / fps;
}

NSArray<NSDictionary *> *AGAPictureEffects(NSArray<NSDictionary *> *effects) {
	NSMutableArray *pictures = [NSMutableArray array];
	for (NSDictionary *effect in effects) {
		if (AGAIsPictureEffect(effect[@"name"])) [pictures addObject:effect];
	}
	return pictures;
}

BOOL AGAHasTimedEffect(NSArray<NSDictionary *> *effects) {
	for (NSDictionary *effect in effects) {
		if (AGAIsTransition(effect[@"name"]) || [effect[@"name"] isEqual:@"Crossfade"]) return YES;
	}
	return NO;
}

#pragma mark - Transitions

static double AGAProgress(NSDictionary *effect, double since, double left) {
	double seconds = MAX(0.01, AGAEffectValue(effect, @"seconds"));
	NSInteger when = AGAEffectValue(effect, @"when");
	// never longer than the span it runs in, "Both" gets half each
	seconds = MAX(0.01, MIN(seconds, when == 2 ? (since + left) / 2 : since + left));
	double progress = 1;
	if (when != 1) progress = MIN(progress, since / seconds);
	if (when != 0) progress = MIN(progress, left / seconds);
	progress = MAX(0, progress);
	return progress * progress * (3 - 2 * progress);
}

AGAMotion AGAMotionFor(NSArray<NSDictionary *> *effects, double since, double left) {
	AGAMotion motion = {1, 1, 1, {1, 1, 1, 1}, {0, 0}};
	for (NSDictionary *effect in effects) {
		NSString *name = effect[@"name"];
		if (!AGAIsTransition(name)) continue;
		double p = AGAProgress(effect, since, left);
		NSInteger side = MIN(3, MAX(0, (NSInteger)AGAEffectValue(effect, @"side")));
		if ([name isEqual:@"Dissolve"]) motion.alpha *= p;
		else if ([name isEqual:@"Iris"]) motion.iris = MIN(motion.iris, p);
		else if ([name isEqual:@"Wipe"]) motion.wipe[side] = MIN(motion.wipe[side], p);
		else if ([name isEqual:@"Slide"]) {
			if (side < 2) motion.slide.x += (side ? 1 : -1) * (1 - p);
			else motion.slide.y += (side == 3 ? 1 : -1) * (1 - p);
		} else {
			double from = AGAEffectValue(effect, @"from") / 100;
			motion.scale *= from + (1 - from) * p;
			motion.alpha *= p;
		}
	}
	return motion;
}

double AGACrossfadeFor(NSArray<NSDictionary *> *effects, double since, double left) {
	double share = 1;
	for (NSDictionary *effect in effects) {
		if ([effect[@"name"] isEqual:@"Crossfade"]) share *= AGAProgress(effect, since, left);
	}
	return share;
}

#pragma mark - Picture effects

CGFloat AGAEffectReach(NSArray<NSDictionary *> *effects, CGSize size) {
	CGFloat reach = 0;
	for (NSDictionary *effect in effects) {
		NSString *name = effect[@"name"];
		CGFloat radius = AGAEffectValue(effect, @"radius");
		CGFloat shift = MAX(fabs(AGAEffectValue(effect, @"dx")), fabs(AGAEffectValue(effect, @"dy")));
		if ([name isEqual:@"Blur"] || [name isEqual:@"Blur & Sharpen"]) reach += radius * 2.5;
		else if ([name isEqual:@"Shadow"]) reach += shift + radius * 1.5;
		else if ([name isEqual:@"Glow"]) reach += radius * 1.5;
		else if ([name isEqual:@"Mosaics"]) reach += AGAEffectValue(effect, @"size");
		else if ([name isEqual:@"Distort"]) reach += MAX(size.width, size.height) * 0.15;
		else if ([name isEqual:@"Transform"]) {
			CGFloat zoom = AGAEffectValue(effect, @"zoom") / 100;
			CGFloat turned = AGAEffectValue(effect, @"turn") != 0 ? hypot(size.width, size.height) / 2 * zoom - MIN(size.width, size.height) / 2
				: MAX(size.width, size.height) * (zoom - 1) / 2;
			reach += MAX(0, turned) + shift;
		}
	}
	// a huge picture costs memory SpringBoard doesn't have
	return MIN(400, ceil(reach));
}

CIContext *AGARenderContext(void) {
	static CIContext *context;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ context = [CIContext context]; });
	return context;
}

static CIColor *AGACIColor(uint32_t rgb) {
	return [CIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0];
}

static CIImage *AGASolid(uint32_t rgb, CGRect rect) {
	return [[CIImage imageWithColor:AGACIColor(rgb)] imageByCroppingToRect:rect];
}

static CIImage *AGACombine(NSString *filter, CIImage *front, CIImage *back) {
	return [front imageByApplyingFilter:filter withInputParameters:@{kCIInputBackgroundImageKey: back}];
}

static CIImage *AGAFade(CIImage *image, double alpha) {
	CIImage *faded = [image imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{@"inputAVector": [CIVector vectorWithX:0 Y:0 Z:0 W:alpha]}];
	return alpha > 1 ? [faded imageByApplyingFilter:@"CIColorClamp" withInputParameters:@{}] : faded;
}

// the picture's outline in one colour
static CIImage *AGASilhouette(CIImage *image, uint32_t rgb) {
	return AGACombine(@"CISourceInCompositing", AGASolid(rgb, image.extent), image);
}

static CIImage *AGAControlsFilter(CIImage *image, double saturation, double contrast, double brightness) {
	return [image imageByApplyingFilter:@"CIColorControls" withInputParameters:@{
		@"inputSaturation": @(saturation), @"inputContrast": @(contrast), @"inputBrightness": @(brightness)}];
}

static CIImage *AGAHue(CIImage *image, double degrees) {
	return [image imageByApplyingFilter:@"CIHueAdjust" withInputParameters:@{@"inputAngle": @(degrees * M_PI / 180)}];
}

static CIImage *AGABlurred(CIImage *image, double sigma) {
	return sigma > 0 ? [image imageByApplyingGaussianBlurWithSigma:sigma] : image;
}

// a colour cube that makes everything close to one colour transparent
static NSData *AGAKeyCube(uint32_t key, float tolerance, float softness) {
	static const int side = 32;
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSCache new];
		cache.countLimit = 4;
	});
	NSString *name = [NSString stringWithFormat:@"%u %.3f %.3f", key, tolerance, softness];
	NSData *known = [cache objectForKey:name];
	if (known) return known;
	float kr = ((key >> 16) & 0xff) / 255.0f, kg = ((key >> 8) & 0xff) / 255.0f, kb = (key & 0xff) / 255.0f;
	float kcb = -0.1687f * kr - 0.3313f * kg + 0.5f * kb, kcr = 0.5f * kr - 0.4187f * kg - 0.0813f * kb;
	// a grey, black or white key has no hue to go by
	BOOL colourful = hypotf(kcb, kcr) > 0.15f;
	NSMutableData *data = [NSMutableData dataWithLength:side * side * side * 4 * sizeof(float)];
	float *cube = data.mutableBytes;
	for (int b = 0; b < side; b++) {
		for (int g = 0; g < side; g++) {
			for (int r = 0; r < side; r++, cube += 4) {
				float red = r / (side - 1.0f), green = g / (side - 1.0f), blue = b / (side - 1.0f);
				float cb = -0.1687f * red - 0.3313f * green + 0.5f * blue, cr = 0.5f * red - 0.4187f * green - 0.0813f * blue;
				float away = colourful ? hypotf(cb - kcb, cr - kcr) / 0.8f
					: sqrtf(((red - kr) * (red - kr) + (green - kg) * (green - kg) + (blue - kb) * (blue - kb)) / 3);
				float alpha = softness > 0 ? MIN(1, MAX(0, (away - tolerance) / softness)) : away > tolerance;
				cube[0] = red * alpha;
				cube[1] = green * alpha;
				cube[2] = blue * alpha;
				cube[3] = alpha;
			}
		}
	}
	[cache setObject:data forKey:name];
	return data;
}

static CIImage *AGAApply(CIImage *image, NSDictionary *effect, CGRect box, CGFloat scale, uint32_t color) {
	NSString *name = effect[@"name"];
	double (^v)(NSString *) = ^(NSString *key) { return AGAEffectValue(effect, key); };
	CGRect extent = image.extent;
	CGPoint middle = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));

	if ([name isEqual:@"Blur"]) return AGABlurred(image, v(@"radius") * scale);
	if ([name isEqual:@"Monochrome"]) return AGAControlsFilter(image, 1 - v(@"amount") / 100, 1, 0);
	if ([name isEqual:@"Vivid"]) return AGAControlsFilter(image, v(@"amount") / 100, 1, 0);
	if ([name isEqual:@"Brighten"]) return [image imageByApplyingFilter:@"CIExposureAdjust" withInputParameters:@{@"inputEV": @(v(@"exposure"))}];
	if ([name isEqual:@"Adjust"]) {
		CIImage *adjusted = AGAControlsFilter(image, v(@"saturation") / 100, v(@"contrast") / 100, v(@"brightness") / 200);
		return [adjusted imageByApplyingFilter:@"CIExposureAdjust" withInputParameters:@{@"inputEV": @(v(@"exposure"))}];
	}
	if ([name isEqual:@"Blur & Sharpen"]) {
		CIImage *output = AGABlurred(image, v(@"radius") * scale);
		if (v(@"amount") <= 0) return output;
		return [output imageByApplyingFilter:@"CISharpenLuminance" withInputParameters:@{@"inputSharpness": @(v(@"amount") / 50)}];
	}
	if ([name isEqual:@"Technical"]) {
		double a = v(@"amount") / 100;
		return AGAHue(AGAControlsFilter(image, 1 - 0.6 * a, 1 + 0.4 * a, 0), -20 * a);
	}
	if ([name isEqual:@"Color Correction"]) {
		CIImage *output = [image imageByApplyingFilter:@"CITemperatureAndTint" withInputParameters:@{
			@"inputNeutral": [CIVector vectorWithX:6500 + v(@"warmth") * 35 Y:v(@"tint")], @"inputTargetNeutral": [CIVector vectorWithX:6500 Y:0]}];
		output = AGAHue(output, v(@"hue"));
		return [output imageByApplyingFilter:@"CIGammaAdjust" withInputParameters:@{@"inputPower": @(100 / MAX(1, v(@"gamma")))}];
	}
	if ([name isEqual:@"Cinematic"]) {
		double a = v(@"amount") / 100;
		CIImage *output = AGAControlsFilter(image, 1 - 0.2 * a, 1 + 0.2 * a, 0);
		// warm highlights, teal shadows
		output = [output imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{
			@"inputRVector": [CIVector vectorWithX:1 + 0.1 * a Y:0 Z:0 W:0], @"inputBVector": [CIVector vectorWithX:0 Y:0 Z:1 - 0.12 * a W:0],
			@"inputBiasVector": [CIVector vectorWithX:-0.01 * a Y:0 Z:0.025 * a W:0]}];
		CGFloat bar = box.size.height * v(@"bars") / 100;
		if (bar < 1) return output;
		for (NSNumber *y in @[@(CGRectGetMinY(box)), @(CGRectGetMaxY(box) - bar)]) {
			output = [AGASolid(0, CGRectMake(box.origin.x, y.doubleValue, box.size.width, bar)) imageByCompositingOverImage:output];
		}
		return output;
	}
	if ([name isEqual:@"Mosaics"]) {
		return [image imageByApplyingFilter:@"CIPixellate" withInputParameters:@{
			@"inputScale": @(MAX(1, v(@"size") * scale)), @"inputCenter": [CIVector vectorWithCGPoint:box.origin]}];
	}
	if ([name isEqual:@"Bevel Edges"]) {
		double size = v(@"size") * scale, angle = v(@"angle") * M_PI / 180, strength = v(@"amount") / 100;
		CGFloat x = cos(angle) * size, y = sin(angle) * size;
		CIImage *output = image;
		// the edge facing the light is white, the other one black
		for (int side = 1; side >= -1; side -= 2) {
			CIImage *shape = AGASilhouette(image, side > 0 ? 0xffffff : 0);
			CIImage *moved = [shape imageByApplyingTransform:CGAffineTransformMakeTranslation(-x * side, -y * side)];
			CIImage *edge = AGABlurred(AGACombine(@"CISourceOutCompositing", shape, moved), size / 4);
			output = AGACombine(@"CISourceAtopCompositing", AGAFade(edge, strength), output);
		}
		return output;
	}
	if ([name isEqual:@"Shadow"] || [name isEqual:@"Glow"]) {
		BOOL glow = [name isEqual:@"Glow"];
		NSNumber *own = effect[@"color"];
		CIImage *under = AGASilhouette(image, own ? own.unsignedIntValue : (glow ? color : 0));
		under = AGAFade(AGABlurred(under, v(@"radius") * scale / 2), v(@"amount") / 100);
		// y grows upwards here
		if (!glow) under = [under imageByApplyingTransform:CGAffineTransformMakeTranslation(v(@"dx") * scale, -v(@"dy") * scale)];
		return [image imageByCompositingOverImage:under];
	}
	if ([name isEqual:@"PiPs"]) {
		double share = v(@"share") / 100, margin = MIN(box.size.width, box.size.height) * 0.04;
		NSInteger corner = v(@"corner");
		CGSize size = CGSizeMake(box.size.width * share, box.size.height * share);
		CGRect place = CGRectMake(corner % 2 ? CGRectGetMaxX(box) - margin - size.width : CGRectGetMinX(box) + margin,
			corner < 2 ? CGRectGetMaxY(box) - margin - size.height : CGRectGetMinY(box) + margin, size.width, size.height);
		CGAffineTransform shrink = CGAffineTransformMakeTranslation(place.origin.x, place.origin.y);
		shrink = CGAffineTransformScale(shrink, share, share);
		shrink = CGAffineTransformTranslate(shrink, -box.origin.x, -box.origin.y);
		CIImage *small = [[image imageByCroppingToRect:box] imageByApplyingTransform:shrink];
		CIImage *output = image;
		double border = v(@"border") * scale;
		if (border > 0) output = [AGASolid(0xffffff, CGRectInset(place, -border, -border)) imageByCompositingOverImage:output];
		return [small imageByCompositingOverImage:output];
	}
	if ([name isEqual:@"Distort"]) {
		NSInteger style = v(@"style");
		double amount = v(@"amount") / 100, radius = MAX(box.size.width, box.size.height) / 2 * v(@"reach") / 100;
		NSMutableDictionary *input = [@{@"inputCenter": [CIVector vectorWithCGPoint:middle], @"inputRadius": @(radius)} mutableCopy];
		if (style == 0) input[@"inputAngle"] = @(amount * M_PI);
		else input[@"inputScale"] = @(amount);
		return [image imageByApplyingFilter:style == 0 ? @"CITwirlDistortion" : style == 1 ? @"CIBumpDistortion" : @"CIPinchDistortion" withInputParameters:input];
	}
	if ([name isEqual:@"Keying"]) {
		uint32_t key = v(@"color");
		CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
		CIImage *output = [image imageByApplyingFilter:@"CIColorCubeWithColorSpace" withInputParameters:@{
			@"inputCubeDimension": @32, @"inputCubeData": AGAKeyCube(key, v(@"tolerance") / 100, v(@"softness") / 200),
			@"inputColorSpace": (__bridge id)space}];
		CGColorSpaceRelease(space);
		// the cube knows nothing of what was transparent already
		return AGACombine(@"CISourceInCompositing", output, image);
	}
	if ([name isEqual:@"Stylize"]) {
		NSInteger style = v(@"style");
		CIImage *styled;
		if (style == 0) styled = [image imageByApplyingFilter:@"CIColorPosterize" withInputParameters:@{@"inputLevels": @(v(@"levels"))}];
		else if (style == 1) styled = [image imageByApplyingFilter:@"CIColorInvert" withInputParameters:@{}];
		else if (style == 2) styled = [image imageByApplyingFilter:@"CISepiaTone" withInputParameters:@{@"inputIntensity": @1}];
		else {
			CIImage *solid = [image imageByCompositingOverImage:AGASolid(0, extent)];
			styled = [solid imageByApplyingFilter:@"CIEdges" withInputParameters:@{@"inputIntensity": @6}];
			styled = [styled imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{
				@"inputAVector": [CIVector vectorWithX:0 Y:0 Z:0 W:0], @"inputBiasVector": [CIVector vectorWithX:0 Y:0 Z:0 W:1]}];
			styled = AGACombine(@"CISourceInCompositing", [styled imageByCroppingToRect:extent], image);
		}
		return AGACombine(@"CISourceAtopCompositing", AGAFade(styled, v(@"amount") / 100), image);
	}
	if ([name isEqual:@"Transform"]) {
		NSInteger flip = v(@"flip");
		double zoom = MAX(0.01, v(@"zoom") / 100);
		CGAffineTransform place = CGAffineTransformMakeTranslation(-middle.x, -middle.y);
		place = CGAffineTransformConcat(place, CGAffineTransformMakeScale(flip == 1 || flip == 3 ? -zoom : zoom, flip >= 2 ? -zoom : zoom));
		place = CGAffineTransformConcat(place, CGAffineTransformMakeRotation(-v(@"turn") * M_PI / 180));
		place = CGAffineTransformConcat(place, CGAffineTransformMakeTranslation(middle.x + v(@"dx") * scale, middle.y - v(@"dy") * scale));
		return [image imageByApplyingTransform:place];
	}
	return image;
}

CIImage *AGAApplyEffects(CIImage *image, NSArray<NSDictionary *> *effects, CGRect box, CGFloat scale, uint32_t color) {
	CGRect extent = image.extent;
	for (NSDictionary *effect in effects) {
		if (!AGAIsPictureEffect(effect[@"name"])) continue;
		// cropped after each one, so blurs and distortions don't grow without end
		image = [AGAApply(image, effect, box, scale, color) imageByCroppingToRect:extent];
	}
	return image;
}

UIImage *AGARendered(CIImage *output, UIImage *source) {
	CGImageRef result = [AGARenderContext() createCGImage:output fromRect:CGRectMake(0, 0, CGImageGetWidth(source.CGImage), CGImageGetHeight(source.CGImage))];
	if (!result) return source;
	UIImage *image = [UIImage imageWithCGImage:result scale:source.scale orientation:UIImageOrientationUp];
	CGImageRelease(result);
	return image;
}

UIImage *AGAFiltered(UIImage *image, NSArray<NSString *> *names) {
	if (!image.CGImage || !names.count) return image;
	NSMutableArray *effects = [NSMutableArray array];
	for (NSString *name in names) [effects addObject:AGANewEffect(name)];
	CIImage *input = [CIImage imageWithCGImage:image.CGImage];
	return AGARendered(AGAApplyEffects(input, effects, input.extent, image.scale, 0xffffff), image);
}
