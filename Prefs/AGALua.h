#include <math.h>
#include <stddef.h>

// What element.property.set() can change: Lua name, element key, lowest, highest.
// X, Y, width and height are the numbers the Property panel shows. Masking is left out
#define AGA_PROPERTIES(P) \
	P(X_POS, "x", -HUGE_VAL, HUGE_VAL) \
	P(Y_POS, "y", -HUGE_VAL, HUGE_VAL) \
	P(WIDTH, "w", 0, HUGE_VAL) \
	P(HEIGHT, "h", 0, HUGE_VAL) \
	P(FONT_SIZE, "font", 0.1, HUGE_VAL) \
	P(OPACITY, "alpha", 0, 100) \
	P(ROTATION, "rot", -HUGE_VAL, HUGE_VAL) \
	P(CORNER_RADIUS, "radius", 0, HUGE_VAL) \
	P(COLOR, "color", 0, 0xffffff) \
	P(LINE_WIDTH, "line", 0, HUGE_VAL) \
	P(ZOOM, "zoom", 0, HUGE_VAL) \
	P(OFFSET_X, "panX", -HUGE_VAL, HUGE_VAL) \
	P(OFFSET_Y, "panY", -HUGE_VAL, HUGE_VAL) \
	P(SPEED, "speed", 1, HUGE_VAL) \
	P(VOLUME, "volume", 0, 100) \
	P(HIDDEN, "hidden", 0, 1) \
	P(TEXT, "text", 0, 0) \
	P(SHAPE, "shape", 0, 3)

#define AGA_ENUM(name, key, low, high) AGA_PROP_##name,
enum { AGA_PROPERTIES(AGA_ENUM) AGA_PROPERTY_COUNT };
#undef AGA_ENUM

#define AGA_ALL_PROPERTIES ((1u << AGA_PROPERTY_COUNT) - 1)
#define AGA_TEXT_LENGTH 256

// SHAPE values are indexes into this
extern const char *const AGALuaShapes[];

typedef struct {
	int set, hasFrom;
	double from, to, curve[4], seconds;
} AGALuaChange;

// one per property, a later set() of the same one replaces the earlier
typedef struct {
	AGALuaChange change[AGA_PROPERTY_COUNT];
	// TEXT keeps its values here
	char textFrom[AGA_TEXT_LENGTH + 1], textTo[AGA_TEXT_LENGTH + 1];
} AGALuaChanges;

// Runs one script in a new, locked down LuaJIT state: no files, processes, FFI or
// native modules, at most 8 MB of memory and 0.25 s. Returns what it printed.
// *error is NULL on success. The caller frees both
char *AGALuaRun(const char *source, size_t length, char **error);

// The same, for a script started by something. trigger and count become
// aga.trigger and aga.count. *shown gets the text of the last aga.show() call,
// or NULL if there was none. The caller frees it too.
// properties has a bit for each one the element has. changes (may be NULL) gets
// what element.property.set() asked for, and stays empty if the script failed
char *AGALuaRunEvent(const char *source, size_t length, const char *trigger, unsigned count, unsigned properties, AGALuaChanges *changes, char **shown, char **error);

// Runs the built in checks of the engine and its sandbox, one PASS or FAIL line
// each. The caller frees it
char *AGALuaSelfTest(void);
