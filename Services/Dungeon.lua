local _, ns = ...

-- What tells one dungeon run from the next, for the tracker and the log.
local Dungeon = {}
ns.Dungeon = Dungeon

-- A corpse run or a vendor trip shorter than this continues the run.
Dungeon.GRACE = 600

function Dungeon.literal(text)
  return (text:gsub("%p", "%%%0"))
end

-- Compares a chat line with one of the client's own formats: its number, the whole line when it has none, or nil.
function Dungeon.match(text, globalName)
  local format = _G[globalName]
  if not format then return nil end
  local pattern = Dungeon.literal((format:gsub("%%%d?%$?s", "\1"):gsub("%%%d?%$?d", "\2")))
  return text:match("^" .. pattern:gsub("\1", ".+"):gsub("\2", "(%%d+)") .. "$")
end

-- Whether this is a 5-man dungeon, its map ID, whether the client hid the instance type, and its name.
function Dungeon.place()
  local name, kind, _, _, _, _, _, mapID = GetInstanceInfo()
  local secret = ns.Events.secret
  local hidden = secret(kind)
  if hidden then kind = select(2, IsInInstance()) end
  if secret(mapID) then mapID = nil end
  if secret(name) then name = nil end
  return not secret(kind) and kind == "party", mapID, hidden, name
end

function Dungeon.expired(run)
  return run.leftAt and time() - run.leftAt >= Dungeon.GRACE
end

-- True when entering now, or being in this instance, cannot be the same run.
function Dungeon.another(run, mapID)
  return (run.leftAt and run.reset) or (mapID and run.id and mapID ~= run.id)
end
