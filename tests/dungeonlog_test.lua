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

local function boot(saved, unknown)
  _G.LOOT_ITEM_SELF = "You receive loot: %s."
  _G.INSTANCE_RESET_SUCCESS = "%s has been reset."
  _G.GetInstanceInfo = function() return "Deadmines", "party", 1, "Normal", 5, 0, false, 36, 5 end
  _G.GetRepairAllCost = function() return 250, true end
  local ns, m = mock.boot({ saved = saved })
  load(ns, m, unknown)
  return ns, m
end

local function entries(ns, event)
  local found = {}
  for _, entry in ipairs(ns.App.db.dungeonLog.entries) do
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

test("the dungeon log is off until asked for, and toggles", function()
  local ns, m = boot()
  m.fire("PLAYER_DEAD")
  eq(ns.App.db.dungeonLog, nil)
  eq(m.logFrame.events, {})
  ns.DungeonLog.toggle()
  m.advance(7)
  m.fire("PLAYER_DEAD")
  eq(ns.App.db.dungeonLog.entries, { { t = 7, e = "PLAYER_DEAD", a = {} } })
  ns.DungeonLog.toggle()
  m.fire("PLAYER_DEAD")
  eq(#ns.App.db.dungeonLog.entries, 1)
  eq(m.logFrame.events, {})
  assert(m.printed[#m.printed]:find("1 notes", 1, true))
  ns.DungeonLog.toggle()
  eq(ns.App.db.dungeonLog.entries, {})
end)

test("secret values are marked and never touched", function()
  local ns, m = boot()
  -- Any comparison of length, concatenation or index on it raises.
  local hidden = setmetatable({ secret = true }, {
    __index = function() error("indexed") end, __concat = function() error("concatenated") end,
    __len = function() error("measured") end,
  })
  rawset(hidden, "secret", true)
  ns.DungeonLog.toggle()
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
  local ns, m = boot()
  m.surname = "Ntress"
  m.unitName.party1 = "Grimbold"
  ns.DungeonLog.toggle()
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
  local ns, m = boot()
  ns.DungeonLog.toggle()
  m.fire("ZONE_CHANGED_NEW_AREA")
  m.fire("MERCHANT_SHOW")
  m.money = m.money + 40
  m.fire("PLAYER_MONEY")
  m.fire("UPDATE_INVENTORY_DURABILITY")
  m.fire("UPDATE_INVENTORY_DURABILITY")
  m.advance(61)
  m.fire("UPDATE_INVENTORY_DURABILITY")
  eq(entries(ns, "GetInstanceInfo")[1].a[1], { y = "string", v = "Deadmines" })
  eq(entries(ns, "GetRepairAllCost")[1].a[1], { y = "number", v = 250 })
  eq(entries(ns, "PLAYER_MONEY")[1].a, { { y = "number", v = 40 } })
  eq(#entries(ns, "UPDATE_INVENTORY_DURABILITY"), 2)
end)

test("a full log stops itself", function()
  local ns, m = boot()
  ns.DungeonLog.toggle()
  for _ = 1, 3005 do m.fire("PLAYER_DEAD") end
  eq(#ns.App.db.dungeonLog.entries, 3000)
  eq(ns.App.db.dungeonLog.on, false)
  eq(m.logFrame.events, {})
  assert(m.printed[#m.printed]:find("full", 1, true))
end)

test("the log stays on across a reload", function()
  local ns, m = boot()
  ns.DungeonLog.toggle()
  m.fire("PLAYER_DEAD")
  local ns2, m2 = boot(ns.App.db)
  m2.fire("PLAYER_LOGIN")
  m2.fire("PLAYER_ALIVE")
  eq(#ns2.App.db.dungeonLog.entries, 2)
end)

test("an event the client does not know is recorded, not fatal", function()
  local ns, m = boot(nil, "UPDATE_INVENTORY_DURABILITY")
  ns.DungeonLog.toggle()
  eq(ns.App.db.dungeonLog.failed, { "UPDATE_INVENTORY_DURABILITY" })
  m.fire("QUEST_TURNED_IN", 1, 2, 3)
  eq(#entries(ns, "QUEST_TURNED_IN"), 1)
end)
