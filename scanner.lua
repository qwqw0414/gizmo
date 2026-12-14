-- Sentinel scanner research: every SCAN_INTERVAL_TICKS the drone charts the map around its owner,
-- like a radar's nearby sectors.
local scanner = {}

scanner.UPGRADE = "scanner"
scanner.SWITCH = "scanner"

local SCAN_INTERVAL_TICKS = 120
-- Three chunks around the owner, like a radar's nearby sectors.
local CHART_RADIUS = 96
-- Paid from the fuel for every scan: 50 kW while scanning; one coal (4 MJ) is 40 scans, 80 seconds.
local SCAN_ENERGY = 100000

-- Functions from control.lua, set by setup.
local deps

--- Hands the module what it needs from control.lua.
-- @param dependencies table: has_upgrade, is_switched_on, is_powered, try_spend_energy and
--   energy_cost.
function scanner.setup(dependencies)
  deps = dependencies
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
end

return scanner
