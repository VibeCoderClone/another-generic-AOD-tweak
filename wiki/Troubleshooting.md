# Troubleshooting

## Error messages

| Message | Fix |
| --- | --- |
| Scripting is turned off in Settings. | Turn on **Scripting (Lua)** |
| This theme is not allowed to run. | Tap ▶, then **Allow** |
| this element has no WIDTH (or another name) | Check which elements have that [property](Animating-Elements.md#properties) |
| unknown property | Check the spelling, such as `element.X_POS` |
| number expected, got nil | `to` is missing |
| seconds must be between 0 and 60 | The fifth argument is the duration. Keep it in range |
| x must be between 0 and 1 | The first and third numbers of `graph.new` are time |
| script ran for too long | Remove endless or very large loops |
| not enough memory | Build smaller tables and strings |

## Nothing happens on the AOD

1. Is **Scripting (Lua)** on?
2. Does the script have a trigger?
3. Did you tap **Allow** after your last edit?
4. Did you **Apply** the theme?
5. Is the element, or its group, hidden?

## The animation jumps or stutters

Raise **Lower Hz** and **Lower FPS** in Settings. See [Smoothness](Animating-Elements.md#smoothness-on-the-aod).

## The preview is behind the panel

At half height the panel covers the bottom of the canvas. Move the element higher while you test.

## Still stuck

Turn on **Enable Logging**, reproduce the problem, then use **View verbose log**. Lines containing `script` show what ran and why it failed.
