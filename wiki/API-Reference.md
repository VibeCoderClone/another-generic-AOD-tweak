# API reference

Animation calls have their own page: [Animating elements](Animating-Elements.md).

## print(...) and aga.log(...)

They are the same function. Values are separated by tabs.

- In the editor, text appears in the output box.
- On the AOD, it goes to the log. Turn on **Settings → Enable Logging**, then open **View verbose log**.

<!-- element: time -->
```lua
print("trigger:", aga.trigger, "count:", aga.count)
aga.log("API version", aga.api)
```

## aga.show(text)

Shows `text` (a string or number) near the bottom of the AOD.

- The last call in a run wins.
- The text stays until this script calls `aga.show` again or the AOD closes.
- `aga.show("")` clears it.
- Limit: 256 bytes. All elements share one area of up to 8 lines.

<!-- element: time -->
```lua
aga.show("Line one\nLine two")
```

In the editor the text is listed under *"On the AOD this shows:"*.

## aga.trigger

A string: `"run"`, `"once"`, `"tap"`, `"after"` or `"loop"`. See [Triggers](Triggers.md).

## aga.count

The number of times this element's script has run since the AOD appeared, counting **all** its triggers. It starts at 1, and is always 1 for ▶.

## aga.api

The API version, currently `3`.

## Standard Lua

| Available | Not available |
| --- | --- |
| `string`, `table`, `math`, `coroutine` | `os`, `io`, `require`, `package`, `debug` |
| `pairs`, `ipairs`, `next`, `select`, `unpack` | `load`, `loadstring`, `loadfile`, `dofile`, `string.dump` |
| `pcall`, `xpcall`, `error`, `assert` | `ffi`, `jit`, `bit` |
| `type`, `tostring`, `tonumber`, metatable and `raw*` functions | `collectgarbage`, `getfenv`, `setfenv` |

### Three surprises

**Variables are forgotten.** Every run starts fresh. Use `aga.count` to step through things.

**There is no clock.** Without `os`, a script cannot read the time or date.

**`math.random` repeats.** Each run gives the same numbers unless you seed it:

<!-- element: time -->
```lua
math.randomseed(aga.count)
print(math.random(1, 100))
```

The series still starts over each time the AOD appears.

## Limits

| Limit | Value |
| --- | --- |
| Run time | 0.25 seconds |
| Memory | 8 MB |
| Printed output | 16 KB |
| `aga.show` text | 256 bytes |
| Animation length | 60 seconds |
| Script size in an imported theme | 64 KB |

The run time limit cannot interrupt a slow pattern in `string.find`, `match`, `gmatch` or `gsub`. Avoid patterns with many `?`, `*`, `+` or `-` in a row.
