local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test

local function find(w, extra)
  local args = { P = w.P, market = w.market, day = h.DAY, ctx = {}, char = { recipes = w.recipes or {} } }
  for key, value in pairs(extra or {}) do args[key] = value end
  return w.ns.Scout.find(args)
end

local function ofKind(finds, kind)
  local out = {}
  for _, f in ipairs(finds) do
    if f.kind == kind then out[#out + 1] = f end
  end
  return out
end

local function recipe(w, id, itemID, reagents)
  w.recipes = w.recipes or {}
  w.recipes[id] = { id = id, itemID = itemID, min = 1, reagents = reagents }
end

local ABSURD = 5000000

test("empty data gives an empty list", function()
  local w = h.world()
  eq(find(w), {})
  eq(w.ns.Scout.find({ P = w.P, day = h.DAY }), {})
end)

local function observedMob(loot, corpses, money)
  return { name = "Boar", zone = "Durotar", corpses = corpses or 30, money = money or 0, loot = loot, t = h.NOW }
end

-- Usually 20 listed; today's count and price are given.
local function scarceWorld(scans, qtyToday, priceToday)
  local w = h.world()
  w.put(1, { tiers = { { priceToday or 1000, qtyToday } }, qty = qtyToday })
  for ago = 1, scans - 1 do w.ns.History.record(w.market.history, 1, h.DAY - ago, 1000, 20) end
  w.ns.History.record(w.market.history, 1, h.DAY, priceToday or 1000, qtyToday)
  return w, { observed = { [7] = observedMob({ [1] = 5 }) } }
end

test("scarce needs seven scans", function()
  local w, extra = scarceWorld(6, 10)
  eq(ofKind(find(w, extra), "scarce"), {})
  w, extra = scarceWorld(7, 10)
  local f = ofKind(find(w, extra), "scarce")[1]
  eq({ f.itemID, f.evidence, f.place.name, f.unit }, { 1, "7 scans", "Boar", "each" })
end)

test("scarce needs half the listings gone and the price held", function()
  local w, extra = scarceWorld(9, 11)
  eq(ofKind(find(w, extra), "scarce"), {})
  w, extra = scarceWorld(9, 10, 990)
  eq(ofKind(find(w, extra), "scarce"), {})
  w, extra = scarceWorld(9, 10, 1000)
  eq(#ofKind(find(w, extra), "scarce"), 1)
end)

test("scarce only when this player can get it", function()
  local w = scarceWorld(9, 5)
  eq(ofKind(find(w), "scarce"), {})
  local merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [1] = { price = 100 } } } }
  eq(ofKind(find(w, { merchants = merchants }), "scarce")[1].place.name, "Ann")
end)

-- Enough of your own sales that the limit on unsold goods is out of the way.
local function sold(w, id, count)
  w.market.sales[id] = { { t = h.NOW, count = count or 200, gross = 0 } }
  return w
end

local function chainWorld(partPrice)
  local w = h.world()
  w.put(1, { tiers = { { 10000, 100 } }, days = 6 })
  w.put(2, { tiers = { { 4000, 100 } } })
  w.put(3, { tiers = { { partPrice, 100 } } })
  recipe(w, 10, 1, { { 2, 1 } })
  recipe(w, 11, 2, { { 3, 2 } })
  return w
end

test("chain only when making the reagent beats buying it", function()
  eq(ofKind(find(chainWorld(2000)), "chain"), {})
  local f = ofKind(find(chainWorld(1999)), "chain")[1]
  eq({ f.itemID, f.title }, { 1, "Make Thing 2 yourself for Thing 1" })
end)

test("a chain of cheap crafts pays the least deposit once", function()
  local function cheap(listed)
    local w = h.world()
    w.put(1, { tiers = { { 30, listed } }, days = 6 })
    w.put(2, { tiers = { { 20, 20000 } } })
    w.put(3, { tiers = { { 4, 20000 } } })
    recipe(w, 10, 1, { { 2, 1 } })
    recipe(w, 11, 2, { { 3, 2 } })
    return ofKind(find(w), "chain")[1], w
  end
  local f, w = cheap(5000)
  eq(f and { f.unit, f.gain }, { "for 200", w.P:net(1, 30, 200) - 200 * 8 })
  eq(cheap(20), nil, "too few sell to earn it back")
end)

test("chain never goes in a circle", function()
  local w = chainWorld(100)
  w.recipes[11].reagents = { { 1, 1 } }
  eq(ofKind(find(w), "chain"), {})
end)

local function merchantWorld(price, days, stock)
  local w = h.world()
  w.put(1, { tiers = { { 1000, 200 } }, days = days })
  return w, { merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [1] = { price = price, stock = stock } } } } }
end

test("merchant item must be below the value after the cut", function()
  -- 20 units a day at 75% chance: net is 712.5 + nothing from a vendor, less the 1s minimum deposit.
  -- 20 fetch 14225 after the cut, so 646 is the dearest price that still returns 10%.
  local w, extra = merchantWorld(647, 6)
  eq(ofKind(find(w, extra), "merchant"), {})
  w, extra = merchantWorld(646, 6)
  eq(#ofKind(find(w, extra), "merchant"), 1)
  w, extra = merchantWorld(100, 4)
  eq(ofKind(find(w, extra), "merchant"), {})
end)

test("merchant stock limits the plan", function()
  local w, extra = merchantWorld(100, 6, 3)
  local f = ofKind(find(w, extra), "merchant")[1]
  eq(f.title, "Buy 3 x Thing 1 from a vendor and sell it")
  eq(f.why:find("Stock is limited to 3", 1, true) ~= nil, true)
end)

local function known(w, id)
  local claim = w.items[id].vendor
  w.db.vendorSeen[id], w.db.vendorSold[id] = claim, { t = h.NOW, claim = claim }
end

-- Five creatures worth 100c a corpse and a sixth worth `rich`.
local function mobWorld(rich, corpses, others)
  local w = h.world()
  w.items[1] = { name = "Hide", vendor = 1 }
  known(w, 1)
  local observed = {}
  for i = 1, others or 4 do observed[i] = observedMob({ [1] = 3000 }) end
  observed[9] = observedMob({ [1] = rich * (corpses or 30) }, corpses)
  observed[9].name, observed[9].zone = "Croc", "Barrens"
  return w, { observed = observed }
end

test("mob needs 1.5 times the median creature", function()
  local w, extra = mobWorld(149)
  eq(ofKind(find(w, extra), "mob"), {})
  w, extra = mobWorld(150)
  local f = ofKind(find(w, extra), "mob")[1]
  eq({ f.gain, f.evidence, f.place.name }, { 150, "30 corpses", "Croc" })
  eq(f.why:find("per looted corpse", 1, true) ~= nil, true)
end)

test("a 20s corpse outranks a merchant item earning 3s each with two in stock", function()
  local w, extra = mobWorld(2000)
  -- 20 sell a day at 75%: 562c after the cut, less 12c for the 1s deposit, so 248c buys leave 300c each.
  w.put(2, { tiers = { { 789, 200 } }, days = 6 })
  extra.merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [2] = { price = 248, stock = 2 } } } }
  local finds = find(w, extra)
  eq({ finds[1].kind, finds[1].gain, finds[1].unit, finds[1].score }, { "mob", 2000, "per corpse", 200000 })
  eq({ finds[2].kind, finds[2].unit, finds[2].score }, { "merchant", "for 2", finds[2].gain })
  eq(math.floor(finds[2].gain / 2 / 100), 3)
end)

test("at most the three best creatures are finds", function()
  local w, extra = mobWorld(900)
  for i = 1, 6 do extra.observed[i] = observedMob({ [1] = 3000 }) end
  for i = 1, 5 do extra.observed[20 + i] = observedMob({ [1] = (200 + i) * 30 }) end
  extra.observed[9] = nil
  local gains = {}
  for i, f in ipairs(ofKind(find(w, extra), "mob")) do gains[i] = f.gain end
  eq(gains, { 205, 204, 203 })
end)

test("mob needs thirty corpses and five creatures", function()
  local w, extra = mobWorld(900, 29, 5)
  eq(ofKind(find(w, extra), "mob"), {})
  w, extra = mobWorld(900, 30, 3)
  eq(ofKind(find(w, extra), "mob"), {})
  w, extra = mobWorld(900, 30, 4)
  eq(#ofKind(find(w, extra), "mob"), 1)
end)

test("missing names and zones do not break a find", function()
  local w, extra = mobWorld(900)
  extra.observed[9].name, extra.observed[9].zone = nil, nil
  eq(ofKind(find(w, extra), "mob")[1].title, "A creature in an unknown zone pays well")
  w, extra = merchantWorld(100, 6)
  extra.merchants[3].name, extra.merchants[3].zone = nil, nil
  eq(ofKind(find(w, extra), "merchant")[1].evidence, "seen at a vendor in an unknown zone")
end)

test("mob already on the starter list is skipped", function()
  local w, extra = mobWorld(900)
  extra.farms = { { kind = "mob", zone = "Barrens", drops = { 1 } } }
  eq(ofKind(find(w, extra), "mob"), {})
  extra.farms = { { kind = "mob", zone = "Durotar", drops = { 1 } } }
  eq(#ofKind(find(w, extra), "mob"), 1)
end)

test("the real starter list hides its own troll but not a Runecloth neighbour", function()
  local starters = h.load({ "Data/Farms.lua" }).FarmData
  local w, extra = mobWorld(900)
  extra.farms = starters
  w.items[14047] = { name = "Runecloth", vendor = 400 }
  w.items[12804] = { name = "Powerful Mojo", vendor = 400 }
  known(w, 14047)
  known(w, 12804)
  local troll = observedMob({ [14047] = 30, [12804] = 30, [1] = 27000 })
  troll.name, troll.zone = "Mossflayer Troll", "Eastern Plaguelands"
  local other = observedMob({ [14047] = 30, [1] = 27000 })
  other.name, other.zone = "Plague Hound", "Eastern Plaguelands"
  extra.observed[9], extra.observed[10] = troll, other
  local names = {}
  for _, f in ipairs(ofKind(find(w, extra), "mob")) do names[#names + 1] = f.place.name end
  eq(names, { "Plague Hound" })
end)

test("mob ignores loot over 1g seen under three times", function()
  local w, extra = mobWorld(100)
  w.items[2] = { vendor = 20000 }
  known(w, 2)
  extra.observed[9].loot[2] = 2
  eq(ofKind(find(w, extra), "mob"), {})
  extra.observed[9].loot[2] = 3
  eq(#ofKind(find(w, extra), "mob"), 1)
end)

-- Four crafts with 100 listed and a fifth with `listed`.
local function quietWorld(listed, crafts)
  local w = h.world()
  w.put(50, { tiers = { { 10, 1000 } } })
  for i = 1, crafts or 5 do
    w.put(i, { tiers = { { 1000, i == 1 and listed or 100 } }, days = 6 })
    recipe(w, i, i, { { 50, 1 } })
  end
  return w
end

test("quiet needs listings below a fifth of the others", function()
  eq(ofKind(find(quietWorld(20)), "quiet"), {})
  local f = ofKind(find(quietWorld(19)), "quiet")[1]
  eq({ f.itemID, f.crowd, f.evidence }, { 1, "few", "6 days of prices" })
end)

test("quiet needs five profitable plays", function()
  eq(ofKind(find(quietWorld(10, 4)), "quiet"), {})
  eq(#ofKind(find(quietWorld(10, 5)), "quiet"), 1)
end)

-- One unit at 500g, with no history, one day of it and ten days of it.
test("an absurd single listing is never a find", function()
  for _, days in ipairs({ 0, 1, 10 }) do
    local w = quietWorld(100, 5)
    w.put(60, { tiers = { { ABSURD, 1 } }, days = days })
    w.put(61, { tiers = { { 10, 100 } } })
    recipe(w, 60, 60, { { 61, 1 } })
    recipe(w, 62, 1, { { 60, 1 } })
    local extra = {
      merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [60] = { price = 1 } } } },
      observed = {},
    }
    for i = 1, 5 do extra.observed[i] = observedMob({ [50] = 30 }) end
    extra.observed[6] = observedMob({ [60] = 30, [50] = 30 })
    for _, f in ipairs(find(w, extra)) do
      eq(f.itemID == 60, false, f.kind .. " after " .. days .. " days")
      eq(f.gain < 100000, true, f.kind .. " gain after " .. days .. " days")
    end
  end
end)

test("an absurd listing today does not raise the price a find is built on", function()
  local w, extra = merchantWorld(600, 6)
  w.market.latest[1] = { t = h.NOW, qty = 1, tiers = { { ABSURD, 1 } } }
  w.ns.History.record(w.market.history, 1, h.DAY, 1000, 200)
  for _, f in ipairs(find(w, extra)) do eq(f.gain < 100000, true, f.kind) end
  w, extra = scarceWorld(9, 1, ABSURD)
  local f = ofKind(find(w, extra), "scarce")[1]
  eq(f.gain < 1000, true)
end)

-- The limit on all unsold goods is off, so each older limit is tested alone; it has its own tests.
local function rich(w, money)
  w.ns.Pricing.INVESTED_PERCENT = 100
  w.P.money = money
  return w
end

test("a chain under 10% or past your gold is not a find", function()
  -- 10 sell a day at 7125 each less the deposit, so 7124 a craft against two parts.
  local function dearReagent(partPrice)
    local w = chainWorld(partPrice)
    w.market.latest[2].tiers = { { 10000, 100 } }
    return w
  end
  eq(ofKind(find(dearReagent(3300)), "chain"), {})
  eq(#ofKind(find(dearReagent(3200)), "chain"), 1)
  eq(ofKind(find(rich(sold(chainWorld(1000), 1), 1999)), "chain"), {})
  local f = ofKind(find(rich(sold(chainWorld(1000), 1), 6000)), "chain")[1]
  eq({ f.unit, f.why:find("That is all your gold pays for.", 1, true) ~= nil }, { "for 3", true })
end)

test("a merchant find needs 10% and the gold for it", function()
  local w, extra = merchantWorld(700, 6)
  eq(ofKind(find(w, extra), "merchant"), {})
  w, extra = merchantWorld(600, 6)
  sold(w, 1)
  eq(ofKind(find(rich(w, 599), extra), "merchant"), {})
  local f = ofKind(find(rich(w, 1300), extra), "merchant")[1]
  eq({ f.unit, f.why:find("That is all your gold pays for.", 1, true) ~= nil }, { "for 2", true })
end)

test("a vendor source needs 10% and the gold for one", function()
  local function source(price, money)
    local w = rich(scarceWorld(9, 5), money)
    if money then sold(w, 1) end
    local merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [1] = { price = price } } } }
    return ofKind(find(w, { merchants = merchants }), "scarce")[1]
  end
  -- One sells for 712.
  eq(source(700), nil)
  eq(source(100, 99), nil)
  local f = source(100, 100)
  eq(f.score, f.gain)
end)

test("how crowded the market is does not depend on your gold", function()
  local function crowd(money)
    local w = rich(quietWorld(100), money)
    w.put(60, { tiers = { { 1000, 40 } }, days = 6 })
    sold(w, 60)
    local merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [60] = { price = 1 } } } }
    return ofKind(find(w, { merchants = merchants }), "merchant")[1].crowd
  end
  eq({ crowd(), crowd(5) }, { "few", "few" })
end)

-- Item 1 sells 4 a day at 10c of materials each; the other four need materials at 5s.
local function fewListed(money)
  local w = quietWorld(40)
  w.put(1, { tiers = { { 1000, 40 } }, days = 6 })
  -- 38 sold in two weeks is demand for 4.
  sold(w, 1, 38)
  w.put(51, { tiers = { { 500, 1000 } } })
  for i = 2, 5 do
    w.put(i, { tiers = { { 1000, 400 } }, days = 6 })
    recipe(w, i, i, { { 51, 1 } })
  end
  return ofKind(find(rich(w, money)), "quiet")[1], w
end

test("a quiet find is the play your gold pays for, out of all the profitable ones", function()
  eq(fewListed().play.qty, 4)
  local f, w = fewListed(25)
  eq({ f.itemID, f.play.qty, f.play.cash, f.unit, f.gain == f.play.gain }, { 1, 2, 20, "for 2", true })
  eq(w.P.money, 25)
  eq(fewListed(9), nil)
end)

test("discoveries that suggest buying keep to 10% of your gold", function()
  local risky = "Limited to 10% of your gold until you have sold this yourself."
  local w, extra = merchantWorld(100, 6)
  local f = ofKind(find(rich(w, 10000), extra), "merchant")[1]
  eq({ f.unit, f.why:find(risky, 1, true) ~= nil }, { "for 10", true })
  eq(ofKind(find(rich(w, 999), extra), "merchant"), {})
  f = ofKind(find(rich(chainWorld(1000), 100000)), "chain")[1]
  eq({ f.unit, f.why:find(risky, 1, true) ~= nil }, { "for 5", true })
  w = scarceWorld(9, 5)
  local merchants = { [3] = { name = "Ann", zone = "Durotar", items = { [1] = { price = 100 } } } }
  eq(ofKind(find(rich(w, 999), { merchants = merchants }), "scarce"), {})
  eq(#ofKind(find(rich(w, 1000), { merchants = merchants }), "scarce"), 1)
end)
