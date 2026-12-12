local util = require("util")

-- Same look as the Companion Drones mod: the vanilla spidertron torso at 60% size, without legs.
-- Frame sizes and shifts are copied from base/prototypes/entity/spidertron-animations.lua.
local TORSO_DIR = "__base__/graphics/entity/spidertron/torso/"
local SPIDERTRON_SCALE = 0.6
-- Vanilla entity sprites are drawn at half size, then shrunk again to the companion size.
local SPRITE_SCALE = 0.5 * SPIDERTRON_SCALE
-- Directional sheets hold 64 facings in rows of 8; control.lua picks the frame through graphics_variation.
local SHEET_COLUMNS = 8
local DIRECTION_COUNT = 64
-- Drawn one tile above its position so it looks airborne while the shadow stays on the ground.
local FLYING_HEIGHT = 1
local PIXELS_PER_TILE = 32
local ICON = "__base__/graphics/icons/spidertron.png"
-- Covers the lifted torso (about 1.2 tiles across, centred 1.3 tiles up).
local SELECTION_BOX = {{-0.6, -2.0}, {0.6, -0.5}}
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

-- Vanilla shifts are in pixels at spidertron scale 1.
local function torso_shift(x_px, y_px, is_airborne)
  local lift_px = is_airborne and FLYING_HEIGHT * PIXELS_PER_TILE or 0
  return util.by_pixel(x_px * SPIDERTRON_SCALE, y_px * SPIDERTRON_SCALE - lift_px)
end

local function sheet_layer(file_name, width, height, frame_index, shift)
  return {
    filename = TORSO_DIR .. file_name,
    priority = "high",
    width = width,
    height = height,
    x = (frame_index % SHEET_COLUMNS) * width,
    y = math.floor(frame_index / SHEET_COLUMNS) * height,
    shift = shift,
    scale = SPRITE_SCALE,
  }
end

-- Mask layers take the owner's colour, like the vanilla spidertron.
local function tinted(layer)
  layer.apply_runtime_tint = true
  return layer
end

local function shadow(layer)
  layer.draw_as_shadow = true
  return layer
end

-- The round underside never turns; the body on top of it faces the direction of travel.
local function drone_picture(direction_index)
  return {
    layers = {
      shadow(sheet_layer("spidertron-body-bottom-shadow.png", 144, 96, 0, torso_shift(-1, -1, false))),
      shadow(sheet_layer("spidertron-body-shadow.png", 192, 94, direction_index, torso_shift(26, 0.5, false))),
      sheet_layer("spidertron-body-bottom.png", 126, 106, 0, torso_shift(0, 0, true)),
      tinted(sheet_layer("spidertron-body-bottom-mask.png", 124, 90, 0, torso_shift(0, 3.5, true))),
      sheet_layer("spidertron-body.png", 132, 138, direction_index, torso_shift(0, -19, true)),
      tinted(sheet_layer("spidertron-body-mask.png", 130, 100, direction_index, torso_shift(0, -14, true))),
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

-- The laser's beam is only a picture: control.lua applies the damage, so the beam's own
-- action is removed.
local laser_beam = table.deepcopy(data.raw["beam"]["laser-beam"])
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

-- Boost flame under the moving drone: the middle jet of the rocket silo's flame, cut out of each
-- frame (the sheet also holds the two side jets). Crop measured on the 2.1 sheet.
local JET_SHEET = "__base__/graphics/entity/rocket-silo/rocket-jet.png"
local JET_FRAME_COUNT = 8
local JET_SHEET_COLUMNS = 4
local JET_FRAME_WIDTH, JET_FRAME_HEIGHT = 290, 288
local JET_CROP = {x = 97, y = 66, width = 124, height = 216}
-- About half a tile wide at full size, like the companion drones' flame.
local JET_SCALE = 0.14

local jet_stripes = {}
for frame = 0, JET_FRAME_COUNT - 1 do
  jet_stripes[#jet_stripes + 1] = {
    filename = JET_SHEET,
    width_in_frames = 1,
    height_in_frames = 1,
    x = (frame % JET_SHEET_COLUMNS) * JET_FRAME_WIDTH + JET_CROP.x,
    y = math.floor(frame / JET_SHEET_COLUMNS) * JET_FRAME_HEIGHT + JET_CROP.y,
  }
end

local pictures = {}
for direction_index = 0, DIRECTION_COUNT - 1 do
  pictures[#pictures + 1] = drone_picture(direction_index)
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
  -- Spidertron sounds, as the drone wears its body: the door for the window, the power-up for an
  -- installed retrofit.
  {type = "sound", name = "gizmo-open", category = "gui-effect",
    filename = "__base__/sound/spidertron/spidertron-door-open.ogg", volume = 0.45},
  {type = "sound", name = "gizmo-install", category = "game-effect",
    filename = "__base__/sound/spidertron/spidertron-activate.ogg", volume = 0.6},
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
  empty_slot_sprite("gizmo-empty-fuel-slot", "empty-fuel-slot"),
  empty_slot_sprite("gizmo-empty-ammo-slot", "empty-ammo-slot"),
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
data:extend({
  {
    type = "animation",
    name = "gizmo-jet-flame",
    stripes = jet_stripes,
    width = JET_CROP.width,
    height = JET_CROP.height,
    frame_count = JET_FRAME_COUNT,
    animation_speed = 0.5,
    scale = JET_SCALE,
    draw_as_glow = true,
    blend_mode = "additive",
  },
})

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
