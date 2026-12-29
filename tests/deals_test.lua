local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test

local function recipe(id, itemID, reagents, extra)
  local r = { id = id, itemID = itemID, min = 1, max = 1, reagents = reagents }
  for key, value in pairs(extra or {}) do r[key] = value end
  return r
end

local function crafting(spec)
  local w = h.world()
  w.put(100, { tiers = { { 9500, spec.listed or 500 } }, days = 6, sold = spec.sold })
  w.put(200, { tiers = { { 5500, 40 }, { 20000, 100 } } })
  return w, recipe(1, 100, { { 200, 1 } }, { castSeconds = 3 })
end

local function total(sum)
  local copper = 0
  for _, row in ipairs(sum) do copper = copper + row.copper end
  return copper
end

test("40 crafts at 95s with 22g of materials gain 14g 10s after the cut", function()
  local w, r = crafting({ sold = 400 })
  w.P.saleChance = function() return 1 end
  local p = w.ns.Deals.craft(w.P, r)
  eq({ p.qty, p.gain, total(p.sum) }, { 40, 141000, 141000 })
  eq(w.ns.Format.money(p.gain), "14g 10s")
  eq(p.buys, { { itemID = 200, qty = 40, cost = 220000, maxUnit = 5500 } })
  eq({ p.seconds, p.gph }, { 180, 2820000 })
  eq(p.sure, "Fairly sure. You sold 400 in the last two weeks.")
  eq(p.limitWhy, "The next one would cost more in materials than it brings in.")
end)

test("demand caps the batch", function()
  local w, r = crafting({ listed = 100 })
  local p = w.ns.Deals.craft(w.P, r)
  eq({ p.qty, p.limitWhy }, { 10, "Demand: about 10 sell a day." })
  eq(total(p.sum), p.gain)
end)

test("time caps the batch", function()
  local w, r = crafting({ sold = 400 })
  eq(w.ns.Deals.craft(w.P, r, { seconds = 75 }).qty, 5)
  eq(w.ns.Deals.craft(w.P, r, { seconds = 60 }), nil)
end)

test("nothing from an empty market, a bound item or unpriced materials", function()
  local w, r = crafting({})
  w.market.latest[200] = nil
  eq(w.ns.Deals.craft(w.P, r), nil)
  eq(w.ns.Deals.cooldown(w.P, r, nil, h.NOW), nil)
  w, r = crafting({})
  w.items[100].bind = 1
  eq(w.ns.Deals.craft(w.P, r), nil)
  local empty = h.world()
  eq(empty.ns.Deals.craft(empty.P, r), nil)
  eq(empty.ns.Deals.craftVendor(empty.P, r), nil)
  eq(empty.ns.Deals.flip(empty.P, 100), nil)
  eq(empty.ns.Deals.vendorFlip(empty.P, 100), nil)
end)

test("vendor sold reagents use the cheaper source", function()
  local w = h.world()
  w.ns.VendorGoods = { [2320] = 10 }
  w.put(2320, { tiers = { { 4, 3 }, { 50, 100 } } })
  local basket = w.ns.Deals.shop(w.P, { [2320] = 10 })
  eq({ basket.cost, basket.vendorCost, basket.buys[1].qty, basket.buys[1].maxUnit }, { 82, 70, 3, 4 })
end)

test("craft to vendor only when the vendor pays more than the materials", function()
  local w = h.world()
  w.put(100, { vendor = 3000, proven = true })
  w.put(200, { tiers = { { 2000, 5 } } })
  local r = recipe(1, 100, { { 200, 1 } })
  local p = w.ns.Deals.craftVendor(w.P, r)
  eq({ p.qty, p.gain, p.confidence, p.low == p.high }, { 5, 5000, "vendor", true })
  eq(p.sure, "A vendor has paid you this price before. The material listings may be gone.")
  w.db.vendorSeen[100] = nil
  w.items[100].vendor = 2000
  eq(w.ns.Deals.craftVendor(w.P, r), nil)
  w.items[100].vendor = nil
  eq(w.ns.Deals.craftVendor(w.P, r), nil)
end)

test("cooldown is one cast and waits until ready", function()
  local w, r = crafting({ sold = 400 })
  eq(w.ns.Deals.cooldown(w.P, r, h.NOW + 1, h.NOW), nil)
  eq(w.ns.Deals.cooldown(w.P, r, h.NOW, h.NOW).qty, 1)
end)

local function flipping(days, tiers, listed)
  local w = h.world()
  w.put(1, { tiers = tiers, qty = listed, usual = 1000, days = days })
  return w
end

test("flip needs five days of history", function()
  local tiers = { { 500, 4 }, { 1000, 100 } }
  local four = flipping(4, tiers)
  four.ns.History.record(four.market.history, 1, h.DAY, 500, 104)
  eq(four.ns.Deals.flip(four.P, 1), nil)
  local five = flipping(5, tiers)
  five.ns.History.record(five.market.history, 1, h.DAY, 500, 104)
  local p = five.ns.Deals.flip(five.P, 1)
  eq({ p.qty, p.buys[1].cost, p.buys[1].maxUnit, total(p.sum) == p.gain }, { 4, 2000, 500, true })
end)

test("flip relists under the next listing and leaves no cheap ones behind", function()
  local close = flipping(6, { { 500, 4 }, { 520, 100 } })
  eq(close.ns.Deals.flip(close.P, 1), nil)
  local tooMany = flipping(6, { { 500, 50 }, { 1000, 10 } })
  eq(tooMany.ns.Deals.flip(tooMany.P, 1), nil)
  local unseen = flipping(6, { { 500, 4 } }, 80)
  eq(unseen.ns.Deals.flip(unseen.P, 1), nil)
end)

test("flip starts at 75% of the usual", function()
  local at = flipping(6, { { 750, 4 }, { 1000, 100 } })
  at.market.sales[1] = { { t = h.NOW, count = 400, gross = 0 } }
  eq(at.ns.Deals.flip(at.P, 1) ~= nil, true)
  local above = flipping(6, { { 760, 4 }, { 1000, 100 } })
  above.market.sales[1] = { { t = h.NOW, count = 400, gross = 0 } }
  eq(above.ns.Deals.flip(above.P, 1), nil)
end)

test("vendor flip buys only below the vendor price", function()
  local w = h.world()
  w.put(1, { vendor = 100, proven = true, tiers = { { 60, 2 }, { 90, 3 }, { 100, 50 } } })
  local p = w.ns.Deals.vendorFlip(w.P, 1)
  eq({ p.qty, p.gain, p.buys[1].maxUnit, p.town }, { 5, 110, 90, true })
  w.db.vendorSeen[1] = nil
  w.items[1].vendor = 60
  eq(w.ns.Deals.vendorFlip(w.P, 1), nil)
  w.items[1].vendor = nil
  eq(w.ns.Deals.vendorFlip(w.P, 1), nil)
end)

local function twoReagents()
  local w = h.world()
  w.put(100, { tiers = { { 9500, 100 } }, days = 6 })
  w.put(200, { tiers = { { 1000, 10 }, { 20000, 100 } }, usual = 2000, days = 6 })
  w.put(300, { tiers = { { 1000, 10 }, { 20000, 100 } }, usual = 2000, days = 6 })
  return w, recipe(1, 100, { { 200, 1 }, { 300, 1 } })
end

local function pricingWith(w, owned)
  return w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY, now = h.NOW, owned = owned })
end

test("after buying reagent A the plan keeps its size and only asks for B", function()
  local w, r = twoReagents()
  local before = w.ns.Deals.craft(w.P, r)
  eq({ before.qty, #before.buys }, { 10, 2 })
  table.remove(w.market.latest[200].tiers, 1)
  local P = pricingWith(w, { [200] = 10 })
  local p = w.ns.Deals.craft(P, r)
  eq({ p.qty, #p.buys, p.buys[1].itemID, p.buys[1].qty }, { 10, 1, 300, 10 })
  eq(total(p.sum), p.gain)
  local kept = P:net(200, P:sell(200), 10, true, 1)
  eq(kept > 0, true)
  eq(p.gain, P:net(100, P:sell(100), 10) - 10000 - kept)
end)

test("owned reagents that have no price still cost something", function()
  local w = crafting({ sold = 400 })
  w.market.latest[200], w.market.history[200] = nil, nil
  local basket = w.ns.Deals.shop(pricingWith(w, { [200] = 5 }), { [200] = 5 })
  eq({ basket.cost > 0, #basket.buys }, { true, 0 })
end)

test("goods already held or listed count against demand for crafts", function()
  local w, r = crafting({ listed = 100 })
  eq(w.ns.Deals.craft(pricingWith(w, { [100] = 4 }), r).qty, 6)
  w.market.latest[100].mine = 10
  eq(w.ns.Deals.craft(w.P, r), nil)
end)

test("a flip bought up to demand is not suggested again", function()
  local w = h.world()
  w.put(1, { tiers = { { 500, 10 }, { 1000, 90 } }, usual = 1000, days = 6 })
  eq(w.ns.Deals.flip(w.P, 1).qty, 10)
  eq(w.ns.Deals.flip(pricingWith(w, { [1] = 10 }), 1), nil)
  w.market.latest[1].mine = 10
  eq(w.ns.Deals.flip(w.P, 1), nil)
end)

test("a recipe with no stored cast time is taken to need 10 seconds", function()
  local w, r = crafting({ sold = 400 })
  r.castSeconds = nil
  eq(w.ns.Deals.craft(w.P, r, { seconds = 160 }).qty, 10)
  eq(w.ns.Deals.craft(w.P, r).seconds, 460)
end)

test("a vendor flip is not certain: the listings may be gone", function()
  local w = h.world()
  w.put(1, { vendor = 100, proven = true, tiers = { { 60, 2 } } })
  local p = w.ns.Deals.vendorFlip(w.P, 1)
  eq(p.sure, "A vendor has paid you this price before. The listings may be gone.")
  eq({ p.confidence ~= "vendor", p.low < p.gph, p.high > p.gph }, { true, true, true })
end)

test("gear gets no flip and no auction sale price", function()
  local function market(kind)
    local w = h.world()
    w.put(1, { tiers = { { 500, 4 }, { 1000, 100 } }, usual = 1000, days = 6, stack = kind.stack,
      commodity = kind.commodity })
    return w
  end
  for _, kind in ipairs({ { commodity = false, stack = 20 }, { stack = 1 } }) do
    local w = market(kind)
    eq({ w.ns.Deals.flip(w.P, 1), w.P:sell(1) }, {})
  end
  for _, kind in ipairs({ { commodity = true, stack = 1 }, { stack = 20 } }) do
    local w = market(kind)
    eq({ w.ns.Deals.flip(w.P, 1) ~= nil, w.P:sell(1) }, { true, 500 })
  end
end)

test("an absurd listing does not raise what an owned reagent is worth", function()
  local w = h.world()
  w.put(1, { tiers = { { 5000000, 1 } }, usual = 1000, qty = 1, days = 6, stack = 20 })
  eq(w.P:sell(1), nil)
  eq(w.P:ownedValue(1, 2), w.P:net(1, 1000, 2, true, 1))
end)

local function withMoney(w, money, owned)
  return w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY, now = h.NOW, money = money, owned = owned,
    vendorSeen = w.db.vendorSeen, vendorSold = w.db.vendorSold })
end

test("1910g of listings a few copper under the vendor price is no play", function()
  local w = h.world()
  w.put(1, { vendor = 3820, tiers = { { 3810, 5000 } } })
  local P = withMoney(w, 30000000)
  eq(w.ns.Deals.vendorFlip(P, 1), nil)
  eq(w.ns.Ranker.plays({ P = P, mode = "town", minutes = 60, now = h.NOW }).ranked, {})
end)

test("a vendor flip takes only the steps returning at least 10%, and exactly 10% passes", function()
  local w = h.world()
  w.put(1, { vendor = 110, proven = true, tiers = { { 100, 5 }, { 101, 50 } } })
  local p = w.ns.Deals.vendorFlip(w.P, 1)
  eq({ p.qty, p.gain, p.buys[1].cost, p.buys[1].maxUnit }, { 5, 50, 500, 100 })
end)

test("a flip leaves a step whose extra money returns under 10%", function()
  local w = flipping(6, { { 500, 4 }, { 700, 4 }, { 750, 100 } })
  w.market.sales[1] = { { t = h.NOW, count = 400, gross = 0 } }
  w.P.saleChance = function() return 1 end
  local p = w.ns.Deals.flip(w.P, 1)
  eq({ p.qty, p.gain, p.buys[1].cost, p.buys[1].maxUnit }, { 4, 660, 2000, 500 })
end)

local function vendorCraft(price)
  local w = h.world()
  w.put(100, { vendor = price, proven = true })
  w.put(200, { tiers = { { 900, 3 }, { 1000, 2 }, { 1001, 50 } } })
  return w, recipe(1, 100, { { 200, 1 } })
end

test("a batch stops where the next craft returns under 10%", function()
  local w, r = vendorCraft(1100)
  local p = w.ns.Deals.craftVendor(w.P, r)
  eq({ p.qty, p.gain, p.limitWhy }, { 5, 800, "The next one would earn less than 10% on its materials." })
  w, r = vendorCraft(989)
  eq(w.ns.Deals.craftVendor(w.P, r), nil)
  eq(w.ns.Deals.cooldown(w.P, r, nil, h.NOW), nil)
  w, r = vendorCraft(990)
  eq({ w.ns.Deals.craftVendor(w.P, r).qty, w.ns.Deals.cooldown(w.P, r, nil, h.NOW).gain }, { 3, 90 })
end)

test("a batch shrinks to the gold carried", function()
  local w, r = vendorCraft(2000)
  local p = w.ns.Deals.craftVendor(withMoney(w, 3700), r)
  eq({ p.qty, p.cash, p.limitWhy }, { 4, 3700, "That is all your gold pays for." })
  eq(w.ns.Deals.craftVendor(withMoney(w, 899), r), nil)
  eq(w.ns.Deals.cooldown(withMoney(w, 899), r, nil, h.NOW), nil)
  eq(w.ns.Deals.cooldown(withMoney(w, 900), r, nil, h.NOW).cash, 900)
end)

test("owned materials are not cash, vendor materials are", function()
  local w, r = vendorCraft(2000)
  local p = w.ns.Deals.craftVendor(withMoney(w, 0, { [200] = 2 }), r)
  eq({ p.qty, p.cash, #p.buys }, { 2, 0, 0 })
  w.ns.VendorGoods = { [200] = 800 }
  w.market.latest[200] = nil
  eq(w.ns.Deals.craftVendor(withMoney(w, 1700), r).qty, 2)
end)

test("a flip buys whole steps it can pay for, a vendor flip part of one", function()
  -- Only the older limits are under test; the one on all unsold goods has its own.
  local w = flipping(6, { { 500, 4 }, { 600, 4 }, { 1000, 100 } })
  w.ns.Pricing.INVESTED_PERCENT = 100
  w.market.sales[1] = { { t = h.NOW, count = 400, gross = 0 } }
  w.ns.Pricing.saleChance = function() return 1 end
  eq(w.ns.Deals.flip(withMoney(w, 1999), 1), nil)
  local p = w.ns.Deals.flip(withMoney(w, 4399), 1)
  eq({ p.qty, p.cash, p.limitWhy }, { 4, 2000, "That is all your gold pays for." })
  eq(w.ns.Deals.flip(withMoney(w, 4400), 1).qty, 8)

  w = h.world()
  w.ns.Pricing.INVESTED_PERCENT = 100
  w.put(1, { vendor = 100, proven = true, tiers = { { 60, 5 } } })
  p = w.ns.Deals.vendorFlip(withMoney(w, 130), 1)
  eq({ p.qty, p.gain, p.cash, p.limitWhy }, { 2, 80, 120, "That is all your gold pays for." })
  eq(w.ns.Deals.vendorFlip(withMoney(w, 59), 1), nil)
  eq(w.ns.Deals.vendorFlip(w.P, 1).limitWhy, nil)
end)

local function powder(price, proven)
  local w = h.world()
  w.ns.VendorRefused = h.load({ "Data/VendorRefused.lua" }).VendorRefused
  w.put(5530, { vendor = 125, proven = proven, tiers = { { price, 3000 } } })
  return w
end

test("3000 Blinding Powder for a vendor that takes none is no suggestion", function()
  -- 1s 15c is the reported listing; at 1s it would also clear the 10% return.
  for _, price in ipairs({ 115, 100 }) do
    local w = powder(price)
    eq(w.ns.Deals.vendorFlip(withMoney(w, 100000000), 5530), nil)
    eq(w.ns.Ranker.plays({ P = w.P, mode = "town", minutes = 60, now = h.NOW }).ranked, {})
    eq({ w.P:vendor(5530), w.P:vendorRefused(5530), w.P:vendorProven(5530) }, { 0, true, false })
  end
  local w = powder(100, true)
  eq({ w.ns.Deals.vendorFlip(w.P, 5530).qty, w.P:vendor(5530) }, { 3000, 125 })
end)

local function unproven()
  local w = h.world()
  w.put(9, { vendor = 200, tiers = { { 100, 3000 } } })
  return w
end

test("the test play says it is one", function()
  local w = unproven()
  local p = w.ns.Deals.vendorFlip(w.P, 9)
  eq({ p.qty, p.cash, p.gain, p.test, #p.buys, p.buys[1].qty }, { 1, 100, 100, true, 1, 1 })
  eq(p.title, "Test first: buy 1 x Thing 9 and sell it to a vendor")
  eq(p.sure, "Not proven. Try one before you buy more.")
  eq(p.sum[1].label, "Listed vendor price 2s, not proven")
  eq(p.reason:find("wrong for some items", 1, true) ~= nil, true)
  w.db.vendorSeen[9], w.db.vendorSold[9] = 200, { t = h.NOW, claim = w.items[9].vendor }
  p = w.ns.Deals.vendorFlip(w.P, 9)
  eq({ p.qty, p.test }, { 3000, nil })
  w.db.vendorSeen[9] = 0
  eq(w.ns.Deals.vendorFlip(w.P, 9), nil)
end)

test("an unproven vendor craft is one craft, and a bound item is never flipped", function()
  local w = h.world()
  w.put(100, { vendor = 3000 })
  w.put(200, { tiers = { { 1000, 50 } } })
  local r = recipe(1, 100, { { 200, 1 } })
  local p = w.ns.Deals.craftVendor(w.P, r)
  eq({ p.qty, p.test, p.sure }, { 1, true, "Not proven. Try one before you buy more." })
  eq(p.title, "Test first: craft 1 x Thing 100 and sell it to a vendor")
  eq(w.ns.Deals.cooldown(w.P, r, nil, h.NOW), nil, "a claim is no fallback for a cooldown")
  w.put(1, { vendor = 200, proven = true, bind = 1, tiers = { { 100, 5 } } })
  eq(w.ns.Deals.vendorFlip(w.P, 1), nil)
end)

test("only a proven vendor price makes unsold goods worth something", function()
  local function net(proven)
    local w = h.world()
    w.put(1, { vendor = 1000, proven = proven, tiers = { { 2000, 10 } }, days = 6 })
    return w.P:net(1, 2000, 1), w.P:saleValue(1, 1)
  end
  -- 75% of 1900, less the deposit on a quarter: 600 when selling, 200 as a cost. Proven adds a quarter of 1000.
  eq({ net() }, { 1275, 1375 })
  eq({ net(true) }, { 1525, 1625 })
end)

local GOLD = 10000
local RISKY = "Limited to 10% of your gold until you have sold this yourself."

local function carrying(w, money, extra)
  local context = { market = w.market, items = w.items, day = h.DAY, now = h.NOW, money = money,
    vendorSeen = w.db.vendorSeen, vendorSold = w.db.vendorSold }
  for key, value in pairs(extra or {}) do context[key] = value end
  return w.ns.Pricing.new(context)
end

-- 30,000 listed against a usual 20g: 10 at 1g, 10 at 2g, 10 at 4g.
local function glut(sold)
  local w = h.world()
  w.put(1, { tiers = { { GOLD, 10 }, { 2 * GOLD, 10 }, { 4 * GOLD, 10 }, { 20 * GOLD, 29970 } }, usual = 20 * GOLD,
    days = 6, sold = sold })
  return w
end

local function record(qty, unit)
  return { qty = qty, unit = unit }
end

test("goods you never sold put at most 10% of your gold at risk", function()
  local w = glut()
  local p = w.ns.Deals.flip(carrying(w, 100 * GOLD), 1)
  eq({ p.qty, p.cash, p.limitWhy }, { 10, 10 * GOLD, RISKY })
  eq(w.ns.Deals.flip(carrying(w, 400 * GOLD), 1).qty, 20)
  eq(w.ns.Deals.flip(carrying(w, 700 * GOLD), 1).qty, 30)
  local none, why = w.ns.Deals.flip(carrying(w, 100 * GOLD - 1), 1)
  eq({ none, why }, { nil, "Buying it would put over 10% of your gold at risk before you have sold it yourself." })
  eq(w.ns.Deals.flip(w.P, 1).qty, 30, "no gold in the context is unlimited")
end)

test("your own sales raise the limit, and from 20 sold there is none", function()
  -- Only the older limits are under test; the one on all unsold goods has its own.
  local function qty(sold)
    local w = glut(sold)
    w.ns.Pricing.INVESTED_PERCENT = 100
    local p = w.ns.Deals.flip(carrying(w, 50 * GOLD), 1)
    return p and p.qty or 0
  end
  eq({ qty(9), qty(10), qty(19), qty(200) }, { 0, 10, 10, 20 })
end)

test("buying a flip again does not build past the limit", function()
  local w = glut()
  table.remove(w.market.latest[1].tiers, 1)
  local held = { owned = { [1] = 10 }, paid = { [1] = record(10, GOLD) } }
  eq(w.ns.Deals.flip(carrying(w, 90 * GOLD, held), 1), nil)
  -- Listed, so no longer carried and without a paid record.
  w.market.latest[1].mine = 10
  eq(w.ns.Deals.flip(carrying(w, 90 * GOLD), 1), nil)
end)

local function limited()
  local w = h.world()
  w.put(100, { tiers = { { 10 * GOLD, 500 } }, days = 6 })
  w.put(200, { tiers = { { GOLD, 500 } } })
  w.put(300, { tiers = { { GOLD, 500 } } })
  return w, recipe(1, 100, { { 200, 1 }, { 300, 1 } })
end

test("buying one reagent of a limited craft keeps the plan whole", function()
  local w, r = limited()
  local p = w.ns.Deals.craft(carrying(w, 100 * GOLD), r)
  eq({ p.qty, p.cash, p.limitWhy }, { 5, 10 * GOLD, RISKY })
  local held = { owned = { [200] = 5 }, paid = { [200] = record(5, GOLD) } }
  p = w.ns.Deals.craft(carrying(w, 95 * GOLD, held), r)
  eq({ p.qty, p.cash }, { 5, 5 * GOLD })
  held = { owned = { [200] = 5, [300] = 5 }, paid = { [200] = record(5, GOLD), [300] = record(5, GOLD) } }
  p = w.ns.Deals.craft(carrying(w, 90 * GOLD, held), r)
  eq({ p.qty, p.cash }, { 5, 0 })
  eq(w.ns.Deals.cooldown(carrying(w, 19 * GOLD), r, nil, h.NOW), nil)
  eq(w.ns.Deals.cooldown(carrying(w, 20 * GOLD), r, nil, h.NOW).cash, 2 * GOLD)
end)

test("materials you farmed are not limited", function()
  local w, r = limited()
  local p = w.ns.Deals.craft(carrying(w, 0, { owned = { [200] = 100, [300] = 100 } }), r)
  eq({ p.qty, p.cash }, { 50, 0 })
end)

test("two plays selling one item share its limit", function()
  local w = glut()
  w.put(2, { tiers = { { GOLD / 10, 5000 } } })
  local char = { recipes = { [1] = recipe(1, 1, { { 2, 1 } }) } }
  local P = carrying(w, 100 * GOLD)
  eq({ w.ns.Deals.craft(P, char.recipes[1]) ~= nil, w.ns.Deals.flip(P, 1) ~= nil }, { true, true })
  local result = w.ns.Ranker.plays({ P = P, char = char, mode = "town", now = h.NOW })
  eq({ #result.ranked, result.ranked[1].cash <= 10 * GOLD }, { 1, true })
  eq(#w.ns.Ranker.plays({ P = w.P, char = char, mode = "town", now = h.NOW }).ranked, 2)
end)

local function testWorld()
  local w = h.world()
  w.put(1, { vendor = 200 * GOLD, tiers = { { 100 * GOLD, 5 } } })
  w.put(2, { vendor = 300 * GOLD })
  w.put(3, { tiers = { { 100 * GOLD, 5 } } })
  return w, recipe(1, 2, { { 3, 1 } })
end

test("a test of an unproven vendor price costs at most 1% of your gold", function()
  local w, r = testWorld()
  local none, why = w.ns.Deals.vendorFlip(carrying(w, 9999 * GOLD), 1)
  eq({ none, why }, { nil, "One costs over 1% of your gold, too much to test a price that is not proven." })
  eq(w.ns.Deals.vendorFlip(carrying(w, 10000 * GOLD), 1).qty, 1)
  eq((w.ns.Deals.craftVendor(carrying(w, 9999 * GOLD), r)), nil)
  eq(w.ns.Deals.craftVendor(carrying(w, 10000 * GOLD), r).qty, 1)
  w.db.vendorSeen[1], w.db.vendorSold[1] = 200 * GOLD, { t = h.NOW, claim = w.items[1].vendor }
  eq(w.ns.Deals.vendorFlip(carrying(w, 500 * GOLD), 1).qty, 5, "a proven price is exempt")
end)

test("a tested item you still hold or list is sold before more is bought", function()
  local w, r = testWorld()
  local function refusal(extra, deal, arg)
    local none, why = deal(carrying(w, 100000 * GOLD, extra), arg)
    return none == nil and why
  end
  local first = "You have one. Sell it to a vendor before getting more."
  eq(refusal({ owned = { [1] = 1 } }, w.ns.Deals.vendorFlip, 1), first)
  eq(refusal({ owned = { [2] = 1 } }, w.ns.Deals.craftVendor, r), first)
  w.market.latest[1].mine = 1
  eq(refusal(nil, w.ns.Deals.vendorFlip, 1), first)
  local P = carrying(w, 100000 * GOLD)
  eq(w.ns.Ranker.plays({ P = P, mode = "town", now = h.NOW }).sellFirst, { [1] = true })
end)

test("one item gets one test however many ways there are to it", function()
  local w = testWorld()
  w.put(4, { tiers = { { 10 * GOLD, 5 } } })
  w.put(5, { tiers = { { 20 * GOLD, 5 } } })
  local char = { recipes = { [1] = recipe(1, 1, { { 4, 1 } }), [2] = recipe(2, 1, { { 5, 1 } }) } }
  local ids = {}
  for _, p in ipairs(w.ns.Ranker.plays({ P = w.P, char = char, mode = "town", now = h.NOW }).ranked) do
    if p.test then ids[#ids + 1] = p.id end
  end
  eq(ids, { "craftvendor:1" })
end)

test("the game is only asked about the tests that are shown", function()
  local w = h.world()
  for id = 1, 10 do w.put(id, { vendor = 1000 * id, tiers = { { 100, 5 } } }) end
  local asked = {}
  local unpriced = setmetatable({}, { __index = function(_, id) asked[id] = true end })
  local P = carrying(w, nil, { unpriced = unpriced })
  eq(#w.ns.Ranker.plays({ P = P, mode = "town", now = h.NOW }).ranked, 6)
  eq(asked, { [5] = true, [6] = true, [7] = true, [8] = true, [9] = true, [10] = true })
end)

test("a paid price never beats a lower claim, and shared IDs stay at one unit", function()
  local w = h.world()
  w.put(1, { vendor = 500, proven = true, tiers = { { 100, 5 } } })
  w.items[1].vendor = 200
  eq({ w.P:vendor(1), w.P:vendorFloor(1) }, { 200, 0 }, "a changed price is unproven again")
  w.items[1].vendor = 900
  eq(w.P:vendor(1), 500)
  w.put(2, { vendor = 500, proven = true, stack = 1, tiers = { { 100, 5 } } })
  local p = w.ns.Deals.vendorFlip(w.P, 2)
  eq({ p.qty, p.test, p.limitWhy }, { 1, nil, "One at a time: versions of this item share an ID." })
  w.put(3, { tiers = { { 10, 50 } } })
  eq(w.ns.Deals.craftVendor(w.P, recipe(1, 2, { { 3, 1 } })).qty, 1)
end)

test("the neutral auction house takes 15%", function()
  local w = h.world()
  w.put(1, { tiers = { { 10000, 10 }, { 16500, 500 } }, usual = 20000, days = 6 })
  eq(w.ns.Deals.flip(w.P, 1).cut, 0.05)
  eq(w.ns.Deals.flip(carrying(w, nil, { neutral = true }), 1), nil)
  w.market.latest[1].tiers[2][1] = 20000
  local p = w.ns.Deals.flip(carrying(w, nil, { neutral = true }), 1)
  eq({ p.cut, p.sum[2].copper }, { 0.15, -30000 })
end)

test("the real deposit only ever makes buying more careful", function()
  local w = h.world()
  local seed = 7
  local function random(n) seed = seed * 16807 % 2147483647 return seed % n + 1 end
  local removed, planned = 0, 0
  for _ = 1, 3000 do
    local unit = 10 ^ (random(4) - 1) * random(90)
    w.market.history, w.market.latest = {}, {}
    w.put(1, { tiers = { { unit, random(20) }, { unit * 2, random(40) }, { unit * 3, 200 } }, usual = unit * 2, days = 6,
      vendor = random(unit * 2) })
    w.put(2, { tiers = { { math.ceil(unit / 2), random(20) }, { unit, random(40) } }, days = 6 })
    local known = random(3) == 1 and random(unit) or nil
    local function plans(plain)
      local P = w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY, now = h.NOW, owned = { [2] = 5 },
        deposit = function() return known end })
      if plain then
        -- What was counted before: a fifth of the vendor price, and 1c at least.
        P.net = function(self, id, price, qty, own, deposit)
          return w.ns.Pricing.net(self, id, price, qty, own, deposit or math.max(1, (w.items[id].vendor or 0) * qty * 0.2))
        end
      end
      return { w.ns.Deals.flip(P, 1) or { qty = 0, gain = 0 },
        w.ns.Deals.craft(P, recipe(1, 1, { { 2, 1 } })) or { qty = 0, gain = 0 } }, P:ownedValue(2, 5)
    end
    local before, ownBefore = plans(true)
    local after, ownAfter = plans(false)
    eq(ownAfter, ownBefore)
    for i, play in ipairs(before) do
      assert(after[i].qty <= play.qty and after[i].gain <= play.gain, "more was suggested")
      if play.qty > 0 then planned = planned + 1 end
      if play.qty > 0 and after[i].qty == 0 then removed = removed + 1 end
    end
  end
  if os.getenv("SHOW") then print("removed " .. removed .. " of " .. planned) end
  assert(removed > 0 and removed < planned)
end)

test("the least deposit is paid once by a batch of cheap crafts, not by its first one", function()
  local function craft(material, product, listed)
    local w = h.world()
    w.put(1, { tiers = { { material, 20000 } }, days = 6, vendor = 1 })
    w.put(2, { tiers = { { product, listed } }, days = 6, vendor = 5 })
    return w.ns.Deals.craft(w.P, recipe(1, 2, { { 1, 1 } }))
  end
  local p = craft(8, 30, 5000)
  eq({ p.qty, total(p.sum) }, { 200, p.gain })
  assert(p.gain >= 2500, "about 26s: " .. p.gain)
  -- Too few sell to earn the deposit back.
  eq(craft(8, 30, 20), nil)
end)
