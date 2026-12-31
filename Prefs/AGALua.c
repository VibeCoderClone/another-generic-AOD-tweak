#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "AGALua.h"

#define AGA_MEMORY (8 * 1024 * 1024)
#define AGA_OUTPUT (16 * 1024)
#define AGA_SECONDS 0.25
#define AGA_SHOWN 256
#define AGA_TEXT_LENGTH 256
#define AGA_SECONDS_ANIMATED 60
#define AGA_CHANGES 512
#define AGA_STORED 256
#define AGA_STORAGE (64 * 1024)
#define AGA_REQUESTS 4
#define AGA_HEADERS 32
#define AGA_HOSTS 32
#define AGA_HOST 256
#define AGA_DEVICE_CALLS 32

#define AGA_GRAPH "aga.graph"
#define AGA_ELEMENT "aga.element"
#define AGA_PROPERTY "aga.property"
#define AGA_COLOUR "aga.color"
#define AGA_VECTOR "aga.vector3"
// registry keys
#define AGA_OBJECTS "aga.objects"
#define AGA_STORE "aga.store"

// composite properties, only reachable as self.position and self.size
enum { AGA_POSITION = AGA_PROPERTY_COUNT, AGA_SIZE };

const char *const AGALuaShapes[] = {"rect", "square", "circle", "star", NULL};

#define AGA_NAME(name, field, key, kind, low, high) #name,
#define AGA_FIELD(name, field, key, kind, low, high) field,
#define AGA_KIND(name, field, key, kind, low, high) AGA_KIND_##kind,
#define AGA_LOW(name, field, key, kind, low, high) low,
#define AGA_HIGH(name, field, key, kind, low, high) high,
static const char *const agaNames[] = {AGA_PROPERTIES(AGA_NAME)};
static const char *const agaFields[] = {AGA_PROPERTIES(AGA_FIELD)};
static const int agaKinds[] = {AGA_PROPERTIES(AGA_KIND)};
static const double agaLow[] = {AGA_PROPERTIES(AGA_LOW)};
static const double agaHigh[] = {AGA_PROPERTIES(AGA_HIGH)};

typedef struct { int element; } AGAElementRef;
typedef struct { int element, property; } AGAPropertyRef;

typedef struct {
	const AGALuaInput *input;
	size_t used, printed;
	double deadline;
	char output[AGA_OUTPUT + 1];
	char shown[AGA_SHOWN + 1];
	int showing, requests, deviceCalls;
	AGALuaChange *changes;
	size_t changeCount;
	// kept here, so a failing script can't leak it
	AGALuaResponse response;
	// the storage as the script left it
	char *storage;
	size_t storageLength;
} AGARun;

static double agaNow(void) {
	struct timespec time;
	clock_gettime(CLOCK_MONOTONIC, &time);
	return time.tv_sec + time.tv_nsec / 1e9;
}

static void *agaAlloc(void *context, void *pointer, size_t old, size_t size) {
	AGARun *run = context;
	if (!pointer) old = 0;
	if (!size) {
		free(pointer);
		run->used -= old;
		return NULL;
	}
	if (size > old && run->used - old + size > AGA_MEMORY) return NULL;
	void *grown = realloc(pointer, size);
	if (grown) run->used = run->used - old + size;
	return grown;
}

static AGARun *agaRunOf(lua_State *L) {
	void *context = NULL;
	lua_getallocf(L, &context);
	return context;
}

static void agaHook(lua_State *L, lua_Debug *debug) {
	if (agaNow() < agaRunOf(L)->deadline) return;
	// from now on fail on every instruction, so pcall can't keep the script alive
	lua_sethook(L, agaHook, LUA_MASKCOUNT, 1);
	luaL_error(L, "script ran for too long");
}

static void agaAppend(AGARun *run, const char *text, size_t length) {
	if (length > AGA_OUTPUT - run->printed) length = AGA_OUTPUT - run->printed;
	memcpy(run->output + run->printed, text, length);
	run->printed += length;
}

static int agaPrint(lua_State *L) {
	AGARun *run = agaRunOf(L);
	int count = lua_gettop(L);
	for (int i = 1; i <= count; i++) {
		lua_getglobal(L, "tostring");
		lua_pushvalue(L, i);
		lua_call(L, 1, 1);
		size_t length = 0;
		const char *text = lua_tolstring(L, -1, &length);
		if (i > 1) agaAppend(run, "\t", 1);
		if (text) agaAppend(run, text, length);
		lua_pop(L, 1);
	}
	agaAppend(run, "\n", 1);
	return 0;
}

// copies at most limit bytes, without cutting a UTF-8 character in half
static void agaCopy(char *to, const char *text, size_t length, size_t limit) {
	if (length > limit) {
		length = limit;
		while (length && (text[length] & 0xc0) == 0x80) length--;
	}
	memcpy(to, text, length);
	to[length] = 0;
}

static int agaShowText(lua_State *L) {
	AGARun *run = agaRunOf(L);
	size_t length = 0;
	const char *text = luaL_checklstring(L, 1, &length);
	agaCopy(run->shown, text, length, AGA_SHOWN);
	run->showing = 1;
	return 0;
}

static double agaFinite(lua_State *L, int index) {
	double value = luaL_checknumber(L, index);
	luaL_argcheck(L, isfinite(value), index, "number must be finite");
	return value;
}

// a metatable scripts can neither read nor replace
static void agaType(lua_State *L, const char *name, lua_CFunction index) {
	luaL_newmetatable(L, name);
	lua_pushboolean(L, 0);
	lua_setfield(L, -2, "__metatable");
	if (index) {
		lua_pushcfunction(L, index);
		lua_setfield(L, -2, "__index");
	}
	lua_pop(L, 1);
}

static void *agaNew(lua_State *L, size_t size, const char *type) {
	void *data = lua_newuserdata(L, size);
	luaL_getmetatable(L, type);
	lua_setmetatable(L, -2);
	return data;
}

// the userdata at index if it is of this type, else NULL
static void *agaTest(lua_State *L, int index, const char *type) {
	void *data = lua_touserdata(L, index);
	if (!data || !lua_getmetatable(L, index)) return NULL;
	luaL_getmetatable(L, type);
	if (!lua_rawequal(L, -1, -2)) data = NULL;
	lua_pop(L, 2);
	return data;
}

// graph.new(x1, y1, x2, y2): a cubic bezier easing curve from 0,0 to 1,1
static int agaGraphNew(lua_State *L) {
	double points[4];
	for (int i = 0; i < 4; i++) {
		points[i] = agaFinite(L, i + 1);
		// x is time, it can't run backwards. y may overshoot
		if (i % 2 == 0) luaL_argcheck(L, points[i] >= 0 && points[i] <= 1, i + 1, "x must be between 0 and 1");
		else luaL_argcheck(L, points[i] >= -10 && points[i] <= 10, i + 1, "y must be between -10 and 10");
	}
	memcpy(agaNew(L, sizeof(points), AGA_GRAPH), points, sizeof(points));
	return 1;
}

// Color.new(r, g, b), each 0 to 255
static int agaColorNew(lua_State *L) {
	uint32_t rgb = 0;
	for (int i = 1; i <= 3; i++) {
		double part = agaFinite(L, i);
		rgb = rgb << 8 | (uint32_t)(part < 0 ? 0 : part > 255 ? 255 : part + 0.5);
	}
	*(uint32_t *)agaNew(L, sizeof(rgb), AGA_COLOUR) = rgb;
	return 1;
}

// Vector3.new(x, y, z)
static int agaVectorNew(lua_State *L) {
	double v[3] = {agaFinite(L, 1), agaFinite(L, 2), lua_isnoneornil(L, 3) ? 0 : agaFinite(L, 3)};
	memcpy(agaNew(L, sizeof(v), AGA_VECTOR), v, sizeof(v));
	return 1;
}

static double agaClamp(double value, int property) {
	return value < agaLow[property] ? agaLow[property] : value > agaHigh[property] ? agaHigh[property] : value;
}

// a value of any property but TEXT, as a number
static double agaValue(lua_State *L, int index, int property) {
	if (agaKinds[property] == AGA_KIND_BOOLEAN) {
		luaL_checktype(L, index, LUA_TBOOLEAN);
		return lua_toboolean(L, index);
	}
	if (agaKinds[property] == AGA_KIND_SHAPE) return luaL_checkoption(L, index, NULL, AGALuaShapes);
	if (agaKinds[property] == AGA_KIND_RGB) {
		uint32_t *color = agaTest(L, index, AGA_COLOUR);
		if (color) return *color;
		if (lua_type(L, index) == LUA_TSTRING) {
			const char *text = lua_tostring(L, index);
			luaL_argcheck(L, strlen(text) == 7 && text[0] == '#' && strspn(text + 1, "0123456789abcdefABCDEF") == 6, index, "colour must be \"#rrggbb\"");
			return strtoul(text + 1, NULL, 16);
		}
		return floor(agaClamp(agaFinite(L, index), property));
	}
	return agaClamp(agaFinite(L, index), property);
}

// the change for this property, emptied, or a new one
static AGALuaChange *agaChange(lua_State *L, int element, int property) {
	AGARun *run = agaRunOf(L);
	AGALuaChange *change = NULL;
	for (size_t i = 0; i < run->changeCount && !change; i++) {
		if (run->changes[i].element == (size_t)element && run->changes[i].property == property) change = &run->changes[i];
	}
	if (!change) {
		if (run->changeCount >= AGA_CHANGES) luaL_error(L, "too many property changes");
		change = &run->changes[run->changeCount++];
	}
	free(change->textFrom);
	free(change->textTo);
	*change = (AGALuaChange){.element = element, .property = property, .curve = {0, 0, 1, 1}};
	return change;
}

static char *agaTextAt(lua_State *L, int index) {
	size_t length = 0;
	const char *text = luaL_checklstring(L, index, &length);
	char *copy = malloc(AGA_TEXT_LENGTH + 1);
	if (copy) agaCopy(copy, text, length, AGA_TEXT_LENGTH);
	return copy;
}

static int agaHas(lua_State *L, int element, int property) {
	return (agaRunOf(L)->input->elements[element].properties >> property) & 1;
}

static void agaNeed(lua_State *L, int element, int property) {
	if (!agaHas(L, element, property)) luaL_error(L, "this element has no %s", agaFields[property]);
}

static void agaTiming(lua_State *L, AGALuaChange *change, int seconds, int graph) {
	int eased = !lua_isnoneornil(L, graph);
	if (eased) memcpy(change->curve, luaL_checkudata(L, graph, AGA_GRAPH), sizeof(change->curve));
	change->seconds = lua_isnoneornil(L, seconds) ? eased : agaFinite(L, seconds);
	luaL_argcheck(L, change->seconds >= 0 && change->seconds <= AGA_SECONDS_ANIMATED, seconds, "seconds must be between 0 and 60");
}

// element.property.set(property, graph, from, to, seconds)  changes self
// element.property.set(property, graph, to)  starts at the current value
// graph may be nil: linear, and instant unless seconds is given
static int agaSet(lua_State *L) {
	int self = (int)agaRunOf(L)->input->self;
	lua_settop(L, 5);
	lua_Number id = lua_type(L, 1) == LUA_TNUMBER ? lua_tonumber(L, 1) : 0;
	luaL_argcheck(L, id >= 1 && id <= AGA_PROPERTY_COUNT && id == (int)id, 1, "unknown property");
	int property = (int)id - 1;
	agaNeed(L, self, property);

	// with one value it is the target
	int to = lua_isnil(L, 4) ? 3 : 4;
	int hasFrom = to == 4 && !lua_isnil(L, 3);
	// checked before the change is stored
	AGALuaChange timing = {.curve = {0, 0, 1, 1}};
	agaTiming(L, &timing, 5, 2);
	double from = 0, target = 0;
	if (agaKinds[property] == AGA_KIND_STRING) {
		if (hasFrom) luaL_checkstring(L, 3);
		luaL_checkstring(L, to);
	} else {
		if (hasFrom) from = agaValue(L, 3, property);
		target = agaValue(L, to, property);
	}
	AGALuaChange *change = agaChange(L, self, property);
	change->hasFrom = hasFrom;
	change->from = from;
	change->to = target;
	change->seconds = timing.seconds;
	memcpy(change->curve, timing.curve, sizeof(change->curve));
	if (agaKinds[property] == AGA_KIND_STRING) {
		if (hasFrom) change->textFrom = agaTextAt(L, 3);
		change->textTo = agaTextAt(L, to);
	}
	return 0;
}

// <element>.<property>:set(value, seconds, graph)
static int agaPropertySet(lua_State *L) {
	AGAPropertyRef *ref = luaL_checkudata(L, 1, AGA_PROPERTY);
	lua_settop(L, 4);
	AGALuaChange timing = {.curve = {0, 0, 1, 1}};
	agaTiming(L, &timing, 3, 4);
	int properties[3] = {ref->property}, count = 1;
	double values[3] = {0};
	if (ref->property == AGA_POSITION || ref->property == AGA_SIZE) {
		const double *v = luaL_checkudata(L, 2, AGA_VECTOR);
		int position = ref->property == AGA_POSITION;
		properties[0] = position ? AGA_PROP_X_POS : AGA_PROP_WIDTH;
		properties[1] = position ? AGA_PROP_Y_POS : AGA_PROP_HEIGHT;
		properties[2] = AGA_PROP_Z_POS;
		// size has no depth, and not everything can be moved in z
		count = position && agaHas(L, ref->element, AGA_PROP_Z_POS) ? 3 : 2;
		for (int i = 0; i < count; i++) values[i] = agaClamp(v[i], properties[i]);
	} else if (agaKinds[ref->property] == AGA_KIND_STRING) {
		luaL_checkstring(L, 2);
	} else {
		values[0] = agaValue(L, 2, ref->property);
	}
	for (int i = 0; i < count; i++) {
		AGALuaChange *change = agaChange(L, ref->element, properties[i]);
		change->to = values[i];
		change->seconds = timing.seconds;
		memcpy(change->curve, timing.curve, sizeof(change->curve));
		if (agaKinds[properties[i]] == AGA_KIND_STRING) change->textTo = agaTextAt(L, 2);
	}
	return 0;
}

static int agaPropertyIndex(lua_State *L) {
	const char *key = lua_type(L, 2) == LUA_TSTRING ? lua_tostring(L, 2) : "";
	if (strcmp(key, "set")) return 0;
	lua_pushcfunction(L, agaPropertySet);
	return 1;
}

// name, type, the properties the element has, and on self also count and presistStorage
static int agaElementIndex(lua_State *L) {
	AGARun *run = agaRunOf(L);
	int element = ((AGAElementRef *)luaL_checkudata(L, 1, AGA_ELEMENT))->element;
	if (lua_type(L, 2) != LUA_TSTRING) return 0;
	const char *key = lua_tostring(L, 2);
	if (!strcmp(key, "name")) lua_pushstring(L, run->input->elements[element].name);
	else if (!strcmp(key, "type")) lua_pushstring(L, run->input->elements[element].type);
	else if ((size_t)element == run->input->self && !strcmp(key, "count")) lua_pushinteger(L, run->input->runs);
	else if ((size_t)element == run->input->self && (!strcmp(key, "presistStorage") || !strcmp(key, "persistStorage"))) lua_getfield(L, LUA_REGISTRYINDEX, AGA_STORE);
	else {
		int property = -1, needs = 0;
		if (!strcmp(key, "position")) property = AGA_POSITION, needs = AGA_PROP_X_POS;
		else if (!strcmp(key, "size")) property = AGA_SIZE, needs = AGA_PROP_WIDTH;
		for (int i = 0; property < 0 && i < AGA_PROPERTY_COUNT; i++) {
			if (!strcmp(key, agaFields[i])) property = needs = i;
		}
		if (property < 0 || !agaHas(L, element, needs)) return 0;
		AGAPropertyRef *ref = agaNew(L, sizeof(*ref), AGA_PROPERTY);
		ref->element = element;
		ref->property = property;
	}
	return 1;
}

// the one object of each element, so self == aga:FindFirstChild(self.name) holds
static void agaPushElement(lua_State *L, size_t index) {
	lua_getfield(L, LUA_REGISTRYINDEX, AGA_OBJECTS);
	lua_rawgeti(L, -1, (int)index + 1);
	lua_remove(L, -2);
}

// aga:FindFirstChild(name)
static int agaFindFirstChild(lua_State *L) {
	const AGALuaInput *input = agaRunOf(L)->input;
	const char *name = luaL_checkstring(L, 2);
	for (size_t i = 0; i < input->count; i++) {
		if (strcmp(input->elements[i].name, name)) continue;
		agaPushElement(L, i);
		return 1;
	}
	lua_pushnil(L);
	return 1;
}

// aga:GetChildrenAs(type)
static int agaGetChildrenAs(lua_State *L) {
	const AGALuaInput *input = agaRunOf(L)->input;
	const char *type = luaL_checkstring(L, 2);
	lua_newtable(L);
	int found = 0;
	for (size_t i = 0; i < input->count; i++) {
		if (strcmp(input->elements[i].type, type)) continue;
		agaPushElement(L, i);
		lua_rawseti(L, -2, ++found);
	}
	return 1;
}

// aga:GetAscendant(): every element back to front, each group as a table of its own
static int agaGetAscendant(lua_State *L) {
	const AGALuaInput *input = agaRunOf(L)->input;
	lua_settop(L, 0);
	lua_newtable(L); // 1: the result
	lua_newtable(L); // 2: group tables by index
	int top = 0;
	for (size_t i = 0; i < input->count; i++) {
		int group = input->elements[i].group;
		if (group < 0 || (size_t)group >= input->groupCount) {
			agaPushElement(L, i);
			lua_rawseti(L, 1, ++top);
			continue;
		}
		lua_rawgeti(L, 2, group + 1);
		if (lua_isnil(L, -1)) {
			lua_pop(L, 1);
			lua_newtable(L);
			lua_pushstring(L, input->groups[group]);
			lua_setfield(L, -2, "name");
			lua_pushvalue(L, -1);
			lua_rawseti(L, 2, group + 1);
			lua_pushvalue(L, -1);
			lua_rawseti(L, 1, ++top);
		}
		agaPushElement(L, i);
		lua_rawseti(L, -2, (int)lua_objlen(L, -2) + 1);
		lua_pop(L, 1);
	}
	lua_settop(L, 1);
	return 1;
}

#pragma mark - Network

// "[https://]host[:port][/path]". host comes out lower case, port is 0 when not given
static int agaSplit(const char *text, size_t length, char host[AGA_HOST], int *port, const char **path) {
	const char *end = text + length;
	if (strlen(text) != length) return 0;
	if (!strncasecmp(text, "https://", 8)) text += 8;
	size_t size = 0;
	*port = 0;
	if (*text == '[') {
		// IPv6
		const char *close = strchr(text, ']');
		if (!close || close - text < 3 || close - text >= AGA_HOST - 1 || strspn(text + 1, "0123456789abcdefABCDEF:.") != (size_t)(close - text - 1)) return 0;
		size = close - text + 1;
		for (size_t i = 0; i < size; i++) host[i] = tolower((unsigned char)text[i]);
		host[size] = 0;
		text = close + 1;
	} else {
		while (isalnum((unsigned char)text[size]) || text[size] == '.' || text[size] == '-') size++;
		if (!size || size >= AGA_HOST) return 0;
		for (size_t i = 0; i < size; i++) host[i] = tolower((unsigned char)text[i]);
		host[size] = 0;
		text += size;
		// no empty labels
		if (host[0] == '.' || host[size - 1] == '.' || strstr(host, "..")) return 0;
		if (strcmp(host, "localhost")) {
			const char *last = strrchr(host, '.');
			if (!last) return 0;
			int letters = 0;
			for (const char *c = last + 1; *c; c++) letters += isalpha((unsigned char)*c) != 0;
			if (!letters) {
				// only a full IPv4 address may end in a number
				unsigned a, b, c, d;
				int used = 0;
				if (sscanf(host, "%3u.%3u.%3u.%3u%n", &a, &b, &c, &d, &used) != 4 || host[used] || a > 255 || b > 255 || c > 255 || d > 255) return 0;
			} else if (strlen(last + 1) < 2) return 0;
		}
	}
	if (*text == ':') {
		char *after = NULL;
		long number = strtol(text + 1, &after, 10);
		if (after == text + 1 || number < 1 || number > 65535) return 0;
		*port = (int)number;
		text = after;
	}
	if (*text && *text != '/' && *text != '?') return 0;
	for (const char *c = text; c < end; c++) {
		if ((unsigned char)*c <= 0x20 || *c == 0x7f) return 0;
	}
	*path = text;
	return 1;
}

// the length of a long bracket opening "[==[" at text, or 0
static size_t agaLongOpen(const char *text) {
	if (*text != '[') return 0;
	size_t i = 1;
	while (text[i] == '=') i++;
	return text[i] == '[' ? i + 1 : 0;
}

// the matching "]==]", or the end of the text
static const char *agaLongClose(const char *text, size_t open) {
	for (; *text; text++) {
		if (*text != ']') continue;
		size_t i = 1;
		while (text[i] == '=') i++;
		if (i == open - 1 && text[i] == ']') return text;
	}
	return text;
}

static int agaListed(const char *list, const char *host) {
	size_t length = strlen(host);
	for (const char *line = list; line && *line; line = strchr(line, '\n'), line = line ? line + 1 : NULL) {
		if (!strncmp(line, host, length) && (line[length] == '\n' || !line[length])) return 1;
	}
	return 0;
}

static void agaList(char *list, int *count, const char *text, size_t length) {
	char literal[512], host[AGA_HOST];
	int port;
	const char *path;
	if (length >= sizeof(literal) || *count >= AGA_HOSTS) return;
	memcpy(literal, text, length);
	literal[length] = 0;
	if (!agaSplit(literal, length, host, &port, &path) || agaListed(list, host)) return;
	if (*count) strcat(list, "\n");
	strcat(list, host);
	(*count)++;
}

char *AGALuaHosts(const char *source, size_t length) {
	char *list = calloc(AGA_HOSTS, AGA_HOST + 1);
	char *copy = strndup(source, length);
	if (!list || !copy || !strstr(copy, "https")) {
		free(copy);
		return list;
	}
	int count = 0;
	for (const char *c = copy; *c;) {
		size_t open;
		if (c[0] == '-' && c[1] == '-') {
			// comments are skipped, an apostrophe in one would upset the quotes
			if ((open = agaLongOpen(c + 2))) {
				c = agaLongClose(c + 2 + open, open);
				if (*c) c += open;
			} else {
				while (*c && *c != '\n') c++;
			}
		} else if (*c == '"' || *c == '\'') {
			const char *start = c + 1, *end = start;
			while (*end && *end != *c && *end != '\n') end += *end == '\\' && end[1] ? 2 : 1;
			agaList(list, &count, start, end - start);
			c = *end ? end + 1 : end;
		} else if ((open = agaLongOpen(c))) {
			const char *start = c + open;
			if (*start == '\n') start++;
			const char *end = agaLongClose(start, open);
			agaList(list, &count, start, end - start);
			c = *end ? end + open : end;
		} else {
			c++;
		}
	}
	free(copy);
	return list;
}

static void agaFreeResponse(AGALuaResponse *response) {
	for (size_t i = 0; i < response->headerCount; i++) {
		free(response->names[i]);
		free(response->values[i]);
	}
	free(response->names);
	free(response->values);
	free(response->body);
	free(response->error);
	memset(response, 0, sizeof(*response));
}

// aga.https:send(host, port, headers, body, method) -> {code, body, headers} or nil, reason
static int agaHttpsSend(lua_State *L) {
	AGARun *run = agaRunOf(L);
	lua_settop(L, 6);
	size_t length = 0;
	const char *address = luaL_checklstring(L, 2, &length);
	char host[AGA_HOST];
	int port = 0;
	const char *path = "";
	luaL_argcheck(L, agaSplit(address, length, host, &port, &path), 2, "not an https address");
	if (!lua_isnil(L, 3)) {
		double number = agaFinite(L, 3);
		luaL_argcheck(L, number >= 1 && number <= 65535 && number == (int)number, 3, "bad port");
		port = (int)number;
	}
	if (!run->input->send || !agaListed(run->input->hosts, host)) return luaL_error(L, "not allowed to contact %s: write the address out in the script, then allow it", host);

	const char *names[AGA_HEADERS], *values[AGA_HEADERS];
	size_t headers = 0;
	if (!lua_isnil(L, 4)) {
		luaL_checktype(L, 4, LUA_TTABLE);
		lua_pushnil(L);
		while (lua_next(L, 4)) {
			// lua_tolstring on a number key would break lua_next
			if (lua_type(L, -2) != LUA_TSTRING || lua_type(L, -1) != LUA_TSTRING) return luaL_error(L, "headers must be text = text");
			const char *name = lua_tostring(L, -2), *value = lua_tostring(L, -1);
			if (headers >= AGA_HEADERS) return luaL_error(L, "too many headers");
			if (!*name || strpbrk(name, " \r\n:") || strpbrk(value, "\r\n") || !strcasecmp(name, "host")) return luaL_error(L, "bad header %s", name);
			names[headers] = name;
			values[headers++] = value;
			// the strings stay alive, the table holds them
			lua_pop(L, 1);
		}
	}
	size_t bodyLength = 0;
	const char *body = lua_isnil(L, 5) ? NULL : luaL_checklstring(L, 5, &bodyLength);
	static const char *const methods[] = {"GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", NULL};
	const char *method = methods[luaL_checkoption(L, 6, body ? "POST" : "GET", methods)];

	if (run->requests >= AGA_REQUESTS) return luaL_error(L, "too many requests in one run");
	run->requests++;
	AGALuaRequest request = {.host = host, .path = path, .method = method, .body = body, .port = port ? port : 443,
		.bodyLength = bodyLength, .headerCount = headers, .names = names, .values = values};
	agaFreeResponse(&run->response);
	double before = agaNow();
	run->input->send(&request, &run->response);
	// waiting for the network doesn't count against the script
	run->deadline += agaNow() - before;

	AGALuaResponse *response = &run->response;
	if (response->error) {
		lua_pushnil(L);
		lua_pushstring(L, response->error);
		return 2;
	}
	lua_newtable(L);
	lua_pushinteger(L, response->status);
	lua_pushlstring(L, response->body ? response->body : "", response->bodyLength);
	lua_newtable(L);
	for (size_t i = 0; i < response->headerCount; i++) {
		lua_pushstring(L, response->values[i]);
		lua_setfield(L, -2, response->names[i]);
	}
	// both as response.code and as response[1]
	static const char *const fields[] = {"code", "body", "headers"};
	for (int i = 0; i < 3; i++) {
		lua_pushvalue(L, -3 + i);
		lua_setfield(L, -5, fields[i]);
	}
	for (int i = 3; i > 0; i--) lua_rawseti(L, -1 - i, i);
	return 1;
}

#pragma mark - Device

// the first AGA_SETTABLE can be changed too
#define AGA_SETTABLE 3
static const char *const agaStats[] = {"brightness", "low_power", "torch", "battery", "charging", "thermal", "uptime", "free_storage", NULL};

static void agaDeviceCall(lua_State *L) {
	AGARun *run = agaRunOf(L);
	if (!run->input->deviceGet || !run->input->deviceSet) luaL_error(L, "not allowed to use the device");
	if (++run->deviceCalls > AGA_DEVICE_CALLS) luaL_error(L, "too many device calls in one run");
}

// aga.device:get(name) -> value, or nil when this device can't tell
static int agaDeviceGet(lua_State *L) {
	const char *name = agaStats[luaL_checkoption(L, 2, NULL, agaStats)];
	agaDeviceCall(L);
	AGARun *run = agaRunOf(L);
	AGALuaValue value = {0};
	double before = agaNow();
	int ok = run->input->deviceGet(name, &value);
	// waiting for the main thread doesn't count against the script
	run->deadline += agaNow() - before;
	if (!ok) lua_pushnil(L);
	else if (value.kind == 'b') lua_pushboolean(L, value.number != 0);
	else if (value.kind == 's') lua_pushstring(L, value.text);
	else lua_pushnumber(L, value.number);
	return 1;
}

// aga.device:set(name, value) -> true if it was accepted
static int agaDeviceSet(lua_State *L) {
	int stat = luaL_checkoption(L, 2, NULL, agaStats);
	luaL_argcheck(L, stat < AGA_SETTABLE, 2, "this can only be read");
	double value;
	if (stat == 0) {
		value = agaFinite(L, 3);
		value = value < 0 ? 0 : value > 100 ? 100 : value;
	} else {
		luaL_checktype(L, 3, LUA_TBOOLEAN);
		value = lua_toboolean(L, 3);
	}
	agaDeviceCall(L);
	AGARun *run = agaRunOf(L);
	double before = agaNow();
	int ok = run->input->deviceSet(agaStats[stat], value);
	run->deadline += agaNow() - before;
	lua_pushboolean(L, ok);
	return 1;
}

#pragma mark - Storage

// records of: kind, key length, key, value length, value
static void agaStorageLoad(lua_State *L, const char *at, size_t length) {
	const char *end = at ? at + length : NULL;
	while (at && end - at >= 9) {
		char kind = *at++;
		uint32_t keyLength, valueLength;
		memcpy(&keyLength, at, 4);
		at += 4;
		if (keyLength > (size_t)(end - at) || (size_t)(end - at) - keyLength < 4) return;
		const char *key = at;
		at += keyLength;
		memcpy(&valueLength, at, 4);
		at += 4;
		if (valueLength > (size_t)(end - at)) return;
		lua_pushlstring(L, key, keyLength);
		if (kind == 's') lua_pushlstring(L, at, valueLength);
		else if (kind == 'n' && valueLength == sizeof(double)) {
			double number;
			memcpy(&number, at, sizeof(number));
			lua_pushnumber(L, number);
		} else if (kind == 'b' && valueLength == 1) lua_pushboolean(L, *at);
		else return (void)lua_pop(L, 1);
		lua_rawset(L, -3);
		at += valueLength;
	}
}

typedef struct {
	const char *key, *value;
	size_t keyLength, valueLength;
	char kind, flag;
	double number;
} AGAEntry;

static int agaEntryOrder(const void *a, const void *b) {
	const AGAEntry *x = a, *y = b;
	int order = memcmp(x->key, y->key, x->keyLength < y->keyLength ? x->keyLength : y->keyLength);
	return order ? order : x->keyLength < y->keyLength ? -1 : x->keyLength > y->keyLength;
}

static int agaStorageSave(lua_State *L) {
	AGARun *run = agaRunOf(L);
	AGAEntry *entries = lua_newuserdata(L, AGA_STORED * sizeof(AGAEntry));
	size_t count = 0, size = 0;
	lua_getfield(L, LUA_REGISTRYINDEX, AGA_STORE);
	int table = lua_gettop(L);
	lua_pushnil(L);
	while (lua_next(L, table)) {
		int type = lua_type(L, -1);
		if (lua_type(L, -2) != LUA_TSTRING || (type != LUA_TSTRING && type != LUA_TNUMBER && type != LUA_TBOOLEAN))
			return luaL_error(L, "presistStorage only holds text keys with text, number or true/false values");
		if (count >= AGA_STORED) return luaL_error(L, "presistStorage is full");
		AGAEntry *entry = &entries[count++];
		entry->key = lua_tolstring(L, -2, &entry->keyLength);
		if (type == LUA_TSTRING) {
			entry->kind = 's';
			entry->value = lua_tolstring(L, -1, &entry->valueLength);
		} else if (type == LUA_TNUMBER) {
			entry->kind = 'n';
			entry->number = lua_tonumber(L, -1);
			entry->valueLength = sizeof(double);
		} else {
			entry->kind = 'b';
			entry->flag = lua_toboolean(L, -1);
			entry->valueLength = 1;
		}
		size += 9 + entry->keyLength + entry->valueLength;
		if (size > AGA_STORAGE) return luaL_error(L, "presistStorage is full");
		lua_pop(L, 1);
	}
	// sorted, so the same contents always give the same bytes
	qsort(entries, count, sizeof(*entries), agaEntryOrder);
	char *at = run->storage = malloc(size ? size : 1);
	if (!at) return luaL_error(L, "out of memory");
	run->storageLength = size;
	for (size_t i = 0; i < count; i++) {
		uint32_t keyLength = (uint32_t)entries[i].keyLength, valueLength = (uint32_t)entries[i].valueLength;
		*at++ = entries[i].kind;
		memcpy(at, &keyLength, 4);
		memcpy(at + 4, entries[i].key, keyLength);
		at += 4 + keyLength;
		memcpy(at, &valueLength, 4);
		// not stored as a pointer before the sort, which moves the entries
		const void *value = entries[i].kind == 'n' ? (const void *)&entries[i].number : entries[i].kind == 'b' ? (const void *)&entries[i].flag : entries[i].value;
		memcpy(at + 4, value, valueLength);
		at += 4 + valueLength;
	}
	return 0;
}

#pragma mark - State

static void agaGlobalTable(lua_State *L, const char *name, const char *function, lua_CFunction call) {
	lua_newtable(L);
	lua_pushcfunction(L, call);
	lua_setfield(L, -2, function);
	lua_setglobal(L, name);
}

// the self, element, graph, Color and Vector3 globals
static void agaElementAPI(lua_State *L) {
	const AGALuaInput *input = agaRunOf(L)->input;
	agaType(L, AGA_GRAPH, NULL);
	agaType(L, AGA_COLOUR, NULL);
	agaType(L, AGA_VECTOR, NULL);
	agaType(L, AGA_ELEMENT, agaElementIndex);
	agaType(L, AGA_PROPERTY, agaPropertyIndex);
	agaGlobalTable(L, "graph", "new", agaGraphNew);
	agaGlobalTable(L, "Color", "new", agaColorNew);
	agaGlobalTable(L, "Vector3", "new", agaVectorNew);

	lua_newtable(L);
	agaStorageLoad(L, input->storage, input->storageLength);
	lua_setfield(L, LUA_REGISTRYINDEX, AGA_STORE);

	lua_newtable(L);
	for (size_t i = 0; i < input->count; i++) {
		((AGAElementRef *)agaNew(L, sizeof(AGAElementRef), AGA_ELEMENT))->element = (int)i;
		lua_rawseti(L, -2, (int)i + 1);
	}
	lua_setfield(L, LUA_REGISTRYINDEX, AGA_OBJECTS);
	agaPushElement(L, input->self);
	lua_setglobal(L, "self");

	lua_newtable(L);
	for (int i = 0; i < AGA_PROPERTY_COUNT; i++) {
		lua_pushinteger(L, i + 1);
		lua_setfield(L, -2, agaNames[i]);
	}
	lua_newtable(L);
	lua_pushcfunction(L, agaSet);
	lua_setfield(L, -2, "set");
	lua_setfield(L, -2, "property");
	lua_setglobal(L, "element");
}

static int agaSandbox(lua_State *L) {
	lua_settop(L, 0);
	static const luaL_Reg libraries[] = {{"", luaopen_base}, {LUA_TABLIBNAME, luaopen_table}, {LUA_STRLIBNAME, luaopen_string}, {LUA_MATHLIBNAME, luaopen_math}};
	for (size_t i = 0; i < sizeof(libraries) / sizeof(*libraries); i++) {
		lua_pushcfunction(L, libraries[i].func);
		lua_pushstring(L, libraries[i].name);
		lua_call(L, 1, 0);
	}
	// base functions that reach files, compile code or get around the limits
	static const char *const removed[] = {"dofile", "loadfile", "load", "loadstring", "collectgarbage", "getfenv", "setfenv", "newproxy", "gcinfo"};
	for (size_t i = 0; i < sizeof(removed) / sizeof(*removed); i++) {
		lua_pushnil(L);
		lua_setglobal(L, removed[i]);
	}
	lua_getglobal(L, LUA_STRLIBNAME);
	lua_pushnil(L);
	lua_setfield(L, -2, "dump");
	lua_pop(L, 1);
	lua_pushcfunction(L, agaPrint);
	lua_setglobal(L, "print");
	// the scripting API starts here
	lua_newtable(L);
	static const luaL_Reg functions[] = {{"log", agaPrint}, {"show", agaShowText}, {"FindFirstChild", agaFindFirstChild},
		{"GetAscendant", agaGetAscendant}, {"GetChildrenAs", agaGetChildrenAs}};
	for (size_t i = 0; i < sizeof(functions) / sizeof(*functions); i++) {
		lua_pushcfunction(L, functions[i].func);
		lua_setfield(L, -2, functions[i].name);
	}
	lua_pushinteger(L, 5);
	lua_setfield(L, -2, "api");
	lua_newtable(L);
	lua_pushcfunction(L, agaDeviceGet);
	lua_setfield(L, -2, "get");
	lua_pushcfunction(L, agaDeviceSet);
	lua_setfield(L, -2, "set");
	lua_setfield(L, -2, "device");
	lua_pushstring(L, agaRunOf(L)->input->trigger);
	lua_setfield(L, -2, "trigger");
	lua_newtable(L);
	lua_pushcfunction(L, agaHttpsSend);
	lua_setfield(L, -2, "send");
	lua_setfield(L, -2, "https");
	lua_setglobal(L, "aga");
	agaElementAPI(L);
	return 0;
}

static void agaFreeChanges(AGALuaChange *changes, size_t count) {
	for (size_t i = 0; i < count; i++) {
		free(changes[i].textFrom);
		free(changes[i].textTo);
	}
	free(changes);
}

void AGALuaExecute(const char *source, size_t length, const AGALuaInput *input, AGALuaResult *result) {
	memset(result, 0, sizeof(*result));
	AGARun *run = calloc(1, sizeof(AGARun));
	if (run) run->changes = calloc(AGA_CHANGES, sizeof(AGALuaChange));
	lua_State *L = run && run->changes && input->self < input->count ? lua_newstate(agaAlloc, run) : NULL;
	if (!L) {
		if (run) free(run->changes);
		free(run);
		result->error = strdup("could not start LuaJIT");
		result->output = strdup("");
		return;
	}
	run->input = input;
	// protected: running out of memory here must not take the process down
	int status = lua_cpcall(L, agaSandbox, NULL);
	// "t" refuses bytecode, which can crash the VM
	if (!status) status = luaL_loadbufferx(L, source, length, "=script", "t");
	if (!status) {
		run->deadline = agaNow() + AGA_SECONDS;
		lua_sethook(L, agaHook, LUA_MASKCOUNT, 1000);
		status = lua_pcall(L, 0, 0, 0);
		lua_sethook(L, NULL, 0, 0);
	}
	if (!status) status = lua_cpcall(L, agaStorageSave, NULL);
	if (status) {
		const char *message = lua_tostring(L, -1);
		result->error = strdup(message ? message : "script failed");
		agaFreeChanges(run->changes, run->changeCount);
	} else {
		result->changes = run->changes;
		result->changeCount = run->changeCount;
		result->storageChanged = run->storageLength != input->storageLength || (run->storageLength && memcmp(run->storage, input->storage, run->storageLength));
		if (result->storageChanged) {
			result->storage = run->storage;
			result->storageLength = run->storageLength;
			run->storage = NULL;
		}
	}
	result->output = strdup(run->output);
	if (run->showing) result->shown = strdup(run->shown);
	lua_close(L);
	agaFreeResponse(&run->response);
	free(run->storage);
	free(run);
}

void AGALuaFree(AGALuaResult *result) {
	agaFreeChanges(result->changes, result->changeCount);
	free(result->output);
	free(result->shown);
	free(result->error);
	free(result->storage);
	memset(result, 0, sizeof(*result));
}

// the self test never touches the real device
static int agaFakeGet(const char *name, AGALuaValue *value) {
	(void)name;
	value->kind = 'n';
	value->number = 50;
	return 1;
}

static int agaFakeSet(const char *name, double value) {
	(void)name;
	return value == 100;
}

char *AGALuaSelfTest(void) {
	// expect is the exact output, or with fails set a part of the error
	static const struct { const char *name, *script, *expect; int fails; } checks[] = {
		{"basics", "local t = {3, 1, 2} table.sort(t) print(table.concat(t, ','), math.floor(7 / 2), ('aga'):upper())", "1,2,3\t3\tAGA\n", 0},
		{"aga API", "aga.log(aga.api, self.count, self.name)", "5\t1\tClock\n", 0},
		{"element API", "element.property.set(element.X_POS, graph.new(0.1, 0, 0.3, 0), 0, 100) self.color:set(Color.new(255, 0, 0)) print('ok')", "ok\n", 0},
		{"finding elements", "print(aga:FindFirstChild('Clock') == self, #aga:GetChildrenAs('time'), #aga:GetAscendant())", "true\t1\t1\n", 0},
		{"storage", "self.presistStorage.a = 1 print(self.presistStorage.a)", "1\n", 0},
		{"device", "print(aga.device:get('battery'), aga.device:set('brightness', 500))", "50\ttrue\n", 0},
		{"read only stat", "aga.device:set('battery', 1)", "only be read", 1},
		{"unknown stat", "aga.device:get('imei')", "invalid option", 1},
		{"unlisted host is refused", "aga.https:send('example.com')", "not allowed", 1},
		{"bad graph is refused", "graph.new(2, 0, 0.3, 0)", "between 0 and 1", 1},
		{"unknown property is refused", "element.property.set(element.MASK, nil, 1)", "unknown property", 1},
		{"no files or system", "print(io, os, require, package, ffi, debug)", "nil\tnil\tnil\tnil\tnil\tnil\n", 0},
		{"no code loading", "print(load, loadstring, loadfile, dofile, string.dump)", "nil\tnil\tnil\tnil\tnil\n", 0},
		{"errors are reported", "error('boom')", "boom", 1},
		{"memory limit", "local t = {} for i = 1, 1e7 do t[i] = ('x'):rep(1024) .. i end", "memory", 1},
		{"time limit", "while true do pcall(function() while true do end end) end", "too long", 1},
	};
	static const AGALuaElement clock = {"Clock", "time", -1, AGA_ALL_PROPERTIES};
	static const AGALuaInput input = {.elements = &clock, .count = 1, .trigger = "run", .runs = 1, .deviceGet = agaFakeGet, .deviceSet = agaFakeSet};
	size_t count = sizeof(checks) / sizeof(*checks), used = 0, passed = 0, size = 2048;
	char *report = calloc(1, size);
	if (!report) return NULL;
	for (size_t i = 0; i < count; i++) {
		AGALuaResult result;
		AGALuaExecute(checks[i].script, strlen(checks[i].script), &input, &result);
		const char *error = result.error, *output = result.output;
		int ok = checks[i].fails ? error && strstr(error, checks[i].expect) : !error && output && !strcmp(output, checks[i].expect);
		passed += ok;
		used += snprintf(report + used, size - used, "%s  %s\n", ok ? "PASS" : "FAIL", checks[i].name);
		if (used < size && !ok) used += snprintf(report + used, size - used, "      got: %.80s\n", error ? error : output ? output : "");
		if (used >= size) used = size - 1;
		AGALuaFree(&result);
	}
	snprintf(report + used, size - used, "\n%zu of %zu passed", passed, count);
	return report;
}
