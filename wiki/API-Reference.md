# API reference

Animation calls have their own page: [Animating elements](Animating-Elements.md).

## print(...) and aga.log(...)

They are the same function. Values are separated by tabs.

- In the editor, text appears in the output box.
- On the AOD, it goes to the log. Turn on **Settings → Enable Logging**, then open **View verbose log**.

<!-- element: time -->
```lua
print("trigger:", aga.trigger, "count:", self.count)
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

## self.count

The number of times this element's script has run since the AOD appeared, counting **all** its triggers. It starts at 1, and is always 1 for ▶.

## aga.api

The API version, currently `5`.

## self

The element the script belongs to. It has `self.name`, `self.type`, `self.count`, `self.presistStorage` and its properties.

```lua
self.x:set(40)
self.color:set("#ff8800", 1)            -- value, seconds, graph (both optional)
self.color:set(Color.new(255, 136, 0))  -- or a number like 0xff8800
self.position:set(Vector3.new(10, 200, 0), 0.5)
self.size:set(Vector3.new(120, 80))     -- width, height
```

A property the element doesn't have is `nil`, so check before using it: `if self.text then ... end`.

| Value | Properties |
| --- | --- |
| Number | `x`, `y`, `z`, `width`, `height`, `font_size`, `opacity`, `rotation`, `scale`, `skew`, `corner_radius`, `line_width`, `zoom`, `offset_x`, `offset_y`, `speed`, `volume`, `fill_opacity`, `stroke_width`, `border_width`, `outline_width`, `padding`, `background_x`, `background_y`, `background_radius` |
| Colour | `color`, `stroke_color`, `border_color`, `outline_color`, `background_color` |
| `true`/`false` | `hidden`, `background` |
| Text | `text`, `shape` (`"rect"`, `"square"`, `"circle"`, `"star"`) |
| `Vector3` | `position`, `size` |

Changes last until the AOD closes. The theme itself is never changed.

### self.presistStorage

A table that is kept between runs, separately for each element. It holds text keys with text, number or true/false values, up to 256 entries and 64 KB. `persistStorage` works too. It is saved only when the script finishes without an error, and ▶ in the editor saves to it as well.

```lua
self.presistStorage.visits = (self.presistStorage.visits or 0) + 1
```

## Finding elements

- `aga:FindFirstChild(name)` returns the first element with that name, or `nil`. Name an element with **Name** on its script page. Unnamed ones are called `Clock`, `Date`, `Text`, `Rectangle`, `Square`, `Circle`, `Star`, `Photo`, `Video`, `GIF`, `Drawing`, `Vector path`, `Audio` or `Null`.
- `aga:GetChildrenAs(type)` returns a list. Types: `time`, `date`, `text`, `shape`, `picture`, `pen`, `audio`, `null`.
- `aga:GetAscendant()` returns every element, back to front. A layer group is a table of its own, with a `name`.

## aga.https:send(host, port, headers, body, method)

Only `host` is required. It may include a path: `"api.example.com/v1/status"`. The port is 443, and the method is `GET`, or `POST` when there is a body.

```lua
local response, why = aga.https:send("api.example.com/v1", nil, {Accept = "application/json"})
if not response then aga.show(why) return end
aga.show(response.code .. " " .. (response.headers.server or "?"))
-- also response.body, or response[1], response[2], response[3]
```

- **Write the address out as text in the script.** It is listed before you allow the script, and nothing else can be contacted, so an address put together with `..` is refused.
- TLS 1.2 only, with a valid certificate. A server that only speaks TLS 1.3 fails.
- Redirects are not followed, you get the 3xx response. No cookies.
- At most 4 requests in a run, 10 seconds each, 256 KB per response. Waiting doesn't count against the run time.
- Looping scripts wait longer after a slow request. A short loop with a request still costs battery.
- Other scripts wait while a request is running.

## aga.device

Reads and changes the device. A script that mentions `device` asks for this permission before it runs.

```lua
local battery = aga.device:get("battery")
if battery and battery < 20 and not aga.device:get("charging") then
  aga.device:set("low_power", true)
  aga.device:set("brightness", 10)
end
```

| Name | Value | Can be set |
| --- | --- | --- |
| `brightness` | 0 to 100 | Yes |
| `low_power` | `true`/`false` | Yes |
| `torch` | `true`/`false` | Yes |
| `battery` | 0 to 100 | No |
| `charging` | `true`/`false`, also `true` when full | No |
| `thermal` | `"nominal"`, `"fair"`, `"serious"`, `"critical"` | No |
| `uptime` | Seconds | No |
| `free_storage` | MB | No |

- `get` returns `nil` if the value isn't available. `set` returns `false` if it couldn't be done.
- Changes happen at once, even if the script fails later.
- Brightness set on the AOD lasts until the AOD closes. Set in the editor, it stays.
- The torch stays as you leave it.
- At most 32 device calls in a run.

## Standard Lua

| Available | Not available |
| --- | --- |
| `string`, `table`, `math`, `coroutine` | `os`, `io`, `require`, `package`, `debug` |
| `pairs`, `ipairs`, `next`, `select`, `unpack` | `load`, `loadstring`, `loadfile`, `dofile`, `string.dump` |
| `pcall`, `xpcall`, `error`, `assert` | `ffi`, `jit`, `bit` |
| `type`, `tostring`, `tonumber`, metatable and `raw*` functions | `collectgarbage`, `getfenv`, `setfenv` |

### Three surprises

**Variables are forgotten.** Every run starts fresh. Use `self.count` to step through things.

**There is no clock.** Without `os`, a script cannot read the time or date.

**`math.random` repeats.** Each run gives the same numbers unless you seed it:

<!-- element: time -->
```lua
math.randomseed(self.count)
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
