# UlRemedyForever for developers

Notes for people writing addons that work with UlRemedyForever. Players do not need this file.

## For other Ul addons: joining the minimap menu

An addon gets a row in the minimap button's menu by registering once at `PLAYER_LOGIN`. The guard makes it a no-op when UlRemedyForever is not installed, so the addon keeps working on its own.

```lua
if UlRemedy and UlRemedy.Register then
    UlRemedy.Register({
        id = "UlExample",                                   -- unique, registering again replaces the row
        title = "UlExample",                                -- shown in the menu and the tooltip
        icon = "Interface\\AddOns\\UlExample\\media\\icon",  -- optional
        open = UlExample.ToggleWindow,                      -- called on click
        hidden = function() return false end,               -- optional: while it returns true the row is left out
    })
end
```

Add `## OptionalDeps: UlRemedyForever` to the addon's TOC so the client loads UlRemedyForever first. Nothing else is shared: no code, no saved variables.
