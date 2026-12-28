local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local mock = dofile("tests/wowmock.lua")

local CLOTH, THREAD, BAG, RECIPE = 1, 2, 3, 100

-- A tailor who buys 2 cloth and 1 thread a bag, and sells bags.
local function setup(saved)
  local ns, m = mock.boot({ saved = saved })
  ns.VendorGoods = {}
  if saved then return ns, m end
  local market, today = ns.DB.market(ns.App.db, ns.App.marketKey()), ns.App.day()
  local function put(id, name, price)
    ns.App.db.items[id] = { name = name, stack = 20, bind = 0, commodity = true }
    market.latest[id] = { t = m.now, checked = m.now, qty = 500, tiers = { { price, 500 } } }
    for ago = 0, 5 do ns.History.record(market.history, id, today - ago, price, 500) end
  end
  put(CLOTH, "Cloth", 100)
  put(THREAD, "Thread", 50)
  put(BAG, "Bag", 2000)
  market.sales[BAG] = { { t = m.now - 60, count = 280, gross = 0 } }
  local char = ns.App.char()
  char.professions = { Tailoring = 300 }
  char.recipes[RECIPE] = { id = RECIPE, name = "Bag", profession = "Tailoring", itemID = BAG, min = 1, max = 1,
    reagents = { { CLOTH, 2 }, { THREAD, 1 } } }
  return ns, m
end

local function planned(ns)
  local recipe = ns.App.char().recipes[RECIPE]
  local P = ns.App.pricing()
  local play = ns.Deals.craft(P, recipe)
  -- Four bags keep the numbers small.
  local basket = ns.Deals.shop(P, { [CLOTH] = 8, [THREAD] = 4 })
  play.qty, play.buys, play.vendor, play.owned = 4, basket.buys, basket.vendor, basket.owned
  play.cash, play.ownedCost, play.gain = 1000, 0, 6000
  return play
end

local function pinned()
  local ns, m = setup()
  ns.Pins.pin(planned(ns))
  return ns, m
end

local function done(ns)
  local found = {}
  for _, step in ipairs(ns.Pins.state().steps) do found[#found + 1] = step.key .. (step.done and "+" or "-") end
  return table.concat(found, " ")
end

local function current(ns)
  local state = ns.Pins.state()
  return state.current and state.current.key
end

local function bags(m, counts)
  for id, count in pairs(counts) do m.bags[id] = count end
  m.fire("BAG_UPDATE_DELAYED")
end

local function buy(ns, id, qty, total)
  ns.Events.fire("BUY_CONFIRMED", id, qty, total)
  ns.Events.fire("BUY_DONE", id, qty, total)
end

test("pinning saves what the plan was, and the steps start at the first buy", function()
  local ns = pinned()
  local pin = ns.App.char().pin
  eq({ pin.kind, pin.recipeID, pin.itemID, pin.qty }, { "craft", RECIPE, BAG, 4 })
  eq(pin.figures.spend, 1000)
  eq(done(ns), "buy:1- buy:2- mail- craft- sell-")
  eq(current(ns), "buy:1")
end)

test("steps tick from purchases, mail, crafts and posts, and survive a reload", function()
  local ns = pinned()
  local m
  buy(ns, CLOTH, 8, 800)
  eq(done(ns), "buy:1+ buy:2- mail- craft- sell-")
  buy(ns, THREAD, 4, 200)
  eq(current(ns), "mail")
  -- Its own purchases change neither the quantity nor the steps.
  eq({ ns.App.char().pin.qty, #ns.Pins.state().steps }, { 4, 5 })
  ns, m = setup(ns.App.db)
  eq(current(ns), "mail")
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  eq(current(ns), "craft")
  for i = 1, 4 do
    m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE)
    bags(m, { [CLOTH] = 8 - 2 * i, [THREAD] = 4 - i, [BAG] = i })
  end
  eq(done(ns), "buy:1+ buy:2+ mail+ craft+ sell-")
  ns.Events.fire("LISTED", BAG, 4)
  eq(done(ns), "buy:1+ buy:2+ mail+ craft+ sell+")
  eq(ns.Pins.state().current, nil)
end)

test("materials bought elsewhere tick the step, and materials used elsewhere untick it", function()
  local ns, m = pinned()
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  eq(done(ns), "buy:1+ buy:2+ mail+ craft- sell-")
  bags(m, { [CLOTH] = 3 })
  eq(current(ns), "buy:1")
  eq(ns.Pins.state().steps[1].qty, 5)
end)

test("crafting more or fewer is counted, and a step can be ticked and unticked by hand", function()
  local ns, m = pinned()
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE)
  bags(m, { [CLOTH] = 6, [THREAD] = 3, [BAG] = 1 })
  eq(current(ns), "craft")
  eq(ns.Pins.state().steps[4].qty, 3)
  ns.Pins.tick("craft")
  eq(done(ns), "buy:1+ buy:2+ mail+ craft+ sell-")
  ns.Pins.tick("craft")
  eq(current(ns), "craft")
  ns.Pins.tick("sell")
  eq(done(ns), "buy:1+ buy:2+ mail+ craft- sell+")
  eq(current(ns), "craft")
  ns.Pins.tick("craft")
  eq(ns.Pins.state().current, nil)
end)

test("goods bought for the pin are left out of other plans but still count in the limits", function()
  local ns, m = pinned()
  buy(ns, CLOTH, 8, 800)
  bags(m, { [CLOTH] = 10 })
  eq(ns.App.pricing():owned(CLOTH), 2)
  eq(ns.App.pricing():held(CLOTH), 10)
  eq(ns.App.pricing().invested, 800)
  eq(ns.App.pricing(true):owned(CLOTH), 10)
  ns.Pins.unpin()
  eq(ns.App.pricing():owned(CLOTH), 10)
end)

test("pinning allows nothing: the buys left are planned at current prices and within the limits", function()
  local ns, m = pinned()
  local state = ns.Pins.state()
  eq({ state.play.id, state.play.cash, #state.play.buys }, { "pin", 1000, 2 })
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.latest[CLOTH].tiers = { { 120, 500 } }
  eq(ns.Pins.state().play.cash, 1160)
  m.money = 900
  state = ns.Pins.state()
  eq({ state.play, state.why }, { nil, ns.Deals.NO_GOLD })
  ns.App.char().keep = { gold = 900, items = {} }
  eq(ns.Pins.state().play, nil)
  eq(ns.Pins.state().why:find("nothing to spend") ~= nil, true)
end)

test("a plan that no longer pays says so, and never asks to buy more at a loss", function()
  local ns, m = pinned()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.latest[CLOTH].tiers = { { 5000, 500 } }
  local state = ns.Pins.state()
  eq({ state.play, state.why, state.bought }, { nil, "At current prices this no longer pays.", false })
  -- With materials for one bag already bought, finish that and buy nothing.
  buy(ns, CLOTH, 2, 200)
  buy(ns, THREAD, 1, 50)
  bags(m, { [CLOTH] = 2, [THREAD] = 1 })
  state = ns.Pins.state()
  eq({ state.play, state.craftable, state.why }, { nil, 1, "Buying more does not pay now. Craft with what you have." })
  bags(m, { [THREAD] = 0 })
  state = ns.Pins.state()
  eq({ state.craftable, state.why }, { 0, "Buying more does not pay now. See the Sell tab." })
end)

test("a forgotten recipe says so", function()
  local ns = pinned()
  ns.App.char().professions = { Mining = 1 }
  eq(ns.Pins.state().why, "You no longer know this recipe.")
  eq(ns.Pins.state().lost, true)
end)

test("a flip counts what it bought even after it is listed", function()
  local ns, m = setup()
  local play = { kind = "flip", itemID = CLOTH, qty = 10, gain = 500, cash = 1000, confidence = "some",
    buys = { { itemID = CLOTH, qty = 10, cost = 1000, maxUnit = 100 } }, sum = { { copper = 1600 }, { copper = -80 } } }
  m.bags[CLOTH] = 3
  ns.Pins.pin(play)
  eq(done(ns), "buy:1- mail- sell-")
  buy(ns, CLOTH, 10, 1000)
  eq(current(ns), "mail")
  bags(m, { [CLOTH] = 13 })
  eq(current(ns), "sell")
  eq(ns.App.pricing():owned(CLOTH), 3)
  bags(m, { [CLOTH] = 3 })
  ns.Events.fire("LISTED", CLOTH, 10)
  eq(ns.Pins.state().current, nil)
end)

test("one pin at a time, per character, and broken saved data is dropped", function()
  local ns = pinned()
  ns.Pins.pin(planned(ns))
  eq(ns.App.char().pin.qty, 4)
  _G.UnitName = function() return "Other" end
  eq(ns.Pins.state(), nil)
  _G.UnitName = function() return "Tester" end
  for _, broken in ipairs({ 5, {}, { v = 1 }, { v = 1, itemID = 3, qty = 4 },
    { v = 1, itemID = 3, qty = 4, materials = { 1 }, figures = {}, got = {}, manual = {} } }) do
    ns.App.char().pin = broken
    eq(ns.Pins.state(), nil)
    eq(ns.App.char().pin, nil)
    eq(ns.App.pricing():owned(CLOTH), 0)
  end
end)

test("a vendor sale ticks the last step of a plan for a vendor", function()
  local ns, m = setup()
  local recipe = ns.App.char().recipes[RECIPE]
  ns.Pins.pin({ kind = "craftvendor", recipeID = recipe.id, itemID = BAG, qty = 2, gain = 100, cash = 500,
    confidence = "vendor", buys = {} })
  eq(done(ns), "craft- sell-")
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE)
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE)
  eq(current(ns), "sell")
  ns.Events.fire("VENDOR_SOLD", BAG, 2, 400)
  eq(ns.Pins.state().current, nil)
end)

test("another recipe may not craft with what is pinned; the pinned one may", function()
  local ns, m = pinned()
  local recipes = ns.App.char().recipes
  recipes[101] = { id = 101, name = "Sheet", profession = "Tailoring", itemID = 4, min = 1, max = 1,
    reagents = { { CLOTH, 2 } } }
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  eq({ ns.Professions.craft(101, 1) }, { false, "That would use items you keep back or pinned." })
  eq({ ns.Professions.craft(RECIPE, 4) }, { false, "Open Tailoring first, then press craft again." })
end)

test("pausing keeps the pin and its goods", function()
  local ns, m = pinned()
  bags(m, { [CLOTH] = 8 })
  ns.Pins.pause(true)
  eq({ ns.App.char().pin.paused, ns.App.pricing():owned(CLOTH) }, { true, 0 })
  ns.Pins.pause(false)
  eq(ns.App.char().pin.paused, nil)
end)

test("a pinned flip is priced as a flip, and waits when the price has moved", function()
  local ns, m = setup()
  local market, today = ns.DB.market(ns.App.db, ns.App.marketKey()), ns.App.day()
  market.latest[CLOTH].tiers = { { 100, 10 }, { 1000, 200 } }
  market.history[CLOTH] = nil
  for ago = 0, 9 do ns.History.record(market.history, CLOTH, today - ago, ago == 0 and 100 or 1000, 210) end
  local flip = ns.Deals.flip(ns.App.pricing(), CLOTH)
  ns.Pins.pin(flip)
  local state = ns.Pins.state()
  eq({ state.why, state.play.cash }, { nil, flip.cash })
  ns.App.pricing().market.moved = { [CLOTH] = { day = today, price = 100 } }
  eq(ns.Pins.state().why, ns.Deals.MOVED)
  eq(m.count("StartCommoditiesPurchase"), 0)
end)

test("an unproven vendor price keeps its 1% limit while pinned", function()
  local ns, m = setup()
  ns.App.db.items[BAG].vendor = 1000
  ns.Pins.pin({ kind = "craftvendor", recipeID = RECIPE, itemID = BAG, qty = 2, gain = 1500, cash = 500,
    confidence = "vendor", buys = { { itemID = CLOTH, qty = 4 }, { itemID = THREAD, qty = 2 } } })
  eq(ns.Pins.state().play.risk.sales, false)
  m.money = 40000
  local state = ns.Pins.state()
  eq(state.play, nil)
  eq(state.why:find("1%", 1, true) ~= nil, true)
  ns.App.db.vendorSeen[BAG], ns.App.db.vendorSold[BAG] = 1000, { t = m.now, claim = 1000 }
  eq(ns.Pins.state().play.risk, nil)
end)
