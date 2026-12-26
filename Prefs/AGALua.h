#include <stddef.h>

// Runs one script in a new, locked down LuaJIT state: no files, processes, FFI or
// native modules, at most 8 MB of memory and 0.25 s. Returns what it printed.
// *error is NULL on success. The caller frees both
char *AGALuaRun(const char *source, size_t length, char **error);

// The same, for a script started by something. trigger and count become
// aga.trigger and aga.count. *shown gets the text of the last aga.show() call,
// or NULL if there was none. The caller frees it too
char *AGALuaRunEvent(const char *source, size_t length, const char *trigger, unsigned count, char **shown, char **error);

// Runs the built in checks of the engine and its sandbox, one PASS or FAIL line
// each. The caller frees it
char *AGALuaSelfTest(void);
