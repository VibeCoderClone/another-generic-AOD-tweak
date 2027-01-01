#import <Foundation/Foundation.h>

// Verbose log shared by the tweak and the settings bundle.
// AGALog is silent unless "Enable Logging" is on, AGAError is always written.
void AGALogWrite(BOOL error, const char *function, int line, NSString *format, ...) NS_FORMAT_FUNCTION(4, 5);

#define AGALog(...) AGALogWrite(NO, __PRETTY_FUNCTION__, __LINE__, __VA_ARGS__)
// CPU time of the tweak's own hot paths, for the profiler. Nested time counts once
typedef enum { AGAProfLayout, AGAProfDraw, AGAProfEffects, AGAProfMedia, AGAProfScript, AGAProfWallpaper, AGAProfCount } AGAProfSection;
typedef struct AGAProfScope { AGAProfSection section; uint64_t start, child; struct AGAProfScope *parent; } AGAProfScope;
void AGAProfBegin(AGAProfScope *scope);
void AGAProfEnd(AGAProfScope *scope);
// nanoseconds since the last call
uint64_t AGAProfTake(AGAProfSection section);
#define AGA_PROFILE(which) __attribute__((cleanup(AGAProfEnd))) AGAProfScope agaScope = {which}; AGAProfBegin(&agaScope)

#define AGAError(...) AGALogWrite(YES, __PRETTY_FUNCTION__, __LINE__, __VA_ARGS__)
