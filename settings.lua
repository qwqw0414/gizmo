data:extend({
  {
    -- Off: clicking the drone no longer opens its window, so stray clicks near the character do
    -- not either; the toggle key (data.lua) still does.
    type = "bool-setting",
    name = "gizmo-open-on-click",
    setting_type = "runtime-per-user",
    default_value = true,
  },
  {
    -- On: Gizmo's auto construction switch and the game's personal roboport toggle (shortcut or
    -- key) are kept the same, whichever one is flipped (control.lua).
    type = "bool-setting",
    name = "gizmo-sync-personal-roboport",
    setting_type = "runtime-per-user",
    default_value = false,
  },
})
