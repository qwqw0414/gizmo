local resource_tools = require("resource_tools")
local repair_arm = require("repair_arm")
local scanner = require("scanner")

local DRONE_NAME = "gizmo-drone"

local TWO_PI = 2 * math.pi
-- Where the drone waits: IDLE_RADIUS from its owner, on the side it is already on (their right when
-- it appears). The sprite is drawn FLYING_HEIGHT above this, so it hovers beside the character, not
-- at their feet; with the lagging follow it trails behind them as they walk.
local IDLE_RADIUS = 2.5
-- Fraction of the remaining distance covered each tick; gives a soft, lagging follow.
local FOLLOW_SMOOTHING = 0.1
-- Past this the drone jumps straight to its spot (fast vehicles, teleports).
local SNAP_DISTANCE = 40
-- Ignore tiny steps so the drone does not flicker between facings.
local FACING_MIN_STEP = 0.005
-- Most the body turns per tick (orientation, 1 = full circle): half a turn takes 25 ticks.
local TURN_SPEED = 0.02
-- Must match the number of pictures defined in data.lua.
local DIRECTION_COUNT = 64
-- The drone holds fire until it faces its target this closely (one sprite frame).
local AIM_TOLERANCE = 1 / DIRECTION_COUNT
-- Must match FLYING_HEIGHT in data.lua so shots start at the drawn drone, not its ground spot.
local DRONE_SPRITE_OFFSET = {0, -1}
-- The drawn hands, in tiles from the drawn centre: across to the drone's own right (negative for
-- left), forward along its facing, and down the screen as they hang below the body. Gunfire and
-- the laser leave from the right hand, the gun pod in the sprite sheet (data.lua), missiles from
-- the middle of the body; work beams (building, repair, resource work) from the left hand, the
-- beam emitter. The gun's barrel reaches further forward
-- than the emitter, so its muzzle sits further along the facing.
-- The view looks down at about 45 degrees, so distances along the screen's y axis show at
-- Y_FORESHORTENING.
local HAND = {
  RIGHT = {across = 0.75, forward = 0.55, down = 0.24},
  LEFT = {across = -0.75, forward = 0.22, down = 0.45},
  Y_FORESHORTENING = 0.7,
}

local FUEL_SLOT_COUNT = 3
-- All slots the window shows; upgrades unlock them two at a time.
local MODULE_SLOT_COUNT = 4
-- Speed modules speed up attacks and construction at the cost of more fuel; efficiency modules cut
-- fuel use. Fuel effects of both kinds add up, as in a machine.
local MODULE_CATEGORY_SPEED = "speed"
local MODULE_CATEGORY_EFFICIENCY = "efficiency"
-- Fuel use can drop by at most 80%, the same floor the game puts on machines.
local MIN_CONSUMPTION_MULTIPLIER = 0.2
local FUEL_CATEGORY = "chemical"
local TICKS_PER_SECOND = 60
-- Drained all the time the drone is out: one coal (4 MJ) lasts about 2 minutes,
-- one solid fuel (12 MJ) about 7.
local POWER_WATTS = 30000
local ENERGY_PER_TICK = POWER_WATTS / TICKS_PER_SECOND

-- How often the drone looks for a better target (or any target, when it has none).
local RETARGET_DELAY_TICKS = 10
-- Target priority list, as on a gun turret; one row of slots in the window.
local PRIORITY_SLOT_COUNT = 10
local UNLISTED_RANK = PRIORITY_SLOT_COUNT + 1
-- Kinds of enemies offered in the priority slots: biters, spitters, spawners, worms and the
-- Space Age enemies, without hidden prototypes.
local PRIORITY_TARGET_FILTERS = {
  {filter = "type", type = {"unit", "unit-spawner", "turret", "spider-unit", "segmented-unit"}},
  {filter = "hidden", invert = true, mode = "and"},
}
local GUNSHOT_SOUND = "gizmo-gunshot"
-- Spidertron sounds (data.lua), which suit a small mech: its door opening for the window, its
-- power-up for an installed retrofit.
local DRONE_SOUND = {OPEN = "gizmo-open", INSTALL = "gizmo-install"}
local GUNSHOT_MUZZLE_EFFECT = "explosion-gunshot-small"
local GUNSHOT_HIT_EFFECT = "explosion-hit"

local LASER_BEAM = "gizmo-laser-beam"
local LASER_BEAM_DURATION_TICKS = 20
-- The missile flies like the rocket launcher's rocket (data.lua) and reports its hit with this
-- script trigger; the damage is applied then. Rocket launcher sound and starting speed. A missile
-- reaches the edge of its range in about a second; after FLIGHT_TIMEOUT_TICKS one that never
-- reported its hit (its target died first) is no longer counted on.
local MISSILE = {PROJECTILE = "gizmo-missile", HIT_EFFECT = "gizmo-missile-hit", SOUND = "gizmo-missile-launch",
  SPEED = 0.1, FLIGHT_TIMEOUT_TICKS = 180}
-- Ranges measured to the nearest edge of the target's bounding box, as the destroyer does; the gun
-- turret (no range_mode) measures to its centre.
local RANGE_MODE_TO_BOUNDING_BOX = "center-to-bounding-box"
-- Entity searches go by the target's centre, so they look this much further for a big target whose
-- edge is in range: the corner of the vanilla spawner's box (half-size 2.2) is 3.11 from centre.
local TARGET_SEARCH_MARGIN = 3.2

-- Construction works like a personal roboport: jobs within range of the character, paid from and
-- into the character's main inventory. This is the MK1 personal roboport's construction radius.
local BUILD_RANGE = 15
-- One job at a time, two per second.
local BUILD_INTERVAL_TICKS = 30
-- While nothing in range needs building, the drone looks again only this often.
local BUILD_IDLE_INTERVAL_TICKS = 60
-- Paid from the fuel for every finished job: one coal (4 MJ) is 4 jobs, solid fuel 12, rocket fuel
-- 100. Fuel, not speed, is what keeps construction this early in check.
local BUILD_JOB_ENERGY = 1000000
-- Long enough for the beam to be seen at two jobs a second.
local BUILD_BEAM_DURATION_TICKS = 15
-- Kinds of construction job.
local TASK = {BUILD = "build", DECONSTRUCT = "deconstruct", UPGRADE = "upgrade"}
-- Beams tinted in data.lua like the vanilla blueprint, deconstruction and upgrade planners.
local TASK_BEAMS = {
  [TASK.BUILD] = "gizmo-build-beam",
  [TASK.DECONSTRUCT] = "gizmo-deconstruct-beam",
  [TASK.UPGRADE] = "gizmo-upgrade-beam",
}
-- Same sounds robots make: deconstructing for removal, building for an upgrade. Building a ghost
-- gets none here, as it already makes one in game.
local TASK_SOUND_PREFIX = {
  [TASK.DECONSTRUCT] = "utility/deconstruct_",
  [TASK.UPGRADE] = "utility/build_",
}
-- Sound size by the entity's longer side in tiles: belts small, assemblers medium, bigger large.
local SMALL_SOUND_MAX_TILES = 1
local MEDIUM_SOUND_MAX_TILES = 3
-- A job this close is straight under the drone, where every direction counts as facing it.
local AIM_ANY_DIRECTION_DISTANCE = 0.5
local CLIFF_TYPE = "cliff"
local TILE_PROXY_TYPE = "deconstructible-tile-proxy"
local UNDERGROUND_BELT_TYPE = "underground-belt"

-- Names of the window's GUI elements.
local UI = {
  WINDOW = "gizmo-window",
  CLOSE_BUTTON = "gizmo-close",
  BODY = "gizmo-body",
  DRONE_PANEL = "gizmo-drone-panel",
  INVENTORY_PANEL = "gizmo-inventory-panel",
  INVENTORY_SCROLL = "gizmo-inventory-scroll",
  STATUS_FLOW = "gizmo-status",
  STATUS_IMAGE = "gizmo-status-image",
  STATUS_LABEL = "gizmo-status-label",
  FUEL_BAR = "gizmo-fuel-bar",
  PREVIEW_FRAME = "gizmo-preview-frame",
  PREVIEW = "gizmo-preview",
  SUPPLY_ROW = "gizmo-supply-row",
  UPGRADE_PANEL = "gizmo-upgrade-panel",
  RESOURCE_BUTTONS = "gizmo-resource-buttons",
  UPGRADE_TABLE = "gizmo-upgrades",
  -- Prefix of the drone panel's sections; attack and build sections are named after their switch.
  SECTION = "gizmo-section-",
  SUPPORT = "support",
  PRIORITY_TABLE = "gizmo-priority",
  IGNORE_UNLISTED = "gizmo-ignore-unlisted",
}
local OPEN_INPUT = "gizmo-open"
-- Each retrofit's name and description get a fixed width (px): the panel has no width of its own,
-- so text left to stretch would be squeezed away.
-- Spacing (px) that keeps the three panels and the drone panel's sections lined up: sections get even
-- padding (bordered_frame has less on top), and the side panels start their content as high as the
-- drone panel (entity_frame's top padding).
-- The spacings give rows and lines of text room to breathe: between rows of a section, between
-- retrofit rows, between a retrofit's name and its description, and under the retrofit panel's
-- title.
local LAYOUT = {
  SECTION_PADDING = 8,
  PANEL_TOP_PADDING = 8,
  SECTION_ROW_SPACING = 8,
  UPGRADE_ROW_SPACING = 12,
  UPGRADE_TEXT_SPACING = 2,
  UPGRADE_TITLE_SPACING = 8,
}
local UPGRADE_TEXT = {WIDTH = 240, DESCRIPTION_COLOR = {0.75, 0.75, 0.75}}
-- Every feature starts locked and is bought once per drone with items from the player's main
-- inventory (normal quality). module_slots: module slots the upgrade adds. An upgrade that
-- requires another is that one's next stage and takes its row in the window once it is installed.
-- With the reactor installed every energy cost is free: fuel is no longer needed.
local UPGRADE = {
  GUN = "gun",
  GUN_2 = "gun-2",
  LASER = "laser",
  MISSILE = "missile",
  BUILD = "build",
  MODULES_1 = "modules-1",
  MODULES_2 = "modules-2",
  RESOURCES = "resources",
  LIGHT = "light",
  LIGHT_2 = "light-2",
  REACTOR = "reactor",
}
-- Rows are listed in this order in the window: by when the vanilla tech tree lets the player make
-- the item (plates, electronic circuits, advanced circuits, processing units, uranium-235). The
-- weapon is one chain: each stage replaces the weapon before it (WEAPONS).
local UPGRADES = {
  {id = UPGRADE.GUN, item = "iron-plate", count = 100},
  {id = UPGRADE.GUN_2, item = "steel-plate", count = 100, requires = UPGRADE.GUN},
  {id = UPGRADE.LASER, item = "battery", count = 100, requires = UPGRADE.GUN_2},
  {id = UPGRADE.MISSILE, item = "low-density-structure", count = 100, requires = UPGRADE.LASER},
  {id = UPGRADE.LIGHT, item = "electronic-circuit", count = 10},
  {id = UPGRADE.LIGHT_2, item = "advanced-circuit", count = 10, requires = UPGRADE.LIGHT},
  {id = scanner.UPGRADE, item = "electronic-circuit", count = 50},
  {id = UPGRADE.BUILD, item = "electronic-circuit", count = 100},
  {id = repair_arm.UPGRADE, item = "electronic-circuit", count = 100},
  {id = UPGRADE.MODULES_1, item = "advanced-circuit", count = 100, module_slots = 2},
  {id = UPGRADE.MODULES_2, item = "processing-unit", count = 100, module_slots = 2, requires = UPGRADE.MODULES_1},
  {id = UPGRADE.RESOURCES, item = "processing-unit", count = 1000},
  {id = UPGRADE.REACTOR, item = "uranium-235", count = 100},
}
-- The weapon each stage of the weapon chain gives, weakest first; the drone fires only the best one
-- it has. No ammo: every shot is paid from the fuel (shot_energy, J). damage (per hit), cooldown
-- (ticks) and range are before research; the force's damage and shooting speed research for
-- `category` apply as on vanilla weapons of that category, and for `turret` that turret's damage
-- research too. kind picks the effect: gunfire from the right hand, a beam from the left, or a
-- missile that also hits enemies within splash_radius of the target for splash_damage.
-- Stages 1 and 2 match the gun turret with firearm and piercing rounds (10 shots a second, range
-- 18). The laser does 120 damage a second that no biter resists, the missile 300 plus its splash.
-- Fuel per damage drops as the stages go up: 20, 19, 13 and 12 kJ.
local WEAPON_KIND = {BULLET = "bullet", LASER = "laser", MISSILE = "missile"}
local WEAPONS = {
  {id = UPGRADE.GUN, kind = WEAPON_KIND.BULLET, category = "bullet", turret = "gun-turret",
    damage = 5, damage_type = "physical", cooldown = 6, range = 18, shot_energy = 100000},
  {id = UPGRADE.GUN_2, kind = WEAPON_KIND.BULLET, category = "bullet", turret = "gun-turret",
    damage = 8, damage_type = "physical", cooldown = 6, range = 18, shot_energy = 150000},
  {id = UPGRADE.LASER, kind = WEAPON_KIND.LASER, category = "laser",
    damage = 30, damage_type = "electric", cooldown = 15, range = 20, range_mode = RANGE_MODE_TO_BOUNDING_BOX,
    shot_energy = 400000},
  {id = UPGRADE.MISSILE, kind = WEAPON_KIND.MISSILE, category = "rocket",
    damage = 200, damage_type = "explosion", splash_damage = 50, splash_radius = 2.5, cooldown = 40, range = 24,
    range_mode = RANGE_MODE_TO_BOUNDING_BOX, shot_energy = 2400000},
}
-- Light around the drone, as bright and wide as a small lamp (size 40 tiles, intensity 0.9; the
-- light_medium sprite is 300 px) and, like a lamp, only once it gets dark. The Mk2 upgrade makes
-- it MK2_FACTOR times as wide and as bright.
local DRONE_LIGHT = {
  SPRITE = "utility/light_medium",
  SCALE = 40 * 32 / 300,
  INTENSITY = 0.9,
  MINIMUM_DARKNESS = 0.3,
  MK2_FACTOR = 1.5,
}
-- Tags on the window's elements, telling the event handlers what an element is. SLOT and
-- SLOT_INDEX mark slot buttons with the inventory they show and their index in it.
local TAG = {
  UPGRADE = "gizmo_upgrade",
  RESOURCE_TOOL = "gizmo_resource_tool",
  SWITCH = "gizmo_switch",
  PRIORITY = "gizmo_priority_slot",
  IGNORE_UNLISTED = "gizmo_ignore_unlisted",
  SLOT = "gizmo_slot",
  SLOT_INDEX = "gizmo_slot_index",
}
-- Resource move / delete (resource_tools.lua). The window's buttons hand out the tools.
-- The tool buttons are icons only (the recycle sign to move, the trash can to delete), so their
-- tooltips carry the name as well as the description.
local RESOURCE_TOOL_BUTTONS = {
  {tool = resource_tools.MOVE_TOOL, sprite = "virtual-signal/signal-recycle", style = "tool_button",
    tooltip = {"", "[font=default-bold]", {"gizmo-gui.resource-move"}, "[/font]\n", {"gizmo-gui.resource-move-description"}}},
  {tool = resource_tools.DELETE_TOOL, sprite = "utility/trash", style = "tool_button_red",
    tooltip = {"", "[font=default-bold]", {"gizmo-gui.resource-delete"}, "[/font]\n", {"gizmo-gui.resource-delete-description"}}},
}
-- Fuel per resource tile moved or deleted: one coal (4 MJ) covers 40 tiles.
local RESOURCE_TILE_ENERGY = 100000
-- Reaction to finished resource work: the drone spins once on the spot over SPIN_TICKS, zaps the
-- middle of the work for BEAM_TICKS with the tesla beam (fallback_beam without Space Age), shows its
-- work effect (ADDON_FX) and plays the matching sound (data.lua).
local RESOURCE_REACTION = {
  SPIN_TICKS = 30,
  BEAM_TICKS = 30,
  BEAM = "gizmo-resource-beam",
  [resource_tools.MOVE_TOOL] = {sound = "gizmo-resource-move", fallback_beam = "gizmo-build-beam"},
  [resource_tools.DELETE_TOOL] = {sound = "gizmo-resource-delete", fallback_beam = "gizmo-deconstruct-beam"},
}
-- Effects around the drone's body, faded in and out: the Gleba fruit buff visuals (data.lua, Space
-- Age only). INSTALL (yumako glow) greets an installed retrofit, ACTION (jellynut swirl) shows the
-- drone getting work done. Each has a half behind the body and one in front. FRAMES_PER_TICK
-- (render speed 1 x prototype speed 0.5) starts the animations at their first frame. Centred on
-- the drawn drone and scaled to its size (about 1.9 tiles across, data.lua).
local ADDON_FX = {
  TICKS = 90,
  FADE_IN_TICKS = 10,
  FADE_OUT_TICKS = 30,
  FRAMES_PER_TICK = 0.5,
  OFFSET = DRONE_SPRITE_OFFSET,
  INSTALL = "install",
  ACTION = "action",
  LAYERS = {
    install = {
      {animation = "gizmo-fx-yumako-back", render_layer = "smoke", scale = 1.2},
      {animation = "gizmo-fx-yumako-front", render_layer = "air-entity-info-icon", scale = 1.2},
    },
    action = {
      {animation = "gizmo-fx-jellynut-back", render_layer = "smoke", scale = 1.1},
      {animation = "gizmo-fx-jellynut-front", render_layer = "air-entity-info-icon", scale = 1.1},
    },
  },
}
-- On/off switches in the window's status row. Switching the drone off stops everything it does,
-- fuel burning included, while it keeps following; attack (gun and laser) and auto construction
-- can also be switched off on their own.
local SWITCH = {DRONE = "drone", ATTACK = "attack", BUILD = "build", LIGHT = "light"}
local SWITCHES = {
  SWITCH.DRONE, SWITCH.ATTACK, SWITCH.BUILD, repair_arm.SWITCH, SWITCH.LIGHT, scanner.SWITCH,
}
-- Switches in their own row of the support section.
local SUPPORT_SWITCHES = {SWITCH.BUILD, repair_arm.SWITCH, SWITCH.LIGHT, scanner.SWITCH}
-- On/off switches like the constant combinator's: off on the left, on on the right.
local SWITCH_STATE = {ON = "right", OFF = "left"}
-- Same as the game's slot size; vanilla entity windows are 10 slots wide.
local SLOT_SIZE = 40
local ENTITY_PANEL_WIDTH = 10 * SLOT_SIZE
-- Vehicle-window look: empty drone slots show what goes in them instead of a text label.
local EMPTY_SLOT_SPRITE_BY_SLOT = {
  fuel = "gizmo-empty-fuel-slot",
  module = "gizmo-empty-module-slot",
}
-- Empty-slot tooltips: the slot name and the icons of every item it takes, as on vanilla fuel and
-- module slots. Built on first use (prototypes are fixed while the game runs); only shown in GUIs,
-- so the cache cannot cause desyncs.
local EMPTY_SLOT_TOOLTIP_BY_SLOT = {}
-- Kinds of slot in the window: the drone's inventories and the player's.
local SLOT = {FUEL = "fuel", MODULE = "module", PLAYER = "player"}
local PLAYER_INVENTORY_COLUMNS = 10
local PLAYER_INVENTORY_MAX_HEIGHT = 520
-- Fuel is used up while the window is open, so it is redrawn this often.
local WINDOW_REFRESH_TICKS = 30
local WARNING_SOUND = "utility/cannot_build"

local function init_storage()
  -- pets[player_index] = {entity, has_logged_teleport_failure,
  --   fuel_inventory, fuel_energy, burning_fuel_value, next_shot_tick,
  --   facing, heading, target, next_search_tick, priority_targets, ignore_unlisted,
  --   next_build_tick}
  -- Kept here rather than on the entity so everything carries on when the drone is recreated.
  -- fuel_energy is what is left of the fuel item being burned (J); burning_fuel_value is that item's
  -- full value, for the fuel bar. facing is where the body points now, heading where travel
  -- would point it (both orientations); target is the enemy being shot at, if any.
  -- priority_targets[slot] is an entity name or nil (slots may have gaps, like on a turret).
  storage.pets = storage.pets or {}
  -- incoming_missiles[unit_number] = {damage, expires_tick}: what the missiles on their way to
  -- that enemy will deal after its resistance, shared by every drone.
  storage.incoming_missiles = storage.incoming_missiles or {}
  resource_tools.init_storage()
end

-- Also fills in pets saved by older versions, which only had the movement fields.
local function apply_pet_defaults(pet)
  -- Jobs that failed (missing items, no room) since the last pass over every job in range.
  pet.skipped_jobs = pet.skipped_jobs or {}
  pet.fuel_inventory = pet.fuel_inventory or game.create_inventory(FUEL_SLOT_COUNT)
  pet.module_inventory = pet.module_inventory or game.create_inventory(MODULE_SLOT_COUNT)
  -- Older versions had fewer module slots; growing keeps what is in them.
  if #pet.module_inventory < MODULE_SLOT_COUNT then pet.module_inventory.resize(MODULE_SLOT_COUNT) end
  -- Bought upgrade ids. Drones from before upgrades existed start with none, like new ones.
  pet.upgrades = pet.upgrades or {}
  pet.switches = pet.switches or {}
  for _, switch in ipairs(SWITCHES) do
    if pet.switches[switch] == nil then pet.switches[switch] = true end
  end
  pet.fuel_energy = pet.fuel_energy or 0
  pet.burning_fuel_value = pet.burning_fuel_value or 0
  pet.next_shot_tick = pet.next_shot_tick or 0
  pet.facing = pet.facing or 0
  pet.heading = pet.heading or pet.facing
  pet.priority_targets = pet.priority_targets or {}
  pet.ignore_unlisted = pet.ignore_unlisted or false
  pet.next_search_tick = pet.next_search_tick or 0
  pet.next_build_tick = pet.next_build_tick or 0
end

local function destroy_drone(pet)
  if pet.entity and pet.entity.valid then
    pet.entity.destroy()
  end
  pet.entity = nil
end

script.on_init(init_storage)

-- Drones are respawned on the next tick, so ones made by an older version pick up the new look
-- and the owner's colour.
-- Older versions had ammo slots; the weapons now run on fuel. Their ammo goes back to the player,
-- or onto the ground at their feet when it does not fit.
local function remove_ammo_inventory(pet, player)
  local inventory = pet.ammo_inventory
  if not inventory then return end
  for index = 1, #inventory do
    local stack = inventory[index]
    if stack.valid_for_read and player then
      local given = player.insert(stack)
      if given < stack.count then
        stack.count = stack.count - given
        player.surface.spill_item_stack{position = player.position, stack = stack}
      end
    end
  end
  inventory.destroy()
  pet.ammo_inventory = nil
end

-- Older versions sold the gun and the laser on their own. Owning a stage of the weapon chain now
-- means owning every stage before it, so a drone that had the laser keeps it.
local function fill_weapon_chain(pet)
  local has_later_stage = false
  for index = #WEAPONS, 1, -1 do
    local id = WEAPONS[index].id
    has_later_stage = has_later_stage or pet.upgrades[id] == true
    if has_later_stage then pet.upgrades[id] = true end
  end
end

script.on_configuration_changed(function()
  init_storage()
  for player_index, pet in pairs(storage.pets) do
    apply_pet_defaults(pet)
    remove_ammo_inventory(pet, game.get_player(player_index))
    fill_weapon_chain(pet)
    destroy_drone(pet)
  end
end)

local function new_pet()
  local pet = {}
  apply_pet_defaults(pet)
  return pet
end

local function has_upgrade(pet, id)
  return pet.upgrades[id] == true
end

-- Discharged drones still follow their owner but cannot attack or build.
local function is_powered(pet)
  return pet.fuel_energy > 0 or has_upgrade(pet, UPGRADE.REACTOR)
end

local function idle_spot(owner_position, angle)
  return {
    x = owner_position.x + math.cos(angle) * IDLE_RADIUS,
    y = owner_position.y + math.sin(angle) * IDLE_RADIUS,
  }
end

-- Orientation as the game uses it: 0 is north, growing clockwise, wrapping at 1.
local function orientation_of(dx, dy)
  return (math.atan2(dx, -dy) / TWO_PI) % 1
end

-- Signed shortest turn from one orientation to another, in [-0.5, 0.5).
local function turn_between(from, to)
  return (to - from + 0.5) % 1 - 0.5
end

-- Sheet frames start facing north and go clockwise; variations are 1-based.
local function variation_of(orientation)
  return math.floor(orientation * DIRECTION_COUNT + 0.5) % DIRECTION_COUNT + 1
end

local function spawn_drone(pet, player, character)
  local position = idle_spot(character.position, 0)
  local entity = character.surface.create_entity{
    name = DRONE_NAME,
    position = position,
    force = player.force,
    color = player.color,
  }
  if not entity then
    log("create_entity failed [player]=[" .. player.index .. "] [surface]=[" .. character.surface.name .. "]")
    return
  end
  entity.destructible = false
  pet.entity = entity
  pet.has_logged_teleport_failure = false
end

-- The drone follows its owner, keeping to the side of them it is on.
local function move_drone(pet, owner_position)
  local entity = pet.entity
  local current = entity.position
  local side = math.atan2(current.y - owner_position.y, current.x - owner_position.x)
  local target = idle_spot(owner_position, side)
  local dx = target.x - current.x
  local dy = target.y - current.y
  if math.sqrt(dx * dx + dy * dy) < SNAP_DISTANCE then
    dx = dx * FOLLOW_SMOOTHING
    dy = dy * FOLLOW_SMOOTHING
  end

  if not entity.teleport({current.x + dx, current.y + dy}) and not pet.has_logged_teleport_failure then
    log("teleport failed [entity]=[" .. entity.name .. "] [unit_number]=[" .. tostring(entity.unit_number) .. "]")
    pet.has_logged_teleport_failure = true
  end

  -- Only the wanted heading is kept here; turn_drone turns the body toward it.
  pet.step_length = math.sqrt(dx * dx + dy * dy)
  if pet.step_length < FACING_MIN_STEP then return end
  pet.heading = orientation_of(dx, dy)
end

-- The drone only exists on planets: never on a space platform or while riding a cargo pod
-- between a planet and a platform.
local function should_show_drone(character)
  if not character then return false end
  if character.surface.platform then return false end
  -- A cargo pod is not reported as `vehicle`, so it needs its own check.
  return not character.cargo_pod
end

-- Recreates the drone whenever it is missing or left behind on another surface
-- (game start after the intro, respawn, landing on another planet), and hides it otherwise.
-- Returns whether the drone is out, so fuel is only burned while it flies.
local function update_pet(player)
  local pet = storage.pets[player.index]
  if not pet then
    pet = new_pet()
    storage.pets[player.index] = pet
  end

  local character = player.character
  if not should_show_drone(character) then
    destroy_drone(pet)
    return false
  end

  local entity = pet.entity
  if not (entity and entity.valid) or entity.surface_index ~= character.surface_index then
    destroy_drone(pet)
    spawn_drone(pet, player, character)
    return pet.entity ~= nil
  end

  move_drone(pet, character.position)
  return true
end

-- Only connected players are updated, so a player who leaves takes their drone with them; it comes
-- back when they rejoin.
script.on_event(defines.events.on_player_left_game, function(event)
  local pet = storage.pets[event.player_index]
  if pet then destroy_drone(pet) end
end)

script.on_event(defines.events.on_player_removed, function(event)
  local pet = storage.pets[event.player_index]
  if not pet then return end
  destroy_drone(pet)
  pet.fuel_inventory.destroy()
  pet.module_inventory.destroy()
  storage.pets[event.player_index] = nil
end)

local function first_stack(inventory)
  for index = 1, #inventory do
    local stack = inventory[index]
    if stack.valid_for_read then return stack end
  end
  return nil
end

local function is_fuel(item)
  if item.fuel_value <= 0 then return false end
  for _, category in pairs(item.fuel_categories or {}) do
    if category == FUEL_CATEGORY then return true end
  end
  return false
end

local function is_drone_module(item)
  return item.type == "module"
    and (item.category == MODULE_CATEGORY_SPEED or item.category == MODULE_CATEGORY_EFFICIENCY)
end

local ACCEPTS_BY_SLOT = {
  [SLOT.FUEL] = is_fuel,
  [SLOT.MODULE] = is_drone_module,
}
local REJECT_MESSAGE_BY_SLOT = {
  [SLOT.FUEL] = {"gizmo-message.not-fuel"},
  [SLOT.MODULE] = {"gizmo-message.not-module"},
}

local function unlocked_module_slots(pet)
  local count = 0
  for _, upgrade in ipairs(UPGRADES) do
    if upgrade.module_slots and has_upgrade(pet, upgrade.id) then count = count + upgrade.module_slots end
  end
  return count
end

-- Whether a drone slot takes items. Locked slots can still be emptied, so nothing put in before
-- (or by an older version) gets stuck.
local function is_slot_unlocked(pet, kind, index)
  if kind == SLOT.MODULE then return index <= unlocked_module_slots(pet) end
  return true
end

-- Effects of the installed modules at their quality, as the module tooltips state them.
-- Modules left in locked slots do nothing.
-- speed is the added fraction (0.5 = +50%); consumption_multiplier scales every fuel cost.
-- module_effects is asked for several times a tick (fuel costs, turning, cooldowns), so the result
-- is kept on the pet for the rest of the tick. It lives in storage, so every peer sees the same
-- value; forget_module_effects drops it when modules or module slots change.
local function module_effects(pet)
  if pet.module_effects_tick == game.tick then return pet.module_effects end
  local speed, consumption = 0, 0
  local inventory = pet.module_inventory
  for index = 1, unlocked_module_slots(pet) do
    local stack = inventory[index]
    if stack.valid_for_read then
      local effects = stack.prototype.get_module_effects(stack.quality.name) or {}
      speed = speed + (effects.speed or 0)
      consumption = consumption + (effects.consumption or 0)
    end
  end
  local effects = {
    speed = speed,
    consumption_multiplier = math.max(MIN_CONSUMPTION_MULTIPLIER, 1 + consumption),
  }
  pet.module_effects, pet.module_effects_tick = effects, game.tick
  return effects
end

local function forget_module_effects(pet)
  pet.module_effects_tick = nil
end

-- What an action that normally takes `base_energy` costs with the installed modules.
local function energy_cost(pet, base_energy)
  return base_energy * module_effects(pet).consumption_multiplier
end

-- Puts the next fuel item into the burner. Returns false when the fuel slots are empty.
-- Burnt results (vanilla chemical fuels have none) are discarded.
local function load_fuel(pet)
  local fuel = first_stack(pet.fuel_inventory)
  if not fuel then return false end
  local fuel_value = fuel.prototype.fuel_value
  pet.fuel_energy = pet.fuel_energy + fuel_value
  pet.burning_fuel_value = fuel_value
  pet.fuel_inventory.remove({name = fuel.name, quality = fuel.quality.name, count = 1})
  return true
end

-- Pays `amount` joules, loading fuel items as needed. Pays nothing and returns false when the
-- fuel left cannot cover it.
local function try_spend_energy(pet, amount)
  if has_upgrade(pet, UPGRADE.REACTOR) then return true end
  while pet.fuel_energy < amount do
    if not load_fuel(pet) then return false end
  end
  pet.fuel_energy = pet.fuel_energy - amount
  return true
end


-- Whether a feature runs: its own switch and the drone's main switch are both on.
local function is_switched_on(pet, switch)
  return pet.switches[SWITCH.DRONE] and pet.switches[switch]
end

-- Like a car without fuel: the game's red fuel icon blinks over the switched-on drone while it
-- has no power (vanilla icon size and the game alerts' blink rate), and the owner hears its
-- power-down sound (data.lua) once as it runs dry. The icon is attached to the drone, so it goes
-- away with it.
local FUEL_ICON = {
  SPRITE = "utility/fuel_icon",
  SCALE = 0.5,
  -- Over the middle of the drawn drone, as the game centres it on a car.
  OFFSET = DRONE_SPRITE_OFFSET,
  BLINK_TICKS = 30,
  RENDER_LAYER = "air-entity-info-icon",
  SOUND = "gizmo-power-down",
}

local function update_fuel_icon(player, pet)
  local drone = pet.entity
  local is_dry = pet.switches[SWITCH.DRONE] and not is_powered(pet)
  local has_icon = pet.fuel_icon ~= nil and pet.fuel_icon.valid
  if is_dry and not has_icon and drone and drone.valid then
    pet.fuel_icon = rendering.draw_sprite{
      sprite = FUEL_ICON.SPRITE,
      target = {entity = drone, offset = FUEL_ICON.OFFSET},
      surface = drone.surface,
      x_scale = FUEL_ICON.SCALE,
      y_scale = FUEL_ICON.SCALE,
      blink_interval = FUEL_ICON.BLINK_TICKS,
      render_layer = FUEL_ICON.RENDER_LAYER,
    }
  elseif not is_dry and has_icon then
    pet.fuel_icon.destroy()
    pet.fuel_icon = nil
  end
  if is_dry == (pet.is_fuel_alerted or false) then return end
  pet.is_fuel_alerted = is_dry
  if is_dry then player.play_sound{path = FUEL_ICON.SOUND} end
end

-- Keeps the light on while it is installed, switched on and powered, at the strength of the
-- installed stage. The light is attached to the drone, so it goes away with it.
local function update_light(pet)
  local drone = pet.entity
  local is_wanted = has_upgrade(pet, UPGRADE.LIGHT) and is_switched_on(pet, SWITCH.LIGHT) and is_powered(pet)
    and drone and drone.valid
  local has_light = pet.light and pet.light.valid
  if not is_wanted then
    if has_light then pet.light.destroy() end
    pet.light = nil
    return
  end
  local factor = has_upgrade(pet, UPGRADE.LIGHT_2) and DRONE_LIGHT.MK2_FACTOR or 1
  local scale = DRONE_LIGHT.SCALE * factor
  if has_light then
    -- Installing Mk2 while the light is on brightens it in place.
    if pet.light.scale ~= scale then
      pet.light.scale = scale
      pet.light.intensity = DRONE_LIGHT.INTENSITY * factor
    end
    return
  end
  pet.light = rendering.draw_light{
    sprite = DRONE_LIGHT.SPRITE,
    scale = scale,
    intensity = DRONE_LIGHT.INTENSITY * factor,
    minimum_darkness = DRONE_LIGHT.MINIMUM_DARKNESS,
    target = drone,
    surface = drone.surface,
  }
end

local function remove_addon_effect(pet)
  for _, object in pairs(pet.addon_fx_objects or {}) do
    if object.valid then object.destroy() end
  end
  pet.addon_fx_objects = nil
end

-- Starts the add-on reaction around the drone; update_addon_effect fades it in and out.
-- Starts the effect of this kind (ADDON_FX.INSTALL or ACTION). Work done while the work effect
-- shows keeps it going at full strength instead of restarting it, and work never cuts the install
-- effect short.
local function start_addon_effect(pet, tick, kind)
  local drone = pet.entity
  if not (drone and drone.valid and script.active_mods["space-age"]) then return end
  if pet.addon_fx_objects and kind == ADDON_FX.ACTION then
    if pet.addon_fx_kind == ADDON_FX.INSTALL then return end
    pet.addon_fx_start_tick = tick - ADDON_FX.FADE_IN_TICKS
    return
  end
  remove_addon_effect(pet)
  local objects = {}
  for _, layer in ipairs(ADDON_FX.LAYERS[kind]) do
    objects[#objects + 1] = rendering.draw_animation{
      animation = layer.animation,
      target = {entity = drone, offset = ADDON_FX.OFFSET},
      surface = drone.surface,
      render_layer = layer.render_layer,
      x_scale = layer.scale,
      y_scale = layer.scale,
      animation_offset = -tick * ADDON_FX.FRAMES_PER_TICK,
      tint = {0, 0, 0, 0},
    }
  end
  pet.addon_fx_objects = objects
  pet.addon_fx_start_tick = tick
  pet.addon_fx_kind = kind
end

-- Opacity rises over the first ticks, holds, then falls to nothing (premultiplied tint).
local function update_addon_effect(pet, tick)
  if not pet.addon_fx_objects then return end
  local age = tick - pet.addon_fx_start_tick
  if age >= ADDON_FX.TICKS then
    remove_addon_effect(pet)
    return
  end
  local opacity = math.min(1, age / ADDON_FX.FADE_IN_TICKS, (ADDON_FX.TICKS - age) / ADDON_FX.FADE_OUT_TICKS)
  for _, object in pairs(pet.addon_fx_objects) do
    if object.valid then object.color = {opacity, opacity, opacity, opacity} end
  end
end

-- Burns like a burner that never switches off while the drone is out.
local function burn_fuel(pet)
  if not try_spend_energy(pet, energy_cost(pet, ENERGY_PER_TICK)) then
    pet.fuel_energy = 0
  end
end

-- The best weapon the drone has (WEAPONS), or nil.
local function current_weapon(pet)
  for index = #WEAPONS, 1, -1 do
    if has_upgrade(pet, WEAPONS[index].id) then return WEAPONS[index] end
  end
  return nil
end

local function weapon_of_kind(kind)
  for _, weapon in ipairs(WEAPONS) do
    if weapon.kind == kind then return weapon end
  end
  return nil
end

-- What the weapon does for this force: its damage scaled by the force's damage research for its
-- category (and for its turret, if any), at a fire rate sped up by shooting speed research.
local function weapon_stats(force, weapon)
  local multiplier = 1 + force.get_ammo_damage_modifier(weapon.category)
  if weapon.turret then multiplier = multiplier * (1 + force.get_turret_attack_modifier(weapon.turret)) end
  return {
    weapon = weapon,
    damages = {{amount = weapon.damage * multiplier, type = weapon.damage_type}},
    splash_damage = weapon.splash_damage and weapon.splash_damage * multiplier,
    cooldown = weapon.cooldown / (1 + force.get_gun_speed_modifier(weapon.category)),
    range = weapon.range,
    range_mode = weapon.range_mode,
  }
end

-- Damage a hit does to the target after its resistance, worked out as the game does: the flat
-- decrease first (a hit it fully absorbs still does a little), then the percentage.
local function damage_after_resistance(target, damage)
  local resistance = (target.prototype.resistances or {})[damage.type]
  if not resistance then return damage.amount end
  local amount = damage.amount - resistance.decrease
  if amount <= 0 then amount = 1 / (2 - amount) end
  return amount * (1 - resistance.percent)
end

-- Made here too, as a save from the same mod version gets no on_configuration_changed.
local function incoming_missiles()
  storage.incoming_missiles = storage.incoming_missiles or {}
  return storage.incoming_missiles
end

local function incoming_missile_damage(target)
  local key = target.unit_number
  local incoming = key and incoming_missiles()[key]
  if not incoming then return 0 end
  if game.tick > incoming.expires_tick then
    incoming_missiles()[key] = nil
    return 0
  end
  return incoming.damage
end

-- Like a rocket turret on a space platform: no more missiles at a target that the ones already on
-- their way will kill.
local function is_doomed(target)
  return incoming_missile_damage(target) >= target.health
end

-- Also drops expired records, left by missiles whose target died before they hit, so they do not
-- pile up in the save.
local function add_incoming_missile(target, damage)
  local key = target.unit_number
  if not key then return end
  for other_key, incoming in pairs(incoming_missiles()) do
    if game.tick > incoming.expires_tick then incoming_missiles()[other_key] = nil end
  end
  incoming_missiles()[key] = {
    damage = incoming_missile_damage(target) + damage,
    expires_tick = game.tick + MISSILE.FLIGHT_TIMEOUT_TICKS,
  }
end

local function remove_incoming_missile(target, damage)
  local key = target.unit_number
  local incoming = key and incoming_missiles()[key]
  if not incoming then return end
  incoming.damage = incoming.damage - damage
  if incoming.damage <= 0 then incoming_missiles()[key] = nil end
end

-- Offset from the drone's position to one of its hands (HAND.RIGHT or HAND.LEFT), turned with the
-- facing the drone shows, so shots and beams leave from the hand that is drawn there.
local function hand_offset(drone, hand)
  local angle = (drone.graphics_variation - 1) / DIRECTION_COUNT * TWO_PI
  local forward_x, forward_y = math.sin(angle), -math.cos(angle)
  local right_x, right_y = math.cos(angle), math.sin(angle)
  local local_y = (right_y * hand.across + forward_y * hand.forward) * HAND.Y_FORESHORTENING
  return {
    DRONE_SPRITE_OFFSET[1] + right_x * hand.across + forward_x * hand.forward,
    DRONE_SPRITE_OFFSET[2] + local_y + hand.down,
  }
end

-- The character is the cause so kills count for the player.
local function apply_damages(drone, character, target, damages)
  for _, damage in pairs(damages) do
    if not target.valid then return end
    target.damage(damage.amount, character.force, damage.type, drone, character)
  end
end

local function fire_gun(drone, character, target, damages)
  local surface = drone.surface
  local position, offset = drone.position, hand_offset(drone, HAND.RIGHT)
  local muzzle = {position.x + offset[1], position.y + offset[2]}
  -- The muzzle flash is a rotated explosion, so it needs a target to face.
  surface.create_entity{name = GUNSHOT_MUZZLE_EFFECT, position = muzzle, target = target}
  surface.create_entity{name = GUNSHOT_HIT_EFFECT, position = target.position}
  surface.play_sound{path = GUNSHOT_SOUND, position = muzzle}
  apply_damages(drone, character, target, damages)
end

-- The beam is only a picture; the damage is applied here.
local function fire_laser(drone, character, target, damages)
  drone.surface.create_entity{
    name = LASER_BEAM,
    position = drone.position,
    source = drone,
    source_offset = hand_offset(drone, HAND.RIGHT),
    target = target,
    duration = LASER_BEAM_DURATION_TICKS,
  }
  apply_damages(drone, character, target, damages)
end

-- The missile leaves from the middle of the drawn drone, not a hand. It carries no damage of its
-- own; it is applied when the missile hits. Until then the target counts it as incoming.
local function fire_missile(drone, character, target, damages)
  local surface = drone.surface
  local position = drone.position
  local muzzle = {position.x + DRONE_SPRITE_OFFSET[1], position.y + DRONE_SPRITE_OFFSET[2]}
  surface.create_entity{name = MISSILE.PROJECTILE, position = muzzle, source = drone, cause = character,
    force = character.force, target = target, speed = MISSILE.SPEED}
  surface.play_sound{path = MISSILE.SOUND, position = muzzle}
  add_incoming_missile(target, damage_after_resistance(target, damages[1]))
end

-- A missile hit: the missile stage's damage, with the firing force's research, on the target, and
-- its splash on every other enemy around. The character that fired it is the cause.
script.on_event(defines.events.on_script_trigger_effect, function(event)
  if event.effect_id ~= MISSILE.HIT_EFFECT then return end
  local character = event.cause_entity
  if not (character and character.valid) then return end
  local force = character.force
  local stats = weapon_stats(force, weapon_of_kind(WEAPON_KIND.MISSILE))
  local source = event.source_entity
  if not (source and source.valid) then source = nil end
  local target = event.target_entity
  local center = event.target_position or (target and target.valid and target.position)
  if target and target.valid then
    remove_incoming_missile(target, damage_after_resistance(target, stats.damages[1]))
    apply_damages(source, character, target, stats.damages)
  end
  if not center then return end
  local weapon = stats.weapon
  local surface = game.get_surface(event.surface_index)
  for _, entity in pairs(surface.find_entities_filtered{position = center, radius = weapon.splash_radius}) do
    if entity.valid and entity ~= target and entity.is_entity_with_health and force.is_enemy(entity.force) then
      entity.damage(stats.splash_damage, force, weapon.damage_type, source, character)
    end
  end
end)

local function orientation_toward(drone, target)
  local from, to = drone.position, target.position
  return orientation_of(to.x - from.x, to.y - from.y)
end

-- Whether the weapon (weapon_stats, or nil for none) reaches the target, measured as its range_mode
-- says.
local function is_in_attack_range(drone, target, weapon)
  if not (weapon and target and target.valid) then return false end
  local from = drone.position
  local dx, dy
  if weapon.range_mode == RANGE_MODE_TO_BOUNDING_BOX then
    local box = target.bounding_box
    dx = math.max(box.left_top.x - from.x, 0, from.x - box.right_bottom.x)
    dy = math.max(box.left_top.y - from.y, 0, from.y - box.right_bottom.y)
  else
    dx, dy = target.position.x - from.x, target.position.y - from.y
  end
  return dx * dx + dy * dy <= weapon.range * weapon.range
end

-- Position in the priority list (lower is preferred); unlisted targets come after every slot.
local function target_rank(pet, target)
  for index = 1, PRIORITY_SLOT_COUNT do
    if pet.priority_targets[index] == target.name then return index end
  end
  return UNLISTED_RANK
end

-- In reach of the weapon and not ruled out by the priority list.
local function is_valid_target(pet, drone, target, weapon)
  if not is_in_attack_range(drone, target, weapon) or is_doomed(target) then return false end
  return not (pet.ignore_unlisted and target_rank(pet, target) == UNLISTED_RANK)
end

-- forces narrows the search to those forces (needed when no name is given).
local function nearest_enemy_named(drone, force, range, name, is_in_reach, forces)
  local position = drone.position
  local nearest, nearest_distance_sq = nil, math.huge
  local candidates = drone.surface.find_entities_filtered{position = position, radius = range, name = name,
    force = forces}
  for _, candidate in pairs(candidates) do
    local is_enemy = candidate.is_entity_with_health and force.is_enemy(candidate.force)
    if is_enemy and is_in_reach(candidate) then
      local distance_sq = (candidate.position.x - position.x) ^ 2 + (candidate.position.y - position.y) ^ 2
      if distance_sq < nearest_distance_sq then
        nearest, nearest_distance_sq = candidate, distance_sq
      end
    end
  end
  return nearest
end

local function enemy_forces(force)
  local names = {}
  for _, other in pairs(game.forces) do
    if force.is_enemy(other) then names[#names + 1] = other.name end
  end
  return names
end

-- Gun turret priority rules: the nearest enemy of the first listed kind in range wins; with none
-- in range, the nearest enemy of any kind, unless unlisted targets are ignored.
-- Returns the target and its rank, or nil.
local function find_target(pet, drone, force, weapon)
  local range = weapon.range + TARGET_SEARCH_MARGIN
  local function is_in_reach(target)
    return is_in_attack_range(drone, target, weapon) and not is_doomed(target)
  end
  for index = 1, PRIORITY_SLOT_COUNT do
    local name = pet.priority_targets[index]
    local target = name and nearest_enemy_named(drone, force, range, name, is_in_reach)
    if target then return target, index end
  end
  if pet.ignore_unlisted then return nil end
  local target = drone.surface.find_nearest_enemy{position = drone.position, max_distance = range, force = force}
  if not target then return nil end
  if not (target.is_entity_with_health and is_in_reach(target)) then
    -- The nearest enemy may be out of reach or already doomed by missiles: the nearest one that is
    -- neither, then.
    target = nearest_enemy_named(drone, force, range, nil, is_in_reach, enemy_forces(force))
    if not target then return nil end
  end
  return target, UNLISTED_RANK
end

-- Keeps the current target unless a higher-priority one is in range, so the drone does not swing
-- between equally good enemies.
local function pick_target(pet, drone, force, weapon)
  local best, best_rank = find_target(pet, drone, force, weapon)
  local current = pet.target
  if is_valid_target(pet, drone, current, weapon)
    and target_rank(pet, current) <= (best_rank or UNLISTED_RANK) then
    return current
  end
  return best
end

-- Next tick an action with a fractional cooldown may run. While the action repeats back to back,
-- counting from the previous ready tick keeps the fraction (a 2.67-tick cooldown really averages
-- 2.67, not 3); after a pause it counts from now, so an idle drone does not bank shots.
local function next_ready_tick(previous_ready_tick, tick, cooldown)
  local is_back_to_back = previous_ready_tick > tick - 1
  return (is_back_to_back and previous_ready_tick or tick) + cooldown
end

-- Like a gun turret: picks targets by the priority list, re-checking every RETARGET_DELAY_TICKS
-- so a more important enemy that comes into range takes over, and turns to face the target before
-- firing the best weapon it has. Every shot is paid from the fuel.
local function try_attack(player, pet, tick)
  local drone = pet.entity
  local character = player.character
  local weapon = current_weapon(pet)
  if not (weapon and is_switched_on(pet, SWITCH.ATTACK) and is_powered(pet) and drone and drone.valid and character) then
    pet.target = nil
    return
  end

  local stats = weapon_stats(player.force, weapon)
  if tick >= pet.next_search_tick or not is_valid_target(pet, drone, pet.target, stats) then
    pet.next_search_tick = tick + RETARGET_DELAY_TICKS
    pet.target = pick_target(pet, drone, player.force, stats)
  end
  local target = pet.target
  if not target then return end
  if math.abs(turn_between(pet.facing, orientation_toward(drone, target))) > AIM_TOLERANCE then return end
  if tick < pet.next_shot_tick or not is_in_attack_range(drone, target, stats) then return end
  if not try_spend_energy(pet, energy_cost(pet, weapon.shot_energy)) then return end

  if weapon.kind == WEAPON_KIND.LASER then
    fire_laser(drone, character, target, stats.damages)
  elseif weapon.kind == WEAPON_KIND.MISSILE then
    fire_missile(drone, character, target, stats.damages)
  else
    fire_gun(drone, character, target, stats.damages)
  end
  -- Speed modules shorten the cooldown on top of the force's shooting speed research.
  pet.next_shot_tick = next_ready_tick(pet.next_shot_tick, tick, stats.cooldown / (1 + module_effects(pet).speed))
end

-- Returns the item stack that places one `prototype` of the given quality if the inventory holds
-- `copies` of it, or nil.
local function find_placeable_item(inventory, prototype, quality, copies)
  for _, item in pairs(prototype.items_to_place_this or {}) do
    if inventory.get_item_count({name = item.name, quality = quality}) >= item.count * copies then
      return {name = item.name, quality = quality, count = item.count}
    end
  end
  return nil
end

-- Items lying where the entity now stands go to the player; whatever does not fit is dropped nearby.
local function return_collided_items(character, inventory, items)
  for _, item in pairs(items) do
    local inserted = inventory.insert(item)
    if inserted < item.count then
      character.surface.spill_item_stack{
        position = character.position,
        stack = {name = item.name, quality = item.quality, count = item.count - inserted},
      }
    end
  end
end

-- Entity and tile ghosts. revive returns nil instead of the collided items when it fails; a
-- revived tile returns no entity, so the items are what tells success apart.
local function try_build(character, inventory, ghost)
  local item = find_placeable_item(inventory, ghost.ghost_prototype, ghost.quality.name, 1)
  if not item then return false end
  local collided_items = ghost.revive{raise_revive = true}
  if not collided_items then return false end
  inventory.remove(item)
  return_collided_items(character, inventory, collided_items)
  return true
end

-- Mined as if by the player: products and container contents go to the character, and nothing
-- happens when they would not fit. Cliffs use up one cliff explosive from the inventory; marked
-- tiles are mined back to their item.
-- The cliff explosive the player carries for this cliff, or nil.
local function carried_cliff_explosive(inventory, cliff)
  local explosive = cliff.prototype.cliff_explosive_prototype
  if explosive and inventory.get_item_count(explosive) > 0 then return explosive end
  return nil
end

local function try_deconstruct(character, inventory, entity)
  if entity.type == CLIFF_TYPE then
    local explosive = carried_cliff_explosive(inventory, entity)
    if not explosive then return false end
    inventory.remove({name = explosive, count = 1})
    return entity.destroy{do_cliff_correction = true, raise_destroy = true}
  end
  if entity.type == TILE_PROXY_TYPE then
    return character.mine_tile(entity.surface.get_tile(entity.position))
  end
  return character.mine_entity(entity, false)
end

-- The item the player carries to upgrade the entity, and how many entities it covers.
-- Underground belts upgrade both ends at once, so both items are needed up front.
local function carried_upgrade_item(inventory, entity)
  local target, quality = entity.get_upgrade_target()
  if not target then return nil end
  local neighbour = entity.type == UNDERGROUND_BELT_TYPE and entity.underground_belt_neighbour
  local copies = (neighbour and neighbour.to_be_upgraded()) and 2 or 1
  return find_placeable_item(inventory, target, quality.name, copies), copies
end

local function try_upgrade(character, inventory, entity)
  local item, copies = carried_upgrade_item(inventory, entity)
  if not item then return false end

  -- The replaced entity's item comes back through the buffer; without room it would be lost.
  local old_item = (entity.prototype.items_to_place_this or {})[1]
  if old_item then
    local returned = {name = old_item.name, quality = entity.quality.name}
    if inventory.get_insertable_count(returned) < old_item.count * copies then return false end
  end

  local upgraded, other_end = entity.apply_upgrade(nil, inventory)
  if not upgraded then return false end
  inventory.remove({name = item.name, quality = item.quality, count = item.count * (other_end and 2 or 1)})
  return true
end

-- Whether the player carries what the job needs. Checked before the drone turns to a job, so it
-- does not keep turning toward jobs it would have to skip. A job can still fail after this
-- (blocked spot, full inventory) and is then skipped.
local HAS_ITEMS_BY_TASK = {
  [TASK.BUILD] = function(inventory, ghost)
    return find_placeable_item(inventory, ghost.ghost_prototype, ghost.quality.name, 1) ~= nil
  end,
  [TASK.DECONSTRUCT] = function(inventory, entity)
    return entity.type ~= CLIFF_TYPE or carried_cliff_explosive(inventory, entity) ~= nil
  end,
  [TASK.UPGRADE] = function(inventory, entity)
    return carried_upgrade_item(inventory, entity) ~= nil
  end,
}

local PERFORM_BY_TASK = {
  [TASK.BUILD] = try_build,
  [TASK.DECONSTRUCT] = try_deconstruct,
  [TASK.UPGRADE] = try_upgrade,
}

-- Ghosts, deconstruction marks and upgrade marks in range, nearest first. Jobs a construction
-- robot already claimed are left to the robot.
local function find_tasks(character, force)
  local surface, center = character.surface, character.position
  local tasks = {}
  local function add_tasks(kind, entities, is_wanted)
    for _, entity in pairs(entities) do
      if is_wanted(entity) then
        local distance_sq = (entity.position.x - center.x) ^ 2 + (entity.position.y - center.y) ^ 2
        tasks[#tasks + 1] = {kind = kind, entity = entity, distance_sq = distance_sq}
      end
    end
  end

  add_tasks(TASK.BUILD,
    surface.find_entities_filtered{type = {"entity-ghost", "tile-ghost"}, position = center, radius = BUILD_RANGE,
      force = force},
    function(entity) return entity.is_registered_for_construction() end)
  -- No force filter: trees and rocks are neutral but are marked by the player's force.
  add_tasks(TASK.DECONSTRUCT,
    surface.find_entities_filtered{to_be_deconstructed = true, position = center, radius = BUILD_RANGE},
    function(entity) return entity.is_registered_for_deconstruction(force) end)
  add_tasks(TASK.UPGRADE,
    surface.find_entities_filtered{to_be_upgraded = true, position = center, radius = BUILD_RANGE, force = force},
    function(entity) return entity.is_registered_for_upgrade() end)

  table.sort(tasks, function(a, b) return a.distance_sq < b.distance_sq end)
  return tasks
end

-- Aimed at the job's position, not the entity: deconstructed or revived entities are gone.
-- duration (ticks) defaults to BUILD_BEAM_DURATION_TICKS.
local function fire_task_beam(drone, position, beam_name, duration)
  drone.surface.create_entity{
    name = beam_name,
    position = drone.position,
    source = drone,
    source_offset = hand_offset(drone, HAND.LEFT),
    target_position = position,
    duration = duration or BUILD_BEAM_DURATION_TICKS,
  }
end

local function play_task_sound(surface, position, kind, prototype)
  local prefix = TASK_SOUND_PREFIX[kind]
  if not prefix then return end
  local size = math.max(prototype.tile_width, prototype.tile_height)
  local suffix = size <= SMALL_SOUND_MAX_TILES and "small" or size <= MEDIUM_SOUND_MAX_TILES and "medium" or "large"
  surface.play_sound{path = prefix .. suffix, position = position}
end

-- Entity names tell apart jobs on one spot (a ghost over a tree marked for removal).
local function job_key(task)
  local position = task.entity.position
  return task.kind .. "/" .. task.entity.name .. "@" .. position.x .. "," .. position.y
end

-- Keeps working on the job already being aimed at while it is still wanted and its items are
-- carried; otherwise takes the nearest such job not skipped. Once every job in range was skipped,
-- all get another try next pass.
local function pick_job(pet, tasks, inventory)
  local first_unskipped
  for _, task in ipairs(tasks) do
    if HAS_ITEMS_BY_TASK[task.kind](inventory, task.entity) then
      local key = job_key(task)
      if key == pet.job_key then return task, key end
      if not (first_unskipped or pet.skipped_jobs[key]) then first_unskipped = {task, key} end
    end
  end
  if first_unskipped then return first_unskipped[1], first_unskipped[2] end
  pet.skipped_jobs = {}
  return nil
end

local function is_facing(pet, drone, position)
  local dx, dy = position.x - drone.position.x, position.y - drone.position.y
  if dx * dx + dy * dy < AIM_ANY_DIRECTION_DISTANCE * AIM_ANY_DIRECTION_DISTANCE then return true end
  return math.abs(turn_between(pet.facing, orientation_of(dx, dy))) <= AIM_TOLERANCE
end

local function clear_job(pet)
  pet.job_key = nil
  pet.job_position = nil
end

-- Like attacking: turns to the nearest job and works on it once facing it. Jobs that are blocked
-- or lack items or inventory room are skipped so the rest still get done; the fuel is only kept
-- for a finished job. Fighting comes first: the drone faces its target, so jobs wait.
local function try_auto_build(player, pet, tick)
  if tick < pet.next_build_tick then return end
  local drone = pet.entity
  local character = player.character
  local inventory = character and character.get_main_inventory()
  if not (has_upgrade(pet, UPGRADE.BUILD) and is_switched_on(pet, SWITCH.BUILD) and is_powered(pet)
    and drone and drone.valid and inventory) then
    clear_job(pet)
    return
  end

  local task, key = pick_job(pet, find_tasks(character, player.force), inventory)
  if not task then
    clear_job(pet)
    pet.next_build_tick = tick + BUILD_IDLE_INTERVAL_TICKS
    return
  end
  local entity = task.entity
  local position = entity.position
  pet.job_key, pet.job_position = key, position
  if not is_facing(pet, drone, position) then return end

  local job_cost = energy_cost(pet, BUILD_JOB_ENERGY)
  if not try_spend_energy(pet, job_cost) then return end
  local prototype = entity.prototype
  -- The drone keeps facing this spot until it turns to the next job, instead of swinging back.
  pet.job_key = nil
  if not PERFORM_BY_TASK[task.kind](character, inventory, entity) then
    pet.fuel_energy = pet.fuel_energy + job_cost
    pet.skipped_jobs[key] = true
    return
  end
  fire_task_beam(drone, position, TASK_BEAMS[task.kind])
  start_addon_effect(pet, tick, ADDON_FX.ACTION)
  play_task_sound(drone.surface, position, task.kind, prototype)
  -- Speed modules shorten the pause between jobs.
  pet.next_build_tick = next_ready_tick(pet.next_build_tick, tick, BUILD_INTERVAL_TICKS / (1 + module_effects(pet).speed))
end

-- Turns the body at a limited speed toward the target while fighting, otherwise toward the
-- current job or the direction of travel. Speed modules turn it faster too, so aiming does not
-- hold back the quicker attacks and jobs.
local function show_facing(drone, facing)
  local variation = variation_of(facing)
  if drone.graphics_variation ~= variation then
    drone.graphics_variation = variation
  end
end

local function turn_drone(pet)
  local drone = pet.entity
  if not (drone and drone.valid) then return end
  -- A reaction spin overrides turning: a full turn at an even pace.
  if (pet.spin_ticks_left or 0) > 0 then
    pet.spin_ticks_left = pet.spin_ticks_left - 1
    pet.facing = (pet.facing + 1 / RESOURCE_REACTION.SPIN_TICKS) % 1
    show_facing(drone, pet.facing)
    return
  end
  local wanted = pet.heading
  if pet.target and pet.target.valid then
    wanted = orientation_toward(drone, pet.target)
  elseif pet.job_position then
    wanted = orientation_toward(drone, {position = pet.job_position})
  elseif pet.repair_target and pet.repair_target.valid then
    wanted = orientation_toward(drone, pet.repair_target)
  end
  local turn = turn_between(pet.facing, wanted)
  local max_turn = TURN_SPEED * (1 + module_effects(pet).speed)
  pet.facing = (pet.facing + math.max(-max_turn, math.min(max_turn, turn))) % 1

  show_facing(drone, pet.facing)
end

local function warn(player, message)
  player.create_local_flying_text{text = message, create_at_cursor = true}
  player.play_sound{path = WARNING_SOUND}
end

-- The drone does the work, so it needs the add-on and the fuel for every tile.
local function try_pay_resource_work(player, tile_count)
  local pet = storage.pets[player.index]
  if not (pet and has_upgrade(pet, UPGRADE.RESOURCES)) then return false end
  if not pet.switches[SWITCH.DRONE] then
    warn(player, {"gizmo-message.drone-off"})
    return false
  end
  if try_spend_energy(pet, energy_cost(pet, RESOURCE_TILE_ENERGY * tile_count)) then return true end
  warn(player, {"gizmo-message.resource-no-fuel"})
  return false
end

-- Puts a tool in the player's hand and closes the window to free the view.
local function give_resource_tool(player, pet, tool)
  if not has_upgrade(pet, UPGRADE.RESOURCES) then return end
  if not resource_tools.give_tool(player, tool) then return end
  local window = player.gui.screen[UI.WINDOW]
  if window then window.destroy() end
end

local function react_to_resource_work(player, tool, position)
  local pet = storage.pets[player.index]
  local drone = pet and pet.entity
  if not (drone and drone.valid) then return end
  local reaction = RESOURCE_REACTION[tool]
  local beam = script.active_mods["space-age"] and RESOURCE_REACTION.BEAM or reaction.fallback_beam
  pet.spin_ticks_left = RESOURCE_REACTION.SPIN_TICKS
  fire_task_beam(drone, position, beam, RESOURCE_REACTION.BEAM_TICKS)
  start_addon_effect(pet, game.tick, ADDON_FX.ACTION)
  drone.surface.play_sound{path = reaction.sound, position = drone.position}
end

resource_tools.setup{warn = warn, try_pay = try_pay_resource_work, on_done = react_to_resource_work}
repair_arm.setup{
  has_upgrade = has_upgrade,
  is_switched_on = is_switched_on,
  is_powered = is_powered,
  is_facing = is_facing,
  try_spend_energy = try_spend_energy,
  energy_cost = energy_cost,
  module_effects = module_effects,
  fire_beam = fire_task_beam,
  on_action = function(pet, tick) start_addon_effect(pet, tick, ADDON_FX.ACTION) end,
}
scanner.setup{
  has_upgrade = has_upgrade,
  is_switched_on = is_switched_on,
  is_powered = is_powered,
  try_spend_energy = try_spend_energy,
  energy_cost = energy_cost,
}

-- The owner's main inventory, taken from their character: in remote (map) view the player has
-- no main inventory of their own, but the window still shows and pays from the character's.
local function owner_inventory(player)
  local character = player.character
  return character and character.get_main_inventory()
end

local function inventory_for_slot(player, pet, kind)
  if kind == SLOT.FUEL then return pet.fuel_inventory end
  if kind == SLOT.MODULE then return pet.module_inventory end
  return owner_inventory(player)
end

local function empty_slot_tooltip(kind)
  local accepts = ACCEPTS_BY_SLOT[kind]
  if not accepts then return "" end
  local tooltip = EMPTY_SLOT_TOOLTIP_BY_SLOT[kind]
  if tooltip then return tooltip end
  local icons = {}
  for name, item in pairs(prototypes.item) do
    if not item.hidden and accepts(item) then icons[#icons + 1] = "[item=" .. name .. "]" end
  end
  tooltip = {"", {"gizmo-gui." .. kind}, "\n", table.concat(icons, " ")}
  EMPTY_SLOT_TOOLTIP_BY_SLOT[kind] = tooltip
  return tooltip
end

-- An empty locked slot is greyed out (the game has no lock icon); one still holding items stays
-- clickable so they can be taken out.
local function show_stack(button, stack, kind, is_unlocked)
  button.enabled = is_unlocked or stack.valid_for_read
  if not stack.valid_for_read then
    button.sprite = EMPTY_SLOT_SPRITE_BY_SLOT[kind] or ""
    button.tooltip = is_unlocked and empty_slot_tooltip(kind) or {"gizmo-gui.locked-slot"}
    button.number = nil
    button.quality = nil
    button.elem_tooltip = nil
    return
  end
  button.sprite = "item/" .. stack.name
  button.tooltip = ""
  button.number = stack.count
  button.quality = stack.quality.name
  button.elem_tooltip = {type = "item-with-quality", name = stack.name, quality = stack.quality.name}
end

-- Rebuilds the buttons only when the inventory size changed (e.g. inventory research).
-- pet is given for drone slots, which can be locked.
-- What the window's slots and retrofit rows showed last, so a refresh rewrites only what changed.
-- Kept with the pet (saved like the window itself) and started afresh with every new window.
local function new_window_cache()
  return {upgrades = {}, [SLOT.FUEL] = {}, [SLOT.MODULE] = {}, [SLOT.PLAYER] = {}}
end

-- Shown is what each button showed last (see new_window_cache): only changed slots are rewritten.
local function sync_slots(slot_table, inventory, kind, shown, pet)
  if #slot_table.children ~= #inventory then
    for index in pairs(shown) do shown[index] = nil end
    slot_table.clear()
    for index = 1, #inventory do
      slot_table.add{
        type = "sprite-button",
        style = "inventory_slot",
        tags = {[TAG.SLOT] = kind, [TAG.SLOT_INDEX] = index},
      }
    end
  end
  for index, button in pairs(slot_table.children) do
    local stack = inventory[index]
    local is_unlocked = not pet or is_slot_unlocked(pet, kind, index)
    local signature = tostring(is_unlocked)
    if stack.valid_for_read then
      signature = signature .. "|" .. stack.name .. "|" .. stack.quality.name .. "|" .. stack.count
    end
    if shown[index] ~= signature then
      shown[index] = signature
      show_stack(button, stack, kind, is_unlocked)
    end
  end
end

local function upgrade_by_id(id)
  for _, upgrade in ipairs(UPGRADES) do
    if upgrade.id == id then return upgrade end
  end
  return nil
end

local function next_stage(upgrade)
  for _, other in ipairs(UPGRADES) do
    if other.requires == upgrade.id then return other end
  end
  return nil
end

-- What a row shows: the first stage not installed yet, or the last one once all are.
local function current_stage(pet, first_stage)
  local stage = first_stage
  while has_upgrade(pet, stage.id) do
    local following = next_stage(stage)
    if not following then return stage end
    stage = following
  end
  return stage
end

local function row_element_name(first_stage, part)
  return "gizmo-upgrade-" .. part .. "-" .. first_stage.id
end

-- One row per upgrade chain: what the current stage costs, what it does, and its install button.
-- update_upgrades fills them in.
local function add_upgrades(parent)
  local upgrade_table = parent.add{type = "table", name = UI.UPGRADE_TABLE, column_count = 3}
  upgrade_table.style.vertical_align = "center"
  upgrade_table.style.vertical_spacing = LAYOUT.UPGRADE_ROW_SPACING
  for _, upgrade in ipairs(UPGRADES) do
    if not upgrade.requires then
      upgrade_table.add{type = "sprite-button", name = row_element_name(upgrade, "cost"), style = "slot_button"}
      local text = upgrade_table.add{type = "flow", name = row_element_name(upgrade, "name"), direction = "vertical"}
      text.style.width = UPGRADE_TEXT.WIDTH
      text.style.vertical_spacing = LAYOUT.UPGRADE_TEXT_SPACING
      text.add{type = "label", name = "title", style = "caption_label"}
      local description = text.add{type = "label", name = "description"}
      description.style.single_line = false
      description.style.font_color = UPGRADE_TEXT.DESCRIPTION_COLOR
      upgrade_table.add{type = "button", name = row_element_name(upgrade, "install")}
    end
  end
end

-- Installing a stage turns its row into the next stage; the last one shows as installed.
-- Fills in one row, unless it already shows this stage, install state and owned count.
local function show_upgrade_row(upgrade_table, upgrade, pet, player_inventory, shown)
  local stage = current_stage(pet, upgrade)
  local is_installed = has_upgrade(pet, stage.id)
  local owned = player_inventory.get_item_count(stage.item)
  local signature = stage.id .. "|" .. tostring(is_installed) .. "|" .. owned
  if shown[upgrade.id] == signature then return end
  shown[upgrade.id] = signature
  -- Installed rows grey their cost and drop its count; a cost the player cannot pay is red.
  local cost = upgrade_table[row_element_name(upgrade, "cost")]
  cost.sprite = "item/" .. stage.item
  cost.number = not is_installed and stage.count or nil
  cost.enabled = not is_installed
  cost.style = (is_installed or owned >= stage.count) and "slot_button" or "red_slot_button"
  cost.elem_tooltip = {type = "item", name = stage.item}
  local text = upgrade_table[row_element_name(upgrade, "name")]
  text.title.caption = {"gizmo-upgrade." .. stage.id}
  text.description.caption = {"gizmo-upgrade." .. stage.id .. "-description"}
  local button = upgrade_table[row_element_name(upgrade, "install")]
  button.caption = is_installed and {"gizmo-gui.installed"} or {"gizmo-gui.install"}
  button.enabled = not is_installed
  button.tooltip = not is_installed and {"gizmo-gui.install-cost", owned, stage.count} or ""
  button.tags = {[TAG.UPGRADE] = stage.id}
end

local function update_upgrades(upgrade_table, pet, player_inventory, shown)
  for _, upgrade in ipairs(UPGRADES) do
    if not upgrade.requires then show_upgrade_row(upgrade_table, upgrade, pet, player_inventory, shown) end
  end
end

local function switch_element_name(switch)
  return "gizmo-switch-" .. switch
end

-- An on/off switch like the constant combinator's, for one of SWITCHES.
local function add_switch(parent, switch)
  parent.add{
    type = "switch",
    name = switch_element_name(switch),
    left_label_caption = {"gui-constant.off"},
    right_label_caption = {"gui-constant.on"},
    tags = {[TAG.SWITCH] = switch},
  }
end

-- A bordered group of related controls with a caption and, for a feature that can be switched off,
-- its switch at the right end of the caption row.
-- Returns the section's content flow, which holds the caption row and the controls added after it;
-- section_content finds it again.
local function add_section(parent, name, caption, switch)
  local frame = parent.add{type = "frame", name = UI.SECTION .. name, style = "bordered_frame", direction = "vertical"}
  frame.style.horizontally_stretchable = true
  frame.style.padding = LAYOUT.SECTION_PADDING
  local section = frame.add{type = "flow", name = "content", direction = "vertical"}
  section.style.vertical_spacing = LAYOUT.SECTION_ROW_SPACING
  section.style.horizontally_stretchable = true
  local header = section.add{type = "flow", name = "header", direction = "horizontal"}
  header.style.vertical_align = "center"
  header.style.horizontally_stretchable = true
  header.add{type = "label", caption = caption, style = "caption_label"}
  if switch then
    header.add{type = "empty-widget"}.style.horizontally_stretchable = true
    add_switch(header, switch)
  end
  return section
end

local function section_content(drone_panel, name)
  return drone_panel[UI.SECTION .. name].content
end

-- The main switch sits in the status row, attack in the combat section's caption row, the support
-- switches in their own rows of the support section.
local function find_switch(drone_panel, switch)
  local name = switch_element_name(switch)
  if switch == SWITCH.DRONE then return drone_panel[UI.STATUS_FLOW][name] end
  for _, support_switch in ipairs(SUPPORT_SWITCHES) do
    if switch == support_switch then return section_content(drone_panel, UI.SUPPORT)[switch][name] end
  end
  return section_content(drone_panel, switch).header[name]
end

-- How long the drone can idle on its fuel (fuel being burned plus the fuel slots), in seconds.
local function idle_fuel_seconds(pet)
  local energy = pet.fuel_energy
  for index = 1, #pet.fuel_inventory do
    local stack = pet.fuel_inventory[index]
    if stack.valid_for_read then energy = energy + stack.prototype.fuel_value * stack.count end
  end
  return math.floor(energy / (energy_cost(pet, ENERGY_PER_TICK) * TICKS_PER_SECOND))
end

-- Vanilla entity status: grey when switched off, red without fuel, green otherwise.
local function status_of(pet)
  if not pet.switches[SWITCH.DRONE] then return "utility/status_inactive", {"gizmo-gui.status-off"} end
  if not is_powered(pet) then return "utility/status_not_working", {"gizmo-gui.status-no-fuel"} end
  return "utility/status_working", {"gizmo-gui.status-working"}
end

-- Redraws everything that changes while the window is open. Closes it when the player has no
-- inventory to show (character died or left).
local function update_window(player, pet)
  local window = player.gui.screen[UI.WINDOW]
  if not window then return end
  local player_inventory = owner_inventory(player)
  if not player_inventory then
    window.destroy()
    return
  end

  local drone_panel = window[UI.BODY][UI.DRONE_PANEL]
  pet.window_shown = pet.window_shown or new_window_cache()
  local shown = pet.window_shown
  local status_sprite, status_caption = status_of(pet)
  local status_flow = drone_panel[UI.STATUS_FLOW]
  status_flow[UI.STATUS_IMAGE].sprite = status_sprite
  status_flow[UI.STATUS_LABEL].caption = status_caption
  -- The drone is recreated on respawn and planet changes, so the preview is re-pointed each time.
  if pet.entity and pet.entity.valid then
    drone_panel[UI.PREVIEW_FRAME][UI.PREVIEW].entity = pet.entity
  end

  -- Each slot row and its slot table are named after the slot kind.
  local supply = section_content(drone_panel, UI.SUPPLY_ROW)
  local burning = pet.burning_fuel_value
  local fuel_bar = supply[SLOT.FUEL][UI.FUEL_BAR]
  if has_upgrade(pet, UPGRADE.REACTOR) then
    fuel_bar.value = 1
    fuel_bar.tooltip = {"gizmo-gui.fuel-unlimited"}
  else
    fuel_bar.value = burning > 0 and math.min(1, pet.fuel_energy / burning) or 0
    local idle_seconds = idle_fuel_seconds(pet)
    fuel_bar.tooltip = {"gizmo-gui.fuel-remaining", math.floor(idle_seconds / 60), idle_seconds % 60}
  end
  sync_slots(supply[SLOT.FUEL][SLOT.FUEL], pet.fuel_inventory, SLOT.FUEL, shown[SLOT.FUEL], pet)
  sync_slots(supply[SLOT.MODULE][SLOT.MODULE], pet.module_inventory, SLOT.MODULE, shown[SLOT.MODULE], pet)

  local attack = section_content(drone_panel, SWITCH.ATTACK)
  local support = section_content(drone_panel, UI.SUPPORT)

  -- Every control is always shown; one whose retrofit is not installed yet is greyed out, and so
  -- are the attack and build switches and the resource tools while the whole drone is off.
  local is_on = pet.switches[SWITCH.DRONE]
  local has_weapon = current_weapon(pet) ~= nil
  local is_installed = {
    [SWITCH.DRONE] = true,
    [SWITCH.ATTACK] = has_weapon,
    [SWITCH.BUILD] = has_upgrade(pet, UPGRADE.BUILD),
    [repair_arm.SWITCH] = has_upgrade(pet, repair_arm.UPGRADE),
    [SWITCH.LIGHT] = has_upgrade(pet, UPGRADE.LIGHT),
    [scanner.SWITCH] = has_upgrade(pet, scanner.UPGRADE),
  }
  for _, switch in ipairs(SWITCHES) do
    local element = find_switch(drone_panel, switch)
    element.switch_state = pet.switches[switch] and SWITCH_STATE.ON or SWITCH_STATE.OFF
    element.enabled = is_installed[switch] and (switch == SWITCH.DRONE or is_on)
  end
  for _, button in pairs(attack[UI.PRIORITY_TABLE].children) do
    button.enabled = has_weapon
  end
  attack[UI.IGNORE_UNLISTED].enabled = has_weapon
  local resources = support[UI.RESOURCE_BUTTONS]
  local can_use_resource_tools = has_upgrade(pet, UPGRADE.RESOURCES) and is_on
  resources[resource_tools.MOVE_TOOL].enabled = can_use_resource_tools
  resources[resource_tools.DELETE_TOOL].enabled = can_use_resource_tools
  update_upgrades(window[UI.BODY][UI.UPGRADE_PANEL][UI.UPGRADE_TABLE], pet, player_inventory, shown.upgrades)

  local inventory_scroll = window[UI.BODY][UI.INVENTORY_PANEL][UI.INVENTORY_SCROLL]
  sync_slots(inventory_scroll[SLOT.PLAYER], player_inventory, SLOT.PLAYER, shown[SLOT.PLAYER])
end

local function add_slot_table(parent, kind, column_count)
  parent.add{type = "table", name = kind, column_count = column_count, style = "slot_table"}
end

-- A row of slots, the row and its slot table both named after the slot kind. The empty-slot icons
-- and tooltips tell the rows apart, so they need no caption. Returns the row.
local function add_supply_row(parent, kind, slot_count)
  local row = parent.add{type = "flow", name = kind, direction = "horizontal"}
  row.style.vertical_align = "center"
  add_slot_table(row, kind, slot_count)
  return row
end

-- Laid out like the character window, in three panels: the player's inventory on the left (so items
-- move without closing the window), the drone in the middle, its retrofits on the right.
local function open_window(player, pet)
  local old_window = player.gui.screen[UI.WINDOW]
  if old_window then old_window.destroy() end

  local window = player.gui.screen.add{type = "frame", name = UI.WINDOW, direction = "vertical"}
  window.auto_center = true

  local titlebar = window.add{type = "flow", direction = "horizontal"}
  titlebar.drag_target = window
  titlebar.add{type = "label", caption = {"gizmo-gui.title"}, style = "frame_title", ignored_by_interaction = true}
  local drag_handle = titlebar.add{type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true}
  drag_handle.style.horizontally_stretchable = true
  drag_handle.style.height = 24
  titlebar.add{type = "sprite-button", name = UI.CLOSE_BUTTON, sprite = "utility/close", style = "frame_action_button"}

  local body = window.add{type = "flow", name = UI.BODY, direction = "horizontal"}

  local inventory_panel = body.add{type = "frame", name = UI.INVENTORY_PANEL,
    style = "inside_shallow_frame_with_padding", direction = "vertical"}
  -- The side panels reach down to the bottom of the (taller) drone panel.
  inventory_panel.style.vertically_stretchable = true
  inventory_panel.style.top_padding = LAYOUT.PANEL_TOP_PADDING
  inventory_panel.add{type = "label", caption = {"gui.character"}, style = "caption_label"}
  local inventory_scroll = inventory_panel.add{type = "scroll-pane", name = UI.INVENTORY_SCROLL,
    style = "deep_slots_scroll_pane"}
  inventory_scroll.style.maximal_height = PLAYER_INVENTORY_MAX_HEIGHT
  add_slot_table(inventory_scroll, SLOT.PLAYER, PLAYER_INVENTORY_COLUMNS)

  -- Middle: the drone itself, like an entity window: the main switch and status, the preview, then
  -- one bordered section per group of related controls, each feature with its own switch.
  local drone_panel = body.add{type = "frame", name = UI.DRONE_PANEL, style = "entity_frame", direction = "vertical"}
  local status_flow = drone_panel.add{type = "flow", name = UI.STATUS_FLOW, direction = "horizontal"}
  status_flow.style.vertical_align = "center"
  status_flow.style.horizontally_stretchable = true
  status_flow.add{type = "sprite", name = UI.STATUS_IMAGE, style = "status_image"}
  status_flow.add{type = "label", name = UI.STATUS_LABEL}
  status_flow.add{type = "empty-widget"}.style.horizontally_stretchable = true
  add_switch(status_flow, SWITCH.DRONE)

  local preview_frame = drone_panel.add{type = "frame", name = UI.PREVIEW_FRAME, style = "deep_frame_in_shallow_frame"}
  -- At least entity-window wide, and as wide as the widest section so the edges line up.
  preview_frame.style.minimal_width = ENTITY_PANEL_WIDTH
  preview_frame.style.horizontally_stretchable = true
  preview_frame.add{type = "entity-preview", name = UI.PREVIEW, style = "wide_entity_button"}

  -- Fuel with the burning bar beside it, as on a car, and the modules.
  local supply = add_section(drone_panel, UI.SUPPLY_ROW, {"gizmo-gui.supply"})
  local fuel_row = add_supply_row(supply, SLOT.FUEL, FUEL_SLOT_COUNT)
  fuel_row.style.horizontally_stretchable = true
  local fuel_bar = fuel_row.add{type = "progressbar", name = UI.FUEL_BAR, style = "burning_progressbar"}
  fuel_bar.style.horizontally_stretchable = true
  add_supply_row(supply, SLOT.MODULE, MODULE_SLOT_COUNT)

  -- Combat: what the weapon shoots first.
  local attack = add_section(drone_panel, SWITCH.ATTACK, {"gizmo-gui.combat"}, SWITCH.ATTACK)
  attack.add{type = "label", caption = {"gui-turret.priority-list"}, tooltip = {"gui-turret.priority-list-description"}}
  local priority_table = attack.add{type = "table", name = UI.PRIORITY_TABLE, column_count = PRIORITY_SLOT_COUNT,
    style = "slot_table"}
  for index = 1, PRIORITY_SLOT_COUNT do
    priority_table.add{
      type = "choose-elem-button",
      elem_type = "entity",
      entity = pet.priority_targets[index],
      elem_filters = PRIORITY_TARGET_FILTERS,
      style = "slot_button",
      tags = {[TAG.PRIORITY] = index},
    }
  end
  attack.add{
    type = "checkbox",
    name = UI.IGNORE_UNLISTED,
    caption = {"gui-turret.priority-ignore-unlisted"},
    tooltip = {"gui-turret.priority-ignore-unlisted-description"},
    state = pet.ignore_unlisted,
    tags = {[TAG.IGNORE_UNLISTED] = true},
  }

  -- Support: auto construction and the light with their switches, and the resource tools.
  local support = add_section(drone_panel, UI.SUPPORT, {"gizmo-gui.support"})
  for _, switch in ipairs(SUPPORT_SWITCHES) do
    local row = support.add{type = "flow", name = switch, direction = "horizontal"}
    row.style.vertical_align = "center"
    row.style.horizontally_stretchable = true
    row.add{type = "label", caption = {"gizmo-gui.switch-" .. switch}}
    row.add{type = "empty-widget"}.style.horizontally_stretchable = true
    add_switch(row, switch)
  end
  local resources = support.add{type = "flow", name = UI.RESOURCE_BUTTONS, direction = "horizontal"}
  resources.style.vertical_align = "center"
  resources.style.horizontally_stretchable = true
  resources.add{type = "label", caption = {"gizmo-upgrade.resources"}}
  resources.add{type = "empty-widget"}.style.horizontally_stretchable = true
  for _, button in ipairs(RESOURCE_TOOL_BUTTONS) do
    resources.add{type = "sprite-button", name = button.tool, sprite = button.sprite, style = button.style,
      tooltip = button.tooltip, tags = {[TAG.RESOURCE_TOOL] = button.tool}}
  end

  -- Right: the retrofits, in their own panel like the character window's crafting side.
  local upgrade_panel = body.add{type = "frame", name = UI.UPGRADE_PANEL,
    style = "inside_shallow_frame_with_padding", direction = "vertical"}
  upgrade_panel.style.vertically_stretchable = true
  upgrade_panel.style.top_padding = LAYOUT.PANEL_TOP_PADDING
  local upgrade_title = upgrade_panel.add{type = "label", caption = {"gizmo-gui.addons"}, style = "caption_label"}
  upgrade_title.style.bottom_margin = LAYOUT.UPGRADE_TITLE_SPACING
  add_upgrades(upgrade_panel)

  pet.window_shown = new_window_cache()
  update_window(player, pet)
  -- update_window closes the window when there is no inventory to show.
  if not window.valid then return end
  -- Registering as the opened GUI lets E / Esc close it like any game window.
  player.opened = window
end

-- Only the owner can open their own drone's window.
script.on_event(OPEN_INPUT, function(event)
  local player = game.get_player(event.player_index)
  local pet = storage.pets[event.player_index]
  local selected = player.selected
  if not (pet and selected and selected == pet.entity) then return end
  open_window(player, pet)
  player.play_sound{path = DRONE_SOUND.OPEN}
end)

-- Plain click: put the hand's items into the slot, merge them, take the slot into the hand, or swap.
-- Module slots hold one module each, like a machine's; a script inventory would stack them.
-- With a whole stack in hand, the module already in the slot goes back to the inventory.
local function place_module_from_cursor(player, slot)
  local cursor = player.cursor_stack
  if slot.valid_for_read then
    if slot.name == cursor.name and slot.quality.name == cursor.quality.name then return end
    if cursor.count == 1 then
      slot.swap_stack(cursor)
      return
    end
    local player_inventory = owner_inventory(player)
    if not (player_inventory and player_inventory.insert(slot) > 0) then return end
    slot.clear()
  end
  slot.transfer_stack(cursor, 1)
end

local function insert_modules(stack, module_inventory, slot_count)
  for index = 1, slot_count do
    if not stack.valid_for_read then return end
    local slot = module_inventory[index]
    if not slot.valid_for_read then
      slot.transfer_stack(stack, 1)
    end
  end
end

local function exchange_with_cursor(player, pet, kind, index, slot)
  local cursor = player.cursor_stack
  if not cursor then return end
  if cursor.valid_for_read and not is_slot_unlocked(pet, kind, index) then
    warn(player, {"gizmo-message.locked-slot"})
    return
  end
  local accepts = ACCEPTS_BY_SLOT[kind]
  if cursor.valid_for_read and accepts and not accepts(cursor.prototype) then
    warn(player, REJECT_MESSAGE_BY_SLOT[kind])
    return
  end
  if kind == SLOT.MODULE and cursor.valid_for_read then
    place_module_from_cursor(player, slot)
    return
  end
  local is_same_item = cursor.valid_for_read and slot.valid_for_read
    and cursor.name == slot.name and cursor.quality.name == slot.quality.name
  if is_same_item then
    slot.transfer_stack(cursor)
    return
  end
  slot.swap_stack(cursor)
end

local function move_stack(stack, target_inventory)
  local inserted = target_inventory.insert(stack)
  if inserted == 0 then return end
  if inserted >= stack.count then
    stack.clear()
  else
    stack.count = stack.count - inserted
  end
end

-- Shift-click: drone slots empty into the player's inventory; player items go to the drone slot
-- that takes them.
local function quick_move(player, pet, kind, slot)
  if not slot.valid_for_read then return end
  if kind ~= SLOT.PLAYER then
    local player_inventory = owner_inventory(player)
    if player_inventory then move_stack(slot, player_inventory) end
    return
  end
  if is_fuel(slot.prototype) then
    move_stack(slot, pet.fuel_inventory)
  elseif is_drone_module(slot.prototype) then
    insert_modules(slot, pet.module_inventory, unlocked_module_slots(pet))
  end
end

-- Pays the upgrade's items from the player's main inventory and unlocks it for good.
local function try_buy_upgrade(player, pet, upgrade)
  if has_upgrade(pet, upgrade.id) then return end
  if upgrade.requires and not has_upgrade(pet, upgrade.requires) then return end
  local inventory = owner_inventory(player)
  if not (inventory and inventory.get_item_count(upgrade.item) >= upgrade.count) then
    warn(player, {"gizmo-message.missing-items", prototypes.item[upgrade.item].localised_name, upgrade.count})
    return
  end
  inventory.remove({name = upgrade.item, count = upgrade.count})
  pet.upgrades[upgrade.id] = true
  forget_module_effects(pet)
  start_addon_effect(pet, game.tick, ADDON_FX.INSTALL)
  local drone = pet.entity
  if drone and drone.valid then drone.surface.play_sound{path = DRONE_SOUND.INSTALL, position = drone.position} end
end

local function click_slot(player, element, is_shift)
  local pet = storage.pets[player.index]
  if not pet then return end
  local kind = element.tags[TAG.SLOT]
  local inventory = inventory_for_slot(player, pet, kind)
  if not inventory then return end
  local slot = inventory[element.tags[TAG.SLOT_INDEX]]
  if is_shift then
    quick_move(player, pet, kind, slot)
  else
    exchange_with_cursor(player, pet, kind, element.tags[TAG.SLOT_INDEX], slot)
  end
  forget_module_effects(pet)
  update_window(player, pet)
end

script.on_event(defines.events.on_gui_click, function(event)
  local element = event.element
  local player = game.get_player(event.player_index)
  if element.name == UI.CLOSE_BUTTON then
    player.gui.screen[UI.WINDOW].destroy()
    return
  end
  if element.tags[TAG.SLOT] then
    click_slot(player, element, event.shift)
    return
  end
  local pet = storage.pets[player.index]
  if element.tags[TAG.RESOURCE_TOOL] and pet then
    give_resource_tool(player, pet, element.tags[TAG.RESOURCE_TOOL])
    return
  end
  local upgrade = element.tags[TAG.UPGRADE] and upgrade_by_id(element.tags[TAG.UPGRADE])
  if upgrade and pet then
    try_buy_upgrade(player, pet, upgrade)
    update_window(player, pet)
  end
end)

-- Picking or clearing (right click) a priority slot. A changed list takes effect at the next
-- target check.
script.on_event(defines.events.on_gui_elem_changed, function(event)
  local element = event.element
  local index = element.tags[TAG.PRIORITY]
  local pet = storage.pets[event.player_index]
  if not (index and pet) then return end
  pet.priority_targets[index] = element.elem_value
end)

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local element = event.element
  local pet = storage.pets[event.player_index]
  if not (element.tags[TAG.IGNORE_UNLISTED] and pet) then return end
  pet.ignore_unlisted = element.state
end)

script.on_event(defines.events.on_gui_switch_state_changed, function(event)
  local element = event.element
  local switch = element.tags[TAG.SWITCH]
  local pet = storage.pets[event.player_index]
  if not (switch and pet) then return end
  pet.switches[switch] = element.switch_state == SWITCH_STATE.ON
  update_window(game.get_player(event.player_index), pet)
end)

script.on_event(defines.events.on_gui_closed, function(event)
  local element = event.element
  if not (element and element.valid and element.name == UI.WINDOW) then return end
  element.destroy()
end)

script.on_event(defines.events.on_player_main_inventory_changed, function(event)
  local pet = storage.pets[event.player_index]
  if not pet then return end
  update_window(game.get_player(event.player_index), pet)
end)

-- Spawning already copies the colour; this keeps a living drone in step with /color.
script.on_event(defines.events.on_player_color_changed, function(event)
  local pet = storage.pets[event.player_index]
  if not (pet and pet.entity and pet.entity.valid) then return end
  pet.entity.color = game.get_player(event.player_index).color
end)

script.on_event(defines.events.on_player_selected_area, resource_tools.on_selected_area)
script.on_event(defines.events.on_built_entity, resource_tools.on_built_entity, resource_tools.BUILT_ENTITY_FILTERS)
script.on_event(defines.events.on_player_cursor_stack_changed, resource_tools.on_cursor_stack_changed)

script.on_event(defines.events.on_tick, function(event)
  resource_tools.on_tick(event.tick)
  local is_refresh_tick = event.tick % WINDOW_REFRESH_TICKS == 0
  for _, player in pairs(game.connected_players) do
    if update_pet(player) then
      local pet = storage.pets[player.index]
      if pet.switches[SWITCH.DRONE] then burn_fuel(pet) end
      update_fuel_icon(player, pet)
      update_light(pet)
      update_addon_effect(pet, event.tick)
      try_attack(player, pet, event.tick)
      turn_drone(pet)
      try_auto_build(player, pet, event.tick)
      repair_arm.update(player, pet, event.tick)
      scanner.update(player, pet, event.tick)
    end
    if is_refresh_tick then
      update_window(player, storage.pets[player.index])
    end
  end
end)
