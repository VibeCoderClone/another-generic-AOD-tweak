# Recipes

Positions depend on your screen. Read your element's **X** and **Y** in the Property panel and use those.

## Slide and fade in

Any element. Trigger: **Once, when it appears**.

<!-- element: time -->
```lua
local out = graph.new(0, 0, 0.2, 1)
element.property.set(element.X_POS, out, -300, 40, 1.2)
element.property.set(element.OPACITY, out, 0, 100, 1.2)
```

The element may flash at its saved position for an instant before the script starts.

## Breathing

Any element. Trigger: **Repeat every 5 s**. ▶ previews the first half only.

<!-- element: time -->
```lua
local smooth = graph.new(0.42, 0, 0.58, 1)
local target = self.count % 2 == 1 and 30 or 100
element.property.set(element.OPACITY, smooth, nil, target, 4)
```

## Tap to dim and restore

Any element. Trigger: **On tap**.

<!-- element: time -->
```lua
local target = self.count % 2 == 1 and 10 or 100
element.property.set(element.OPACITY, graph.new(0, 0, 0.58, 1), nil, target, 0.5)
```

## Spinning star

Shape. Trigger: **On tap**.

<!-- element: shape -->
```lua
element.property.set(element.SHAPE, nil, "star")
element.property.set(element.ROTATION, graph.new(0.34, 1.56, 0.64, 1), 0, 360, 1.5)
```

## Grow from the centre

Shape. Width and height grow from the top left corner, so move that corner too.

<!-- element: shape -->
```lua
local x, y, small, big = 150, 300, 60, 120
local g = graph.new(0.42, 0, 0.58, 1)
local shift = (big - small) / 2
element.property.set(element.WIDTH, g, small, big)
element.property.set(element.HEIGHT, g, small, big)
element.property.set(element.X_POS, g, x, x - shift)
element.property.set(element.Y_POS, g, y, y - shift)
```

## Changing colour

Shape, text, drawing, clock or date. Trigger: **Repeat every 10 s**.

<!-- element: shape -->
```lua
local colors = {0x0a4a8f, 0x512468, 0x1f6b35, 0x8a5708}
local next_color = colors[(self.count - 1) % #colors + 1]
element.property.set(element.COLOR, graph.new(0, 0, 1, 1), nil, next_color, 2)
```

## Rotating messages

Text element. Trigger: **Repeat every 30 s**. Make the text box wide enough for the longest line, as it does not resize.

<!-- element: text -->
```lua
local lines = {"Breathe", "Drink water", "Stretch"}
element.property.set(element.TEXT, nil, lines[(self.count - 1) % #lines + 1])
```

## Two steps

Fade in, then dim after a while. Triggers: **Once, when it appears** and **Once, after 10 s**.

<!-- element: time -->
```lua
local g = graph.new(0.42, 0, 0.58, 1)
if aga.trigger == "after" then
  element.property.set(element.OPACITY, g, nil, 25, 3)
else
  element.property.set(element.OPACITY, g, 0, 100, 2)
end
```
