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
  return w, recipe(1, 100, { { 200, 1 } })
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
  w.put(100, { vendor = 3000 })
  w.put(200, { tiers = { { 2000, 5 } } })
  local r = recipe(1, 100, { { 200, 1 } })
  local p = w.ns.Deals.craftVendor(w.P, r)
  eq({ p.qty, p.gain, p.confidence, p.low == p.high }, { 5, 5000, "vendor", true })
  eq(p.sure, "Certain. Vendors always pay this.")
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
  w.put(1, { vendor = 100, tiers = { { 60, 2 }, { 90, 3 }, { 100, 50 } } })
  local p = w.ns.Deals.vendorFlip(w.P, 1)
  eq({ p.qty, p.gain, p.buys[1].maxUnit, p.town }, { 5, 110, 90, true })
  w.items[1].vendor = 60
  eq(w.ns.Deals.vendorFlip(w.P, 1), nil)
  w.items[1].vendor = nil
  eq(w.ns.Deals.vendorFlip(w.P, 1), nil)
end)
