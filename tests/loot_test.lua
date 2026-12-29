local mock = dofile("tests/wowmock.lua")

local function creature(id, spawn)
  return "Creature-0-1-0-2-" .. id .. "-" .. (spawn or "000001")
end

local function node(id, spawn)
  return "GameObject-0-1-0-2-" .. id .. "-" .. (spawn or "000001")
end

local farm = { key = "mob:x", kind = "mob", name = "X", zone = "Durotar", drops = { 10 } }

local function loot(m, slots, keepOpen)
  m.loot = slots
  m.fire("LOOT_READY", false)
  if not keepOpen then m.fire("LOOT_CLOSED") end
end

local function money(m, delta)
  m.money = m.money + delta
  m.fire("PLAYER_MONEY")
end

test("corpses are observed without a session, once each, per source quantity", function()
  local ns, m = mock.boot()
  local a, b = creature(100, "A"), creature(200, "B")
  m.unitGUID.target, m.unitName.target = a, "Boar"
  local slots = { { item = 10, sources = { a, 2, b, 3 } }, { coin = true, sources = { a, 40, b, 2 } },
    { item = 11, sources = { b, 1 } } }
  loot(m, slots)
  loot(m, slots)
  local observed = ns.App.db.observed
  eq(observed[100], { name = "Boar", zone = "Durotar", mapID = 1411, x = 50, y = 25, t = m.now, corpses = 1,
    money = 40, loot = { [10] = 2 } })
  eq(observed[200].loot, { [10] = 3, [11] = 1 })
  eq(observed[200].money, 2)
  eq(observed[200].name, nil)
end)

test("instances and secret GUIDs are skipped", function()
  local ns, m = mock.boot()
  m.instance = true
  loot(m, { { item = 10, sources = { creature(100), 1 } } })
  m.instance = false
  loot(m, { { item = 10, sources = { { secret = true }, 1 } } })
  m.unitGUID.target = { secret = true }
  eq(ns.App.db.observed, {})
  loot(m, { { item = 10, sources = { creature(101), 1 } } })
  eq(ns.App.db.observed[101].name, nil)
end)

test("nodes are not creatures and count again on the next hit", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  local ore = { { item = 2770, sources = { node(1731), 1 } } }
  loot(m, ore, true)
  m.fire("LOOT_READY", false)
  m.fire("LOOT_CLOSED")
  loot(m, ore)
  eq(ns.LootTracker.session.items[2770], 2)
  eq(ns.LootTracker.session.kills, 1)
  eq(ns.App.db.observed, {})
end)

test("a session counts loot, kills and coin once, and stores on stop", function()
  local ns, m = mock.boot()
  eq(ns.LootTracker.start(farm), true)
  local guid = creature(100)
  m.fire("PARTY_KILL", "Player-1", guid)
  loot(m, { { item = 10, sources = { guid, 2 } }, { coin = true, sources = { guid, 40 } } }, true)
  money(m, 40)
  m.fire("LOOT_CLOSED")
  local session = ns.LootTracker.session
  eq({ session.kills, session.items[10], session.coin }, { 1, 2, 40 })
  m.advance(600)
  ns.LootTracker.stop()
  eq(ns.App.db.farms["mob:x"].loot, { [10] = 2 })
  eq(ns.App.db.farms["mob:x"].money, 40)
  eq(ns.LootTracker.session, nil)
end)

test("vendor, mail and unlooted money is not farm income", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  money(m, 100)
  loot(m, {}, true)
  m.fire("MERCHANT_SHOW")
  money(m, 100)
  m.fire("MERCHANT_CLOSED")
  m.fire("MAIL_SHOW")
  money(m, 100)
  m.fire("MAIL_CLOSED")
  money(m, -50)
  eq(ns.LootTracker.session.coin, 0)
  m.fire("LOOT_CLOSED")
  m.advance(1)
  money(m, 7)
  m.advance(5)
  money(m, 9)
  eq(ns.LootTracker.session.coin, 7)
end)

test("pause stops counting and resumes", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  ns.LootTracker.pause()
  loot(m, { { item = 10, sources = { creature(100), 2 } } })
  eq(ns.LootTracker.session.items, {})
  ns.LootTracker.pause()
  loot(m, { { item = 10, sources = { creature(101), 2 } } })
  eq(ns.LootTracker.session.items, { [10] = 2 })
  eq(#m.messages.SESSION_UPDATED > 0, true)
end)

test("a slot without sources counts only when it is taken, once", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  loot(m, { { item = 785, sources = {} } }, true)
  eq(ns.LootTracker.session.items, {})
  m.fire("LOOT_SLOT_CLEARED", 1)
  m.fire("LOOT_SLOT_CLEARED", 1)
  eq(ns.LootTracker.session.items, { [785] = 1 })
end)

test("start without a farm saves a custom one and merges at the same subzone", function()
  local ns, m = mock.boot()
  ns.LootTracker.start()
  local key = ns.LootTracker.farm.key
  loot(m, { { item = 10, sources = { creature(100), 2 } } })
  m.advance(600)
  ns.LootTracker.stop()
  ns.LootTracker.start()
  eq(ns.LootTracker.farm.key, key)
  loot(m, { { item = 10, sources = { creature(101), 2 } } })
  m.advance(600)
  ns.LootTracker.stop()
  eq(ns.App.db.customFarms[key].name, "Camp")
  eq(ns.App.db.farms[key].runs, 2)
  eq(ns.App.db.farms[key].loot, { [10] = 4 })
end)

test("skinning a counted corpse adds the leather but no corpse or kill", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  local guid = creature(100)
  loot(m, { { item = 10, sources = { guid, 2 } } }, true)
  m.fire("LOOT_SLOT_CLEARED", 1)
  m.fire("LOOT_CLOSED")
  loot(m, { { item = 2318, sources = { guid, 1 } }, { item = 10, sources = { guid, 1 } } })
  eq(ns.LootTracker.session.items, { [10] = 3, [2318] = 1 })
  eq(ns.LootTracker.session.kills, 1)
  eq(ns.App.db.observed[100].corpses, 1)
  eq(ns.App.db.observed[100].loot, { [10] = 3, [2318] = 1 })
end)

test("loot left behind and picked up later counts once", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  local guid = creature(100)
  local slots = { { item = 10, sources = { guid, 2 } }, { item = 11, sources = { guid, 1 } },
    { coin = true, sources = { guid, 40 } } }
  loot(m, slots, true)
  m.fire("LOOT_SLOT_CLEARED", 1)
  m.fire("LOOT_CLOSED")
  loot(m, { slots[2], slots[3] })
  loot(m, { slots[2], slots[3] })
  eq(ns.LootTracker.session.items, { [10] = 2, [11] = 1 })
  eq(ns.App.db.observed[100].loot, { [10] = 2, [11] = 1 })
  eq(ns.App.db.observed[100].money, 40)
  eq(ns.App.db.observed[100].corpses, 1)
end)

test("a new session does not take a kill for skinning an old corpse", function()
  local ns, m = mock.boot()
  local guid = creature(100)
  loot(m, { { item = 10, sources = { guid, 1 } } })
  ns.LootTracker.start(farm)
  loot(m, { { item = 2318, sources = { guid, 1 } } })
  eq(ns.LootTracker.session.items, { [2318] = 1 })
  eq(ns.LootTracker.session.kills, 0)
end)

test("two slots of one item are not counted again after one is taken", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  local guid = creature(100)
  local slots = { { item = 10, sources = { guid, 2 } }, { item = 10, sources = { guid, 3 } } }
  loot(m, slots, true)
  m.fire("LOOT_SLOT_CLEARED", 1)
  m.fire("LOOT_CLOSED")
  loot(m, { slots[2] })
  eq(ns.LootTracker.session.items, { [10] = 5 })
  eq(ns.App.db.observed[100].loot, { [10] = 5 })
end)

test("a counter whose CLOSED never came does not keep farm coins out after a zone change", function()
  for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
    local ns, m = mock.boot()
    ns.LootTracker.start(farm)
    m.fire("MAIL_SHOW")
    m.fire(event, false, false)
    m.advance(5)
    loot(m, { { coin = true, sources = { creature(100), 40 } } }, true)
    money(m, 40)
    eq(ns.LootTracker.session.coin, 40, event)
  end
end)

test("skinning a corpse someone else looted records the leather", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  loot(m, { { item = 8170, sources = { creature(100), 2 } } })
  eq(ns.LootTracker.session.items, { [8170] = 2 })
  m.advance(600)
  ns.LootTracker.stop()
  eq(ns.App.db.farms["mob:x"].loot, { [8170] = 2 })
end)

test("a catch from a bobber or a pool records its loot, one cast at a time", function()
  local ns, m = mock.boot()
  ns.LootTracker.start(farm)
  for cast = 1, 2 do
    local catch = { { item = 13422, sources = { node(35591, "00000" .. cast), 1 } } }
    loot(m, catch, true)
    m.fire("LOOT_READY", false)
    m.fire("LOOT_SLOT_CLEARED", 1)
    m.fire("LOOT_CLOSED")
  end
  eq(ns.LootTracker.session.items, { [13422] = 2 })
  eq(ns.App.db.observed, {})
end)
