#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "AGALua.h"

#define AGA_MEMORY (8 * 1024 * 1024)
#define AGA_OUTPUT (16 * 1024)
#define AGA_SECONDS 0.25
#define AGA_SHOWN 256
#define AGA_SECONDS_ANIMATED 60
#define AGA_GRAPH "aga.graph"

const char *const AGALuaShapes[] = {"rect", "square", "circle", "star", NULL};

#define AGA_NAME(name, key, low, high) #name,
#define AGA_LOW(name, key, low, high) low,
#define AGA_HIGH(name, key, low, high) high,
static const char *const agaNames[] = {AGA_PROPERTIES(AGA_NAME)};
static const double agaLow[] = {AGA_PROPERTIES(AGA_LOW)};
static const double agaHigh[] = {AGA_PROPERTIES(AGA_HIGH)};

typedef struct {
	size_t used, printed;
	double deadline;
	char output[AGA_OUTPUT + 1];
	char shown[AGA_SHOWN + 1];
	int showing;
	unsigned properties;
	AGALuaChanges changes;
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

// graph.new(x1, y1, x2, y2): a cubic bezier easing curve from 0,0 to 1,1
static int agaGraphNew(lua_State *L) {
	double points[4];
	for (int i = 0; i < 4; i++) {
		points[i] = agaFinite(L, i + 1);
		// x is time, it can't run backwards. y may overshoot
		if (i % 2 == 0) luaL_argcheck(L, points[i] >= 0 && points[i] <= 1, i + 1, "x must be between 0 and 1");
		else luaL_argcheck(L, points[i] >= -10 && points[i] <= 10, i + 1, "y must be between -10 and 10");
	}
	memcpy(lua_newuserdata(L, sizeof(points)), points, sizeof(points));
	luaL_getmetatable(L, AGA_GRAPH);
	lua_setmetatable(L, -2);
	return 1;
}

// a value of any property but TEXT, as a number
static double agaValue(lua_State *L, int index, int property) {
	if (property == AGA_PROP_HIDDEN) {
		luaL_checktype(L, index, LUA_TBOOLEAN);
		return lua_toboolean(L, index);
	}
	if (property == AGA_PROP_SHAPE) return luaL_checkoption(L, index, NULL, AGALuaShapes);
	double value = agaFinite(L, index);
	return value < agaLow[property] ? agaLow[property] : value > agaHigh[property] ? agaHigh[property] : value;
}

// element.property.set(property, graph, from, to, seconds)
// element.property.set(property, graph, to)  starts at the current value
// graph may be nil: linear, and instant unless seconds is given
static int agaSet(lua_State *L) {
	AGARun *run = agaRunOf(L);
	lua_settop(L, 5);
	lua_Number id = lua_type(L, 1) == LUA_TNUMBER ? lua_tonumber(L, 1) : 0;
	luaL_argcheck(L, id >= 1 && id <= AGA_PROPERTY_COUNT && id == (int)id, 1, "unknown property");
	int property = (int)id - 1;
	if (!(run->properties & (1u << property))) return luaL_error(L, "this element has no %s", agaNames[property]);

	AGALuaChange change = {1, 0, 0, 0, {0, 0, 1, 1}, 0};
	int eased = !lua_isnil(L, 2);
	if (eased) memcpy(change.curve, luaL_checkudata(L, 2, AGA_GRAPH), sizeof(change.curve));
	// with one value it is the target
	int to = lua_isnil(L, 4) ? 3 : 4;
	change.hasFrom = to == 4 && !lua_isnil(L, 3);
	change.seconds = lua_isnil(L, 5) ? eased : agaFinite(L, 5);
	luaL_argcheck(L, change.seconds >= 0 && change.seconds <= AGA_SECONDS_ANIMATED, 5, "seconds must be between 0 and 60");

	if (property == AGA_PROP_TEXT) {
		size_t fromLength = 0, toLength = 0;
		const char *from = change.hasFrom ? luaL_checklstring(L, 3, &fromLength) : "";
		const char *target = luaL_checklstring(L, to, &toLength);
		agaCopy(run->changes.textFrom, from, fromLength, AGA_TEXT_LENGTH);
		agaCopy(run->changes.textTo, target, toLength, AGA_TEXT_LENGTH);
	} else {
		if (change.hasFrom) change.from = agaValue(L, 3, property);
		change.to = agaValue(L, to, property);
	}
	run->changes.change[property] = change;
	return 0;
}

// the element and graph tables
static void agaElementAPI(lua_State *L) {
	luaL_newmetatable(L, AGA_GRAPH);
	lua_pushboolean(L, 0);
	lua_setfield(L, -2, "__metatable");
	lua_pop(L, 1);
	lua_newtable(L);
	lua_pushcfunction(L, agaGraphNew);
	lua_setfield(L, -2, "new");
	lua_setglobal(L, "graph");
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

static void agaSandbox(lua_State *L, const char *trigger, unsigned count) {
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
	lua_pushcfunction(L, agaPrint);
	lua_setfield(L, -2, "log");
	lua_pushinteger(L, 3);
	lua_setfield(L, -2, "api");
	lua_pushcfunction(L, agaShowText);
	lua_setfield(L, -2, "show");
	lua_pushstring(L, trigger);
	lua_setfield(L, -2, "trigger");
	lua_pushinteger(L, count);
	lua_setfield(L, -2, "count");
	lua_setglobal(L, "aga");
	agaElementAPI(L);
}

char *AGALuaRun(const char *source, size_t length, char **error) {
	char *shown = NULL;
	char *output = AGALuaRunEvent(source, length, "run", 1, AGA_ALL_PROPERTIES, NULL, &shown, error);
	free(shown);
	return output;
}

char *AGALuaRunEvent(const char *source, size_t length, const char *trigger, unsigned count, unsigned properties, AGALuaChanges *changes, char **shown, char **error) {
	*error = NULL;
	*shown = NULL;
	if (changes) memset(changes, 0, sizeof(*changes));
	AGARun *run = calloc(1, sizeof(AGARun));
	lua_State *L = run ? lua_newstate(agaAlloc, run) : NULL;
	if (!L) {
		free(run);
		*error = strdup("could not start LuaJIT");
		return strdup("");
	}
	run->properties = properties;
	agaSandbox(L, trigger, count);
	// "t" refuses bytecode, which can crash the VM
	int status = luaL_loadbufferx(L, source, length, "=script", "t");
	if (!status) {
		run->deadline = agaNow() + AGA_SECONDS;
		lua_sethook(L, agaHook, LUA_MASKCOUNT, 1000);
		status = lua_pcall(L, 0, 0, 0);
		lua_sethook(L, NULL, 0, 0);
	}
	if (status) {
		const char *message = lua_tostring(L, -1);
		*error = strdup(message ? message : "script failed");
	}
	else if (changes) *changes = run->changes;
	char *output = strdup(run->output);
	if (run->showing) *shown = strdup(run->shown);
	lua_close(L);
	free(run);
	return output;
}

char *AGALuaSelfTest(void) {
	// expect is the exact output, or with fails set a part of the error
	static const struct { const char *name, *script, *expect; int fails; } checks[] = {
		{"basics", "local t = {3, 1, 2} table.sort(t) print(table.concat(t, ','), math.floor(7 / 2), ('aga'):upper())", "1,2,3\t3\tAGA\n", 0},
		{"aga API", "aga.log(aga.api)", "3\n", 0},
		{"element API", "element.property.set(element.X_POS, graph.new(0.1, 0, 0.3, 0), 0, 100) print('ok')", "ok\n", 0},
		{"bad graph is refused", "graph.new(2, 0, 0.3, 0)", "between 0 and 1", 1},
		{"unknown property is refused", "element.property.set(element.MASK, nil, 1)", "unknown property", 1},
		{"no files or system", "print(io, os, require, package, ffi, debug)", "nil\tnil\tnil\tnil\tnil\tnil\n", 0},
		{"no code loading", "print(load, loadstring, loadfile, dofile, string.dump)", "nil\tnil\tnil\tnil\tnil\n", 0},
		{"errors are reported", "error('boom')", "boom", 1},
		{"memory limit", "local t = {} for i = 1, 1e7 do t[i] = ('x'):rep(1024) .. i end", "memory", 1},
		{"time limit", "while true do pcall(function() while true do end end) end", "too long", 1},
	};
	size_t count = sizeof(checks) / sizeof(*checks), used = 0, passed = 0, size = 2048;
	char *report = calloc(1, size);
	if (!report) return NULL;
	for (size_t i = 0; i < count; i++) {
		char *error = NULL;
		char *output = AGALuaRun(checks[i].script, strlen(checks[i].script), &error);
		int ok = checks[i].fails ? error && strstr(error, checks[i].expect) : !error && output && !strcmp(output, checks[i].expect);
		passed += ok;
		used += snprintf(report + used, size - used, "%s  %s\n", ok ? "PASS" : "FAIL", checks[i].name);
		if (!ok) used += snprintf(report + used, size - used, "      got: %.80s\n", error ? error : output ? output : "");
		if (used >= size) used = size - 1;
		free(output);
		free(error);
	}
	snprintf(report + used, size - used, "\n%zu of %zu passed", passed, count);
	return report;
}
