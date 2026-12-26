#import "AGAGroups.h"

NSMutableDictionary *AGAGroupOf(NSArray *groups, NSDictionary *element) {
	if (!element[@"group"]) return nil;
	for (NSMutableDictionary *group in groups) {
		if ([group[@"uid"] isEqual:element[@"group"]]) return group;
	}
	return nil;
}

BOOL AGAFlag(NSArray *groups, NSDictionary *element, NSString *key) {
	return [element[key] boolValue] || [AGAGroupOf(groups, element)[key] boolValue];
}

NSArray<NSMutableDictionary *> *AGAMembers(NSArray *elements, NSDictionary *group) {
	NSMutableArray *members = [NSMutableArray array];
	for (NSDictionary *element in elements) {
		if ([element[@"group"] isEqual:group[@"uid"]]) [members addObject:element];
	}
	return members;
}

void AGAGroupsNormalize(NSMutableArray *elements, NSArray *groups) {
	NSMutableArray *ordered = [NSMutableArray array];
	NSMutableSet *placed = [NSMutableSet set];
	// from the front, so a group sits where its frontmost member is
	for (NSMutableDictionary *element in elements.reverseObjectEnumerator) {
		NSDictionary *group = AGAGroupOf(groups, element);
		if (!group) {
			[element removeObjectForKey:@"group"];
			[ordered insertObject:element atIndex:0];
		} else if (![placed containsObject:group[@"uid"]]) {
			[placed addObject:group[@"uid"]];
			NSArray *members = AGAMembers(elements, group);
			[ordered replaceObjectsInRange:NSMakeRange(0, 0) withObjectsFromArray:members];
		}
	}
	[elements setArray:ordered];
}

NSArray<NSMutableDictionary *> *AGALayerRows(NSArray *elements, NSArray *groups) {
	NSMutableArray *rows = [NSMutableArray array];
	NSMutableSet *listed = [NSMutableSet set];
	// newest empty group first
	for (NSMutableDictionary *group in groups.reverseObjectEnumerator) {
		if (!AGAMembers(elements, group).count) [rows addObject:group];
	}
	for (NSMutableDictionary *element in elements.reverseObjectEnumerator) {
		NSMutableDictionary *group = AGAGroupOf(groups, element);
		if (group && ![listed containsObject:group[@"uid"]]) {
			[listed addObject:group[@"uid"]];
			[rows addObject:group];
		}
		if (!group || ![group[@"collapsed"] boolValue]) [rows addObject:element];
	}
	return rows;
}

// where to insert so that the result is just in front of what the row shows
static NSUInteger AGAInFrontOf(NSArray *elements, NSArray *rows, NSUInteger start) {
	for (NSUInteger i = start; i < rows.count; i++) {
		NSDictionary *row = rows[i];
		NSDictionary *front = row[@"type"] ? row : AGAMembers(elements, row).lastObject;
		if (front) return [elements indexOfObjectIdenticalTo:front] + 1;
	}
	return 0;
}

void AGAMoveRow(NSMutableArray *elements, NSArray *groups, NSUInteger from, NSUInteger to) {
	NSMutableArray *rows = [AGALayerRows(elements, groups) mutableCopy];
	if (from >= rows.count || to >= rows.count || from == to) return;
	NSMutableDictionary *item = rows[from];
	[rows removeObjectAtIndex:from];
	[rows insertObject:item atIndex:to];

	if (item[@"type"]) {
		NSDictionary *above = to ? rows[to - 1] : nil;
		NSDictionary *below = to + 1 < rows.count ? rows[to + 1] : nil;
		// dragged onto a group from below, which lands the layer just above its header
		NSDictionary *onto = from > to && below && !below[@"type"] && ![below[@"uid"] isEqual:item[@"group"]] ? below : nil;
		// dragged onto a folded one from above, which lands just below it
		if (!onto && from < to && above && !above[@"type"] && [above[@"collapsed"] boolValue]) onto = above;
		if (onto) {
			[elements removeObjectIdenticalTo:item];
			NSDictionary *front = AGAMembers(elements, onto).lastObject;
			item[@"group"] = onto[@"uid"];
			// an empty group takes the layer to where the group was listed
			NSUInteger index = front ? [elements indexOfObjectIdenticalTo:front] + 1 : AGAInFrontOf(elements, rows, to + 2);
			[elements insertObject:item atIndex:index];
			return;
		}
		id joins = nil;
		if (above && !above[@"type"]) {
			// right under an open group header
			if (![above[@"collapsed"] boolValue]) joins = above[@"uid"];
		} else if (above[@"group"]) {
			// between two members, or a member moved to the end of its own group
			if ([below[@"group"] isEqual:above[@"group"]] || [item[@"group"] isEqual:above[@"group"]]) joins = above[@"group"];
		}
		[elements removeObjectIdenticalTo:item];
		item[@"group"] = joins;
		[elements insertObject:item atIndex:AGAInFrontOf(elements, rows, to + 1)];
		return;
	}

	// a whole group
	NSArray *members = AGAMembers(elements, item);
	if (!members.count) return;
	for (NSUInteger i = rows.count; i--;) {
		if ([members indexOfObjectIdenticalTo:rows[i]] != NSNotFound) [rows removeObjectAtIndex:i];
	}
	NSUInteger next = [rows indexOfObjectIdenticalTo:item] + 1;
	// dropped inside another group: go behind all of it, groups don't nest
	while (next < rows.count && rows[next][@"type"] && rows[next][@"group"]) next++;
	for (NSDictionary *member in members) [elements removeObjectIdenticalTo:member];
	NSUInteger index = AGAInFrontOf(elements, rows, next);
	for (NSDictionary *member in members) [elements insertObject:member atIndex:index++];
}

void AGASetGroup(NSMutableArray *elements, NSArray *groups, NSMutableDictionary *element, NSDictionary *group) {
	NSDictionary *old = AGAGroupOf(groups, element);
	if (old == group) return;
	NSDictionary *target = group ?: old;
	NSUInteger from = [elements indexOfObjectIdenticalTo:element];
	if (from == NSNotFound) return;
	[elements removeObjectAtIndex:from];
	NSDictionary *front = AGAMembers(elements, target).lastObject;
	element[@"group"] = group[@"uid"];
	// an empty group takes the layer where it is
	[elements insertObject:element atIndex:front ? [elements indexOfObjectIdenticalTo:front] + 1 : from];
}

void AGAStepElement(NSMutableArray *elements, NSMutableDictionary *element, NSInteger step) {
	NSUInteger index = [elements indexOfObjectIdenticalTo:element];
	if (index == NSNotFound || (NSInteger)index + step < 0 || index + step >= elements.count) return;
	NSDictionary *next = elements[index + step];
	NSString *group = element[@"group"], *other = next[@"group"];
	if (group && ![group isEqual:other]) return;
	NSUInteger target = index + step;
	if (!group && other) {
		while ((NSInteger)target + step >= 0 && target + step < elements.count && [elements[target + step][@"group"] isEqual:other]) target += step;
	}
	[elements removeObjectAtIndex:index];
	[elements insertObject:element atIndex:target];
}
