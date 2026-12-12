-- Resource move and delete for the drone, after the oreon mod: a move tool picks resource tiles
-- and turns them into a blueprint of markers the player rotates and clicks down; a delete tool
-- removes them. control.lua registers the events, checks the add-on and charges the fuel.
local resource_tools = {}

resource_tools.MOVE_TOOL = "gizmo-resource-move-tool"
resource_tools.DELETE_TOOL = "gizmo-resource-delete-tool"
local MOVE_TOOL = resource_tools.MOVE_TOOL
local DELETE_TOOL = resource_tools.DELETE_TOOL
local PLACER = "gizmo-resource-placer"
-- Generic marker; per-resource markers (data-final-fixes.lua) are this name .. "-" .. resource.
local MARKER = "gizmo-resource-marker"
-- Large enough to reach drills whose mining area covers a changed tile (big drill reach is 6.5).
local DRILL_SEARCH_MARGIN = 10
-- Resource amounts are uint32.
local MAX_RESOURCE_AMOUNT = 4294967295

-- Set by setup: warn(player, message) shows a warning; try_pay(player, tile_count) charges the
-- drone for that many tiles and returns whether it could; on_done(player, tool, position) is told
-- about finished work (the tool used and the middle of the work).
local warn, try_pay, on_done

function resource_tools.setup(hooks)
  warn = hooks.warn
  try_pay = hooks.try_pay
  on_done = hooks.on_done
end

function resource_tools.init_storage()
  -- resource_selections[player_index] = {surface_index, resources = {{entity, offset_x, offset_y}}}:
  -- the area picked with the move tool, waiting to be placed.
  storage.resource_selections = storage.resource_selections or {}
  -- resource_placements[player_index] = {tick, placements = {[resource_index] = {x, y, surface_index}}}:
  -- markers placed this tick; the move runs on the next tick, once all are known.
  storage.resource_placements = storage.resource_placements or {}
end

local function tile_key(x, y)
  return x .. "," .. y
end

local function tile_of(position)
  return math.floor(position.x), math.floor(position.y)
end

local function bounding_box_of_tiles(tiles)
  local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
  for _, tile in pairs(tiles) do
    left = math.min(left, tile.x)
    top = math.min(top, tile.y)
    right = math.max(right, tile.x + 1)
    bottom = math.max(bottom, tile.y + 1)
  end
  return {{left, top}, {right, bottom}}
end

-- Mining drills cache the resources under them, so they must be told when ore changes.
local function refresh_mining_drills(surface, area)
  local search_area = {
    {area[1][1] - DRILL_SEARCH_MARGIN, area[1][2] - DRILL_SEARCH_MARGIN},
    {area[2][1] + DRILL_SEARCH_MARGIN, area[2][2] + DRILL_SEARCH_MARGIN},
  }
  for _, drill in pairs(surface.find_entities_filtered{area = search_area, type = "mining-drill"}) do
    drill.update_connections()
  end
end

local function clear_resource_selection(player_index)
  storage.resource_selections[player_index] = nil
  storage.resource_placements[player_index] = nil
end

-- Falls back to the generic marker for resources without an icon.
local function marker_name_for(resource_name)
  local name = MARKER .. "-" .. resource_name
  if prototypes.entity[name] then return name end
  return MARKER
end

local function is_resource_marker(entity)
  local name = entity.type == "entity-ghost" and entity.ghost_name or entity.name
  return string.sub(name, 1, #MARKER) == MARKER
end

-- Turns the picked area into a blueprint of markers in the cursor: the player sees the area,
-- can rotate or flip it, and clicks it down where the ore should go.
local function capture_resources(player, event)
  local entities = event.entities
  if #entities == 0 then
    warn(player, {"gizmo-message.no-resources"})
    return
  end
  local cursor = player.cursor_stack
  if not cursor then return end

  local origin_x, origin_y = math.huge, math.huge
  for _, entity in pairs(entities) do
    local x, y = tile_of(entity.position)
    origin_x = math.min(origin_x, x)
    origin_y = math.min(origin_y, y)
  end
  local resources, markers = {}, {}
  for index, entity in pairs(entities) do
    local x, y = tile_of(entity.position)
    resources[index] = {entity = entity, offset_x = x - origin_x, offset_y = y - origin_y}
    markers[#markers + 1] = {
      entity_number = index,
      name = marker_name_for(entity.name),
      position = {x - origin_x + 0.5, y - origin_y + 0.5},
      tags = {resource_index = index},
    }
  end

  -- Stored before the cursor changes, or the cursor handler would cancel it.
  storage.resource_selections[player.index] = {surface_index = event.surface.index, resources = resources}
  cursor.set_stack{name = PLACER, count = 1}
  cursor.set_blueprint_entities(markers)
  player.create_local_flying_text{text = {"gizmo-message.resources-picked", #entities}, create_at_cursor = true}
end

-- Reads the picked resources now (not when picked), so ore mined in between is respected.
-- Returns nil when a resource that still exists has no placed marker.
local function build_move_plan(selection, placements)
  local plan, source_tiles = {}, {}
  for index, resource in pairs(selection.resources) do
    local entity = resource.entity
    if entity.valid then
      local placement = placements[index]
      if not placement then return nil end
      local source_x, source_y = tile_of(entity.position)
      local target_x, target_y = tile_of(placement)
      source_tiles[tile_key(source_x, source_y)] = true
      plan[#plan + 1] = {
        entity = entity,
        name = entity.name,
        amount = entity.amount,
        initial_amount = entity.initial_amount,
        source = {x = source_x, y = source_y},
        target = {x = target_x, y = target_y},
      }
    end
  end
  return plan, source_tiles
end

-- The resource staying on a target tile (not one being moved away), or nil.
local function resource_staying_at(surface, tile, source_tiles)
  local area = {{tile.x, tile.y}, {tile.x + 1, tile.y + 1}}
  for _, existing in pairs(surface.find_entities_filtered{area = area, type = "resource"}) do
    if not source_tiles[tile_key(tile_of(existing.position))] then return existing end
  end
  return nil
end

-- The same resource merges into what is already there; a different one blocks the whole move.
local function is_destination_blocked(surface, plan, source_tiles)
  for _, move in pairs(plan) do
    local existing = resource_staying_at(surface, move.target, source_tiles)
    if existing and existing.name ~= move.name then return true end
  end
  return false
end

-- Returns how many resources could not be created.
local function execute_move(surface, plan, source_tiles)
  local from, to = {}, {}
  -- Found before the sources go, while it is still known which resources stay.
  local merge_targets = {}
  for index, move in pairs(plan) do
    from[#from + 1] = move.source
    to[#to + 1] = move.target
    merge_targets[index] = resource_staying_at(surface, move.target, source_tiles)
  end
  for _, move in pairs(plan) do move.entity.destroy() end

  local failed_count = 0
  for index, move in pairs(plan) do
    local existing = merge_targets[index]
    if existing and existing.valid then
      existing.amount = math.min(MAX_RESOURCE_AMOUNT, existing.amount + move.amount)
    else
      local created = surface.create_entity{
        name = move.name,
        position = {move.target.x + 0.5, move.target.y + 0.5},
        amount = move.amount,
      }
      if not created then
        failed_count = failed_count + 1
        log("create_entity failed [name]=[" .. move.name .. "] [x]=[" .. move.target.x .. "] [y]=[" .. move.target.y .. "]")
      elseif move.initial_amount then
        created.initial_amount = move.initial_amount
      end
    end
  end
  refresh_mining_drills(surface, bounding_box_of_tiles(from))
  refresh_mining_drills(surface, bounding_box_of_tiles(to))
  return failed_count
end

local function has_other_surface(placements, surface_index)
  for _, placement in pairs(placements) do
    if placement.surface_index ~= surface_index then return true end
  end
  return false
end

-- On failure the selection and the preview in the cursor are kept, so the player can retry.
local function finish_move(player, selection, placements)
  if has_other_surface(placements, selection.surface_index) then
    warn(player, {"gizmo-message.resource-other-surface"})
    return
  end
  local plan, source_tiles = build_move_plan(selection, placements)
  if not plan then
    warn(player, {"gizmo-message.resource-placement-incomplete"})
    return
  end
  if #plan == 0 then
    clear_resource_selection(player.index)
    player.cursor_stack.set_stack{name = MOVE_TOOL, count = 1}
    warn(player, {"gizmo-message.resource-source-gone"})
    return
  end
  local surface = game.surfaces[selection.surface_index]
  if is_destination_blocked(surface, plan, source_tiles) then
    warn(player, {"gizmo-message.resource-destination-blocked"})
    return
  end
  if not try_pay(player, #plan) then return end

  -- Cleared before the cursor changes, so the cursor handler does not report a cancel.
  clear_resource_selection(player.index)
  player.cursor_stack.set_stack{name = MOVE_TOOL, count = 1}
  local failed_count = execute_move(surface, plan, source_tiles)
  local sum_x, sum_y = 0, 0
  for _, move in pairs(plan) do
    sum_x, sum_y = sum_x + move.target.x, sum_y + move.target.y
  end
  -- Tile corners to the middle of the tiles.
  on_done(player, MOVE_TOOL, {x = sum_x / #plan + 0.5, y = sum_y / #plan + 0.5})
  if failed_count > 0 then
    warn(player, {"gizmo-message.resource-move-partially-failed", failed_count})
    return
  end
  player.create_local_flying_text{text = {"gizmo-message.resources-moved", #plan}, create_at_cursor = true}
end

local function delete_resources(player, event)
  local resources = {}
  for _, entity in pairs(event.entities) do
    if entity.valid then resources[#resources + 1] = entity end
  end
  if #resources == 0 then
    warn(player, {"gizmo-message.no-resources"})
    return
  end
  if not try_pay(player, #resources) then return end
  for _, entity in pairs(resources) do entity.destroy() end
  local area = event.area
  on_done(player, DELETE_TOOL, {
    x = (area.left_top.x + area.right_bottom.x) / 2,
    y = (area.left_top.y + area.right_bottom.y) / 2,
  })
  refresh_mining_drills(event.surface, {
    {event.area.left_top.x, event.area.left_top.y},
    {event.area.right_bottom.x, event.area.right_bottom.y},
  })
  player.create_local_flying_text{text = {"gizmo-message.resources-deleted", #resources}, create_at_cursor = true}
end

-- Puts the tool in the player's hand, emptying it first. Returns whether it did.
function resource_tools.give_tool(player, tool)
  if not player.clear_cursor() then return false end
  player.cursor_stack.set_stack{name = tool, count = 1}
  return true
end

function resource_tools.on_selected_area(event)
  local player = game.get_player(event.player_index)
  if event.item == DELETE_TOOL then
    delete_resources(player, event)
  elseif event.item == MOVE_TOOL then
    capture_resources(player, event)
  end
end

-- Placing the marker blueprint creates one ghost per resource. Only their positions are needed;
-- the move runs on the next tick, once every marker of this placement is known.
function resource_tools.on_built_entity(event)
  local entity = event.entity
  if not is_resource_marker(entity) then return end
  local position = entity.position
  local surface_index = entity.surface.index
  -- Blueprint tags live on the ghost; event.tags covers instant (editor) building.
  local tags = entity.type == "entity-ghost" and entity.tags or event.tags
  entity.destroy()

  local resource_index = tags and tags.resource_index
  if not (storage.resource_selections[event.player_index] and resource_index) then return end
  local placement = storage.resource_placements[event.player_index]
  if not placement then
    placement = {tick = event.tick, placements = {}}
    storage.resource_placements[event.player_index] = placement
  end
  -- Drag-building stamps extra copies on later ticks; only the first stamp counts.
  if placement.tick ~= event.tick then return end
  placement.placements[resource_index] = {x = position.x, y = position.y, surface_index = surface_index}
end

-- Filtered by type because marker names are generated per resource; is_resource_marker narrows it.
resource_tools.BUILT_ENTITY_FILTERS = {
  {filter = "ghost_type", type = "simple-entity-with-owner"},
  {filter = "type", type = "simple-entity-with-owner"},
}

function resource_tools.on_tick(tick)
  if not next(storage.resource_placements) then return end
  for player_index, placement in pairs(storage.resource_placements) do
    if placement.tick < tick then
      storage.resource_placements[player_index] = nil
      local selection = storage.resource_selections[player_index]
      local player = game.get_player(player_index)
      if selection and player then finish_move(player, selection, placement.placements) end
    end
  end
end

-- Dropping the preview from the cursor (Q, picking another item) cancels the move.
function resource_tools.on_cursor_stack_changed(event)
  if not storage.resource_selections[event.player_index] then return end
  local player = game.get_player(event.player_index)
  local cursor = player.cursor_stack
  if cursor and cursor.valid_for_read and cursor.name == PLACER then return end
  clear_resource_selection(event.player_index)
  player.create_local_flying_text{text = {"gizmo-message.resource-move-cancelled"}, create_at_cursor = true}
end

return resource_tools
