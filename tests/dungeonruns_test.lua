local mock = dofile("tests/wowmock.lua")

local BOSS, OTHER = 1001, 1002

local function go(m, name, kind, id)
  m.place, m.instance = { name = name, kind = kind, id = id }, kind ~= "none"
  m.fire("PLAYER_ENTERING_WORLD", false, false)
end

local function mines(m) go(m, "Deadmines", "party", 36) end
local function world(m) go(m, "Azeroth", "none", 0) end

local function runs(ns)
  return ns.App.char().dungeons.runs
end

local function last(ns)
  return runs(ns)[#runs(ns)]
end

local function item(m, id, spec)
  spec = spec or {}
  m.itemInfo[id] = { name = spec.name or "Thing " .. id, stack = spec.stack, vendor = spec.vendor or 100, bind = spec.bind }
  m.quality[id] = spec.quality or 1
end

local function link(id, name)
  return "|cff1eff00|Hitem:" .. id .. "::::::1200:::|h[" .. (name or "Thing " .. id) .. "]|h|r"
end

local function get(m, id, qty, name)
  m.fire("CHAT_MSG_LOOT", "You receive loot: " .. link(id, name) .. (qty and "x" .. qty or "") .. ".", "Tester")
end

local function money(m, delta)
  m.money = m.money + delta
  m.fire("PLAYER_MONEY")
end

local function kill(m, id)
  m.fire("ENCOUNTER_END", id or BOSS, "Boss " .. (id or BOSS), 1, 5, 1)
end

local function inside(saved)
  local ns, m = mock.boot({ saved = saved })
  item(m, 10)
  -- Something is always worn; nothing at all means the client has not loaded the bags.
  m.worn[2] = 5
  mines(m)
  return ns, m
end

-- One finished run of `seconds` that brought `coin`.
local function finished(ns, m, seconds, coin)
  mines(m)
  m.advance(seconds)
  if coin then money(m, coin) end
  ns.DungeonRuns.complete()
  world(m)
end

local function dungeon(ns, i)
  return ns.DungeonRuns.dungeons()[i or 1]
end

local HIDDEN = setmetatable({ secret = true }, { __index = function() error("indexed") end,
  __concat = function() error("concatenated") end, __len = function() error("measured") end })

test("a run starts on entering, not in raids or the world, and is unfinished after ten minutes away", function()
  local ns, m = mock.boot()
  world(m)
  go(m, "Molten Core", "raid", 409)
  eq({ ns.DungeonRuns.current(), ns.DungeonRuns.counting() }, {})
  mines(m)
  local run = ns.DungeonRuns.current()
  eq({ run.name, run.id, run.start, run.size }, { "Deadmines", 36, m.now, 1 })
  money(m, 500)
  m.advance(900)
  world(m)
  m.advance(599)
  eq(ns.DungeonRuns.current() == run, true)
  m.advance(1)
  for _, timer in ipairs(m.timers) do timer[2]() end
  eq({ ns.DungeonRuns.current(), run.state, run.leftAt - run.start }, { nil, "unfinished", 900 })
end)

test("a corpse run continues the run and loot outside does not count", function()
  local ns, m = inside()
  world(m)
  m.advance(400)
  get(m, 10)
  money(m, 50)
  mines(m)
  get(m, 10, 2)
  eq({ #runs(ns), last(ns).items[10].n, last(ns).coin, last(ns).leftAt }, { 1, 2, 0 })
end)

test("a reload continues the run, a day away does not", function()
  local ns, m = inside()
  get(m, 10)
  m.fire("PLAYER_LOGOUT")
  local ns2, m2 = mock.boot({ saved = ns.App.db })
  m2.place, m2.instance = { name = "Deadmines", kind = "party", id = 36 }, true
  m2.fire("PLAYER_ENTERING_WORLD", false, true)
  get(m2, 10)
  eq({ #runs(ns2), last(ns2).items[10].n }, { 1, 2 })
  m2.fire("PLAYER_LOGOUT")
  m2.advance(86400)
  m2.fire("PLAYER_ENTERING_WORLD", true, false)
  eq({ #runs(ns2), runs(ns2)[1].state, last(ns2).open }, { 2, "unfinished", true })
end)

test("two dungeons in a row and a reset are new runs", function()
  local ns, m = inside()
  get(m, 10)
  m.advance(300)
  go(m, "Stockade", "party", 34)
  eq({ #runs(ns), runs(ns)[1].state, last(ns).name }, { 2, "unfinished", "Stockade" })
  get(m, 10)
  world(m)
  m.fire("CHAT_MSG_SYSTEM", HIDDEN)
  m.fire("CHAT_MSG_SYSTEM", "Stockade has been reset.")
  go(m, "Stockade", "party", 34)
  eq({ #runs(ns), last(ns).items }, { 3, {} })
end)

test("a short empty visit is not kept", function()
  local ns, m = inside()
  m.advance(60)
  go(m, "Stockade", "party", 34)
  eq({ #runs(ns), last(ns).id }, { 1, 34 })
end)

test("only your own loot counts, once, with its number", function()
  local ns, m = inside()
  m.fire("CHAT_MSG_LOOT", "Grimbold receives loot: " .. link(10) .. "x5.", "Grimbold")
  m.fire("CHAT_MSG_LOOT", "You receive item: " .. link(10) .. ".", "Tester")
  m.fire("CHAT_MSG_LOOT", "You create: " .. link(10) .. ".", "Tester")
  get(m, 10)
  get(m, 10, 20)
  m.slots = { { itemID = 10, stackCount = 21 } }
  m.fire("BAG_UPDATE_DELAYED")
  eq(last(ns).items[10], { n = 21, q = 1 })
end)

test("with full bags and auto-loot, what stays on the corpse does not count", function()
  local ns, m = inside()
  m.loot = { { item = 10, sources = { "Creature-0-1-0-2-100-000001", 3 } } }
  m.fire("LOOT_READY", true)
  m.fire("LOOT_CLOSED")
  eq(last(ns).items, {})
  m.fire("LOOT_READY", true)
  get(m, 10, 3)
  m.fire("LOOT_CLOSED")
  eq(last(ns).items[10].n, 3)
end)

test("hidden chat falls back to the bags, never both", function()
  local ns, m = inside()
  item(m, 11)
  m.slots = { { itemID = 10, stackCount = 2 } }
  m.fire("BAG_UPDATE_DELAYED")
  m.fire("CHAT_MSG_LOOT", HIDDEN, HIDDEN)
  eq(last(ns).items[10].n, 2, "the bags changed before the hidden line")
  m.slots[2] = { itemID = 11, stackCount = 1 }
  m.fire("CHAT_MSG_LOOT", HIDDEN, HIDDEN)
  m.fire("BAG_UPDATE_DELAYED")
  get(m, 11)
  eq({ last(ns).items[10].n, last(ns).items[11].n }, { 2, 1 })
end)

test("readable loot already counted is not counted again when chat becomes hidden", function()
  local ns, m = inside()
  get(m, 10, 2)
  m.fire("CHAT_MSG_LOOT", HIDDEN, HIDDEN)
  m.slots = { { itemID = 10, stackCount = 2 } }
  m.fire("BAG_UPDATE_DELAYED")
  eq(last(ns).items[10].n, 2)
  local ns2, m2 = inside()
  m2.slots = { { itemID = 10, stackCount = 2 } }
  m2.fire("BAG_UPDATE_DELAYED")
  get(m2, 10, 2)
  m2.fire("CHAT_MSG_LOOT", HIDDEN, HIDDEN)
  eq(last(ns2).items[10].n, 2)
end)

test("the bag count leaves out gear changes, purchases, mail, trades, quests and crafts", function()
  local ns, m = inside()
  m.worn[1] = 10
  m.fire("BAG_UPDATE_DELAYED")
  m.fire("CHAT_MSG_LOOT", HIDDEN, HIDDEN)
  last(ns).items = {}
  local n = 0
  local function gain()
    n = n + 1
    m.slots[n] = { itemID = 10, stackCount = 1 }
    m.fire("BAG_UPDATE_DELAYED")
    m.advance(10)
  end
  m.worn[1] = nil
  gain()
  for _, counter in ipairs({ "MERCHANT", "MAIL", "TRADE", "AUCTION_HOUSE" }) do
    m.fire(counter .. "_SHOW")
    m.fire(counter .. "_CLOSED")
    gain()
  end
  m.fire("QUEST_TURNED_IN", 1, 2, 3)
  gain()
  ns.App.char().recipes[77] = { id = 77, itemID = 10, min = 1, reagents = {} }
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 77)
  gain()
  eq(last(ns).items, {})
  gain()
  eq(last(ns).items[10].n, 1)
end)

test("coins count except at a counter", function()
  local ns, m = inside()
  money(m, 100)
  money(m, -40)
  m.fire("TRADE_SHOW")
  money(m, 1000)
  m.fire("TRADE_CLOSED")
  money(m, 1000)
  m.advance(5)
  money(m, 7)
  local plain = m.money
  m.money = HIDDEN
  m.fire("PLAYER_MONEY")
  m.fire("PLAYER_MONEY")
  m.money = plain
  m.fire("PLAYER_MONEY")
  eq(last(ns).coin, 107)
end)

test("Complete stops the time, loot counts until leaving, and coming back is a new run", function()
  local ns, m = inside()
  m.advance(1200)
  ns.DungeonRuns.complete()
  m.advance(120)
  get(m, 10)
  local run = last(ns)
  eq({ run.state, ns.Runs.seconds(run, m.now), run.items[10].n }, { "done", 1200, 1 })
  world(m)
  eq({ run.open, run.leftAt - run.start }, { nil, 1320 })
  mines(m)
  eq(#runs(ns), 2)
end)

test("ten minutes after Complete the run ends, and staying inside starts no other", function()
  local ns, m = inside()
  m.advance(1200)
  ns.DungeonRuns.complete()
  m.advance(700)
  m.fire("ZONE_CHANGED_NEW_AREA")
  eq({ #runs(ns), ns.DungeonRuns.current(), last(ns).leftAt - last(ns).start }, { 1, nil, 1200 })
  ns.DungeonRuns.start()
  eq({ #runs(ns), last(ns).open }, { 2, true })
end)

test("a last boss is learned from Complete and then completes the run by itself", function()
  local ns, m = inside()
  kill(m, OTHER)
  m.advance(600)
  kill(m)
  m.advance(299)
  ns.DungeonRuns.complete()
  eq(ns.App.db.dungeonBosses, { [36] = { [BOSS] = "Boss 1001" } })
  world(m)
  mines(m)
  kill(m, OTHER)
  eq(last(ns).state, nil)
  m.fire("ENCOUNTER_END", BOSS, "Boss", 1, 5, 0)
  eq(last(ns).state, nil, "a wipe")
  m.fire("ENCOUNTER_END", HIDDEN, HIDDEN, 1, 5, HIDDEN)
  kill(m)
  eq({ last(ns).state, last(ns).how }, { "done", "boss" })
end)

test("a boss killed more than five minutes before teaches nothing", function()
  local ns, m = inside()
  kill(m)
  m.advance(301)
  ns.DungeonRuns.complete()
  eq({ last(ns).state, ns.App.db.dungeonBosses }, { "done", {} })
end)

test("each wing has its own last boss and its own average", function()
  local ns, m = inside()
  for _, boss in ipairs({ BOSS, OTHER }) do
    mines(m)
    m.advance(600)
    kill(m, boss)
    ns.DungeonRuns.complete()
    world(m)
  end
  local names = {}
  for _, group in ipairs(ns.DungeonRuns.dungeons()) do names[#names + 1] = group.name end
  table.sort(names)
  eq(names, { "Deadmines, Boss 1001", "Deadmines, Boss 1002" })
  for _, boss in ipairs({ OTHER, BOSS }) do
    mines(m)
    kill(m, boss)
    eq(last(ns).state, "done")
    world(m)
  end
end)

test("a wrong completion is corrected, going on or afterwards, and its boss forgotten", function()
  local ns, m = inside()
  ns.App.db.dungeonBosses[36] = { [BOSS] = "Boss" }
  m.advance(300)
  kill(m)
  ns.DungeonRuns.goOn()
  eq({ last(ns).state, last(ns).doneAt, next(ns.App.db.dungeonBosses[36]) }, {})
  kill(m)
  eq(last(ns).state, nil)
  ns.DungeonRuns.complete()
  world(m)
  local run = last(ns)
  eq(ns.App.db.dungeonBosses[36][BOSS], "Boss 1001")
  ns.DungeonRuns.change(run)
  eq({ run.state, next(ns.App.db.dungeonBosses[36]) }, { "unfinished" })
  ns.DungeonRuns.change(run)
  eq({ run.state, ns.Runs.seconds(run, 0), ns.App.db.dungeonBosses[36][BOSS] }, { "done", 300, "Boss 1001" })
end)

test("the game's own completion signal completes the run and teaches nothing", function()
  local ns, m = inside()
  kill(m)
  m.fire("LFG_COMPLETION_REWARD")
  eq({ last(ns).state, ns.App.db.dungeonBosses }, { "done", {} })
end)

test("a clock moved back neither stretches nor shrinks a run", function()
  local ns, m = inside()
  m.advance(600)
  kill(m)
  m.now = m.now - 7200
  eq(ns.DungeonRuns.live().seconds, 600)
  m.advance(60)
  ns.DungeonRuns.complete()
  eq({ ns.Runs.seconds(last(ns), 0), last(ns).boss.id }, { 660, BOSS })
end)

test("the farm tracker and a run never count the same loot, and farming waits", function()
  local ns, m = mock.boot()
  item(m, 10)
  ns.LootTracker.start({ key = "mob:x", kind = "mob", name = "X", zone = "Durotar", drops = {} })
  local session = ns.LootTracker.session
  local function loot(spawn)
    m.loot = { { item = 10, sources = { "Creature-0-1-0-2-100-" .. spawn, 1 } } }
    m.fire("LOOT_READY", true)
    get(m, 10)
    money(m, 5)
    m.fire("LOOT_CLOSED")
  end
  loot("0A")
  m.advance(100)
  mines(m)
  m.advance(900)
  eq({ session.pausedAt ~= nil, session:seconds(m.now) }, { true, 100 })
  loot("0B")
  eq({ session.items[10], session.coin, last(ns).items[10].n, last(ns).coin }, { 1, 5, 1, 5 })
  world(m)
  loot("0C")
  eq({ session.items[10], session.coin, last(ns).items[10].n, last(ns).coin }, { 2, 10, 1, 5 })
end)

test("farming that waited for a dungeon goes on after it; one paused by hand stays paused", function()
  local ns, m = mock.boot()
  local farm = { key = "mob:x", kind = "mob", name = "X", zone = "Durotar", drops = {} }
  ns.LootTracker.start(farm)
  mines(m)
  world(m)
  eq(ns.LootTracker.session.pausedAt, nil)
  ns.LootTracker.pause()
  mines(m)
  world(m)
  eq(ns.LootTracker.session.pausedAt ~= nil, true)
end)

test("averages: finished runs only, gold per hour over all of them by the clock", function()
  local ns, m = mock.boot()
  finished(ns, m, 1200, 10000)
  m.advance(300)
  finished(ns, m, 1800, 20000)
  eq({ dungeon(ns).finished, dungeon(ns).gph }, { 2 })
  m.advance(601)
  finished(ns, m, 1500, 30000)
  local d = dungeon(ns)
  -- 4500 s of runs and one gap of 300 s; the one of 601 s does not count.
  eq({ d.gold, d.done, d.gph }, { 20000, 1500, 60000 * 3600 / 4800 })
  mines(m)
  m.advance(1200)
  money(m, 2000)
  ns.DungeonRuns.early()
  world(m)
  d = dungeon(ns)
  eq({ d.finished, d.other, d.gold, d.done }, { 3, 1, 20000, 1500 })
  eq(d.gph, math.floor(62000 * 3600 / 6000))
  m.advance(30 * 86400)
  eq(dungeon(ns), nil)
end)

test("no more than five entries an hour are assumed, for the bar too", function()
  local ns, m = mock.boot()
  for _ = 1, 3 do finished(ns, m, 300, 10000) end
  eq(dungeon(ns).gph, 50000)
  mines(m)
  m.advance(60)
  money(m, 10000)
  eq(ns.DungeonRuns.live().gph, 50000)
end)

test("best gold per hour first, too few runs last", function()
  local ns, m = mock.boot()
  local function visit(id, coin, times)
    for _ = 1, times do
      go(m, "Dungeon " .. id, "party", id)
      m.advance(1200)
      money(m, coin)
      ns.DungeonRuns.complete()
      world(m)
      m.advance(1000)
    end
  end
  visit(1, 1000, 3)
  visit(2, 9000, 3)
  visit(3, 99000, 2)
  local order = {}
  for i, group in ipairs(ns.DungeonRuns.dungeons()) do order[i] = group.name end
  eq(order, { "Dungeon 2", "Dungeon 1", "Dungeon 3" })
end)

test("gear is counted by quality and valued at what a vendor lists", function()
  local ns, m = mock.boot()
  item(m, 20, { stack = 1, quality = 2, bind = 2, vendor = 500 })
  item(m, 21, { stack = 1, quality = 3, bind = 1, vendor = 700 })
  item(m, 22, { stack = 1, quality = 4, bind = 2, vendor = 900 })
  item(m, 23, { quality = 2, vendor = 40 })
  mines(m)
  get(m, 20, 2)
  get(m, 21)
  get(m, 22)
  get(m, 23, 5)
  ns.App.db.vendorSeen[23], ns.App.db.vendorSold[23] = 40, { t = m.now, claim = 40 }
  m.advance(1200)
  ns.DungeonRuns.complete()
  world(m)
  local d = dungeon(ns)
  eq(d.count, { [2] = 2, [3] = 1, [4] = 1 })
  eq({ d.gold, d.value.other, d.unpriced, d.boe, d.boeValue }, { 2800, 200, 0, 3, 1900 })
end)

test("a sold BoE counts what the mail paid, in the oldest run, also under its full name", function()
  local ns, m = mock.boot()
  item(m, 20, { name = "Bandit Cloak", stack = 1, quality = 2, bind = 2, vendor = 500 })
  item(m, 21, { stack = 1, quality = 3, bind = 1 })
  for _ = 1, 2 do
    mines(m)
    get(m, 20, nil, "Bandit Cloak of the Bear")
    get(m, 21)
    m.advance(1200)
    ns.DungeonRuns.complete()
    world(m)
  end
  local mail = { name = "Bandit Cloak of the Bear", bid = 30000, count = 1, daysLeft = 29 }
  m.inbox = { mail }
  m.fire("MAIL_INBOX_UPDATE")
  m.fire("MAIL_INBOX_UPDATE")
  eq({ runs(ns)[1].items[20].got, runs(ns)[1].items[20].sold, runs(ns)[2].items[20].got }, { 29995, 1 })
  local d = dungeon(ns)
  eq({ d.value[2], d.boeValue }, { 15248, 15248 })
  ns.Events.fire("AUCTION_SOLD", 21, 1, 5000, 5000)
  eq(runs(ns)[1].items[21].got, nil, "soulbound")
end)

test("a sale on another character reaches the run that dropped the item", function()
  local ns, m = mock.boot()
  item(m, 20, { stack = 1, quality = 2, bind = 2 })
  mines(m)
  get(m, 20)
  _G.UnitName = function() return "Bank" end
  ns.Events.fire("AUCTION_SOLD", 20, 1, 5000, 5300)
  eq(ns.App.db.chars["Realm-Tester"].dungeons.runs[1].items[20].got, 5000)
  eq(#ns.DungeonRuns.dungeons(), 0)
  ns.App.db.chars["Realm-Tester"].dungeons.runs[1].state = "early"
  eq(dungeon(ns).runs[1].char, "Tester")
end)

test("repairs are shared by the runs since the last one, in either order of events", function()
  local ns, m = mock.boot()
  finished(ns, m, 1200, 1000)
  finished(ns, m, 1200, 1000)
  m.repairCost = 600
  m.fire("MERCHANT_SHOW")
  money(m, -50)
  eq(runs(ns)[1].repair, nil, "a purchase")
  m.advance(3)
  money(m, -600)
  m.repairCost = 0
  m.fire("UPDATE_INVENTORY_DURABILITY")
  m.fire("MERCHANT_CLOSED")
  eq({ runs(ns)[1].repair, runs(ns)[2].repair, dungeon(ns).gold }, { 300, 300, 700 })
  finished(ns, m, 1200, 1000)
  m.repairCost = 200
  m.fire("MERCHANT_SHOW")
  m.repairCost = 0
  m.fire("UPDATE_INVENTORY_DURABILITY")
  money(m, -200)
  eq({ runs(ns)[1].repair, runs(ns)[3].repair }, { 300, 200 })
end)

test("selling damaged gear and then buying is not a repair", function()
  local ns, m = mock.boot()
  finished(ns, m, 1200, 1000)
  m.repairCost = 600
  m.fire("MERCHANT_SHOW")
  m.repairCost = 100
  money(m, 50)
  m.advance(5)
  money(m, -1000)
  eq(last(ns).repair, nil)
end)

test("a removed run can be put back, also the one going on", function()
  local ns, m = mock.boot()
  finished(ns, m, 1200, 1000)
  finished(ns, m, 1200, 2000)
  local first = runs(ns)[1]
  ns.DungeonRuns.remove(first, runs(ns))
  eq({ #runs(ns), ns.DungeonRuns.removed() }, { 1, true })
  ns.DungeonRuns.undo()
  eq({ runs(ns)[1] == first, ns.DungeonRuns.removed() }, { true, false })
  mines(m)
  ns.DungeonRuns.remove(last(ns), runs(ns))
  m.fire("ZONE_CHANGED_NEW_AREA")
  eq({ ns.DungeonRuns.current(), #runs(ns), ns.DungeonRuns.inside() }, { nil, 2, true })
end)

test("200 runs are kept, and the group size with each", function()
  local ns, m = mock.boot()
  m.group = 3
  for _ = 1, 201 do finished(ns, m, 130) end
  eq({ #runs(ns), last(ns).size, dungeon(ns).mixed }, { 200, 3, false })
  m.group = 0
  mines(m)
  eq(last(ns).size, 1)
  m.group = 5
  m.fire("GROUP_ROSTER_UPDATE")
  eq(last(ns).size, 5)
  m.advance(200)
  ns.DungeonRuns.complete()
  eq(dungeon(ns).mixed, true)
end)

test("data saved before this version works", function()
  local db = { version = 1, chars = { ["Realm-Tester"] = { professions = {}, recipes = {}, cooldowns = {} } } }
  local ns, m = inside(db)
  get(m, 10)
  eq({ #runs(ns), ns.App.db.dungeonBosses }, { 1, {} })
end)

test("the log keeps its own notes beside the tracker", function()
  local ns, m = mock.boot()
  local create = _G.CreateFrame
  _G.CreateFrame = function()
    local frame = create()
    function frame:UnregisterAllEvents() self.events = {} end
    return frame
  end
  assert(loadfile("Services/DungeonLog.lua"))("Coinwise", ns)
  _G.CreateFrame = create
  mines(m)
  get(m, 10)
  local log = ns.App.db.dungeonLog.runs[1]
  eq({ #runs(ns), log.id, log.entries[#log.entries].e }, { 1, 36, "CHAT_MSG_LOOT" })
end)

local function vendor(m, id, qty, price)
  m.fire("MERCHANT_SHOW")
  m.buyback[#m.buyback + 1] = { id = id, qty = qty, price = price }
  m.fire("MERCHANT_UPDATE")
end

local function buyBack(m, index)
  BuybackItem(index)
  table.remove(m.buyback, index)
  m.fire("MERCHANT_UPDATE")
  m.fire("MERCHANT_CLOSED")
end

-- A finished run that dropped `qty` of item 30.
local function dropped(ns, m, qty)
  mines(m)
  get(m, 30, qty)
  m.advance(1200)
  ns.DungeonRuns.complete()
  world(m)
end

test("what a vendor paid is fixed on the oldest run that dropped it and does not expire", function()
  local ns, m = mock.boot()
  item(m, 30, { stack = 1, quality = 2, bind = 1, vendor = 500 })
  item(m, 31, { quality = 0, vendor = 7 })
  dropped(ns, m)
  dropped(ns, m)
  mines(m)
  get(m, 31, 4)
  world(m)
  vendor(m, 30, 1, 450)
  vendor(m, 31, 4, 28)
  eq({ runs(ns)[1].items[30].got, runs(ns)[2].items[30].got, last(ns).items[31].got }, { 450, nil, 28 })
  m.advance(9 * 86400)
  local d = dungeon(ns)
  -- The other one counts what the game lists, no more than was paid.
  eq({ d.value[2], d.sold, d.gold, d.unpriced }, { 450, 225, 450, 0 })
end)

test("units a run did not drop are not credited, and each unit only once", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  vendor(m, 30, 10, 100)
  local entry = runs(ns)[1].items[30]
  eq({ entry.sold, entry.got }, { 3, 30 })
  ns.Events.fire("AUCTION_SOLD", 30, 3, 9000, 9500)
  vendor(m, 30, 5, 50)
  eq({ entry.sold, entry.got }, { 3, 30 })
end)

test("units that were bought are not taken for a run's", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  m.bags[30] = 8
  ns.Holdings.add(ns.App.char().holdings[ns.App.marketKey()] or (function()
    ns.App.char().holdings[ns.App.marketKey()] = {}
    return ns.App.char().holdings[ns.App.marketKey()]
  end)(), 30, 5, 500, m.now)
  vendor(m, 30, 6, 60)
  eq({ runs(ns)[1].items[30].sold, runs(ns)[1].items[30].got }, { 1, 10 })
end)

test("buying back takes the payment off again, after a reload too", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  dropped(ns, m, 3)
  vendor(m, 30, 4, 40)
  vendor(m, 30, 4, 36)
  local a, b = runs(ns)[1].items[30], runs(ns)[2].items[30]
  eq({ a.sold, a.got, b.sold, b.got }, { 3, 30, 3, 28 })
  local ns2, m2 = mock.boot({ saved = ns.App.db })
  m2.itemInfo, m2.buyback = m.itemInfo, m.buyback
  m2.fire("MERCHANT_SHOW")
  buyBack(m2, 1)
  a, b = runs(ns2)[1].items[30], runs(ns2)[2].items[30]
  eq({ a.sold, a.got, b.sold, b.got }, { 0, 0, 2, 18 })
  vendor(m2, 30, 4, 40)
  eq({ a.sold, b.sold }, { 3, 3 })
end)

test("buying back what no run dropped leaves the runs alone", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 30, qty = 5, price = 50 }, { id = 30, qty = 5, price = 50 } }
  m.fire("MERCHANT_UPDATE")
  buyBack(m, 1)
  eq(runs(ns)[1].items[30].sold, 3)
  m.fire("MERCHANT_SHOW")
  buyBack(m, 1)
  eq(runs(ns)[1].items[30].sold, 0)
end)

test("materials keep their auction value until sold, then count what the mail paid", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  ns.DB.market(ns.App.db, ns.App.marketKey()).latest[30] = { t = m.now, qty = 100, tiers = { { 1000, 100 } } }
  dropped(ns, m, 4)
  local before = dungeon(ns).gold
  local each = 950
  eq(before, 4 * each)
  ns.Events.fire("AUCTION_SOLD", 30, 2, 1700, 1800)
  eq({ dungeon(ns).gold, dungeon(ns).sold }, { 1700 + 2 * each, 1700 })
end)

test("a run saved with a kept vendor price loads and follows today's price", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 40 })
  dropped(ns, m, 5)
  runs(ns)[1].items[30].vendor = 99
  local ns2, m2 = mock.boot({ saved = ns.App.db })
  m2.itemInfo, m2.now = m.itemInfo, m.now
  m2.fire("PLAYER_ENTERING_WORLD", true, false)
  eq({ #runs(ns2), dungeon(ns2).gold }, { 1, 200 })
end)

test("dying at the last boss keeps the finished run open for its loot", function()
  local ns, m = inside()
  m.advance(1200)
  ns.DungeonRuns.complete()
  m.advance(500)
  m.dead = true
  world(m)
  m.advance(300)
  m.fire("ZONE_CHANGED_NEW_AREA")
  m.dead = false
  mines(m)
  m.advance(60)
  get(m, 10)
  local run = last(ns)
  eq({ #runs(ns), run.state, run.items[10].n, ns.Runs.seconds(run, 0) }, { 1, "done", 1, 1200 })
  world(m)
  eq({ run.open, #runs(ns) }, { nil, 1 })
end)

test("a ghost that does not come back ends the finished run after ten minutes", function()
  local ns, m = inside()
  m.advance(1200)
  ns.DungeonRuns.complete()
  m.dead = true
  world(m)
  m.dead = false
  m.fire("ZONE_CHANGED_NEW_AREA")
  eq(ns.DungeonRuns.current() ~= nil, true)
  m.advance(600)
  eq({ ns.DungeonRuns.current(), last(ns).state }, { nil, "done" })
end)

test("farming waits for as long as you are inside, however it is started or resumed", function()
  local ns, m = inside()
  m.advance(1200)
  ns.DungeonRuns.complete()
  local farm = { key = "mob:x", kind = "mob", name = "X", zone = "Durotar", drops = {} }
  ns.LootTracker.start(farm)
  local session = ns.LootTracker.session
  m.advance(700)
  m.fire("ZONE_CHANGED_NEW_AREA")
  eq({ ns.DungeonRuns.current(), session:seconds(m.now) }, { nil, 0 })
  ns.LootTracker.pause()
  m.advance(100)
  eq({ session:seconds(m.now), session.forDungeon }, { 0, nil })
  ns.LootTracker.pause()
  m.advance(100)
  eq({ session:seconds(m.now), session.forDungeon }, { 0, true })
  world(m)
  m.advance(30)
  eq(session:seconds(m.now), 30)
end)

test("unfinished runs count for a dungeon with one last boss, and wings say how many they miss", function()
  local ns, m = mock.boot()
  local function visit(boss)
    mines(m)
    m.advance(1200)
    if boss then
      kill(m, boss)
      ns.DungeonRuns.complete()
    else
      money(m, 10)
      ns.DungeonRuns.early()
    end
    world(m)
  end
  visit(BOSS)
  visit()
  eq({ #ns.DungeonRuns.dungeons(), dungeon(ns).other, dungeon(ns).missing }, { 1, 1 })
  visit(OTHER)
  visit()
  local missing = {}
  for _, group in ipairs(ns.DungeonRuns.dungeons()) do missing[group.name] = group.missing or 0 end
  eq(missing, { ["Deadmines"] = 0, ["Deadmines, Boss 1001"] = 2, ["Deadmines, Boss 1002"] = 2 })
end)

test("another boss after a wrong completion reopens the run, and nothing in between is lost", function()
  local ns, m = inside()
  ns.App.db.dungeonBosses[36] = { [BOSS] = "Boss" }
  m.advance(300)
  kill(m)
  m.advance(900)
  get(m, 10)
  money(m, 70)
  kill(m, OTHER)
  local run = last(ns)
  eq({ #runs(ns), run.state, run.items[10].n, run.coin, next(ns.App.db.dungeonBosses[36]) }, { 1, nil, 1, 70 })
  m.advance(60)
  ns.DungeonRuns.complete()
  eq({ ns.Runs.seconds(run, 0), ns.App.db.dungeonBosses[36] }, { 1260, { [OTHER] = "Boss 1002" } })
end)

test("idling in a dungeon that completed by itself is not part of the run", function()
  local ns, m = inside()
  ns.App.db.dungeonBosses[36] = { [BOSS] = "Boss" }
  m.advance(1200)
  kill(m)
  m.advance(3600)
  world(m)
  eq(last(ns).leftAt - last(ns).start, 1200)
end)

test("a sale known only by a run's full name credits the run and nothing else", function()
  local ns, m = mock.boot()
  item(m, 20, { name = "Bandit Cloak", stack = 1, quality = 2, bind = 2 })
  mines(m)
  get(m, 20, nil, "Bandit Cloak of the Bear")
  world(m)
  local fired = 0
  ns.Events.listen("AUCTION_SOLD", function() fired = fired + 1 end)
  m.inbox = { { name = "Bandit Cloak of the Bear", bid = 30000, count = 1, daysLeft = 29 } }
  m.fire("MAIL_INBOX_UPDATE")
  local market, log = ns.DB.market(ns.App.db, ns.App.marketKey(true)), ns.App.char().profit
  eq({ runs(ns)[1].items[20].got, fired, market.sales[20], next(log.total), next(log.days) }, { 29995, 0 })
  for _, records in pairs(ns.App.char().holdings) do eq(records[20], nil) end
end)

test("what disenchanting yields is not loot, gear won meanwhile is", function()
  local ns, m = inside()
  item(m, 20, { stack = 1, quality = 2, bind = 2 })
  item(m, 10940)
  local function disenchant()
    m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 13262)
    m.fire("LOOT_READY", false)
    m.advance(8)
  end
  disenchant()
  get(m, 10940, 2)
  get(m, 20)
  m.fire("LOOT_CLOSED")
  m.slots = { { itemID = 10940, stackCount = 2 }, { itemID = 20 } }
  m.fire("BAG_UPDATE_DELAYED")
  eq(last(ns).items, { [20] = { n = 1, q = 2 } })
  m.advance(5)
  get(m, 10940)
  eq(last(ns).items[10940].n, 1)
  m.slots[1].stackCount = 3
  m.fire("BAG_UPDATE_DELAYED")
  m.advance(5)
  m.fire("CHAT_MSG_LOOT", HIDDEN)
  disenchant()
  m.slots[1].stackCount = 6
  m.fire("BAG_UPDATE_DELAYED")
  eq(last(ns).items[10940].n, 1)
end)

test("quest money is not loot, in either order", function()
  local ns, m = inside()
  money(m, 100)
  money(m, 5000)
  m.fire("QUEST_TURNED_IN", 1, 900, 5000)
  m.fire("QUEST_TURNED_IN", 2, 900, 700)
  money(m, 700)
  m.fire("QUEST_TURNED_IN", 3, 900, HIDDEN)
  eq(last(ns).coin, 100)
end)

test("a sale goes to runs of the last 30 days before older ones", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 1)
  m.advance(31 * 86400)
  dropped(ns, m, 1)
  vendor(m, 30, 1, 10)
  eq({ runs(ns)[1].items[30].sold, runs(ns)[2].items[30].sold }, { nil, 1 })
  vendor(m, 30, 1, 10)
  eq(runs(ns)[1].items[30].sold, 1)
end)

test("removing the run going on after the clock moved back leaves no negative time", function()
  local ns, m = inside()
  m.advance(300)
  get(m, 10)
  m.now = m.now - 7200
  local run = last(ns)
  ns.DungeonRuns.remove(run, runs(ns))
  eq(run.leftAt - run.start, 300)
end)

test("a buyback without the gold for it takes nothing off", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  vendor(m, 30, 3, 30)
  m.money = 29
  BuybackItem(1)
  eq(runs(ns)[1].items[30].sold, 3)
end)

test("a sale or buyback while a run is removed counts after Undo", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 5)
  local run = runs(ns)[1]
  ns.DungeonRuns.remove(run, runs(ns))
  vendor(m, 30, 4, 40)
  buyBack(m, 1)
  vendor(m, 30, 3, 30)
  ns.DungeonRuns.undo()
  eq({ run.items[30].sold, run.items[30].got }, { 3, 30 })
  ns.DungeonRuns.remove(run, runs(ns))
  m.fire("MERCHANT_SHOW")
  buyBack(m, 1)
  ns.DungeonRuns.undo()
  eq({ run.items[30].sold, run.items[30].got }, { 0, 0 })
end)

test("loot after an automatic completion brings its time along", function()
  local ns, m = mock.boot()
  ns.App.db.dungeonBosses[36] = { [BOSS] = "Boss" }
  for _ = 1, 3 do
    mines(m)
    m.advance(1200)
    kill(m)
    m.advance(1800)
    money(m, 30000)
    m.advance(900)
    world(m)
    m.advance(1000)
  end
  eq({ dungeon(ns).done, dungeon(ns).gph }, { 1200, 36000 })
end)

test("a boss after coming back as a ghost is a new instance, by hand or by a learned boss", function()
  for _, learned in ipairs({ true, false }) do
    local ns, m = mock.boot()
    item(m, 10)
    item(m, 11)
    if learned then ns.App.db.dungeonBosses[36] = { [BOSS] = "Boss" } end
    mines(m)
    get(m, 10, 2)
    money(m, 100)
    m.advance(1200)
    kill(m)
    if not learned then ns.DungeonRuns.complete() end
    m.advance(60)
    m.dead = true
    world(m)
    m.advance(300)
    m.dead = false
    mines(m)
    local back = m.now
    get(m, 10)
    get(m, 11)
    money(m, 40)
    m.advance(900)
    m.fire("PLAYER_LOGOUT")
    local saved = ns.App.db
    local ns2, m2 = mock.boot({ saved = saved })
    m2.now, m2.place, m2.instance, m2.itemInfo = m.now, m.place, true, m.itemInfo
    m2.fire("PLAYER_ENTERING_WORLD", false, true)
    kill(m2, OTHER)
    local old, new = runs(ns2)[1], runs(ns2)[2]
    eq({ old.state, old.open, old.leftAt - old.start, old.coin, old.items[10].n, old.items[11] },
      { "done", nil, 1260, 100, 2 })
    eq({ new.state, new.start, new.coin, new.items[10].n, new.items[11].n, #runs(ns2) }, { nil, back, 40, 1, 1, 2 })
    eq(ns2.App.db.dungeonBosses[36][BOSS] ~= nil, true)
    m2.advance(60)
    kill(m2)
    eq({ new.state, ns2.Runs.seconds(new, 0) }, { "done", 960 })
  end
end)

test("loot right after disenchanting counts", function()
  local ns, m = inside()
  item(m, 10940)
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 13262)
  m.fire("LOOT_READY", true)
  get(m, 10940)
  m.fire("LOOT_CLOSED")
  get(m, 10940)
  m.advance(0.3)
  m.fire("LOOT_READY", true)
  get(m, 10)
  m.fire("LOOT_CLOSED")
  eq(last(ns).items, { [10] = { n = 1, q = 1 } })
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 13262)
  m.fire("LOOT_READY", true)
  m.fire("LOOT_CLOSED")
  m.advance(1)
  get(m, 10)
  eq(last(ns).items[10].n, 2)
end)

test("a buyback with hidden gold raises no error", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  vendor(m, 30, 3, 30)
  -- Comparing a secret value raises, as this table does.
  m.money = HIDDEN
  BuybackItem(1)
  eq(runs(ns)[1].items[30].sold, 0)
end)

local BAG = 33

-- Three units of item 30 bought for 100 each, then three dropped in a run, with a plan pinned that sells item 30.
local function mixed(saved)
  local ns, m = mock.boot({ saved = saved })
  item(m, 30, { vendor = 10, stack = 20 })
  if saved then return ns, m end
  ns.App.db.items[30] = { name = "Thing 30", stack = 20, bind = 0, vendor = 10, commodity = true }
  m.bags[30] = 0
  ns.Events.fire("BUY_DONE", 30, 3, 300)
  m.bags[30] = 3
  m.fire("BAG_UPDATE_DELAYED")
  dropped(ns, m, 3)
  m.bags[30] = 6
  m.fire("BAG_UPDATE_DELAYED")
  return ns, m
end

local function state(ns)
  local paid, cost = 0, 0
  for _, records in pairs(ns.App.char().holdings) do
    local entry = records[30]
    if entry then paid, cost = paid + entry.qty, cost + entry.qty * entry.unit end
  end
  local entry, total = runs(ns)[1].items[30], ns.App.char().profit.total
  return { paid, cost, entry.sold or 0, entry.got or 0, total.qty or 0, total.cost or 0, total.got or 0 }
end

test("one vendor sale reaches the costs, the ledger, the proof, the run and the pin once, and a buyback undoes it", function()
  local ns, m = mixed()
  local before = state(ns)
  eq(before, { 3, 300, 0, 0, 0, 0, 0 })
  ns.App.char().pin = { v = 1, itemID = 30, qty = 6, units = 6, yield = 1, crafted = 0, listed = 0,
    figures = { spend = 1, back = 2, profit = 1 }, got = { [30] = 6 }, manual = {},
    materials = { { itemID = 30, need = 6, base = 0, buy = 6, vendor = 0 } } }
  eq(ns.Pin.valid(ns.App.char().pin), true)
  local seen
  ns.Events.listen("VENDOR_SOLD", function() seen = ns.App.db.vendorSeen[30] end)
  vendor(m, 30, 5, 50)
  m.bags[30] = 1
  m.fire("BAG_UPDATE_DELAYED")
  eq(state(ns), { 0, 0, 2, 20, 3, 300, 30 })
  eq({ seen, ns.App.db.vendorSold[30].t, ns.App.char().pin.listed }, { 10, m.now, 5 })
  -- What the merchant list shows again is not a second sale.
  m.fire("MERCHANT_UPDATE")
  eq(state(ns), { 0, 0, 2, 20, 3, 300, 30 })

  local purse = m.money
  m.money = 49
  BuybackItem(1)
  eq({ state(ns), ns.App.char().pin.listed }, { { 0, 0, 2, 20, 3, 300, 30 }, 5 }, "refused")
  m.money = purse
  buyBack(m, 1)
  eq(state(ns), before)
  eq({ ns.App.char().pin.listed, ns.App.db.vendorSeen[30] }, { 0, 10 })
end)

test("of two sales at one price, a buyback undoes the same one in the ledger and the run", function()
  local ns, m = mixed()
  vendor(m, 30, 3, 30)
  vendor(m, 30, 3, 30)
  eq(state(ns), { 0, 0, 3, 30, 3, 300, 30 })
  buyBack(m, 1)
  -- The bought ones are back, so the run keeps its payment; selling them again credits no run twice.
  eq(state(ns), { 3, 300, 3, 30, 0, 0, 0 })
  m.bags[30] = 3
  m.fire("BAG_UPDATE_DELAYED")
  vendor(m, 30, 3, 30)
  eq(state(ns), { 0, 0, 3, 30, 3, 300, 30 })
end)

test("a sale mail reaches the costs, the ledger, the lessons and the run once", function()
  local ns, m = mixed()
  m.inbox = { { name = "Thing 30", bid = 6000, count = 5, daysLeft = 29 } }
  m.fire("MAIL_INBOX_UPDATE")
  m.fire("MAIL_INBOX_UPDATE")
  local sales = ns.DB.market(ns.App.db, ns.App.marketKey(true)).sales[30]
  eq({ #sales, sales[1].count }, { 1, 5 })
  eq(state(ns), { 0, 0, 2, 5995 * 2 / 5, 3, 300, 3597 })
end)

test("loot that is kept back, or set aside by a pin, still counts in the run and has no cost", function()
  local function looted(prepare)
    local ns, m = mock.boot()
    item(m, 30, { vendor = 10, stack = 20 })
    ns.App.db.vendorSeen[30], ns.App.db.vendorSold[30] = 10, { t = m.now, claim = 10 }
    prepare(ns)
    mines(m)
    get(m, 30, 4)
    m.bags[30] = 4
    m.fire("BAG_UPDATE_DELAYED")
    m.advance(1200)
    ns.DungeonRuns.complete()
    world(m)
    local records = ns.App.char().holdings[ns.App.marketKey(true)]
    eq(records and records[30], nil, "no cost")
    return dungeon(ns).gold, ns
  end
  eq((looted(function() end)), 40)
  eq((looted(function(ns) ns.App.char().keep = { gold = 5, items = { [30] = "all" } } end)), 40)
  local gold, ns = looted(function(ns)
    ns.App.char().pin = { v = 1, itemID = BAG, qty = 2, units = 2, yield = 1, crafted = 0, listed = 0, recipeID = 100,
      figures = { spend = 1, back = 2, profit = 1 }, got = {}, manual = {},
      materials = { { itemID = 30, need = 4, base = 0, buy = 4, vendor = 0 } } }
  end)
  eq({ gold, ns.Pins.keep().items[30] }, { 40, 4 })
end)

test("damaged runs are dropped at login, together with a damaged pin and kept items, and the rest stays", function()
  local ns, m = mock.boot()
  item(m, 30, { vendor = 10 })
  dropped(ns, m, 3)
  vendor(m, 30, 3, 30)
  mines(m)
  local db, char = ns.App.db, ns.App.char()
  local good, open, keys = runs(ns)[1], runs(ns)[2], char.dungeons.keys
  char.dungeons.runs = { good, 5, { state = "done" }, { start = 1, last = 1, coin = 0, size = 1, items = { [30] = 4 } },
    { start = 1, last = 1, coin = "x", size = 1, items = {} }, [7] = open }
  char.dungeons.vendor[2] = { id = 30 }
  char.keep, char.pin = 5, { v = 1 }
  db.dungeonBosses = { [36] = 7, [189] = { [1] = "Herod" } }
  db.chars["Realm-Other"] = { realm = "Realm", faction = "Horde", professions = {}, recipes = {}, cooldowns = {},
    dungeons = "x" }
  db.chars["Realm-Third"] = { realm = "Realm", faction = "Horde", professions = {}, recipes = {}, cooldowns = {},
    dungeons = { runs = 3 } }
  ns, m = mock.boot({ saved = db })
  char = ns.App.char()
  eq({ #runs(ns), runs(ns)[1] == good, runs(ns)[2] == open }, { 2, true, true })
  eq({ #char.dungeons.vendor, char.dungeons.keys, char.keep, char.pin }, { 1, keys })
  eq(ns.App.db.dungeonBosses, { [189] = { [1] = "Herod" } })
  eq({ db.chars["Realm-Other"].dungeons, db.chars["Realm-Third"].dungeons }, {})
  mines(m)
  eq(#ns.DungeonRuns.dungeons(), 1)

  -- Without the counter, old credits could name a new run.
  char.dungeons.keys, db.dungeonBosses = "x", 4
  ns = mock.boot({ saved = db })
  eq({ runs(ns)[1].key, ns.App.char().dungeons.vendor, #runs(ns) }, { nil, nil, 2 })
  eq(ns.App.db.dungeonBosses, {})
end)

local function hiddenMoney(m, delta)
  local plain = m.money + delta
  m.money = HIDDEN
  m.fire("PLAYER_MONEY")
  m.money = plain
end

test("coins gained while the purse was unreadable count at the next readable value", function()
  local ns, m = inside()
  money(m, 100)
  hiddenMoney(m, 30)
  money(m, 5)
  eq(last(ns).coin, 135)
end)

test("counter money while the purse is unreadable is never counted", function()
  local ns, m = inside()
  money(m, 100)
  m.fire("MERCHANT_SHOW")
  hiddenMoney(m, 5000)
  m.fire("MERCHANT_CLOSED")
  m.advance(5)
  money(m, 7)
  money(m, 3)
  eq(last(ns).coin, 103, "the first readable value only sets the baseline")
end)

test("unsold loot counts the higher of its vendor price and its auction price after the cut", function()
  local ns, m = mock.boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  -- Gear with one listing: the auction wins for 40, the vendor for 41.
  item(m, 40, { stack = 1, quality = 2, bind = 2, vendor = 500 })
  item(m, 41, { stack = 1, quality = 3, bind = 2, vendor = 5000 })
  market.latest[40] = { t = m.now, qty = 1, tiers = { { 2000, 1 } } }
  market.latest[41] = { t = m.now, qty = 1, tiers = { { 2000, 1 } } }
  mines(m)
  get(m, 40)
  get(m, 41)
  local live = ns.DungeonRuns.live()
  eq({ live.looted, live.unpriced }, { 1900 + 5000, 0 })
end)

-- A run that holds one of item 50, listed now at `latest` and usually at `usual`.
local function worthOf(spec, latest, usual, prepare)
  local ns, m = mock.boot()
  item(m, 50, spec)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  if latest then market.latest[50] = { t = m.now, qty = 1, tiers = { { latest, 1 } } } end
  if usual then ns.History.record(market.history, 50, ns.App.day(), usual, 1) end
  if prepare then prepare(ns, m, market) end
  mines(m)
  get(m, 50)
  local live = ns.DungeonRuns.live()
  return { live.looted, live.unpriced }, ns, m
end

test("the lower of the latest and the usual auction price counts, capped by your own sales", function()
  local gear = { stack = 1, quality = 2, vendor = 0 }
  eq(worthOf(gear, 1000000, 1000), { 950, 0 })
  eq(worthOf(gear, 1000, 2000), { 950, 0 })
  eq(worthOf(gear, nil, 2000), { 1900, 0 })
  eq(worthOf(gear, 2000, 2000, function(ns, m)
    ns.DB.market(ns.App.db, ns.App.marketKey(true)).cheap = { [50] = { t = m.now, unit = 1000 } }
  end), { 950, 0 })
end)

test("bound loot has no auction price, and refused or unsellable loot no vendor price", function()
  eq(worthOf({ bind = 1, vendor = 40 }, 1000), { 40, 0 })
  eq(worthOf({ bind = 4, vendor = 0 }, 1000), { 0, 1 })
  eq(worthOf({ vendor = 40 }, nil, nil, function(ns) ns.App.db.vendorSeen[50] = 0 end), { 0, 1 })
  eq(worthOf({ vendor = 40 }, nil, nil, function(ns) rawset(ns.Items.unpriced, 50, true) end), { 0, 1 })
  eq(worthOf({ vendor = 0 }), { 0, 1 })
end)

test("a listed vendor price nobody has paid values a run but gives no purchase plan", function()
  local worth, ns = worthOf({ vendor = 5000 }, nil, nil, function(_, m, market)
    market.latest[50] = { t = m.now, qty = 50, tiers = { { 100, 50 } } }
  end)
  local P = ns.App.pricing()
  eq({ worth[1], P:vendorFloor(50), ns.Farms.value(P, 50) }, { 5000, 0, 0 })
  local plan = ns.Deals.vendorFlip(P, 50)
  eq({ plan.test, plan.qty }, { true, 1 }, "only the one-unit price test")
end)

test("a counter whose CLOSED never came does not keep a dungeon's coins out", function()
  for _, counter in ipairs({ "MERCHANT", "MAIL", "TRADE", "AUCTION_HOUSE" }) do
    local ns, m = mock.boot()
    world(m)
    m.fire(counter .. "_SHOW")
    m.advance(60)
    mines(m)
    money(m, 1735)
    money(m, 40)
    eq(last(ns).coin, 1775, counter)
    m.fire("TRADE_SHOW")
    money(m, 500)
    m.fire("TRADE_CLOSED")
    m.advance(5)
    m.fire("MERCHANT_SHOW")
    money(m, 900)
    m.fire("MERCHANT_CLOSED")
    eq(last(ns).coin, 1775, "trades and merchants inside stay out")
    m.fire("MAIL_SHOW")
    m.fire("ZONE_CHANGED_NEW_AREA")
    m.advance(5)
    money(m, 5)
    eq(last(ns).coin, 1780, "a zone change too")
  end
end)

test("a stuck counter does not keep loot out of the bag count", function()
  local ns, m = mock.boot()
  item(m, 10)
  m.worn[2] = 5
  world(m)
  m.fire("MAIL_SHOW")
  mines(m)
  m.fire("CHAT_MSG_LOOT", HIDDEN, HIDDEN)
  m.slots = { { itemID = 10, stackCount = 2 } }
  m.fire("BAG_UPDATE_DELAYED")
  eq(last(ns).items[10] and last(ns).items[10].n, 2)
end)

test("the log names the counters left open on the way in", function()
  local ns, m = mock.boot()
  local create = _G.CreateFrame
  _G.CreateFrame = function()
    local frame = create()
    function frame:UnregisterAllEvents() self.events = {} end
    return frame
  end
  assert(loadfile("Services/DungeonLog.lua"))("Coinwise", ns)
  _G.CreateFrame = create
  m.fire("TRADE_SHOW")
  m.fire("MAIL_SHOW")
  mines(m)
  local names = {}
  for _, entry in ipairs(ns.App.db.dungeonLog.runs[1].entries) do
    if entry.e == "COUNTERS_OPEN" then
      for _, arg in ipairs(entry.a) do names[#names + 1] = arg.v end
    end
  end
  eq(names, { "MAIL", "TRADE" })
end)

test("a won group roll counts once, stacks of coloured links parse, and what has no price says so", function()
  local ns, m = inside()
  _G.LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d"
  item(m, 14047, { vendor = 400 })
  item(m, 274964, { vendor = 0 })
  local cloth = "|cnIQ1:|Hitem:14047::::::::60:1484:::::::::|h[Runecloth]|h|r"
  m.fire("LOOT_ITEM_ROLL_WON", cloth, 4)
  m.fire("CHAT_MSG_LOOT", "You receive loot: " .. cloth .. "x4", "Tester")
  m.slots = { { itemID = 14047, stackCount = 4 } }
  m.fire("BAG_UPDATE_DELAYED")
  get(m, 274964)
  eq({ last(ns).items[14047].n, last(ns).items[274964].n }, { 4, 1 })
  local live = ns.DungeonRuns.live()
  eq({ live.looted, live.unpriced }, { 1600, 1 })
end)

test("opening a corpse drops a counter whose CLOSED never came inside the dungeon", function()
  local ns, m = inside()
  m.fire("TRADE_SHOW")
  m.fire("LOOT_READY", false)
  m.fire("LOOT_CLOSED")
  money(m, 1735)
  eq(last(ns).coin, 1735)
end)

test("a vendor visit inside a dungeon without looting stays out", function()
  local ns, m = inside()
  m.fire("LOOT_READY", false)
  m.fire("LOOT_CLOSED")
  m.fire("MERCHANT_SHOW")
  money(m, 900)
  m.fire("MERCHANT_CLOSED")
  eq(last(ns).coin, 0)
end)
