-- Sentinel scanner research: every SCAN_INTERVAL_TICKS the drone charts the map around its owner,
-- like a radar's nearby sectors, and raises an alert when an enemy comes near them.
local scanner = {}

scanner.UPGRADE = "scanner"
scanner.SWITCH = "scanner"

local SCAN_INTERVAL_TICKS = 120
-- Three chunks around the owner, like a radar's nearby sectors.
local CHART_RADIUS = 96
-- Enemies this close to the owner raise the alert.
local ENEMY_RADIUS = 48
-- Paid from the fuel for every scan: 50 kW while scanning; one coal (4 MJ) is 40 scans, 80 seconds.
local SCAN_ENERGY = 100000
-- A new nearest enemy raises the alert again, but never sooner than this after the last one.
local ALERT_COOLDOWN_TICKS = 600
local ALERT_ICON = {type = "item", name = "radar"}
local ALERT_SOUND = "utility/alert_destroyed"

-- Functions from control.lua, set by setup.
local deps

--- Hands the module what it needs from control.lua.
-- @param dependencies table: has_upgrade, is_switched_on, is_powered, try_spend_energy and
--   energy_cost.
function scanner.setup(dependencies)
  deps = dependencies
end

local function alert_enemy(player, pet, enemy, tick)
  if enemy == pet.alerted_enemy or tick < (pet.next_enemy_alert_tick or 0) then return end
  pet.alerted_enemy = enemy
  pet.next_enemy_alert_tick = tick + ALERT_COOLDOWN_TICKS
  player.add_custom_alert(enemy, ALERT_ICON, {"gizmo-message.enemy-detected"}, true)
  player.play_sound{path = ALERT_SOUND}
end

--- Runs the scanner for one tick: a scan every SCAN_INTERVAL_TICKS while it is researched,
-- switched on and paid for.
-- @param player LuaPlayer the drone's owner
-- @param pet table the owner's drone state (control.lua)
-- @param tick uint the current tick
function scanner.update(player, pet, tick)
  if tick < (pet.next_scan_tick or 0) then return end
  pet.next_scan_tick = tick + SCAN_INTERVAL_TICKS
  local character = player.character
  if not (character and deps.has_upgrade(pet, scanner.UPGRADE)
    and deps.is_switched_on(pet, scanner.SWITCH) and deps.is_powered(pet)) then return end
  if not deps.try_spend_energy(pet, deps.energy_cost(pet, SCAN_ENERGY)) then return end

  local center = character.position
  player.force.chart(character.surface, {
    {center.x - CHART_RADIUS, center.y - CHART_RADIUS},
    {center.x + CHART_RADIUS, center.y + CHART_RADIUS},
  })
  local enemy = character.surface.find_nearest_enemy{
    position = center, max_distance = ENEMY_RADIUS, force = player.force,
  }
  if enemy then alert_enemy(player, pet, enemy, tick) end
end

return scanner
