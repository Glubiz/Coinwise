local _, ns = ...

local Tracker = {}
ns.LootTracker = Tracker

local COIN_GRACE = 1.5
local money, lootClosedAt = nil, nil
local lootOpen, atCounter, counterClosedAt = false, {}, nil
-- Money and goods of a trade or a counter can arrive just after it closed.
local COUNTER_GRACE = 2
-- Counters dropped without their CLOSED, for the dungeon log.
local stale = {}
-- Source GUIDs stay in memory only: they are obfuscated per session.
-- seen[corpse][item] is how many were counted but not yet taken, so a reopened window adds nothing and skinning does.
local seen, seenNodes, slotted = {}, {}, {}
-- Slots the client names no source for, counted only once they are actually taken.
local unsourced = {}

local function secret(value)
  return ns.Events.secret(value)
end

-- "Creature"/"GameObject"/"Vehicle" GUIDs carry the NPC or object ID in the sixth field.
function Tracker.sourceID(guid)
  if not guid or secret(guid) then return nil end
  local kind, id = guid:match("^(%a+)%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)%-")
  return kind, tonumber(id)
end

-- The client does not always send CLOSED, and no counter stays open through a loading screen, a new zone or looting.
local function closeCounters()
  for counter in pairs(atCounter) do stale[counter] = true end
  atCounter = {}
end

local function changed()
  ns.Events.fire("SESSION_UPDATED", Tracker.session)
end

-- The session loot counts for: none inside a dungeon.
local function farming()
  return not ns.DungeonRuns.inside() and Tracker.session or nil
end

-- True while money and goods come from a merchant, the mail, a trade or the auction house.
function Tracker.atCounter()
  return next(atCounter) ~= nil or (counterClosedAt ~= nil and GetTime() - counterClosedAt <= COUNTER_GRACE)
end

function Tracker.start(farm)
  if Tracker.session then Tracker.stop() end
  if not farm then
    local place = ns.Waypoint.here()
    if not place then return false, "Coinwise cannot tell where you are here." end
    local custom = ns.Farms.custom(place, ns.App.context())
    ns.App.db.customFarms[custom.key] = ns.App.db.customFarms[custom.key] or custom
    farm = ns.App.db.customFarms[custom.key]
  end
  Tracker.farm = farm
  Tracker.session = ns.Session.new(farm.key, time())
  if ns.DungeonRuns.inside() then
    Tracker.session:pause(time())
    Tracker.session.forDungeon = true
  end
  money = GetMoney()
  changed()
  return true
end

function Tracker.stop()
  if not Tracker.session then return end
  Tracker.session:store(ns.App.db.farms, time())
  Tracker.session, Tracker.farm = nil, nil
  changed()
end

-- Pauses a running session and resumes a paused one; inside a dungeon that decides whether it goes on outside.
function Tracker.pause()
  local session = Tracker.session
  if not session then return end
  if ns.DungeonRuns.inside() then
    session.forDungeon = not session.forDungeon or nil
    return changed()
  end
  if session.pausedAt then session:resume(time()) else session:pause(time()) end
  changed()
end

-- A dungeon pauses farming, which goes on outside.
local inDungeon = false
ns.Events.listen("DUNGEON_UPDATED", function()
  local before, session = inDungeon, Tracker.session
  inDungeon = ns.DungeonRuns.inside()
  if not session or before == inDungeon then return end
  if inDungeon and not session.pausedAt then
    session:pause(time())
    session.forDungeon = true
  elseif not inDungeon and session.forDungeon then
    session:resume(time())
    session.forDungeon = nil
  end
  changed()
end)

local function observe(npcID, guid)
  local observed = ns.App.db.observed
  local entry = observed[npcID] or { corpses = 0, money = 0, loot = {} }
  observed[npcID] = entry
  local place = ns.Waypoint.here()
  if place then
    entry.zone, entry.mapID, entry.x, entry.y = place.zone, place.mapID, place.x, place.y
  end
  local target = UnitGUID("target")
  if target and not secret(target) and target == guid then
    local name = UnitName("target")
    if name and not secret(name) then entry.name = name end
  end
  entry.t = time()
  return entry
end

local function slotSources(slot)
  local raw = { GetLootSourceInfo(slot) }
  local sources = {}
  for i = 1, #raw, 2 do
    local guid, qty = raw[i], raw[i + 1]
    local kind, id = Tracker.sourceID(guid)
    if id and qty and not secret(qty) then sources[#sources + 1] = { guid = guid, kind = kind, id = id, qty = qty } end
  end
  return sources
end

local function slotItem(slot)
  local link = GetLootSlotLink(slot)
  if not link or secret(link) then return nil end
  local itemID = tonumber(link:match("item:(%d+)"))
  if itemID then ns.Items.get(itemID) end
  return itemID
end

local function readLoot()
  local inInstance = IsInInstance()
  local session = farming()
  local corpses, sources, added, fresh, unmatched = {}, {}, {}, {}, {}

  for slot = 1, GetNumLootItems() do
    local isCoin = select(10, GetLootSlotInfo(slot))
    local itemID = not isCoin and slotItem(slot)
    local found = slotSources(slot)
    if #found == 0 and itemID then unsourced[slot] = { itemID, (select(3, GetLootSlotInfo(slot))) } end
    slotted[slot] = { itemID = itemID, sources = found }
    for _, source in ipairs(found) do
      local node = source.kind == "GameObject"
      local left = seen[source.guid]
      local qty = source.qty
      -- What was counted before is matched against this window's slots first.
      if left and itemID and not node then
        local key = source.guid .. ":" .. itemID
        unmatched[key] = unmatched[key] or left[itemID] or 0
        local matched = math.min(qty, unmatched[key])
        unmatched[key], qty = unmatched[key] - matched, qty - matched
      end
      local counted = (node and seenNodes[source.guid]) or (left and (not itemID or qty == 0))
      if not counted then
        sources[source.guid] = source
        if not left then fresh[source.guid] = true end
        if not node and not inInstance and corpses[source.guid] == nil then
          if left then
            corpses[source.guid] = ns.App.db.observed[source.id] or false
          else
            corpses[source.guid] = observe(source.id, source.guid)
            corpses[source.guid].corpses = corpses[source.guid].corpses + 1
          end
        end
        local entry = corpses[source.guid]
        if entry and isCoin then entry.money = entry.money + qty end
        if itemID then
          added[source.guid] = added[source.guid] or {}
          added[source.guid][itemID] = (added[source.guid][itemID] or 0) + qty
          if entry then entry.loot[itemID] = (entry.loot[itemID] or 0) + qty end
          if session then session:loot(itemID, qty) end
        end
      end
    end
  end

  -- A node is looted again with every hit; a creature is a corpse and a kill only the first time.
  for guid, source in pairs(sources) do
    if source.kind == "GameObject" then
      seenNodes[guid] = true
    else
      seen[guid] = seen[guid] or {}
      for itemID, n in pairs(added[guid] or {}) do seen[guid][itemID] = (seen[guid][itemID] or 0) + n end
    end
    -- Session counts each key once, so a node hit again is still one.
    if session and fresh[guid] then session:kill(guid) end
  end
  if session then changed() end
end

ns.Events.on("LOOT_READY", function()
  closeCounters()
  lootOpen = true
  readLoot()
end)

ns.Events.on("LOOT_CLOSED", function()
  lootOpen, seenNodes, unsourced, slotted = false, {}, {}, {}
  lootClosedAt = GetTime()
end)

ns.Events.on("LOOT_SLOT_CLEARED", function(slot)
  local cleared = slotted[slot]
  if cleared and cleared.itemID then
    for _, source in ipairs(cleared.sources) do
      local left = seen[source.guid]
      if left then left[cleared.itemID] = math.max(0, (left[cleared.itemID] or 0) - source.qty) end
    end
  end
  local taken, session = unsourced[slot], farming()
  if not taken or not session or secret(taken[2]) then return end
  unsourced[slot] = nil
  session:loot(taken[1], taken[2])
  changed()
end)

ns.Events.on("PARTY_KILL", function(_, target)
  local session = Tracker.session
  if not session or IsInInstance() or not Tracker.sourceID(target) then return end
  session:kill(target)
  changed()
end)

-- Only coin that arrives with a loot window is farm income; vendors, mail and repairs are not.
ns.Events.on("PLAYER_MONEY", function()
  local now = GetMoney()
  if secret(now) then
    money = nil
    return
  end
  local delta = money and now - money or 0
  money = now
  local session = farming()
  if not session or delta <= 0 or next(atCounter) then return end
  if not lootOpen and not (lootClosedAt and GetTime() - lootClosedAt <= COIN_GRACE) then return end
  session:money(delta)
  changed()
end)

for _, counter in ipairs({ "MERCHANT", "MAIL", "TRADE", "AUCTION_HOUSE" }) do
  ns.Events.on(counter .. "_SHOW", function() atCounter[counter] = true end)
  ns.Events.on(counter .. "_CLOSED", function() atCounter[counter], counterClosedAt = nil, GetTime() end)
end

ns.Events.on("PLAYER_ENTERING_WORLD", closeCounters)
ns.Events.on("ZONE_CHANGED_NEW_AREA", closeCounters)

-- The counters open now, and those that never closed.
function Tracker.openCounters()
  local names = {}
  for counter in pairs(stale) do names[counter] = true end
  for counter in pairs(atCounter) do names[counter] = true end
  return unpack(ns.Stats.sortedKeys(names))
end

ns.Events.on("PLAYER_LOGOUT", Tracker.stop)
