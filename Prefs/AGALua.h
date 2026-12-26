#include <stddef.h>

// Runs one script in a new, locked down LuaJIT state: no files, processes, FFI or
// native modules, at most 8 MB of memory and 0.25 s. Returns what it printed.
// *error is NULL on success. The caller frees both
char *AGALuaRun(const char *source, size_t length, char **error);

// Runs the built in checks of the engine and its sandbox, one PASS or FAIL line
// each. The caller frees it
char *AGALuaSelfTest(void);
