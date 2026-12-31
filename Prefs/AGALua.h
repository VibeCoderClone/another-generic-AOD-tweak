#include <math.h>
#include <stddef.h>
#include <stdint.h>

// What a script can change: constant name (element.X_POS), field name (self.x), element key,
// kind, lowest, highest. X, Y, width and height are the numbers the Property panel shows
#define AGA_PROPERTIES(P) \
	P(X_POS, "x", "x", NUMBER, -HUGE_VAL, HUGE_VAL) \
	P(Y_POS, "y", "y", NUMBER, -HUGE_VAL, HUGE_VAL) \
	P(WIDTH, "width", "w", NUMBER, 0, HUGE_VAL) \
	P(HEIGHT, "height", "h", NUMBER, 0, HUGE_VAL) \
	P(FONT_SIZE, "font_size", "font", NUMBER, 0.1, HUGE_VAL) \
	P(OPACITY, "opacity", "alpha", NUMBER, 0, 100) \
	P(ROTATION, "rotation", "rot", NUMBER, -HUGE_VAL, HUGE_VAL) \
	P(CORNER_RADIUS, "corner_radius", "radius", NUMBER, 0, HUGE_VAL) \
	P(COLOR, "color", "color", RGB, 0, 0xffffff) \
	P(LINE_WIDTH, "line_width", "line", NUMBER, 0, HUGE_VAL) \
	P(ZOOM, "zoom", "zoom", NUMBER, 0, HUGE_VAL) \
	P(OFFSET_X, "offset_x", "panX", NUMBER, -HUGE_VAL, HUGE_VAL) \
	P(OFFSET_Y, "offset_y", "panY", NUMBER, -HUGE_VAL, HUGE_VAL) \
	P(SPEED, "speed", "speed", NUMBER, 1, HUGE_VAL) \
	P(VOLUME, "volume", "volume", NUMBER, 0, 100) \
	P(HIDDEN, "hidden", "hidden", BOOLEAN, 0, 1) \
	P(TEXT, "text", "text", STRING, 0, 0) \
	P(SHAPE, "shape", "shape", SHAPE, 0, 3) \
	P(Z_POS, "z", "z", NUMBER, -2000, 700) \
	P(SCALE, "scale", "scale", NUMBER, 0, 2000) \
	P(SKEW, "skew", "skewX", NUMBER, -89, 89) \
	P(FILL_OPACITY, "fill_opacity", "fillAlpha", NUMBER, 0, 100) \
	P(STROKE_WIDTH, "stroke_width", "strokeWidth", NUMBER, 0, 200) \
	P(STROKE_COLOR, "stroke_color", "strokeColor", RGB, 0, 0xffffff) \
	P(BORDER_WIDTH, "border_width", "borderWidth", NUMBER, 0, 200) \
	P(BORDER_COLOR, "border_color", "borderColor", RGB, 0, 0xffffff) \
	P(OUTLINE_WIDTH, "outline_width", "outlineWidth", NUMBER, 0, 200) \
	P(OUTLINE_COLOR, "outline_color", "outlineColor", RGB, 0, 0xffffff) \
	P(BACKGROUND, "background", "bg", BOOLEAN, 0, 1) \
	P(PADDING, "padding", "padding", NUMBER, -500, 500) \
	P(BACKGROUND_X, "background_x", "bgX", NUMBER, -500, 500) \
	P(BACKGROUND_Y, "background_y", "bgY", NUMBER, -500, 500) \
	P(BACKGROUND_RADIUS, "background_radius", "bgRadius", NUMBER, 0, 2000) \
	P(BACKGROUND_COLOR, "background_color", "bgColor", RGB, 0, 0xffffff)

#define AGA_ENUM(name, field, key, kind, low, high) AGA_PROP_##name,
enum { AGA_PROPERTIES(AGA_ENUM) AGA_PROPERTY_COUNT };
#undef AGA_ENUM

enum { AGA_KIND_NUMBER, AGA_KIND_RGB, AGA_KIND_BOOLEAN, AGA_KIND_STRING, AGA_KIND_SHAPE };

#define AGA_ALL_PROPERTIES ((UINT64_C(1) << AGA_PROPERTY_COUNT) - 1)

// SHAPE values are indexes into this
extern const char *const AGALuaShapes[];

// one element of the theme, as a script sees it
typedef struct {
	const char *name, *type;
	// index into AGALuaInput.groups, or -1
	int group;
	// a bit for each property the element has
	uint64_t properties;
} AGALuaElement;

typedef struct {
	const char *host, *path, *method, *body;
	int port;
	size_t bodyLength, headerCount;
	const char *const *names, *const *values;
} AGALuaRequest;

// everything here is malloc'd by the sender and freed by the engine
typedef struct {
	int status;
	char *body, *error;
	size_t bodyLength, headerCount;
	char **names, **values;
} AGALuaResponse;

// blocks until the response is there
typedef void (*AGALuaSend)(const AGALuaRequest *request, AGALuaResponse *response);

// one device stat: kind is 'n' number, 'b' true/false or 's' text
typedef struct {
	char kind;
	double number;
	char text[32];
} AGALuaValue;

// both return 0 when the device can't do it
typedef int (*AGALuaDeviceGet)(const char *name, AGALuaValue *value);
typedef int (*AGALuaDeviceSet)(const char *name, double value);

typedef struct {
	const AGALuaElement *elements;
	size_t count, self;
	const char *const *groups;
	size_t groupCount;
	// become aga.trigger and self.count
	const char *trigger;
	unsigned runs;
	// self.presistStorage as it was saved last time
	const char *storage;
	size_t storageLength;
	// the hosts aga.https may contact, one per line. NULL for none
	const char *hosts;
	AGALuaSend send;
	// aga.device, NULL when the script is not allowed to use it
	AGALuaDeviceGet deviceGet;
	AGALuaDeviceSet deviceSet;
} AGALuaInput;

typedef struct {
	size_t element;
	int property, hasFrom;
	double from, to, curve[4], seconds;
	// TEXT keeps its values here
	char *textFrom, *textTo;
} AGALuaChange;

typedef struct {
	// what was printed, the last aga.show() text or NULL, and NULL on success
	char *output, *shown, *error;
	// set when the script succeeded and changed its storage
	int storageChanged;
	char *storage;
	size_t storageLength;
	// empty if the script failed. A later set() of the same property replaces the earlier
	AGALuaChange *changes;
	size_t changeCount;
} AGALuaResult;

// Runs one script in a new, locked down LuaJIT state: no files, processes, FFI or
// native modules, at most 8 MB of memory and 0.25 s (not counting network waits)
void AGALuaExecute(const char *source, size_t length, const AGALuaInput *input, AGALuaResult *result);
void AGALuaFree(AGALuaResult *result);

// Static scan: the hosts written out as text in a script that mentions https, one per
// line. A script can only contact these, so what the user is shown is complete.
// The caller frees it
char *AGALuaHosts(const char *source, size_t length);

// Runs the built in checks of the engine and its sandbox, one PASS or FAIL line
// each. The caller frees it
char *AGALuaSelfTest(void);
