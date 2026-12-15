local util = require("util")

-- The drone's own sheets: 16 facings in rows of 4, frame 0 facing north and then turning
-- clockwise; control.lua picks the picture through graphics_variation. Powered, the fans are drawn
-- spinning (motion blurred); the "-off" sheet is the same drone switched off or out of fuel, its
-- lights dark and fans still. Each has a shadow sheet: the silhouette in black, like vanilla (the
-- game sets how dark shadows are). The pictures come in blocks, one picture per frame, in the
-- order below; control.lua's PICTURE_BLOCKS must match it.
local PICTURE_BLOCKS = {"drone", "drone-off"}
local FRAME_SIZE = 144
local SHEET_COLUMNS = 4
local FRAME_COUNT = 16
-- The drone is about 132 px across in its frame (2 tiles at scale 0.5); drawn at 0.95 of that,
-- so about 1.95 tiles.
local SPRITE_SCALE = 0.5 * 0.95
-- Drawn one tile above its position so it looks airborne while the shadow stays on the ground.
local FLYING_HEIGHT = 1
-- The game's sun casts shadows to the right.
local SHADOW_SHIFT = {0.5, 0}
local ICON = "__base__/graphics/icons/spidertron.png"
-- Covers the lifted drone (about 1.9 tiles across, centred 1 tile up).
local SELECTION_BOX = {{-0.9, -1.9}, {0.9, -0.1}}
-- Above the default (50) so the drone wins the click when it hovers over a building.
local SELECTION_PRIORITY = 60

-- The same shots a gun turret makes; damage is applied by control.lua.
local GUNSHOT_SOUND_FILE_COUNT = 4
local GUNSHOT_VOLUME = 0.4
local gunshot_variations = {}
for index = 1, GUNSHOT_SOUND_FILE_COUNT do
  gunshot_variations[#gunshot_variations + 1] = {
    filename = "__base__/sound/fight/gun-turret-gunshot-" .. index .. ".ogg",
    volume = GUNSHOT_VOLUME,
  }
end

local function sheet_layer(sheet, suffix, frame_index, shift)
  return {
    filename = "__gizmo__/graphics/" .. sheet .. suffix .. ".png",
    priority = "high",
    width = FRAME_SIZE,
    height = FRAME_SIZE,
    x = (frame_index % SHEET_COLUMNS) * FRAME_SIZE,
    y = math.floor(frame_index / SHEET_COLUMNS) * FRAME_SIZE,
    shift = shift,
    scale = SPRITE_SCALE,
  }
end

local function shadow(layer)
  layer.draw_as_shadow = true
  return layer
end

local function drone_picture(sheet, frame_index)
  return {
    layers = {
      shadow(sheet_layer(sheet, "-shadow", frame_index, SHADOW_SHIFT)),
      sheet_layer(sheet, "", frame_index, {0, -FLYING_HEIGHT}),
    },
  }
end

-- Empty-slot placeholders for the drone window, from the pictures the game ships in
-- __core__/graphics/icons/mip/. Dimmed grey like the faint icons in empty car and tank slots;
-- the game's own utility/empty_ammo_slot would draw at full brightness.
local EMPTY_SLOT_TINT = {0.45, 0.45, 0.45, 0.45}

local function empty_slot_sprite(name, file_name)
  return {
    type = "sprite",
    name = name,
    filename = "__core__/graphics/icons/mip/" .. file_name .. ".png",
    priority = "extra-high-no-scale",
    size = 64,
    mipmap_count = 2,
    flags = {"gui-icon"},
    tint = EMPTY_SLOT_TINT,
  }
end

-- The missile stage flies the rocket launcher's rocket with its explosion and scorch mark, but no
-- damage: the hit is reported to control.lua (on_script_trigger_effect), which applies it.
local missile = table.deepcopy(data.raw["projectile"]["rocket"])
missile.name = "gizmo-missile"
local missile_effects = {}
for _, effect in pairs(missile.action.action_delivery.target_effects) do
  if effect.type ~= "damage" then missile_effects[#missile_effects + 1] = effect end
end
missile_effects[#missile_effects + 1] = {type = "script", effect_id = "gizmo-missile-hit"}
missile.action.action_delivery.target_effects = missile_effects

-- The gun's muzzle flash: the turret's small gunshot, drawn where control.lua puts it (the middle
-- of the lifted drone) instead of the default explosion height of 1 tile above that, and over the
-- drone's body rather than hidden under it (explosions draw below air-object by default).
local gunshot_muzzle = table.deepcopy(data.raw["explosion"]["explosion-gunshot-small"])
gunshot_muzzle.name = "gizmo-gunshot-muzzle"
gunshot_muzzle.height = 0
gunshot_muzzle.render_layer = "air-entity-info-icon"

-- The laser stage looks and sounds like the destroyer's electric beam. The beam is only a picture:
-- control.lua applies the damage, so its own action is removed.
local laser_beam = table.deepcopy(data.raw["beam"]["electric-beam"])
laser_beam.name = "gizmo-laser-beam"
laser_beam.action = nil

-- Construction beams, pictures only. The destroyer's electric beam (the silent variant, as jobs
-- repeat quickly) has a cyan picture, which a tint can only darken, never redden: deconstruction
-- uses the laser turret's red beam instead, and only upgrades get a tint (green, which cyan shows).
local TASK_BEAM_SOURCES = {
  {name = "gizmo-build-beam", base = "electric-beam-no-sound"},
  {name = "gizmo-repair-beam", base = "electric-beam-no-sound"},
  {name = "gizmo-upgrade-beam", base = "electric-beam-no-sound", tint = {0.3, 1, 0.4}},
  -- Base only registers the laser beam with its sound; the copy drops it, as jobs repeat quickly.
  {name = "gizmo-deconstruct-beam", base = "laser-beam", is_silent = true},
}
-- Resource work zaps its area with the tesla turret's beam (Space Age); without it, control.lua
-- falls back to the build and deconstruct beams.
if mods["space-age"] then
  TASK_BEAM_SOURCES[#TASK_BEAM_SOURCES + 1] =
    {name = "gizmo-resource-beam", base = "chain-tesla-turret-beam-start", is_silent = true}
end

local function tint_sprites(node, tint)
  if type(node) ~= "table" then return end
  if node.filename then
    node.tint = tint
    return
  end
  for _, child in pairs(node) do tint_sprites(child, tint) end
end

local task_beams = {}
for _, source in ipairs(TASK_BEAM_SOURCES) do
  local beam = table.deepcopy(data.raw["beam"][source.base])
  beam.name = source.name
  beam.action = nil
  if source.is_silent then beam.working_sound = nil end
  if source.tint then tint_sprites(beam.graphics_set, source.tint) end
  task_beams[#task_beams + 1] = beam
end

local pictures = {}
for _, sheet in ipairs(PICTURE_BLOCKS) do
  for frame_index = 0, FRAME_COUNT - 1 do
    pictures[#pictures + 1] = drone_picture(sheet, frame_index)
  end
end

data:extend({
  {
    -- No `minable`, so players cannot pick it up; it is made indestructible at runtime.
    type = "simple-entity-with-owner",
    name = "gizmo-drone",
    icon = ICON,
    flags = {
      "placeable-off-grid", "not-on-map", "not-blueprintable", "not-deconstructable",
      "not-upgradable", "no-copy-paste", "not-flammable", "not-repairable", "hide-alt-info",
      "not-in-kill-statistics",
    },
    hidden = true,
    max_health = 100,
    collision_box = {{-0.2, -0.2}, {0.2, 0.2}},
    collision_mask = {layers = {}},
    selection_box = SELECTION_BOX,
    selection_priority = SELECTION_PRIORITY,
    render_layer = "air-object",
    pictures = pictures,
  },
  {
    -- Fires on the same click that opens entity GUIs; the handler checks whether the drone was under the cursor.
    type = "custom-input",
    name = "gizmo-open",
    key_sequence = "",
    linked_game_control = "open-gui",
  },
  {type = "sound", name = "gizmo-gunshot", category = "weapon", variations = gunshot_variations},
  -- Spidertron sounds, which suit a small mech: the door for the window, the power-up for a
  -- finished research, the power-down for running out of fuel.
  {type = "sound", name = "gizmo-open", category = "gui-effect",
    filename = "__base__/sound/spidertron/spidertron-door-open.ogg", volume = 0.45},
  {type = "sound", name = "gizmo-install", category = "game-effect",
    filename = "__base__/sound/spidertron/spidertron-activate.ogg", volume = 0.6},
  {type = "sound", name = "gizmo-power-down", category = "game-effect",
    filename = "__base__/sound/spidertron/spidertron-deactivate.ogg", volume = 0.6},
  -- Finished resource work: the blueprint build whoosh for a move, the deconstruction sound for
  -- a delete.
  {type = "sound", name = "gizmo-resource-move", category = "game-effect", variations = {
    {filename = "__core__/sound/build-animated-large-1.ogg", volume = 0.7},
    {filename = "__core__/sound/build-animated-large-2.ogg", volume = 0.7},
    {filename = "__core__/sound/build-animated-large-3.ogg", volume = 0.7},
  }},
  {type = "sound", name = "gizmo-resource-delete", category = "game-effect",
    filename = "__core__/sound/deconstruct-large.ogg", volume = 0.7},
  laser_beam,
  missile,
  gunshot_muzzle,
  {type = "sound", name = "gizmo-missile-launch", category = "weapon",
    filename = "__base__/sound/fight/rocket-launcher.ogg", volume = 0.7},
  empty_slot_sprite("gizmo-empty-fuel-slot", "empty-fuel-slot"),
  empty_slot_sprite("gizmo-empty-module-slot", "empty-module-slot"),
})
data:extend(task_beams)

-- Repair arm: the construction robot's repair sparks and repair sound, on the building repaired.
local construction_robot = data.raw["construction-robot"]["construction-robot"]
data:extend({
  {
    type = "explosion",
    name = "gizmo-repair-sparks",
    flags = {"not-on-map"},
    hidden = true,
    animations = table.deepcopy(construction_robot.sparks),
    sound = table.deepcopy(construction_robot.repairing_sound),
  },
})

-- Shown briefly around the drone: the glow the player gets from eating yumako on Gleba when a
-- retrofit is installed, the jellynut swirl when the drone gets work done. They are Space Age
-- graphics, so without it there is no effect.
local ADDON_FX_FRAME_COUNT = 50
local function buff_animation(name, file, is_glow)
  local animation = util.sprite_load("__space-age__/graphics/sticker/" .. file, {
    priority = "high",
    frame_count = ADDON_FX_FRAME_COUNT,
    scale = 0.5,
    animation_speed = 0.5,
    draw_as_glow = is_glow,
  })
  animation.type = "animation"
  animation.name = name
  return animation
end
if mods["space-age"] then
  data:extend({
    buff_animation("gizmo-fx-jellynut-back", "jellynut-speed/whirl_back", false),
    buff_animation("gizmo-fx-jellynut-front", "jellynut-speed/whirl_front", false),
    buff_animation("gizmo-fx-yumako-back", "yumako-regen/regen", true),
    buff_animation("gizmo-fx-yumako-front", "yumako-regen/regen-front", true),
  })
end
-- Resource move and delete, after the oreon mod: two selection tools that pick only resource
-- entities, and a blueprint of marker entities that previews (and rotates) a picked area while
-- the player places it. Resources cannot go into blueprints, hence the markers; their ghosts are
-- removed as soon as they are placed. data-final-fixes.lua adds a marker per resource.
local RESOURCE_MOVE_COLOR = {0.3, 0.7, 1}
local RESOURCE_DELETE_COLOR = {1, 0.2, 0.2}
local RESOURCE_CANCEL_COLOR = {0.6, 0.6, 0.6}
-- The tool icon follows the cursor while held; a transparent one keeps the view clear.
local TRANSPARENT_ICON = "__core__/graphics/empty.png"
local TRANSPARENT_ICON_SIZE = 64
-- 10 px sprite at 2.8 x: a square slightly smaller than a tile (32 px).
local MARKER_SPRITE = "__core__/graphics/white-square.png"
local MARKER_SPRITE_SIZE = 10
local MARKER_SPRITE_SCALE = 2.8

local function resource_tool(name, border_color, cursor_box_type)
  return {
    type = "selection-tool",
    name = name,
    icon = TRANSPARENT_ICON,
    icon_size = TRANSPARENT_ICON_SIZE,
    flags = {"only-in-cursor", "not-stackable"},
    hidden = true,
    subgroup = "other",
    stack_size = 1,
    select = {
      border_color = border_color,
      cursor_box_type = cursor_box_type,
      mode = {"any-entity"},
      entity_type_filters = {"resource"},
    },
    alt_select = {border_color = RESOURCE_CANCEL_COLOR, cursor_box_type = "not-allowed", mode = {"nothing"}},
  }
end

local resource_placer = table.deepcopy(data.raw["blueprint"]["blueprint"])
resource_placer.name = "gizmo-resource-placer"
resource_placer.flags = {"only-in-cursor", "not-stackable"}
resource_placer.hidden = true
resource_placer.subgroup = "other"

data:extend({
  resource_tool("gizmo-resource-move-tool", RESOURCE_MOVE_COLOR, "copy"),
  resource_tool("gizmo-resource-delete-tool", RESOURCE_DELETE_COLOR, "not-allowed"),
  resource_placer,
  {
    type = "simple-entity-with-owner",
    name = "gizmo-resource-marker",
    icon = MARKER_SPRITE,
    icon_size = MARKER_SPRITE_SIZE,
    flags = {"placeable-neutral", "player-creation", "not-on-map", "hide-alt-info"},
    hidden = true,
    max_health = 1,
    minable = {mining_time = 0.1, result = "gizmo-resource-marker"},
    collision_box = {{-0.4, -0.4}, {0.4, 0.4}},
    selection_box = {{-0.5, -0.5}, {0.5, 0.5}},
    collision_mask = {layers = {}},
    picture = {filename = MARKER_SPRITE, width = MARKER_SPRITE_SIZE, height = MARKER_SPRITE_SIZE, scale = MARKER_SPRITE_SCALE},
  },
  {
    -- Ghosts in a blueprint need an item that places them.
    type = "item",
    name = "gizmo-resource-marker",
    icon = MARKER_SPRITE,
    icon_size = MARKER_SPRITE_SIZE,
    flags = {"only-in-cursor"},
    hidden = true,
    subgroup = "other",
    stack_size = 1,
    place_result = "gizmo-resource-marker",
  },
})
