local mock = dofile("tests/wowmock.lua")

local function load(ns, m, unknown)
  local create = _G.CreateFrame
  _G.CreateFrame = function()
    local frame = create()
    local register = frame.RegisterEvent
    function frame:RegisterEvent(event)
      if event == unknown then error("unknown event " .. event) end
      register(self, event)
    end
    function frame:UnregisterAllEvents() self.events = {} end
    m.logFrame = frame
    return frame
  end
  assert(loadfile("Services/DungeonLog.lua"))("Coinwise", ns)
  _G.CreateFrame = create
end

local place

local function boot(saved, unknown)
  _G.LOOT_ITEM_SELF = "You receive loot: %s."
  _G.INSTANCE_RESET_SUCCESS = "%s has been reset."
  _G.GetInstanceInfo = function()
    return place.name, place.kind, 1, "Normal", 5, 0, false, place.id, 5
  end
  _G.GetRepairAllCost = function() return 250, true end
  local ns, m = mock.boot({ saved = saved })
  load(ns, m, unknown)
  return ns, m
end

local function go(m, name, kind, id)
  place = { name = name, kind = kind, id = id }
  m.fire("PLAYER_ENTERING_WORLD", false, false)
end

local function mines(m) go(m, "Deadmines", "party", 36) end
local function world(m) go(m, "Azeroth", "none", 0) end

local function runs(ns)
  return ns.App.db.dungeonLog.runs
end

-- A booted addon standing in a dungeon.
local function inside(saved, unknown)
  local ns, m = boot(saved, unknown)
  mines(m)
  return ns, m
end

local function entries(ns, event)
  local found = {}
  for _, entry in ipairs(runs(ns)[#runs(ns)].entries) do
    if entry.e == event then found[#found + 1] = entry end
  end
  return found
end

-- Every string anywhere in the saved log.
local function text(value)
  if type(value) ~= "table" then return tostring(value) end
  local parts = {}
  for _, v in pairs(value) do parts[#parts + 1] = text(v) end
  return table.concat(parts, "\n")
end

local ZONES = { PLAYER_ENTERING_WORLD = true, ZONE_CHANGED_NEW_AREA = true }

test("a run starts and ends on its own", function()
  local ns, m = boot()
  eq(m.logFrame.events, ZONES)
  world(m)
  eq(ns.App.db.dungeonLog, nil)
  mines(m)
  eq(#runs(ns), 1)
  eq(m.logFrame.events.PLAYER_DEAD, true)
  eq(m.printed, { "Coinwise: noting this dungeon run to prepare the dungeon tracker. Notes stay on this computer." })
  m.advance(30)
  m.fire("PLAYER_DEAD")
  eq(entries(ns, "PLAYER_DEAD")[1].t, 30)
  world(m)
  m.advance(600)
  m.timers[#m.timers][2]()
  eq(runs(ns)[1].closed, true)
  eq(m.logFrame.events, ZONES)
  mines(m)
  eq(#runs(ns), 2)
  eq(#m.printed, 1)
end)

test("raids, battlegrounds and the open world are ignored", function()
  local ns, m = boot()
  go(m, "Molten Core", "raid", 409)
  go(m, "Warsong", "pvp", 489)
  world(m)
  m.fire("ZONE_CHANGED_NEW_AREA")
  eq(ns.App.db.dungeonLog, nil)
  eq(m.logFrame.events, ZONES)
end)

test("a corpse run or vendor trip continues the run", function()
  local ns, m = inside()
  world(m)
  m.advance(500)
  m.fire("PLAYER_UNGHOST")
  mines(m)
  m.advance(500)
  m.fire("PLAYER_DEAD")
  eq(#runs(ns), 1)
  eq(#entries(ns, "PLAYER_UNGHOST"), 1)
  eq(#entries(ns, "PLAYER_DEAD"), 1)
end)

test("a reset or another dungeon starts a new run, and two are kept", function()
  local ns, m = inside()
  world(m)
  m.fire("CHAT_MSG_SYSTEM", "Deadmines has been reset.")
  mines(m)
  eq(#runs(ns), 2)
  local second = runs(ns)[2]
  m.advance(5)
  go(m, "Stockade", "party", 34)
  eq(#runs(ns), 2)
  eq(runs(ns)[1], second)
  eq(runs(ns)[2].id, 34)
end)

test("a run survives a reload, but not a long logout", function()
  local ns, m = inside()
  m.fire("PLAYER_LOGOUT")
  local ns2, m2 = inside(ns.App.db)
  m2.fire("PLAYER_DEAD")
  eq(#runs(ns2), 1)
  eq(#entries(ns2, "PLAYER_DEAD"), 1)
  m2.fire("PLAYER_LOGOUT")
  runs(ns2)[1].leftAt = runs(ns2)[1].leftAt - 600
  local ns3 = inside(ns2.App.db)
  eq(#runs(ns3), 2)
end)

test("a secret instance type falls back to IsInInstance", function()
  local ns, m = boot()
  local hidden = { secret = true }
  _G.IsInInstance = function() return true, "raid" end
  go(m, "Molten Core", hidden, 409)
  eq(ns.App.db.dungeonLog, nil)
  _G.IsInInstance = function() return true, "party" end
  go(m, "Deadmines", hidden, 36)
  m.fire("ZONE_CHANGED_NEW_AREA")
  eq(#runs(ns), 1)
  eq(#entries(ns, "SECRET_INSTANCE_TYPE"), 1)
end)

test("the boss list and completion state are noted when the client has them", function()
  local ns, m = boot()
  _G.C_EncounterJournal = {
    GetInstanceForGameMap = function() return 63 end,
    IsEncounterComplete = function() return false end,
  }
  local bosses = { "Rhahk'Zor", "Edwin VanCleef" }
  _G.EJ_GetEncounterInfoByIndex = function(i) return bosses[i], "", 90 + i, 0, "", 63, 1000 + i end
  mines(m)
  eq(entries(ns, "EJ_BOSS")[2].a[3].v, "Edwin VanCleef")
  eq(entries(ns, "EJ_BOSS")[2].a[5].v, 1002)
  m.fire("ENCOUNTER_END", 1001, "Rhahk'Zor", 1, 5, 1)
  eq(#entries(ns, "IsEncounterComplete"), 4)
  eq(entries(ns, "GetInstanceLockTimeRemaining")[1].a[1], { y = "boolean", v = false })
  _G.C_EncounterJournal, _G.EJ_GetEncounterInfoByIndex = nil, nil
end)

test("secret values are marked and never touched", function()
  local ns, m = inside()
  -- Any comparison of length, concatenation or index on it raises.
  local hidden = setmetatable({ secret = true }, {
    __index = function() error("indexed") end, __concat = function() error("concatenated") end,
    __len = function() error("measured") end,
  })
  rawset(hidden, "secret", true)
  m.fire("BOSS_KILL", hidden, "Rhahk'Zor")
  m.fire("CHAT_MSG_SYSTEM", hidden)
  m.fire("CHAT_MSG_LOOT", hidden, hidden)
  m.loot = { { item = 10, sources = { hidden, 1 } } }
  m.fire("LOOT_OPENED", false, false)
  m.money = hidden
  m.fire("PLAYER_MONEY")
  local marked = { y = "table", s = true }
  eq(entries(ns, "BOSS_KILL")[1].a, { marked, { y = "string", v = "Rhahk'Zor" } })
  eq(entries(ns, "CHAT_MSG_SYSTEM")[1].a, { marked })
  eq(entries(ns, "CHAT_MSG_LOOT")[1].a, { marked, marked })
  eq(entries(ns, "LOOT_SLOT")[1].a[3], marked)
  eq(entries(ns, "PLAYER_MONEY")[1].a, { marked })
end)

test("other players' names, chat and GUIDs are not stored", function()
  local ns, m = inside()
  m.surname = "Ntress"
  m.unitName.party1 = "Grimbold"
  m.fire("CHAT_MSG_LOOT", "Grimbold receives loot: [Axe].", "Grimbold-Realm", "", "", "Grimbold")
  m.fire("CHAT_MSG_LOOT", "You receive loot: [Cloth].", "Tester Ntress", "", "", "Tester")
  m.fire("CHAT_MSG_SYSTEM", "Stranger has come online.")
  m.fire("CHAT_MSG_SYSTEM", "Deadmines has been reset.")
  m.fire("START_LOOT_ROLL", "Grimbold Player-1234-0ABCDEF Creature-0-1-0-2-644-0000AB")
  local all = text(ns.App.db.dungeonLog)
  for _, leak in ipairs({ "Grimbold", "Stranger", "Tester", "Ntress", "0ABCDEF", "0000AB", "Axe" }) do
    assert(not all:find(leak, 1, true), leak)
  end
  local loot = entries(ns, "CHAT_MSG_LOOT")
  eq(loot[1].a[1], { y = "string" })
  eq(loot[1].a[2], { y = "string", v = "player" })
  eq(loot[2].a[1].v, "You receive loot: [Cloth].")
  eq(loot[2].a[2].v, "self")
  eq(#entries(ns, "CHAT_MSG_SYSTEM"), 1)
  eq(entries(ns, "START_LOOT_ROLL")[1].a[1].v, "player Player Creature-0-1-0-2-644")
end)

test("instance, repair, money and durability notes", function()
  local ns, m = inside()
  m.fire("ZONE_CHANGED_NEW_AREA")
  m.fire("MERCHANT_SHOW")
  m.money = m.money + 40
  m.fire("PLAYER_MONEY")
  m.fire("UPDATE_INVENTORY_DURABILITY")
  m.fire("UPDATE_INVENTORY_DURABILITY")
  m.advance(61)
  m.fire("UPDATE_INVENTORY_DURABILITY")
  eq(entries(ns, "GetInstanceInfo")[2].a[1], { y = "string", v = "Deadmines" })
  eq(entries(ns, "GetRepairAllCost")[1].a[1], { y = "number", v = 250 })
  eq(entries(ns, "PLAYER_MONEY")[1].a, { { y = "number", v = 40 } })
  eq(#entries(ns, "UPDATE_INVENTORY_DURABILITY"), 2)
end)

test("a full run stops quietly", function()
  local ns, m = inside()
  for _ = 1, 3005 do m.fire("PLAYER_DEAD") end
  eq(#runs(ns)[1].entries, 3000)
  eq(m.logFrame.events, ZONES)
  mines(m)
  eq(#runs(ns), 1)
  eq(#m.printed, 1)
end)

test("an event the client does not know is recorded, not fatal", function()
  local ns, m = inside(nil, "UPDATE_INVENTORY_DURABILITY")
  eq(runs(ns)[1].failed, { "UPDATE_INVENTORY_DURABILITY" })
  m.fire("QUEST_TURNED_IN", 1, 2, 3)
  eq(#entries(ns, "QUEST_TURNED_IN"), 1)
end)
