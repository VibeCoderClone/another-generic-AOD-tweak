# Getting started

## 1. Turn scripting on

Open **Settings → Another Generic AOD Tweak → Settings** and turn on **Scripting (Lua)**. It is off by default.

To check the engine works, tap **Run Lua quick test**. Every line should say `PASS`.

## 2. Open a script

1. Go back, open **Theme**, and create a theme with **+ → Create** if you have none.
2. Touch and hold the theme, then choose **Edit**.
3. With the Move tool, tap the clock.
4. Tap the **Property** button (the sliders icon, last in the toolbar).
5. Under **Script**, tap **Edit and run script**.

## 3. Run your first script

Replace the example with this, then tap **▶**:

<!-- element: time -->
```lua
print("hello from aga")
aga.show("Good to see you")
```

The first time, you are asked to allow the script. Tap **Allow**. The box below the code shows:

```
hello from aga
On the AOD this shows:
Good to see you
```

## 4. Animate something

<!-- element: time -->
```lua
local ease = graph.new(0.42, 0, 0.58, 1)
element.property.set(element.OPACITY, ease, 0, 100, 2)
```

Tap **▶**. The panel drops to half height and the clock fades in over 2 seconds. A moment later the preview ends and the element goes back to normal. **Running a script in the editor never changes your saved theme.**

You are asked to allow the script again because you edited it.

## 5. Run it on the AOD

1. Tap **Triggers → Once, when it appears**, then **Allow**.
2. Go back and close the editor with **Done**.
3. Touch and hold the theme and choose **Apply**.
4. Press the side button.

The clock now fades in whenever the AOD appears.

Next: [Triggers and permissions](Triggers.md)
