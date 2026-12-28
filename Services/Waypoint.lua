local _, ns = ...

local Waypoint = {}
ns.Waypoint = Waypoint

-- Azeroth
local WORLD = 947

local function zoneID(name)
  for _, map in ipairs(C_Map.GetMapChildrenInfo(WORLD, Enum.UIMapType.Zone, true) or {}) do
    if map.name == name then return map.mapID end
  end
end

-- Where the player stands, x and y in percent like the farm data.
function Waypoint.here()
  local mapID = C_Map.GetBestMapForUnit("player")
  if not mapID then return nil end
  local info = C_Map.GetMapInfo(mapID)
  local place = { mapID = mapID, zone = info and info.name, subzone = GetSubZoneText() }
  local position = C_Map.GetPlayerMapPosition(mapID, "player")
  if not position then return place end
  local x, y = position.x, position.y
  if ns.Events.secret(x) or ns.Events.secret(y) then return place end
  place.x, place.y = math.floor(x * 1000 + 0.5) / 10, math.floor(y * 1000 + 0.5) / 10
  return place
end

function Waypoint.set(farm)
  if not farm.x or not farm.y then return false end
  local mapID = farm.mapID or zoneID(farm.zone)
  if not mapID or not C_Map.CanSetUserWaypointOnMap(mapID) then return false end
  return C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, farm.x / 100, farm.y / 100)) == true
end
