#import <Foundation/Foundation.h>

// Verbose log shared by the tweak and the settings bundle.
// AGALog is silent unless "Enable Logging" is on, AGAError is always written.
void AGALogWrite(BOOL error, const char *function, int line, NSString *format, ...) NS_FORMAT_FUNCTION(4, 5);

#define AGALog(...) AGALogWrite(NO, __PRETTY_FUNCTION__, __LINE__, __VA_ARGS__)
#define AGAError(...) AGALogWrite(YES, __PRETTY_FUNCTION__, __LINE__, __VA_ARGS__)
