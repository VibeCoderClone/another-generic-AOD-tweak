# Animating elements

A script can change **only the element it belongs to**. The change is visual: your saved theme stays as it was.

## element.property.set

```
element.property.set(property, graph, from, to, seconds)
element.property.set(property, graph, to)
```

| Argument | Meaning |
| --- | --- |
| `property` | One of the names below, such as `element.X_POS` |
| `graph` | A `graph.new(...)` curve, or `nil` for a straight line |
| `from` | Start value. `nil` means the current value |
| `to` | End value |
| `seconds` | 0 to 60. Defaults to 1 with a graph, 0 (instant) with `nil` |

<!-- element: shape -->
```lua
local g = graph.new(0.1, 0, 0.3, 0)

element.property.set(element.X_POS, g, 20, 200)          -- 20 to 200 in 1 s
element.property.set(element.Y_POS, g, nil, 300, 2)      -- current to 300 in 2 s
element.property.set(element.OPACITY, g, 50)             -- current to 50 in 1 s
element.property.set(element.ROTATION, nil, 45)          -- instantly
```

> **Careful:** to give `seconds` without a start value, write `nil` for `from`. `set(element.X_POS, g, 200, 2)` means "from 200 to 2".

## graph.new(x1, y1, x2, y2)

A cubic Bézier easing curve, the same numbers as CSS `cubic-bezier`. `x1` and `x2` are time (0 to 1). `y1` and `y2` are progress (-10 to 10), and may go past 0 or 1 to overshoot.

| Feel | Curve |
| --- | --- |
| Linear | `graph.new(0, 0, 1, 1)` |
| Ease in | `graph.new(0.42, 0, 1, 1)` |
| Ease out | `graph.new(0, 0, 0.58, 1)` |
| Ease in and out | `graph.new(0.42, 0, 0.58, 1)` |
| Slow start, sharp finish | `graph.new(0.1, 0, 0.3, 0)` |
| Overshoot | `graph.new(0.34, 1.56, 0.64, 1)` |

## Properties

| Name | Elements | Values |
| --- | --- | --- |
| `X_POS`, `Y_POS` | All | -1000 to 2000. Top left corner, as in the Property panel. Y grows downward |
| `WIDTH`, `HEIGHT` | All but clock and date | 10 to 2000. Squares and circles stay equal |
| `FONT_SIZE` | Clock, date, text | 8 to 200. A text box scales with it |
| `OPACITY` | All | 0 to 100 |
| `ROTATION` | All | -3600 to 3600 degrees, clockwise |
| `HIDDEN` | All | `true` or `false` |
| `COLOR` | Clock, date, shape, drawing, text | `0xRRGGBB` |
| `CORNER_RADIUS` | Shape, photo, video, GIF | 0 to 200. No effect on circles and stars |
| `SHAPE` | Shape | `"rect"`, `"square"`, `"circle"`, `"star"` |
| `LINE_WIDTH` | Drawing | 1 to 40 |
| `TEXT` | Text | String, up to 256 bytes |
| `ZOOM` | Photo, video, GIF | 100 to 500 |
| `OFFSET_X`, `OFFSET_Y` | Photo, video, GIF | -1000 to 1000 |
| `SPEED` | Video, GIF | 25 to 200 |
| `VOLUME` | Video | 0 to 100 |

Masking cannot be scripted.

## How changes behave

- Numbers outside the range are clamped to it.
- `HIDDEN`, `TEXT` and `SHAPE` cannot blend. They show `from`, then switch to `to` halfway along the curve.
- Changes start together, after the script finishes. You cannot queue one after another. See [a two-step recipe](Recipes.md#two-steps).
- Setting the same property twice in one run keeps only the last call.
- On the AOD, values stay until the AOD closes. The next run starts from them.
- If the script raises an error, none of its changes are applied.
- Using a property the element does not have is an error.

## Smoothness on the AOD

Animations obey **Lower Hz** and **Lower FPS**. On ProMotion screens Lower Hz defaults to **1 Hz**, so motion jumps in steps. Raise it to about 30 for smooth animation, at some cost to battery.
