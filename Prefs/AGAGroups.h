#import <Foundation/Foundation.h>

// Layer groups. Elements stay one flat list, back to front, and name their group
// with "group". A group is {uid, name, hidden, locked, collapsed}, and its members
// are always next to each other. Only Foundation, so it can be tested anywhere

NSMutableDictionary *AGAGroupOf(NSArray *groups, NSDictionary *element);
// the element's own flag ("hidden" or "locked"), or its group's
BOOL AGAFlag(NSArray *groups, NSDictionary *element, NSString *key);
NSArray<NSMutableDictionary *> *AGAMembers(NSArray *elements, NSDictionary *group);
// forgets groups that don't exist and brings the members of each one together
void AGAGroupsNormalize(NSMutableArray *elements, NSArray *groups);
// what the layer list shows, front first. Group rows have no "type". Empty groups
// have no place in the stack, so they are listed at the top
NSArray<NSMutableDictionary *> *AGALayerRows(NSArray *elements, NSArray *groups);
// a row of that list was dragged from one index to another
void AGAMoveRow(NSMutableArray *elements, NSArray *groups, NSUInteger from, NSUInteger to);
// joins a group at its front, or leaves it (nil) and stays just in front of it
void AGASetGroup(NSMutableArray *elements, NSArray *groups, NSMutableDictionary *element, NSDictionary *group);
// one step forward (1) or back (-1). Members stay in their group, others jump a whole group
void AGAStepElement(NSMutableArray *elements, NSMutableDictionary *element, NSInteger step);
