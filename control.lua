local DRONE_NAME = "drong-drone"

local TWO_PI = 2 * math.pi
local ORBIT_RADIUS = 2.5
-- One full circle every 10 seconds at 60 ticks per second.
local ORBIT_ANGLE_PER_TICK = TWO_PI / 600
-- Fraction of the remaining distance covered each tick; gives a soft, lagging follow.
local FOLLOW_SMOOTHING = 0.1
-- Past this the drone jumps straight to its spot (fast vehicles, teleports).
local SNAP_DISTANCE = 40
-- Owner movement below this per tick counts as standing still.
local IDLE_MOVE_EPSILON = 0.01
-- Ignore tiny steps so the drone does not flicker between facings.
local FACING_MIN_STEP = 0.005
-- Must match the number of pictures defined in data.lua.
local DIRECTION_COUNT = 64

local function init_storage()
  -- pets[player_index] = {orbit_angle, entity, last_owner_position, has_logged_teleport_failure}
  -- Kept here rather than on the entity so the orbit carries on when the drone is recreated.
  storage.pets = storage.pets or {}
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
    destroy_drone(pet)
  end
end)

local function new_pet()
  return {orbit_angle = 0}
end

local function orbit_point(center, angle)
  return {
    x = center.x + math.cos(angle) * ORBIT_RADIUS,
    y = center.y + math.sin(angle) * ORBIT_RADIUS,
  }
end

-- Sheet frames start facing north and go clockwise; variations are 1-based.
local function facing_variation(dx, dy)
  local orientation = (math.atan2(dx, -dy) / TWO_PI) % 1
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
  pet.last_owner_position = character.position
  pet.has_logged_teleport_failure = false
end

local function move_drone(pet, owner_position)
  local last = pet.last_owner_position
  local owner_step = math.sqrt((owner_position.x - last.x) ^ 2 + (owner_position.y - last.y) ^ 2)
  if owner_step < IDLE_MOVE_EPSILON then
    pet.orbit_angle = (pet.orbit_angle + ORBIT_ANGLE_PER_TICK) % TWO_PI
  end
  pet.last_owner_position = owner_position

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

  if math.sqrt(dx * dx + dy * dy) < FACING_MIN_STEP then return end
  local variation = facing_variation(dx, dy)
  if entity.graphics_variation ~= variation then
    entity.graphics_variation = variation
  end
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
local function update_pet(player)
  local pet = storage.pets[player.index]
  if not pet then
    pet = new_pet()
    storage.pets[player.index] = pet
  end

  local character = player.character
  if not should_show_drone(character) then
    destroy_drone(pet)
    return
  end

  local entity = pet.entity
  if not (entity and entity.valid) or entity.surface_index ~= character.surface_index then
    destroy_drone(pet)
    spawn_drone(pet, player, character)
    return
  end

  move_drone(pet, character.position)
end

script.on_event(defines.events.on_player_removed, function(event)
  local pet = storage.pets[event.player_index]
  if not pet then return end
  destroy_drone(pet)
  storage.pets[event.player_index] = nil
end)

script.on_event(defines.events.on_tick, function()
  for _, player in pairs(game.players) do
    update_pet(player)
  end
end)
