-- Repair arm retrofit: the drone repairs damaged buildings around its owner with repair packs from
-- the owner's inventory, the way a construction robot does: a beam to the building, sparks and the
-- robot repair sound on it (the "gizmo-repair-sparks" explosion, data.lua).
local repair_arm = {}

repair_arm.UPGRADE = "repair"
repair_arm.SWITCH = "repair"

-- Same reach as auto construction (BUILD_RANGE in control.lua).
local RANGE = 15
local SCAN_INTERVAL_TICKS = 30
-- One pulse every PULSE_TICKS heals what the repair pack would over that time (its speed is health
-- per tick, as for a character) and wears the pack down by as much.
local PULSE_TICKS = 20
-- Paid from the fuel for every pulse: one coal (4 MJ) is 20 pulses, about 7 seconds of repairing.
local PULSE_ENERGY = 200000
local BEAM = "gizmo-repair-beam"
local SPARKS = "gizmo-repair-sparks"
local NOT_REPAIRABLE_FLAG = "not-repairable"
local CHARACTER_TYPE = "character"

-- Functions from control.lua, set by setup.
local deps

-- Names of every repair tool item, found on first use. Prototypes are fixed while the game runs,
-- so every peer finds the same list.
local repair_tool_names

--- Hands the module what it needs from control.lua.
-- @param dependencies table: has_upgrade, is_switched_on, is_powered, is_facing, try_spend_energy,
--   energy_cost, module_effects, fire_beam(drone, position, beam_name) and on_action(pet, tick),
--   which shows the drone's work effect.
function repair_arm.setup(dependencies)
  deps = dependencies
end

local function find_repair_pack(inventory)
  if not repair_tool_names then
    repair_tool_names = {}
    for name in pairs(prototypes.get_item_filtered{{filter = "type", type = "repair-tool"}}) do
      repair_tool_names[#repair_tool_names + 1] = name
    end
  end
  for _, name in ipairs(repair_tool_names) do
    local stack = inventory.find_item_stack(name)
    if stack then return stack end
  end
  return nil
end

local function distance_sq(a, b)
  return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2
end

-- Damaged, repairable and within reach of the owner. Characters heal by themselves and are not
-- repaired, as in vanilla; the drone itself is left alone.
local function needs_repair(entity, drone, center)
  return entity.valid
    and entity ~= drone
    and entity.is_entity_with_health
    and entity.health < entity.max_health
    and entity.type ~= CHARACTER_TYPE
    and not entity.prototype.has_flag(NOT_REPAIRABLE_FLAG)
    and distance_sq(entity.position, center) <= RANGE * RANGE
end

local function find_nearest_damaged(character, force, drone)
  local center = character.position
  local nearest, nearest_distance_sq = nil, math.huge
  for _, entity in pairs(character.surface.find_entities_filtered{position = center, radius = RANGE, force = force}) do
    if needs_repair(entity, drone, center) then
      local entity_distance_sq = distance_sq(entity.position, center)
      if entity_distance_sq < nearest_distance_sq then
        nearest, nearest_distance_sq = entity, entity_distance_sq
      end
    end
  end
  return nearest
end

--- Runs the repair arm for one tick. It only works while the drone neither fights nor builds, so
-- it never fights them over which way to face; pet.repair_target is what it faces while repairing.
-- @param player LuaPlayer the drone's owner
-- @param pet table the owner's drone state (control.lua)
-- @param tick uint the current tick
function repair_arm.update(player, pet, tick)
  local drone, character = pet.entity, player.character
  local inventory = character and character.get_main_inventory()
  local is_busy = (pet.target and pet.target.valid) or pet.job_position
  local can_repair = deps.has_upgrade(pet, repair_arm.UPGRADE) and deps.is_switched_on(pet, repair_arm.SWITCH)
    and deps.is_powered(pet) and drone and drone.valid and inventory
  local pack = can_repair and not is_busy and find_repair_pack(inventory)
  if not pack then
    pet.repair_target = nil
    return
  end

  local target = pet.repair_target
  if not (target and needs_repair(target, drone, character.position)) then
    pet.repair_target = nil
    if tick < (pet.next_repair_scan_tick or 0) then return end
    pet.next_repair_scan_tick = tick + SCAN_INTERVAL_TICKS
    target = find_nearest_damaged(character, player.force, drone)
    pet.repair_target = target
    if not target then return end
  end

  if tick < (pet.next_repair_tick or 0) then return end
  if not deps.is_facing(pet, drone, target.position) then return end
  if not deps.try_spend_energy(pet, deps.energy_cost(pet, PULSE_ENERGY)) then return end
  local heal = math.min(pack.prototype.speed * PULSE_TICKS, target.max_health - target.health)
  target.health = target.health + heal
  pack.drain_durability(heal)
  deps.fire_beam(drone, target.position, BEAM)
  drone.surface.create_entity{name = SPARKS, position = target.position}
  deps.on_action(pet, tick)
  -- Speed modules shorten the pause between pulses, as they do between construction jobs.
  pet.next_repair_tick = tick + PULSE_TICKS / (1 + deps.module_effects(pet).speed)
end

return repair_arm
