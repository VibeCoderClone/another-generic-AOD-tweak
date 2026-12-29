# Lua scripting wiki

Every element in a theme (the clock, a shape, a photo…) can have its own Lua script. A script can show text on the AOD, react to triggers and animate the element it belongs to.

Scripting uses LuaJIT (Lua 5.1 syntax). This wiki describes `aga.api == 4`.

## Pages

1. [Getting started](Getting-Started.md): your first script, step by step
2. [Triggers and permissions](Triggers.md): when scripts run on the AOD
3. [API reference](API-Reference.md): `aga`, `print` and what else Lua offers
4. [Animating elements](Animating-Elements.md): `element.property.set` and `graph.new`
5. [Recipes](Recipes.md): scripts to copy
6. [Troubleshooting](Troubleshooting.md): error messages and fixes

## The whole API at a glance

| Name | What it does |
| --- | --- |
| `print(...)`, `aga.log(...)` | Write to the output box, or to the log on the AOD |
| `aga.show(text)` | Show text on the AOD |
| `aga.trigger` | Why the script is running |
| `self.count` | How many times it has run |
| `aga.api` | API version |
| `element.property.set(...)` | Change or animate this element |
| `element.X_POS`, `element.OPACITY`… | The properties you can change |
| `graph.new(x1, y1, x2, y2)` | An easing curve for animations |
