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

local pictures = {}
for direction_index = 0, DIRECTION_COUNT - 1 do
  pictures[#pictures + 1] = drone_picture(direction_index)
end

data:extend({
  {
    -- No `minable`, so players cannot pick it up; it is made indestructible at runtime.
    type = "simple-entity-with-owner",
    name = "drong-drone",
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
    name = "drong-open",
    key_sequence = "",
    linked_game_control = "open-gui",
  },
  {type = "sound", name = "drong-gunshot", category = "weapon", variations = gunshot_variations},
  empty_slot_sprite("drong-empty-fuel-slot", "empty-fuel-slot"),
  empty_slot_sprite("drong-empty-ammo-slot", "empty-ammo-slot"),
})
