# Triggers and permissions

## Triggers

Without a trigger, a script only runs when you tap **▶** in the editor. Pick triggers from the **Triggers** menu on the script page. One script can have several.

| Menu item | `aga.trigger` | Runs |
| --- | --- | --- |
| (the ▶ button) | `"run"` | In the editor only |
| Once, when it appears | `"once"` | Each time the AOD appears |
| On tap (double tap leaves) | `"tap"` | On a tap **anywhere** on the AOD |
| Once, after | `"after"` | Once, 5 s to 5 min after the AOD appears |
| Repeat every | `"loop"` | Every 1 s to 5 min |

Check `aga.trigger` to do different things:

<!-- element: time -->
```lua
if aga.trigger == "tap" then
  aga.show("You tapped")
else
  aga.show("Waiting for a tap")
end
```

▶ always sends `"run"` with `self.count == 1`, so it takes the `else` branch here.

## Things to know

- If any script has the tap trigger, leaving the AOD takes a **double tap**.
- When pocket detection has the screen off, triggers wait.
- A **Repeat every** script that raises an error stops repeating until the AOD appears again.
- Repeating is slowed down if scripts take long to run, to save battery. Treat the interval as approximate.
- A hidden element's script does not run on the AOD.

## Permissions

A script runs only after you allow it, and you are asked again when **the script or the theme name changes**. Imported themes are never allowed automatically.

If the AOD says *"A script is not allowed yet"*, open that element's script and tap **▶**.

Only allow scripts you trust.
