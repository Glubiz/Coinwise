local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local mock = dofile("tests/wowmock.lua")

local MOONCLOTH, SHAKER, SALT, DEEPROCK = 14342, 15846, 15409, 8150

local function alt(recipes, extra)
  local char = { realm = "Realm", faction = "Horde", professions = { Tailoring = 300, Alchemy = 300 },
    recipes = {}, cooldowns = {} }
  for _, recipe in ipairs(recipes) do char.recipes[recipe.id] = recipe end
  for key, value in pairs(extra or {}) do char[key] = value end
  return char
end

local function cloth(extra)
  local recipe = { id = 18560, itemID = MOONCLOTH, min = 1, reagents = { { 1, 2 } }, cooldown = true,
    profession = "Tailoring", name = "Mooncloth" }
  for key, value in pairs(extra or {}) do recipe[key] = value end
  return recipe
end

local function transmute(id, itemID)
  return { id = id, itemID = itemID, min = 1, reagents = { { 1, 1 } }, cooldown = true, profession = "Alchemy",
    name = "Transmute: " .. id }
end

local function world()
  local w = h.world()
  w.put(1, { tiers = { { 100, 100 } }, usual = 100, days = 6 })
  w.put(MOONCLOTH, { tiers = { { 100000, 20 } }, usual = 100000, days = 6 })
  return w
end

local function ready(w, chars, extra)
  local args = { P = w.P, chars = chars, now = h.NOW, realm = "Realm", faction = "Horde" }
  for key, value in pairs(extra or {}) do args[key] = value end
  return w.ns.Cooldowns.ready(args)
end

local function names(rows)
  local found = {}
  for i, row in ipairs(rows) do found[i] = row.name .. " " .. row.itemID .. (row.profit and "" or " no price") end
  return found
end

test("a ready cooldown on another character shows with its profit; a running one does not", function()
  local w = world()
  local rows = ready(w, { ["Realm-Altname"] = alt({ cloth() }) })
  eq(names(rows), { "Altname 14342" })
  eq(rows[1].profit, w.P:net(MOONCLOTH, 100000, 1) - 200)
  eq(ready(w, { ["Realm-Altname"] = alt({ cloth() }, { cooldowns = { [18560] = h.NOW + 1 } }) }), {})
  eq(#ready(w, { ["Realm-Altname"] = alt({ cloth() }, { cooldowns = { [18560] = h.NOW } }) }), 1)
  -- A clock moved back leaves the cooldown running.
  eq(ready(w, { ["Realm-Altname"] = alt({ cloth() }, { cooldowns = { [18560] = h.NOW } }) },
    { now = h.NOW - 3600 }), {})
end)

test("no price is said so, unprofitable is hidden, and unread cooldowns are not claimed", function()
  local w = world()
  w.market.latest[1] = nil
  eq(names(ready(w, { ["Realm-Altname"] = alt({ cloth() }) })), { "Altname 14342 no price" })
  w.put(1, { tiers = { { 100000, 100 } }, usual = 100000, days = 6 })
  eq(ready(w, { ["Realm-Altname"] = alt({ cloth() }) }), {})
  eq(ready(world(), { ["Realm-Altname"] = alt({ cloth({ unread = true }) }) }), {})
end)

test("only this realm and faction, only professions still known, and old data is left alone", function()
  local w = world()
  eq(ready(w, { ["Other-A"] = alt({ cloth() }, { realm = "Other" }), ["Realm-B"] = alt({ cloth() }, { faction = "Alliance" }),
    ["Realm-C"] = alt({ cloth() }, { professions = { Mining = 1 } }),
    ["Realm-D"] = { professions = {}, recipes = { [18560] = cloth() }, cooldowns = {} } }), {})
end)

test("transmutes share one cooldown: the best one shows, and none while any runs", function()
  local w = world()
  w.put(2, { tiers = { { 5000, 20 } }, usual = 5000, days = 6 })
  w.put(3, { tiers = { { 9000, 20 } }, usual = 9000, days = 6 })
  local recipes = { transmute(11479, 2), transmute(17187, 3) }
  eq(names(ready(w, { ["Realm-Altname"] = alt(recipes) })), { "Altname 3" })
  eq(ready(w, { ["Realm-Altname"] = alt(recipes, { cooldowns = { [11479] = h.NOW + 60 } }) }), {})
end)

test("several characters come best first; the current one's recipes are left to the cooldown play", function()
  local w = world()
  w.put(2, { tiers = { { 5000, 20 } }, usual = 5000, days = 6 })
  w.put(SALT, { tiers = { { 8000, 20 } }, usual = 8000, days = 6 })
  w.put(DEEPROCK, { tiers = { { 100, 20 } } })
  local chars = { ["Realm-Aaa"] = alt({ transmute(11479, 2) }), ["Realm-Bbb"] = alt({ cloth() }),
    ["Realm-Me"] = alt({ cloth() }, { salt = { ready = 0 } }) }
  eq(names(ready(w, chars, { current = "Realm-Me" })), { "Bbb 14342", "Me 15409", "Aaa 2" })
  eq(#ready(w, chars), 4)
  chars["Realm-Me"].salt.ready = h.NOW + 60
  eq(names(ready(w, chars, { current = "Realm-Me" })), { "Bbb 14342", "Aaa 2" })
end)

test("the Salt Shaker's item cooldown is remembered while the character has one", function()
  local ns, m = mock.boot()
  local function salt()
    m.fire("BAG_UPDATE_COOLDOWN")
    return ns.App.char().salt
  end
  eq(salt(), nil)
  m.bags[SHAKER] = 1
  eq(salt(), { ready = 0 })
  m.itemCooldowns[SHAKER] = { m.clock - 50, 950 }
  eq(salt(), { ready = math.floor(m.now + 900) })
  -- The game's timer can wrap after a restart; more left than the whole cooldown is not believed.
  m.itemCooldowns[SHAKER] = { m.clock + 5000, 1000 }
  eq(salt(), { ready = math.floor(m.now + 900) })
  m.itemCooldowns[SHAKER] = { { secret = true }, 1000 }
  eq(salt(), { ready = math.floor(m.now + 900) })
  m.bags[SHAKER] = 0
  m.fire("BAG_UPDATE_DELAYED")
  eq(ns.App.char().salt, nil)
end)

test("a cooldown the client hides is marked unread until it is seen", function()
  local ns, m = mock.boot()
  m.recipes = { [18560] = { info = { learned = true }, schematic = { name = "Mooncloth", outputItemID = MOONCLOTH,
    quantityMin = 1, quantityMax = 1, reagentSlotSchematics = { { reagentType = 1, quantityRequired = 2,
      reagents = { { itemID = 1 } } } } }, cooldown = { secret = true } } }
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.App.char().recipes[18560].unread, true)
  m.recipes[18560].cooldown = nil
  m.fire("TRADE_SKILL_LIST_UPDATE")
  eq(ns.App.char().recipes[18560].unread, nil)
end)

local function saved()
  local ns, m = mock.boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local function put(id, name, price)
    ns.App.db.items[id] = { name = name, stack = 20, commodity = true, bind = 0 }
    market.latest[id] = { t = m.now, qty = 100, tiers = { { price, 100 } } }
  end
  put(1, "Felcloth", 100)
  put(MOONCLOTH, "Mooncloth", 100000)
  ns.App.db.chars["Realm-Altname"] = alt({ cloth() })
  return ns.App.db
end

test("one chat line at login, never twice and not on a reload", function()
  local db = saved()
  local ns, m = mock.boot({ saved = db })
  m.fire("PLAYER_ENTERING_WORLD", true, false)
  m.fire("PLAYER_ENTERING_WORLD", true, false)
  eq(m.printed, { "Coinwise: Mooncloth is ready on Altname." })
  eq(ns.App.char().faction, "Horde")
  local _, m2 = mock.boot({ saved = db })
  m2.fire("PLAYER_ENTERING_WORLD", false, true)
  m2.fire("PLAYER_ENTERING_WORLD", false, false)
  eq(m2.printed, {})
end)

test("no chat line without a price or while cooling", function()
  local db = saved()
  db.chars["Realm-Altname"].cooldowns[18560] = 1900000000
  local _, m = mock.boot({ saved = db })
  m.fire("PLAYER_ENTERING_WORLD", true, false)
  eq(m.printed, {})
  db.chars["Realm-Altname"].cooldowns[18560] = nil
  db.markets["3-Realm-Horde"].latest[1] = nil
  local _, m2 = mock.boot({ saved = db })
  m2.fire("PLAYER_ENTERING_WORLD", true, false)
  eq(m2.printed, {})
end)
