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
  -- Once complete, materials that went are asked for again only after unticking the step.
  bags(m, { [CLOTH] = 3 })
  eq(current(ns), "craft")
  ns.Pins.tick("buy:1")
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

local function market(ns)
  return ns.DB.market(ns.App.db, ns.App.marketKey())
end

local function offered(ns, m, itemID)
  m.advance(1)
  local result = ns.App.plays("town", 60)
  for _, play in ipairs(result.ranked) do
    if play.itemID == itemID then return play end
  end
end

test("a material kept back is never bought while you hold no more than that", function()
  for _, amount in ipairs({ "all", 100 }) do
    local ns, m = setup()
    ns.App.char().keep = { items = { [CLOTH] = amount } }
    eq({ offered(ns, m, BAG) }, {})
    bags(m, { [CLOTH] = 100 })
    eq({ offered(ns, m, BAG) }, {})
  end
  local ns, m = setup()
  ns.App.char().keep = { items = { [CLOTH] = 10 } }
  m.bags[CLOTH] = 16
  local play = offered(ns, m, BAG)
  eq(play ~= nil, true)
  eq(play.owned[1].qty, 6)
end)

test("what kept materials cost counts towards the limit of what is made from them", function()
  local ns = setup()
  ns.App.char().keep = { items = { [CLOTH] = 10 } }
  local P = ns.Pricing.new({ market = market(ns), items = ns.App.db.items, day = ns.App.day(), now = time(),
    owned = { [CLOTH] = 30 }, paid = { [CLOTH] = { qty = 30, unit = 100 } }, money = 100000,
    keep = ns.App.char().keep })
  eq(ns.Deals.shop(P, { [CLOTH] = 2 }).paidCost, 3000)
end)

test("a material kept after pinning puts the plan on hold", function()
  local ns, m = pinned()
  ns.App.char().keep = { items = { [CLOTH] = "all" } }
  local state = ns.Pins.state()
  eq({ state.play, state.why }, { nil, "You keep Cloth back, so this plan is on hold." })
  -- Held below the kept amount, it stays on hold.
  ns.App.char().keep.items[CLOTH] = 50
  bags(m, { [CLOTH] = 20 })
  eq(ns.Pins.state().why, "You keep Cloth back, so this plan is on hold.")
  ns.App.char().keep = { items = { [BAG] = "all" } }
  eq({ ns.Pins.state().play, ns.Pins.state().why }, { nil, "You keep Bag back, so this plan is on hold." })
end)

test("unticking a finished buy step says there is nothing to buy", function()
  local ns, m = setup()
  ns.Pins.pin({ kind = "flip", itemID = CLOTH, qty = 10, gain = 500, cash = 1000, confidence = "some",
    buys = { { itemID = CLOTH, qty = 10 } } })
  buy(ns, CLOTH, 10, 1000)
  bags(m, { [CLOTH] = 10 })
  ns.Pins.tick("buy:1")
  local state = ns.Pins.state()
  eq({ state.broken, state.why, state.play }, { nil, "Nothing left to buy. Tick this step." })
  ns, m = pinned()
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  for _ = 1, 4 do m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE) end
  bags(m, { [CLOTH] = 0, [THREAD] = 0, [BAG] = 4 })
  ns.Pins.tick("buy:1")
  eq(ns.Pins.state().why, "Nothing left to buy. Tick this step.")
end)

test("a pin that cannot be worked out is marked broken and can still be unpinned", function()
  local ns = pinned()
  ns.Deals.pinned = function() error("boom") end
  local state = ns.Pins.state()
  eq({ state.broken, state.pin.itemID, #state.steps }, { true, BAG, 0 })
  ns.Pins.unpin()
  eq(ns.Pins.state(), nil)
end)

test("damaged saved data is repaired at login", function()
  local ns = pinned()
  local db = ns.App.db
  local char = ns.App.char()
  char.pin.got[CLOTH] = "x"
  char.keep = 5
  db.chars["Realm-Other"] = { keep = { gold = 5, items = 7 }, professions = {}, recipes = {}, cooldowns = {} }
  db.chars["Realm-Third"] = { keep = { items = { x = 1, [4] = 2 } }, professions = {}, recipes = {}, cooldowns = {} }
  local _, login = setup(db)
  login.fire("PLAYER_LOGIN")
  char = db.chars["Realm-Tester"]
  eq({ char.pin, char.keep }, {})
  eq({ db.chars["Realm-Other"].keep.items, db.chars["Realm-Third"].keep.items }, { {}, { [4] = 2 } })
end)

test("a pinned or paused product is offered by no other plan", function()
  local ns, m = setup()
  eq(offered(ns, m, BAG) ~= nil, true)
  ns.Pins.pin(planned(ns))
  eq({ offered(ns, m, BAG) }, {})
  ns.Pins.pause(true)
  eq({ offered(ns, m, BAG) }, {})
  ns.Pins.unpin()
  eq(offered(ns, m, BAG) ~= nil, true)
end)

test("a pinned craft buys only as many as each pay on their own", function()
  local ns = pinned()
  -- Two bags' worth of cheap cloth: the total of four still pays, the third and fourth do not.
  market(ns).latest[CLOTH].tiers = { { 100, 4 }, { 1100, 500 } }
  local state = ns.Pins.state()
  eq({ state.why, state.play.qty, state.play.buys[1].qty, state.play.buys[1].maxUnit }, { nil, 2, 4, 100 })
end)

test("a pinned purchase for a vendor takes only the price steps that pay", function()
  local ns, m = setup()
  ns.App.db.items[CLOTH].vendor = 1000
  ns.App.db.vendorSeen[CLOTH], ns.App.db.vendorSold[CLOTH] = 1000, { t = m.now, claim = 1000 }
  ns.Pins.pin({ kind = "vendorflip", itemID = CLOTH, qty = 10, gain = 9000, cash = 1000, confidence = "listing",
    buys = { { itemID = CLOTH, qty = 10 } } })
  market(ns).latest[CLOTH].tiers = { { 100, 5 }, { 1100, 500 } }
  local play = ns.Pins.state().play
  eq({ play.qty, play.buys[1].maxUnit }, { 5, 100 })
end)

test("a missed cast does not make the pin ask to buy it all again", function()
  local ns, m = pinned()
  buy(ns, CLOTH, 8, 800)
  buy(ns, THREAD, 4, 200)
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  bags(m, { [CLOTH] = 4, [THREAD] = 2, [BAG] = 2 })
  local state = ns.Pins.state()
  eq({ state.current.key, state.current.qty, state.play }, { "craft", 2 })
  -- A cast that is announced after the bags showed it is not counted twice.
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE)
  bags(m, { [CLOTH] = 2, [THREAD] = 1, [BAG] = 3 })
  eq(ns.Pins.state().current.qty, 1)
  bags(m, { [CLOTH] = 0, [THREAD] = 0 })
  eq(ns.Pins.state().current.key, "craft")
end)

test("only what the pin made ticks its sell step, and a buyback takes it off again", function()
  local ns, m = setup()
  local play = planned(ns)
  m.bags[BAG] = 50
  ns.Pins.pin(play)
  ns.Events.fire("LISTED", BAG, 4)
  eq({ ns.App.char().pin.listed, current(ns) }, { 0, "buy:1" })
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  for _ = 1, 2 do m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE) end
  ns.Events.fire("VENDOR_SOLD", BAG, 4, 4000)
  eq(ns.App.char().pin.listed, 2)
  ns.Events.fire("VENDOR_RETURNED", BAG, 4)
  eq(ns.App.char().pin.listed, 0)
end)

-- A repeatable stream, so that a failing round can be run again.
local function random(seed)
  return function(most)
    seed = (seed * 16807) % 2147483647
    return seed % most + 1
  end
end

test("random keeping, pinning and buying over 60 rounds stays within the limits", function()
  for seed = 1, 40 do
    local roll = random(seed)
    local ns, m = setup()
    local book, today = market(ns), ns.App.day()
    -- Three products with their own materials and no sales, so what each one costs can be told apart.
    local products = { [31] = { 11, 12 }, [32] = { 13, 14 }, [33] = { 15 } }
    local function put(id, price)
      ns.App.db.items[id] = { name = "Thing" .. id, stack = 20, bind = 0, commodity = true }
      book.latest[id] = { t = m.now, checked = m.now, qty = 500, tiers = { { price, 500 } } }
      for ago = 0, 5 do ns.History.record(book.history, id, today - ago, price, 500) end
    end
    local char, owner, bag, spent = ns.App.char(), {}, {}, {}
    char.recipes = {}
    for itemID, materials in pairs(products) do
      local reagents = {}
      for i, id in ipairs(materials) do
        put(id, 500 * i)
        reagents[i], owner[id] = { id, i }, itemID
      end
      put(itemID, 30000)
      char.recipes[itemID + 100] = { id = itemID + 100, profession = "Tailoring", itemID = itemID, min = 1, max = 1,
        reagents = reagents }
      spent[itemID] = 0
    end
    local start = 2000000 + roll(2000000)
    m.money = start
    local function keeping()
      return char.keep and char.keep.gold or 0
    end
    local function purchase(play)
      for _, wanted in ipairs(play.buys) do
        local id, qty, cost = wanted.itemID, wanted.qty, wanted.cost
        assert(m.money - cost >= keeping(), "seed " .. seed .. " spent kept gold")
        local kept = ns.Keep.units(char.keep, id)
        assert(not play.recipeID or kept == 0 or (bag[id] or 0) > kept, "seed " .. seed .. " bought a kept material")
        m.money = m.money - cost
        spent[owner[id]] = spent[owner[id]] + cost
        bag[id] = (bag[id] or 0) + qty
        buy(ns, id, qty, cost)
        bags(m, { [id] = bag[id] })
      end
    end
    for round = 1, 60 do
      m.advance(600)
      local action, id = roll(10), 10 + roll(5)
      local state = ns.Pins.state()
      if action == 1 and not state then
        local plays = ns.App.plays("town", 60).ranked
        if plays[1] then ns.Pins.pin(plays[roll(#plays)]) end
      elseif action == 2 and state then
        ns.Pins.pause(roll(2) == 1)
      elseif action == 3 then
        ns.Pins.unpin()
      elseif action == 4 and state and state.steps[1] then
        ns.Pins.tick(state.steps[roll(#state.steps)].key)
      elseif action == 5 then
        char.keep = { gold = roll(3) == 1 and 0 or roll(start), items = char.keep and char.keep.items or {} }
      elseif action == 6 then
        char.keep = char.keep or { items = {} }
        char.keep.items[id] = ({ "all", roll(100) })[roll(3)]
      elseif action == 7 then
        book.latest[id].tiers = { { 200 + roll(3000), roll(100) }, { 4000 + roll(9000), 500 } }
      end
      ns.Events.fire("KEEP_CHANGED")
      ns.Events.fire("DATA_CHANGED")
      m.advance(1)
      state = ns.Pins.state()
      assert(not (state and state.broken), "seed " .. seed .. " broke the pin in round " .. round)
      local play = state and not state.pin.paused and state.play or ns.App.plays("town", 60).ranked[1]
      if play and not play.test and roll(3) > 1 then purchase(play) end
      -- Craft what the bags hold, and not every cast is announced.
      for recipeID, recipe in pairs(char.recipes) do
        while roll(3) > 1 do
          local enough = true
          for _, reagent in ipairs(recipe.reagents) do enough = enough and (bag[reagent[1]] or 0) >= reagent[2] end
          if not enough then break end
          for _, reagent in ipairs(recipe.reagents) do
            bag[reagent[1]] = bag[reagent[1]] - reagent[2]
            bags(m, { [reagent[1]] = bag[reagent[1]] })
          end
          if roll(4) > 1 then m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", recipeID) end
          bag[recipe.itemID] = (bag[recipe.itemID] or 0) + 1
          bags(m, { [recipe.itemID] = bag[recipe.itemID] })
        end
      end
      local total = 0
      for itemID in pairs(products) do
        total = total + spent[itemID]
        local share = spent[itemID] / (m.money + spent[itemID])
        assert(share <= 0.14, "seed " .. seed .. " round " .. round .. " has " .. share .. " in one product")
      end
      assert(total / (m.money + total) <= 0.5 + 1e-3, "seed " .. seed .. " round " .. round .. " passes half")
    end
  end
end)

local function sellItem(ns, itemID)
  for _, item in ipairs(ns.App.goods()) do
    if item.itemID == itemID then return item end
  end
end

-- Four bags made for the pin, in the bags.
local function crafted()
  local ns, m = pinned()
  bags(m, { [CLOTH] = 8, [THREAD] = 4 })
  for _ = 1, 4 do m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", RECIPE) end
  bags(m, { [CLOTH] = 0, [THREAD] = 0, [BAG] = 4 })
  return ns, m
end

test("Sell advises only what is neither kept nor set aside by the pin", function()
  local ns, m = crafted()
  eq(sellItem(ns, BAG), nil)
  bags(m, { [BAG] = 6 })
  eq(sellItem(ns, BAG).free, 2)
  ns.App.char().keep = { items = { [BAG] = 1 } }
  eq(sellItem(ns, BAG).free, 1)
  -- What comes back unsold is the pin's again.
  ns.App.char().keep = nil
  bags(m, { [BAG] = 2 })
  ns.Events.fire("LISTED", BAG, 2)
  bags(m, { [BAG] = 0 })
  ns.Events.fire("LISTED", BAG, 2)
  eq(ns.Pins.state().current, nil)
  ns.Events.fire("AUCTION_RETURNED", BAG, 2, "cancelled")
  bags(m, { [BAG] = 2 })
  -- The sell step is open again, and Sell says nothing about the two.
  eq({ ns.App.char().pin.listed, current(ns) }, { 2, "sell" })
  eq(sellItem(ns, BAG), nil)
end)

test("returned auctions of kept goods are still booked and learned from", function()
  local ns, m = setup()
  ns.App.char().keep = { items = { [BAG] = "all" } }
  bags(m, { [BAG] = 3 })
  ns.Events.fire("AUCTION_RETURNED", BAG, 2, "expired")
  local log = ns.App.char().profit
  eq({ ns.Ledger.lost(log, BAG).each > 0, #ns.DB.market(ns.App.db, ns.App.marketKey(true)).misses[BAG] },
    { true, 1 })
  -- The two in the mail and the three in the bags, kept or not.
  eq(ns.App.pricing():held(BAG), 5)
end)

-- The Sell tab's advice for the bags, were none set aside, beside what the pin's sell step is given.
local function advice(ns)
  local state = ns.Pins.state()
  eq(current(ns), "sell")
  local paused = ns.App.char().pin
  ns.App.char().pin = nil
  local tab = sellItem(ns, BAG)
  ns.App.char().pin = paused
  eq({ state.sale.verdict, state.sale.headline, state.sale.reason }, { tab.verdict, tab.headline, tab.reason })
  local headline, reason = ns.Seller.said(state.pricing, state.sale)
  return state.sale.verdict, headline, reason
end

test("the pin's sell step says what the Sell tab says: list, wait and scan first", function()
  local ns, m = crafted()
  local latest = market(ns).latest[BAG]
  eq({ advice(ns) }, { "list", "List 4 now at 20s each", "The price is about as usual." })
  latest.tiers = { { 1500, 500 } }
  local verdict, headline = advice(ns)
  eq({ verdict, headline }, { "wait", "Wait for a better price" })
  latest.tiers = { { 2000, 500 } }
  latest.t = m.now - 7200
  eq({ select(2, advice(ns)) }, { "Scan before you list", "This price may be out of date." })
end)

test("the pin's sell step says what the Sell tab says: sell to a vendor, or try one", function()
  local ns, m = crafted()
  ns.App.db.items[BAG].vendor = 5000
  local verdict, headline = advice(ns)
  eq({ verdict, headline }, { "test", "Sell 1 to a vendor first" })
  ns.App.db.vendorSeen[BAG], ns.App.db.vendorSold[BAG] = 5000, { t = m.now, claim = 5000 }
  verdict, headline = advice(ns)
  eq({ verdict, headline }, { "vendor", "Sell 4 to a vendor" })
end)

test("a pin's sell step has nothing to sell when the product is kept", function()
  local ns = crafted()
  ns.App.char().keep = { items = { [BAG] = "all" } }
  local state = ns.Pins.state()
  eq({ state.current.key, state.sale }, { "sell" })
end)

test("a pinned craft is not refused for the least deposit on its first one", function()
  local ns = pinned()
  -- One bag alone would not earn 10% after that 1s deposit; the four together do.
  market(ns).latest[CLOTH].tiers = { { 50, 500 } }
  market(ns).latest[BAG].tiers = { { 200, 500 } }
  local state = ns.Pins.state()
  eq({ state.why, state.play and state.play.qty }, { nil, 4 })
end)

test("the pin and the Sell tab never advise on the same units", function()
  local ns, m = crafted()
  bags(m, { [BAG] = 34 })
  local state = ns.Pins.state()
  eq({ state.sale.free, state.sale.qty, sellItem(ns, BAG).free }, { 4, 4, 30 })
  -- Listed units are the Sell tab's: the pin advises on the two it has left.
  bags(m, { [BAG] = 32 })
  ns.Events.fire("LISTED", BAG, 2)
  state = ns.Pins.state()
  eq({ state.sale.free, state.sale.qty, state.sale.verdict, sellItem(ns, BAG).free }, { 2, 2, "list", 30 })
end)

test("a pin with nothing left to sell says why", function()
  local ns, m = crafted()
  ns.App.char().keep = { items = { [BAG] = 4 } }
  local state = ns.Pins.state()
  eq({ state.spare, state.kept }, { 0, true })
  ns.App.char().keep = nil
  bags(m, { [BAG] = 0 })
  state = ns.Pins.state()
  eq({ state.spare, state.kept }, { 0, false })
end)
