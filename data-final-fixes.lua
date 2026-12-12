-- Runs last so resources added by other mods also get a marker: each resource's icon, so the
-- placement preview shows which ore lands where.
local MARKER_PREFIX = "gizmo-resource-marker-"
local DEFAULT_ICON_SIZE = 64
-- 90% of a tile (32 px), so neighbouring markers stay apart.
local MARKER_PIXELS = 32 * 0.9

local base_marker = data.raw["simple-entity-with-owner"]["gizmo-resource-marker"]

-- Icon files may carry mipmaps to the right; a size-limited sprite reads only the largest one.
local function icon_layers(resource)
  local icons = resource.icons
  if not icons and resource.icon then
    icons = {{icon = resource.icon, icon_size = resource.icon_size}}
  end
  if not icons then return nil end

  local layers = {}
  for _, icon in pairs(icons) do
    local size = icon.icon_size or DEFAULT_ICON_SIZE
    layers[#layers + 1] = {filename = icon.icon, size = size, tint = icon.tint, scale = MARKER_PIXELS / size}
  end
  return layers
end

local markers = {}
for name, resource in pairs(data.raw["resource"]) do
  local layers = icon_layers(resource)
  if layers then
    local marker = table.deepcopy(base_marker)
    marker.name = MARKER_PREFIX .. name
    marker.localised_name = {"entity-name.gizmo-resource-marker-of", resource.localised_name or {"entity-name." .. name}}
    marker.picture = {layers = layers}
    -- All markers share the generic item.
    marker.placeable_by = {item = "gizmo-resource-marker", count = 1}
    markers[#markers + 1] = marker
  end
end
data:extend(markers)
