local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local mock = dofile("tests/wowmock.lua")

local SALT, DEEPROCK, HIDE, CURED = 15409, 8150, 8171, 15407
local GOLD = 10000

local function recipe(id, itemID, reagents, extra)
  local r = { id = id, itemID = itemID, min = 1, max = 1, reagents = reagents }
  for key, value in pairs(extra or {}) do r[key] = value end
  return r
end

local function carrying(w, money, extra)
  local context = { market = w.market, items = w.items, day = h.DAY, now = h.NOW, money = money }
  for key, value in pairs(extra or {}) do context[key] = value end
  return w.ns.Pricing.new(context)
end

local function plays(w, char, P)
  return w.ns.Ranker.plays({ P = P or w.P, char = char, mode = "town", now = h.NOW })
end

local function fiveAtOnce(listed)
  local w = h.world()
  w.put(1, { tiers = { { 10000, listed or 20 } }, days = 6 })
  w.put(2, { tiers = { { 1000, 100 } } })
  return w, recipe(1, 1, { { 2, 1 } }, { min = 5 })
end

test("demand under one craft's yield still allows exactly one craft", function()
  local w, r = fiveAtOnce()
  local p = w.ns.Deals.craft(w.P, r)
  eq({ p.qty, p.risk.units, p.limitWhy }, { 1, 5, "Makes 5, about 2 sell a day." })
  eq(w.ns.Deals.craft(carrying(w, nil, { owned = { [1] = 1 } }), r), nil, "not while you hold some")
  local none = carrying(w)
  none.demand = function() return 0 end
  eq(w.ns.Deals.craft(none, r), nil, "not without demand")
  eq(w.ns.Deals.craft(carrying(w, 9999), r), nil, "the 10% limit covers all five")
  eq(w.ns.Deals.craft(carrying(w, 10000), r).qty, 1)
  local thin, again = fiveAtOnce(2)
  eq(thin.ns.Deals.craft(thin.P, again), nil, "the product still has to be proven")
end)

local function shaker(salt)
  local w = h.world()
  w.put(SALT, { tiers = { { 100000, 40 } }, days = 6, stack = 20 })
  w.put(DEEPROCK, { tiers = { { 1000, 40 } }, stack = 20 })
  return w, { professions = {}, recipes = {}, cooldowns = {}, salt = salt }
end

test("a ready Salt Shaker is a cooldown play at your own scanned prices", function()
  local w, char = shaker({ ready = 0 })
  local p = plays(w, char).first[1]
  eq({ p.id, p.kind, p.recipeID, p.itemID, p.cash }, { "cooldown:15409", "cooldown", nil, SALT, 1000 })
  eq(p.buys, { { itemID = DEEPROCK, qty = 1, cost = 1000, maxUnit = 1000 } })
  eq(p.gain, w.P:net(SALT, 100000, 1) - 1000)
  char.salt = { ready = h.NOW + 1 }
  eq(plays(w, char).first, {}, "not ready")
  char.salt = nil
  eq(plays(w, char).first, {}, "unknown")
end)

test("a cured hide recipe buys refined salt like any material", function()
  local w = h.world()
  w.put(CURED, { tiers = { { 100000, 40 } }, days = 6 })
  w.put(HIDE, { tiers = { { 2000, 40 } } })
  w.put(SALT, { tiers = { { 90000, 40 } } })
  local char = { recipes = { [19047] = recipe(19047, CURED, { { HIDE, 1 }, { SALT, 1 } }, { min = 2 }) } }
  local p = plays(w, char).ranked[1]
  eq({ p.kind, p.qty, p.buys[1].itemID, p.buys[2].itemID }, { "craft", 2, HIDE, SALT })
end)

test("Transmute: Legionite shares the transmute cooldown", function()
  local w = h.world()
  eq(w.ns.Cooldowns.TRANSMUTES[1317279], true)
end)

local function underpriced(n)
  local w = h.world()
  for id = 1, n do w.put(id, { vendor = 1000 + id, tiers = { { 100, 5 } } }) end
  return w
end

local function shownTests(w, P)
  local ids, cash = {}, 0
  for _, p in ipairs(plays(w, nil, P).ranked) do
    if p.test then ids[#ids + 1], cash = p.itemID, cash + p.cash end
  end
  return ids, cash
end

test("up to six cheap tests are shown", function()
  local w = underpriced(8)
  local ids, cash = shownTests(w, carrying(w, GOLD))
  eq({ #ids, cash }, { 6, 600 })
end)

test("the shown tests together stay within the limit on unsold goods", function()
  local w = underpriced(8)
  -- Half of carried and invested gold, less what is invested, leaves 150: one test of 100.
  eq(#shownTests(w, carrying(w, GOLD, { invested = 9700 })), 1)
  eq((shownTests(w, carrying(w, GOLD, { invested = 12000 }))), {}, "half is already in goods")
end)

-- One recipe per kind of profession, as the client's window gives it.
local KINDS = {
  { "Mining", 186, "Smelt Bronze", yield = 2 },
  { "Tailoring", 197, "Bolt of Runecloth" },
  { "Leatherworking", 165, "Light Leather" },
  { "First Aid", 129, "Heavy Runecloth Bandage" },
  { "Cooking", 185, "Nightfin Soup" },
  { "Alchemy", 171, "Major Healing Potion" },
  { "Blacksmithing", 164, "Dense Sharpening Stone" },
  { "Enchanting", 333, "Wizard Oil" },
  { "Engineering", 202, "Thorium Shells", yield = 200 },
}

local function open(profession, line, name, yield, stack)
  local ns, m = mock.boot()
  m.skills = { { profession, 300, line } }
  _G.GetProfessions = function() return 1 end
  m.fire("SKILL_LINES_CHANGED")
  m.openProfession = profession
  m.recipes = { [7] = { info = { learned = true }, schematic = { name = name, outputItemID = 500,
    quantityMin = yield, quantityMax = yield,
    reagentSlotSchematics = { { reagentType = 1, quantityRequired = 2, reagents = { { itemID = 501 } } } } } } }
  m.fire("TRADE_SKILL_SHOW")
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[500] = { name = name, stack = stack, commodity = stack > 1, bind = 0, vendor = 1 }
  ns.App.db.items[501] = { name = "Material", stack = 20, commodity = true, bind = 0, vendor = 1 }
  market.latest[500] = { t = m.now, qty = 4000, tiers = { { 10000, 4000 } } }
  market.latest[501] = { t = m.now, qty = 4000, tiers = { { 100, 4000 } } }
  market.lastScan = m.now
  return ns, m
end

for _, kind in ipairs(KINDS) do
  test(kind[1] .. " recipes are read and ranked when they pay", function()
    local ns = open(kind[1], kind[2], kind[3], kind.yield or 1, 20)
    local p = ns.App.plays("town", 60).ranked[1]
    eq({ p.kind, p.recipeID, p.profession }, { "craft", 7, kind[1] })
  end)
end

test("an output that does not stack has no auction price", function()
  local ns = open("Tailoring", 197, "Runecloth Bag", 1, 1)
  eq(ns.App.plays("town", 60).ranked, {})
end)

local function skilled(skills, ids)
  local ns, m = mock.boot()
  m.skills = skills
  _G.GetProfessions = function() return unpack(ids) end
  m.fire("SKILL_LINES_CHANGED")
  return ns, m
end

test("unread crafting professions are asked for by name, gathering ones never", function()
  local ns, m = skilled({ { "Leatherworking", 300, 165 }, { "Skinning", 300, 393 }, { "Cooking", 300, 185 },
    { "Fishing", 300, 356 }, { "First Aid", 300, 129 } }, { 1, 2, 3, 4, 5 })
  eq(ns.App.char().skillLines.Skinning, 393)
  eq(ns.Professions.hint(),
    "Open Cooking, First Aid and Leatherworking once so Coinwise can read your recipes.")
  ns.App.char().recipes[1] = { id = 1, profession = "Cooking", reagents = {} }
  eq(ns.Professions.hint(), "Open First Aid and Leatherworking once so Coinwise can read your recipes.")
  -- A window with nothing Coinwise can use still counts as opened.
  m.openProfession = "First Aid"
  m.recipes = { [2] = { info = { learned = true, isEnchantingRecipe = true } } }
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.Professions.hint(), "Open Leatherworking once so Coinwise can read your recipes.")
end)

test("gathering is told by skill line ID, or by name when the client gives none", function()
  local ns = skilled({ { "Kürschnerei", 300, 393 }, { "Kräuterkunde", 300, 182 } }, { 1, 2 })
  eq(ns.Professions.hint(), nil)
  ns = skilled({ { "Skinning", 300 }, { "Herbalism", 300 }, { "Fishing", 300 }, { "Mining", 300 } }, { 1, 2, 3, 4 })
  eq(ns.Professions.hint(), "Open Mining once so Coinwise can read your recipes.")
end)

test("data saved without skill lines or read windows still loads", function()
  local saved = { chars = { ["Realm-Tester"] = { professions = { Skinning = 300, Alchemy = 300 },
    recipes = { [1] = { id = 1, profession = "Alchemy", itemID = 2, reagents = {} } }, cooldowns = {} } } }
  local ns = mock.boot({ saved = saved })
  ns.App.char().professions = { Skinning = 300, Alchemy = 300 }
  eq(ns.Professions.hint(), nil)
  ns.App.char().professions = {}
  eq(ns.Professions.hint(), nil)
  ns.App.char().recipes = {}
  eq(ns.Professions.hint(), "Open your profession window once so Coinwise can read your recipes.")
end)

local function ids(list)
  local found = {}
  for i, p in ipairs(list) do found[i] = p.id end
  return found
end

local function twoRecipes()
  local w = h.world()
  w.put(1, { tiers = { { 10000, 20 } }, days = 6 })
  w.put(2, { tiers = { { 1000, 100 } } })
  w.put(3, { tiers = { { 2000, 100 } } })
  w.put(4, { tiers = { { 500, 100 } } })
  return w, { recipes = { [1] = recipe(1, 1, { { 2, 1 }, { 3, 1 } }, { min = 5 }),
    [2] = recipe(2, 1, { { 4, 8 } }, { min = 5 }) }, cooldowns = {} }
end

test("one craft beyond demand is offered per product, not per recipe", function()
  local w, char = twoRecipes()
  eq(ids(plays(w, char).ranked), { "craft:1" })
  -- A flip of the product counts too: the better play stays.
  w.put(1, { tiers = { { 3000, 2 }, { 10000, 20 } }, usual = 10000, days = 6 })
  eq(w.ns.Deals.flip(w.P, 1) ~= nil, true)
  eq(#plays(w, char).ranked, 1)
end)

test("a craft beyond demand with half its cost paid holds the product", function()
  local w, char = twoRecipes()
  local P = carrying(w, 100 * GOLD, { owned = { [3] = 1 }, paid = { [3] = { qty = 1, unit = 2000, listed = 0 } } })
  -- The other recipe is now the better one.
  w.market.latest[4].tiers[1][1] = 1
  eq(ids(plays(w, char, P).ranked), { "craft:1" })
  w.put(1, { tiers = { { 3000, 2 }, { 10000, 20 } }, usual = 10000, days = 6 })
  eq(ids(plays(w, char, P).ranked), { "craft:1" }, "also against a flip")
end)

test("a craft beyond demand that is not really started gives way to a normal one", function()
  local w = h.world()
  w.put(1, { tiers = { { 10000, 20 } }, days = 6 })
  w.put(2, { tiers = { { 1000, 100 } } })
  w.put(3, { tiers = { { 3000, 100 } } })
  w.put(4, { tiers = { { 100, 100 } } })
  local char = { recipes = { [1] = recipe(1, 1, { { 2, 1 } }),
    [2] = recipe(2, 1, { { 3, 1 }, { 4, 1 } }, { min = 5 }) }, cooldowns = {} }
  eq(w.ns.Deals.craft(w.P, char.recipes[2]).gph > w.ns.Deals.craft(w.P, char.recipes[1]).gph, true, "the slow one is better")
  eq(ids(plays(w, char).ranked), { "craft:1" })
  local function holding(id, unit)
    return carrying(w, 100 * GOLD, { owned = { [id] = 1 }, paid = { [id] = { qty = 1, unit = unit, listed = 0 } } })
  end
  eq(ids(plays(w, char, holding(4, 100)).ranked), { "craft:1" }, "a leftover unit is no start")
  eq(ids(plays(w, char, holding(3, 3000)).ranked), { "craft:2" })
end)

test("one recipe's slow auction craft gives way to its own vendor craft", function()
  local w = h.world()
  w.put(1, { tiers = { { 10000, 20 } }, days = 6, vendor = 300, proven = true })
  w.put(2, { tiers = { { 1000, 100 } } })
  local r = recipe(1, 1, { { 2, 1 } }, { min = 5 })
  local char = { recipes = { [1] = r }, cooldowns = {} }
  eq(w.ns.Deals.craft(w.P, r).gph > w.ns.Deals.craftVendor(w.P, r).gph, true, "the slow one is better")
  eq(plays(w, char).ranked[1].kind, "craftvendor")
end)

local function huge(price)
  local w = h.world()
  w.put(1, { tiers = { { price, 3 } }, days = 6 })
  w.put(2, { tiers = { { 200, 100 } } })
  return w, recipe(1, 1, { { 2, 1 } }, { min = 200 })
end

test("a craft beyond demand counts only two days of sales against its full cost", function()
  local w, r = huge(10000)
  local p = w.ns.Deals.craft(w.P, r)
  eq(p.gain, w.P:net(1, 10000, 2, false, 0) - w.P:deposit(1, 200) - 200)
  eq({ p.sum[1].copper, p.limitWhy, p.risk.units, p.unit },
    { 20000, "Makes 200, about 1 sells a day.", 200, 10000 })
  local total = 0
  for _, row in ipairs(p.sum) do total = total + row.copper end
  eq(total, p.gain)
  -- Two sales do not pay the deposit on 200.
  local thin, again = huge(100)
  eq(thin.ns.Deals.craft(thin.P, again), nil)
end)

test("demand under one a day is not called none", function()
  local w, r = huge(100000)
  local P = carrying(w)
  P.demand = function() return 0.6 end
  eq(w.ns.Deals.craft(P, r).limitWhy, "Makes 200, less than 1 sells a day.")
end)

test("a plan's expected price is the sale price, not the counted sales spread over all units", function()
  local w, r = huge(10000)
  local log = { plans = {} }
  w.ns.Ledger.plan(log, w.ns.Deals.craft(w.P, r), 200, "craft", h.NOW)
  eq(log.plans[1].unit, 10000)
end)

test("a pinned craft beyond demand is priced the same way", function()
  local w, r = huge(10000)
  local p = w.ns.Deals.craft(w.P, r)
  local function have() return 0 end
  local pin = w.ns.Pin.new(p, r, { spend = 0, back = 0, profit = 0 }, have, h.NOW)
  local again = w.ns.Deals.pinned(w.P, pin, r, have)
  eq({ again.gain, again.sum[1].copper }, { p.gain, 20000 })
end)

test("salt bought for the shaker passes its cost to the refined salt", function()
  local ns, m = mock.boot()
  local function bags(deeprock, refined)
    m.bags[DEEPROCK], m.bags[SALT] = deeprock, refined
    m.fire("BAG_UPDATE_DELAYED")
    local timers = m.timers
    m.timers = {}
    for _, timer in ipairs(timers) do timer[2]() end
  end
  m.advance(20)
  ns.Events.fire("BUY_DONE", DEEPROCK, 1, 1000)
  bags(1, 0)
  bags(0, 1)
  local holdings = ns.App.char().holdings[ns.App.marketKey()]
  eq({ holdings[SALT] and holdings[SALT].qty, holdings[SALT] and holdings[SALT].unit }, { 1, 1000 })
  ns.Events.fire("AUCTION_SOLD", SALT, 1, 95000, 100000)
  local total = ns.App.char().profit.total
  eq({ total.cost, total.got }, { 1000, 95000 })
end)

test("damaged saved fields are mended and never read as a ready shaker", function()
  for _, broken in ipairs({ { read = true, salt = true }, { salt = {} }, { salt = { ready = "soon" } } }) do
    local saved = { chars = { ["Realm-Tester"] = { professions = {}, recipes = {}, cooldowns = {}, read = broken.read,
      salt = broken.salt } }, markets = { ["3-Realm-Horde"] = { latest = {
      [SALT] = { t = 0, qty = 40, tiers = { { 100000, 40 } } }, [DEEPROCK] = { t = 0, qty = 40, tiers = { { 1000, 40 } } } },
      history = {}, sales = {}, seenMail = {} } } }
    local ns = mock.boot({ saved = saved })
    eq(ns.App.plays("town", 60).first, {})
    eq(ns.App.cooldowns(), {})
    ns.Professions.hint()
  end
end)

test("a saved Legionite recipe is unread until Alchemy is opened", function()
  local w = h.world()
  w.put(1, { tiers = { { 100000, 40 } }, days = 6 })
  w.put(2, { tiers = { { 1000, 40 } } })
  local char = { recipes = { [1317279] = recipe(1317279, 1, { { 2, 1 } }, { cooldown = false }) }, cooldowns = {} }
  local function shown()
    local result = plays(w, char)
    local alt = { realm = "Realm", faction = "Horde", professions = {}, recipes = char.recipes, cooldowns = {} }
    local rows = w.ns.Cooldowns.ready({ P = w.P, chars = { ["Realm-Alt"] = alt }, now = h.NOW, realm = "Realm",
      faction = "Horde" })
    return { ids(result.first), ids(result.ranked), #rows }
  end
  eq(shown(), { {}, {}, 0 })
  -- As the window reads it.
  char.recipes[1317279].cooldown = true
  eq(shown(), { { "cooldown:1317279" }, {}, 1 })
end)

test("a saved Legionite recipe stays unread while the client hides its cooldown", function()
  local ns, m = mock.boot()
  ns.App.char().recipes[1317279] = recipe(1317279, 1, { { 2, 1 } }, { cooldown = false })
  m.recipes = { [1317279] = { info = { learned = true }, schematic = { name = "Legionite", outputItemID = 1,
    quantityMin = 1, quantityMax = 1, reagentSlotSchematics = { { reagentType = 1, quantityRequired = 1,
      reagents = { { itemID = 2 } } } } }, cooldown = { secret = true } } }
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.App.char().recipes[1317279].unread, true)
end)
