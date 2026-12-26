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

typedef struct {
	size_t used, printed;
	double deadline;
	char output[AGA_OUTPUT + 1];
	char shown[AGA_SHOWN + 1];
	int showing;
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

static int agaShowText(lua_State *L) {
	AGARun *run = agaRunOf(L);
	size_t length = 0;
	const char *text = luaL_checklstring(L, 1, &length);
	if (length > AGA_SHOWN) {
		length = AGA_SHOWN;
		// don't cut a UTF-8 character in half
		while (length && (text[length] & 0xc0) == 0x80) length--;
	}
	memcpy(run->shown, text, length);
	run->shown[length] = 0;
	run->showing = 1;
	return 0;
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
	lua_pushinteger(L, 2);
	lua_setfield(L, -2, "api");
	lua_pushcfunction(L, agaShowText);
	lua_setfield(L, -2, "show");
	lua_pushstring(L, trigger);
	lua_setfield(L, -2, "trigger");
	lua_pushinteger(L, count);
	lua_setfield(L, -2, "count");
	lua_setglobal(L, "aga");
}

char *AGALuaRun(const char *source, size_t length, char **error) {
	char *shown = NULL;
	char *output = AGALuaRunEvent(source, length, "run", 1, &shown, error);
	free(shown);
	return output;
}

char *AGALuaRunEvent(const char *source, size_t length, const char *trigger, unsigned count, char **shown, char **error) {
	*error = NULL;
	*shown = NULL;
	AGARun *run = calloc(1, sizeof(AGARun));
	lua_State *L = run ? lua_newstate(agaAlloc, run) : NULL;
	if (!L) {
		free(run);
		*error = strdup("could not start LuaJIT");
		return strdup("");
	}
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
		{"aga API", "aga.log(aga.api)", "2\n", 0},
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
