#import <UIKit/UIKit.h>

// Themes are stored relative to the screen, never in points. They are turned into
// points for whatever canvas shows them, and back again when saved.
//
//   x, y      fraction of the canvas width / height. x is measured from the horizontal
//             centre. They name the middle of the element (the clock and date: x is the
//             middle, y the top)
//   w, h      and every other length (font, radius, line...): fraction of the canvas's
//             short side, so nothing gets stretched
//   "stretch" the element covers the whole canvas, so w and h are fractions of the width
//             and height, and it keeps covering it on any screen
//
// "units": 1 marks a stored theme. Without it the theme is an older one, in points

static inline BOOL AGAIsRelative(NSDictionary *data) {
	return [data[@"units"] isEqual:@1];
}

// stored = (points + shift) / by, and back. Rounded on the way back, so a round trip is exact
static inline id AGAConvertNumber(id value, double by, double shift, BOOL store) {
	if (![value isKindOfClass:NSNumber.class]) return value;
	if (store) return @(([value doubleValue] + shift) / by);
	return @(round(([value doubleValue] * by - shift) * 1000) / 1000);
}

static inline NSDictionary *AGAConvertElement(NSDictionary *element, CGSize canvas, BOOL store) {
	NSString *type = element[@"type"], *shape = element[@"shape"];
	BOOL label = [type isEqual:@"time"] || [type isEqual:@"date"];
	double unit = MIN(canvas.width, canvas.height);
	NSMutableDictionary *result = [element mutableCopy];
	BOOL stretch;
	if (store) {
		// defaults that are lengths are written out, so they scale too
		if (([type isEqual:@"shape"] || [type isEqual:@"picture"]) && !result[@"radius"]) result[@"radius"] = @12;
		if ([type isEqual:@"pen"] && !result[@"line"]) result[@"line"] = @5;
		stretch = !label && ![shape isEqual:@"square"] && ![shape isEqual:@"circle"]
			&& [element[@"w"] doubleValue] >= canvas.width - 0.5 && [element[@"h"] doubleValue] >= canvas.height - 0.5;
		result[@"stretch"] = stretch ? @YES : nil;
	} else {
		stretch = [element[@"stretch"] boolValue];
		result[@"stretch"] = nil;
	}
	double wide = stretch ? canvas.width : unit, tall = stretch ? canvas.height : unit;
	// half the element's size in points, to get from its corner to its middle
	double halfW = label ? 0 : [element[@"w"] doubleValue] * (store ? 1 : wide) / 2;
	double halfH = label ? 0 : [element[@"h"] doubleValue] * (store ? 1 : tall) / 2;

	NSMutableDictionary *keys = [element[@"keys"] mutableCopy];
	void (^convert)(NSString *, double, double) = ^(NSString *key, double by, double shift) {
		if (result[key]) result[key] = AGAConvertNumber(result[key], by, shift, store);
		// keyframes are [time, value] with an optional curve, which has no units
		if (!keys[key]) return;
		NSMutableArray *track = [NSMutableArray array];
		for (NSArray *frame in keys[key]) {
			NSMutableArray *converted = [frame mutableCopy];
			converted[1] = AGAConvertNumber(frame[1], by, shift, store);
			[track addObject:[converted copy]];
		}
		keys[key] = [track copy];
	};
	convert(@"x", canvas.width, halfW);
	convert(@"y", canvas.height, halfH);
	convert(@"w", wide, 0);
	convert(@"h", tall, 0);
	for (NSString *key in @[@"font", @"radius", @"line", @"strokeWidth", @"borderWidth", @"outlineWidth", @"padding", @"bgX", @"bgY", @"bgRadius", @"panX", @"panY"]) convert(key, unit, 0);
	if (keys) result[@"keys"] = [keys copy];
	NSArray *effects = result[@"effects"];
	if ([effects isKindOfClass:NSArray.class]) {
		NSMutableArray *converted = [NSMutableArray array];
		for (NSDictionary *effect in effects) {
			NSMutableDictionary *own = [effect mutableCopy];
			for (NSString *key in @[@"dx", @"dy", @"radius", @"size", @"border"]) {
				if (own[key]) own[key] = AGAConvertNumber(own[key], unit, 0, store);
			}
			[converted addObject:[own copy]];
		}
		result[@"effects"] = converted;
	}
	return result;
}

static inline NSDictionary *AGAConvertTheme(NSDictionary *data, CGSize canvas, BOOL store) {
	if (canvas.width <= 0 || canvas.height <= 0) return data;
	NSMutableDictionary *result = [data mutableCopy];
	// the clock's and date's font sizes
	for (NSString *key in @[@"time", @"date"]) {
		if (result[key]) result[key] = AGAConvertNumber(result[key], MIN(canvas.width, canvas.height), 0, store);
	}
	if (data[@"elements"]) {
		NSMutableArray *elements = [NSMutableArray array];
		for (NSDictionary *element in data[@"elements"]) [elements addObject:AGAConvertElement(element, canvas, store)];
		result[@"elements"] = elements;
	}
	result[@"units"] = store ? @1 : nil;
	return result;
}

// points on a canvas of this size -> what is saved
static inline NSDictionary *AGAStoreTheme(NSDictionary *data, CGSize canvas) {
	return AGAIsRelative(data) ? data : AGAConvertTheme(data, canvas, YES);
}

// what is saved -> points on a canvas of this size. Older themes were drawn on their
// own "canvas" size, or on this screen when they have none
static inline NSDictionary *AGALoadTheme(NSDictionary *data, CGSize canvas) {
	if (!data.count) return data;
	if (!AGAIsRelative(data)) {
		NSArray *own = data[@"canvas"];
		CGSize drawn = [own isKindOfClass:NSArray.class] && own.count == 2 ? CGSizeMake([own[0] doubleValue], [own[1] doubleValue]) : canvas;
		if (CGSizeEqualToSize(drawn, canvas)) return data;
		data = AGAStoreTheme(data, drawn);
	}
	return AGAConvertTheme(data, canvas, NO);
}
