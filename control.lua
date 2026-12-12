local DRONE_NAME = "drong-drone"

local TWO_PI = 2 * math.pi
-- The drone's spot is this far from its owner, at the pet's fixed orbit_angle.
local ORBIT_RADIUS = 2.5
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

local FUEL_SLOT_COUNT = 3
local AMMO_SLOT_COUNT = 3
local FUEL_CATEGORY = "chemical"
local TICKS_PER_SECOND = 60
-- Drained all the time the drone is out: one coal (4 MJ) lasts about 2 minutes,
-- one solid fuel (12 MJ) about 7.
local POWER_WATTS = 30000
local ENERGY_PER_TICK = POWER_WATTS / TICKS_PER_SECOND

-- Fire rate, range, accepted ammo and damage research all come from this turret.
local GUN_TURRET = "gun-turret"
local AMMO_SOURCE = "turret"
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
local GUNSHOT_SOUND = "drong-gunshot"
local GUNSHOT_MUZZLE_EFFECT = "explosion-gunshot-small"
local GUNSHOT_HIT_EFFECT = "explosion-hit"

local WINDOW_NAME = "drong-window"
local CLOSE_BUTTON_NAME = "drong-close"
local OPEN_INPUT = "drong-open"
local BODY_NAME = "drong-body"
local DRONE_PANEL_NAME = "drong-drone-panel"
local INVENTORY_PANEL_NAME = "drong-inventory-panel"
local INVENTORY_SCROLL_NAME = "drong-inventory-scroll"
local STATUS_FLOW_NAME = "drong-status"
local STATUS_IMAGE_NAME = "drong-status-image"
local STATUS_LABEL_NAME = "drong-status-label"
local FUEL_BAR_NAME = "drong-fuel-bar"
local PREVIEW_FRAME_NAME = "drong-preview-frame"
local PREVIEW_NAME = "drong-preview"
local SUPPLY_ROW_NAME = "drong-supply-row"
local FUEL_COLUMN_NAME = "drong-fuel-column"
local PRIORITY_TAG = "drong_priority_slot"
local IGNORE_UNLISTED_TAG = "drong_ignore_unlisted"
-- Same as the game's slot size; vanilla entity windows are 10 slots wide.
local SLOT_SIZE = 40
local ENTITY_PANEL_WIDTH = 10 * SLOT_SIZE
-- Vehicle-window look: empty drone slots show what goes in them instead of a text label.
local EMPTY_SLOT_SPRITE_BY_SLOT = {fuel = "drong-empty-fuel-slot", ammo = "drong-empty-ammo-slot"}
local EMPTY_SLOT_TOOLTIP_BY_SLOT = {fuel = {"drong-gui.fuel"}, ammo = {"drong-gui.ammo"}}
-- Slot buttons are tagged with the inventory they show and their index in it.
local SLOT_TAG = "drong_slot"
local SLOT_INDEX_TAG = "drong_slot_index"
local SLOT_FUEL = "fuel"
local SLOT_AMMO = "ammo"
local SLOT_PLAYER = "player"
local PLAYER_INVENTORY_COLUMNS = 10
local PLAYER_INVENTORY_MAX_HEIGHT = 400
-- Fuel and ammo are used up while the window is open, so it is redrawn this often.
local WINDOW_REFRESH_TICKS = 30
local WARNING_SOUND = "utility/cannot_build"

local function init_storage()
  -- pets[player_index] = {orbit_angle, entity, has_logged_teleport_failure,
  --   fuel_inventory, ammo_inventory, fuel_energy, burning_fuel_value, next_shot_tick,
  --   facing, heading, target, next_search_tick, priority_targets, ignore_unlisted}
  -- Kept here rather than on the entity so everything carries on when the drone is recreated.
  -- fuel_energy is what is left of the fuel item being burned (J); burning_fuel_value is that item's
  -- full value, for the fuel bar. facing is where the body points now, heading where travel
  -- would point it (both orientations); target is the enemy being shot at, if any.
  -- priority_targets[slot] is an entity name or nil (slots may have gaps, like on a turret).
  storage.pets = storage.pets or {}
end

-- Also fills in pets saved by older versions, which only had the movement fields.
local function apply_pet_defaults(pet)
  pet.orbit_angle = pet.orbit_angle or 0
  pet.fuel_inventory = pet.fuel_inventory or game.create_inventory(FUEL_SLOT_COUNT)
  pet.ammo_inventory = pet.ammo_inventory or game.create_inventory(AMMO_SLOT_COUNT)
  pet.fuel_energy = pet.fuel_energy or 0
  pet.burning_fuel_value = pet.burning_fuel_value or 0
  pet.next_shot_tick = pet.next_shot_tick or 0
  pet.facing = pet.facing or 0
  pet.heading = pet.heading or pet.facing
  pet.priority_targets = pet.priority_targets or {}
  pet.ignore_unlisted = pet.ignore_unlisted or false
  pet.next_search_tick = pet.next_search_tick or 0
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
script.on_configuration_changed(function()
  init_storage()
  for _, pet in pairs(storage.pets) do
    apply_pet_defaults(pet)
    destroy_drone(pet)
  end
end)

local function new_pet()
  local pet = {}
  apply_pet_defaults(pet)
  return pet
end

local function orbit_point(center, angle)
  return {
    x = center.x + math.cos(angle) * ORBIT_RADIUS,
    y = center.y + math.sin(angle) * ORBIT_RADIUS,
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
  local position = orbit_point(character.position, pet.orbit_angle)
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

-- The drone stays put while its owner stands still and follows when they move.
local function move_drone(pet, owner_position)
  local entity = pet.entity
  local current = entity.position
  local target = orbit_point(owner_position, pet.orbit_angle)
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
  if math.sqrt(dx * dx + dy * dy) < FACING_MIN_STEP then return end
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

script.on_event(defines.events.on_player_removed, function(event)
  local pet = storage.pets[event.player_index]
  if not pet then return end
  destroy_drone(pet)
  pet.fuel_inventory.destroy()
  pet.ammo_inventory.destroy()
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

local function gun_turret_attack()
  return prototypes.entity[GUN_TURRET].attack_parameters
end

-- Whatever a gun turret takes (vanilla: the bullet magazines).
local function is_turret_ammo(item)
  if item.type ~= "ammo" then return false end
  for _, category in pairs(gun_turret_attack().ammo_categories or {}) do
    if category == item.ammo_category.name then return true end
  end
  return false
end

local ACCEPTS_BY_SLOT = {
  [SLOT_FUEL] = is_fuel,
  [SLOT_AMMO] = is_turret_ammo,
}
local REJECT_MESSAGE_BY_SLOT = {
  [SLOT_FUEL] = {"drong-message.not-fuel"},
  [SLOT_AMMO] = {"drong-message.not-ammo"},
}

-- Burns like a burner that never switches off: a new item is taken as soon as the last one runs out.
-- Burnt results (vanilla chemical fuels have none) are discarded.
local function burn_fuel(pet)
  if pet.fuel_energy < ENERGY_PER_TICK then
    local fuel = first_stack(pet.fuel_inventory)
    if fuel then
      local fuel_value = fuel.prototype.fuel_value
      pet.fuel_energy = pet.fuel_energy + fuel_value
      pet.burning_fuel_value = fuel_value
      pet.fuel_inventory.remove({name = fuel.name, quality = fuel.quality.name, count = 1})
    end
  end
  pet.fuel_energy = math.max(0, pet.fuel_energy - ENERGY_PER_TICK)
end

-- Discharged drones still follow their owner but cannot attack.
local function is_powered(pet)
  return pet.fuel_energy > 0
end

-- What a gun turret of this force would do with this ammo: the ammo's damage scaled by the
-- force's damage research for the ammo category and for the gun turret, at the turret's fire
-- rate (sped up by shooting speed research) and range.
local function shot_stats(force, ammo_item)
  local turret = gun_turret_attack()
  local ammo_type = ammo_item.get_ammo_type(AMMO_SOURCE)
  local category = ammo_item.ammo_category.name
  local multiplier = turret.damage_modifier
    * (1 + force.get_ammo_damage_modifier(category))
    * (1 + force.get_turret_attack_modifier(GUN_TURRET))

  local damages = {}
  for _, trigger in pairs(ammo_type.action or {}) do
    for _, delivery in pairs(trigger.action_delivery or {}) do
      for _, effect in pairs(delivery.target_effects or {}) do
        if effect.type == "damage" then
          damages[#damages + 1] = {amount = effect.damage.amount * multiplier, type = effect.damage.type}
        end
      end
    end
  end

  return {
    damages = damages,
    cooldown = turret.cooldown * (ammo_type.cooldown_modifier or 1) / (1 + force.get_gun_speed_modifier(category)),
    range = turret.range * (ammo_type.range_modifier or 1),
  }
end

local function muzzle_position(drone)
  local position = drone.position
  return {position.x + DRONE_SPRITE_OFFSET[1], position.y + DRONE_SPRITE_OFFSET[2]}
end

-- The character is the cause so kills count for the player.
local function fire(drone, character, target, damages)
  local surface = drone.surface
  local muzzle = muzzle_position(drone)
  -- The muzzle flash is a rotated explosion, so it needs a target to face.
  surface.create_entity{name = GUNSHOT_MUZZLE_EFFECT, position = muzzle, target = target}
  surface.create_entity{name = GUNSHOT_HIT_EFFECT, position = target.position}
  surface.play_sound{path = GUNSHOT_SOUND, position = muzzle}
  for _, damage in pairs(damages) do
    if not target.valid then return end
    target.damage(damage.amount, character.force, damage.type, drone, character)
  end
end

local function orientation_toward(drone, target)
  local from, to = drone.position, target.position
  return orientation_of(to.x - from.x, to.y - from.y)
end

local function is_in_range(drone, target, range)
  if not (target and target.valid) then return false end
  local from, to = drone.position, target.position
  return (to.x - from.x) ^ 2 + (to.y - from.y) ^ 2 <= range * range
end

-- Position in the priority list (lower is preferred); unlisted targets come after every slot.
local function target_rank(pet, target)
  for index = 1, PRIORITY_SLOT_COUNT do
    if pet.priority_targets[index] == target.name then return index end
  end
  return UNLISTED_RANK
end

local function is_valid_target(pet, drone, target, range)
  if not is_in_range(drone, target, range) then return false end
  return not (pet.ignore_unlisted and target_rank(pet, target) == UNLISTED_RANK)
end

local function nearest_enemy_named(drone, force, range, name)
  local position = drone.position
  local nearest, nearest_distance_sq = nil, math.huge
  for _, candidate in pairs(drone.surface.find_entities_filtered{position = position, radius = range, name = name}) do
    if candidate.is_entity_with_health and force.is_enemy(candidate.force) then
      local distance_sq = (candidate.position.x - position.x) ^ 2 + (candidate.position.y - position.y) ^ 2
      if distance_sq < nearest_distance_sq then
        nearest, nearest_distance_sq = candidate, distance_sq
      end
    end
  end
  return nearest
end

-- Gun turret priority rules: the nearest enemy of the first listed kind in range wins; with none
-- in range, the nearest enemy of any kind, unless unlisted targets are ignored.
-- Returns the target and its rank, or nil.
local function find_target(pet, drone, force, range)
  for index = 1, PRIORITY_SLOT_COUNT do
    local name = pet.priority_targets[index]
    local target = name and nearest_enemy_named(drone, force, range, name)
    if target then return target, index end
  end
  if pet.ignore_unlisted then return nil end
  local target = drone.surface.find_nearest_enemy{position = drone.position, max_distance = range, force = force}
  if target and target.is_entity_with_health then return target, UNLISTED_RANK end
  return nil
end

-- Keeps the current target unless a higher-priority one is in range, so the drone does not swing
-- between equally good enemies.
local function pick_target(pet, drone, force, range)
  local best, best_rank = find_target(pet, drone, force, range)
  local current = pet.target
  if is_valid_target(pet, drone, current, range) and target_rank(pet, current) <= (best_rank or UNLISTED_RANK) then
    return current
  end
  return best
end

-- Like a gun turret: picks targets by the priority list, re-checking every RETARGET_DELAY_TICKS
-- so a more important enemy that comes into range takes over, turns to face the target before
-- firing, and uses one round of the first magazine per shot.
local function try_attack(player, pet, tick)
  local drone = pet.entity
  local character = player.character
  local ammo = first_stack(pet.ammo_inventory)
  if not (is_powered(pet) and ammo and drone and drone.valid and character) then
    pet.target = nil
    return
  end

  local shot = shot_stats(player.force, ammo.prototype)
  if tick >= pet.next_search_tick or not is_valid_target(pet, drone, pet.target, shot.range) then
    pet.next_search_tick = tick + RETARGET_DELAY_TICKS
    pet.target = pick_target(pet, drone, player.force, shot.range)
  end
  if not pet.target then return end

  if tick < pet.next_shot_tick then return end
  if math.abs(turn_between(pet.facing, orientation_toward(drone, pet.target))) > AIM_TOLERANCE then return end
  fire(drone, character, pet.target, shot.damages)
  ammo.drain_ammo(1)
  pet.next_shot_tick = tick + shot.cooldown
end

-- Turns the body at a limited speed toward the target while fighting, otherwise toward the
-- direction of travel.
local function turn_drone(pet)
  local drone = pet.entity
  if not (drone and drone.valid) then return end
  local wanted = pet.heading
  if pet.target and pet.target.valid then
    wanted = orientation_toward(drone, pet.target)
  end
  local turn = turn_between(pet.facing, wanted)
  pet.facing = (pet.facing + math.max(-TURN_SPEED, math.min(TURN_SPEED, turn))) % 1

  local variation = variation_of(pet.facing)
  if drone.graphics_variation ~= variation then
    drone.graphics_variation = variation
  end
end

local function warn(player, message)
  player.create_local_flying_text{text = message, create_at_cursor = true}
  player.play_sound{path = WARNING_SOUND}
end

local function inventory_for_slot(player, pet, kind)
  if kind == SLOT_FUEL then return pet.fuel_inventory end
  if kind == SLOT_AMMO then return pet.ammo_inventory end
  return player.get_main_inventory()
end

local function show_stack(button, stack, kind)
  if not stack.valid_for_read then
    button.sprite = EMPTY_SLOT_SPRITE_BY_SLOT[kind] or ""
    button.tooltip = EMPTY_SLOT_TOOLTIP_BY_SLOT[kind] or ""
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
local function sync_slots(slot_table, inventory, kind)
  if #slot_table.children ~= #inventory then
    slot_table.clear()
    for index = 1, #inventory do
      slot_table.add{
        type = "sprite-button",
        style = "inventory_slot",
        tags = {[SLOT_TAG] = kind, [SLOT_INDEX_TAG] = index},
      }
    end
  end
  for index, button in pairs(slot_table.children) do
    show_stack(button, inventory[index], kind)
  end
end

-- Vanilla entity status: red without fuel, yellow without ammo, green when ready to fight.
local function status_of(pet)
  if not is_powered(pet) then return "utility/status_not_working", {"drong-gui.status-no-fuel"} end
  if not first_stack(pet.ammo_inventory) then return "utility/status_yellow", {"drong-gui.status-no-ammo"} end
  return "utility/status_working", {"drong-gui.status-working"}
end

-- Redraws everything that changes while the window is open. Closes it when the player has no
-- inventory to show (character died or left).
local function update_window(player, pet)
  local window = player.gui.screen[WINDOW_NAME]
  if not window then return end
  local player_inventory = player.get_main_inventory()
  if not player_inventory then
    window.destroy()
    return
  end

  local drone_panel = window[BODY_NAME][DRONE_PANEL_NAME]
  local status_sprite, status_caption = status_of(pet)
  local status_flow = drone_panel[STATUS_FLOW_NAME]
  status_flow[STATUS_IMAGE_NAME].sprite = status_sprite
  status_flow[STATUS_LABEL_NAME].caption = status_caption
  -- The drone is recreated on respawn and planet changes, so the preview is re-pointed each time.
  if pet.entity and pet.entity.valid then
    drone_panel[PREVIEW_FRAME_NAME][PREVIEW_NAME].entity = pet.entity
  end

  local supply_row = drone_panel[SUPPLY_ROW_NAME]
  local fuel_column = supply_row[FUEL_COLUMN_NAME]
  local burning = pet.burning_fuel_value
  fuel_column[FUEL_BAR_NAME].value = burning > 0 and math.min(1, pet.fuel_energy / burning) or 0
  sync_slots(fuel_column[SLOT_FUEL], pet.fuel_inventory, SLOT_FUEL)
  sync_slots(supply_row[SLOT_AMMO], pet.ammo_inventory, SLOT_AMMO)

  local inventory_scroll = window[BODY_NAME][INVENTORY_PANEL_NAME][INVENTORY_SCROLL_NAME]
  sync_slots(inventory_scroll[SLOT_PLAYER], player_inventory, SLOT_PLAYER)
end

local function add_slot_table(parent, kind, column_count)
  parent.add{type = "table", name = kind, column_count = column_count, style = "slot_table"}
end

-- Laid out like a vanilla entity window: the player's inventory on the left, the drone on the right,
-- so items can be moved without closing the window.
local function open_window(player, pet)
  local old_window = player.gui.screen[WINDOW_NAME]
  if old_window then old_window.destroy() end

  local window = player.gui.screen.add{type = "frame", name = WINDOW_NAME, direction = "vertical"}
  window.auto_center = true

  local titlebar = window.add{type = "flow", direction = "horizontal"}
  titlebar.drag_target = window
  titlebar.add{type = "label", caption = {"drong-gui.title"}, style = "frame_title", ignored_by_interaction = true}
  local drag_handle = titlebar.add{type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true}
  drag_handle.style.horizontally_stretchable = true
  drag_handle.style.height = 24
  titlebar.add{type = "sprite-button", name = CLOSE_BUTTON_NAME, sprite = "utility/close", style = "frame_action_button"}

  local body = window.add{type = "flow", name = BODY_NAME, direction = "horizontal"}

  local inventory_panel = body.add{type = "frame", name = INVENTORY_PANEL_NAME,
    style = "inside_shallow_frame_with_padding", direction = "vertical"}
  inventory_panel.add{type = "label", caption = {"drong-gui.inventory"}, style = "caption_label"}
  local inventory_scroll = inventory_panel.add{type = "scroll-pane", name = INVENTORY_SCROLL_NAME,
    style = "deep_slots_scroll_pane"}
  inventory_scroll.style.maximal_height = PLAYER_INVENTORY_MAX_HEIGHT
  add_slot_table(inventory_scroll, SLOT_PLAYER, PLAYER_INVENTORY_COLUMNS)

  -- Full entity-window width, like a car or tank, so later drone features have room below.
  local drone_panel = body.add{type = "frame", name = DRONE_PANEL_NAME, style = "entity_frame", direction = "vertical"}
  local status_flow = drone_panel.add{type = "flow", name = STATUS_FLOW_NAME, direction = "horizontal"}
  status_flow.style.vertical_align = "center"
  status_flow.add{type = "sprite", name = STATUS_IMAGE_NAME, style = "status_image"}
  status_flow.add{type = "label", name = STATUS_LABEL_NAME}

  local preview_frame = drone_panel.add{type = "frame", name = PREVIEW_FRAME_NAME, style = "deep_frame_in_shallow_frame"}
  preview_frame.style.width = ENTITY_PANEL_WIDTH
  preview_frame.add{type = "entity-preview", name = PREVIEW_NAME, style = "wide_entity_button"}

  -- Fuel slots with the burning bar under them on the left, ammo slots on the right.
  local supply_row = drone_panel.add{type = "flow", name = SUPPLY_ROW_NAME, direction = "horizontal"}
  local fuel_column = supply_row.add{type = "flow", name = FUEL_COLUMN_NAME, direction = "vertical"}
  add_slot_table(fuel_column, SLOT_FUEL, FUEL_SLOT_COUNT)
  local fuel_bar = fuel_column.add{type = "progressbar", name = FUEL_BAR_NAME, style = "burning_progressbar"}
  fuel_bar.style.width = FUEL_SLOT_COUNT * SLOT_SIZE
  supply_row.add{type = "empty-widget"}.style.horizontally_stretchable = true
  add_slot_table(supply_row, SLOT_AMMO, AMMO_SLOT_COUNT)

  drone_panel.add{type = "line"}
  drone_panel.add{type = "label", caption = {"gui-turret.priority-list"}, style = "caption_label",
    tooltip = {"gui-turret.priority-list-description"}}
  local priority_table = drone_panel.add{type = "table", column_count = PRIORITY_SLOT_COUNT, style = "slot_table"}
  for index = 1, PRIORITY_SLOT_COUNT do
    priority_table.add{
      type = "choose-elem-button",
      elem_type = "entity",
      entity = pet.priority_targets[index],
      elem_filters = PRIORITY_TARGET_FILTERS,
      style = "slot_button",
      tags = {[PRIORITY_TAG] = index},
    }
  end
  drone_panel.add{
    type = "checkbox",
    caption = {"gui-turret.priority-ignore-unlisted"},
    tooltip = {"gui-turret.priority-ignore-unlisted-description"},
    state = pet.ignore_unlisted,
    tags = {[IGNORE_UNLISTED_TAG] = true},
  }

  update_window(player, pet)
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
end)

-- Plain click: put the hand's items into the slot, merge them, take the slot into the hand, or swap.
local function exchange_with_cursor(player, kind, slot)
  local cursor = player.cursor_stack
  if not cursor then return end
  local accepts = ACCEPTS_BY_SLOT[kind]
  if cursor.valid_for_read and accepts and not accepts(cursor.prototype) then
    warn(player, REJECT_MESSAGE_BY_SLOT[kind])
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
  if kind ~= SLOT_PLAYER then
    local player_inventory = player.get_main_inventory()
    if player_inventory then move_stack(slot, player_inventory) end
    return
  end
  if is_fuel(slot.prototype) then
    move_stack(slot, pet.fuel_inventory)
  elseif is_turret_ammo(slot.prototype) then
    move_stack(slot, pet.ammo_inventory)
  end
end

local function click_slot(player, element, is_shift)
  local pet = storage.pets[player.index]
  if not pet then return end
  local kind = element.tags[SLOT_TAG]
  local inventory = inventory_for_slot(player, pet, kind)
  if not inventory then return end
  local slot = inventory[element.tags[SLOT_INDEX_TAG]]
  if is_shift then
    quick_move(player, pet, kind, slot)
  else
    exchange_with_cursor(player, kind, slot)
  end
  update_window(player, pet)
end

script.on_event(defines.events.on_gui_click, function(event)
  local element = event.element
  local player = game.get_player(event.player_index)
  if element.name == CLOSE_BUTTON_NAME then
    player.gui.screen[WINDOW_NAME].destroy()
    return
  end
  if element.tags[SLOT_TAG] then
    click_slot(player, element, event.shift)
  end
end)

-- Picking or clearing (right click) a priority slot. A changed list takes effect at the next
-- target check.
script.on_event(defines.events.on_gui_elem_changed, function(event)
  local element = event.element
  local index = element.tags[PRIORITY_TAG]
  local pet = storage.pets[event.player_index]
  if not (index and pet) then return end
  pet.priority_targets[index] = element.elem_value
end)

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local element = event.element
  local pet = storage.pets[event.player_index]
  if not (element.tags[IGNORE_UNLISTED_TAG] and pet) then return end
  pet.ignore_unlisted = element.state
end)

script.on_event(defines.events.on_gui_closed, function(event)
  local element = event.element
  if not (element and element.valid and element.name == WINDOW_NAME) then return end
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

script.on_event(defines.events.on_tick, function(event)
  local is_refresh_tick = event.tick % WINDOW_REFRESH_TICKS == 0
  for _, player in pairs(game.players) do
    if update_pet(player) then
      local pet = storage.pets[player.index]
      burn_fuel(pet)
      try_attack(player, pet, event.tick)
      turn_drone(pet)
    end
    if is_refresh_tick then
      update_window(player, storage.pets[player.index])
    end
  end
end)
