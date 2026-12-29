local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test

local LEATHER, SKIN, COOK = 165, 393, 185

local function world()
  local w = h.world()
  for _, path in ipairs({ "Core/Farms.lua", "Core/Trades.lua" }) do assert(loadfile(path))("Coinwise", w.ns) end
  -- A vendor nobody sells to, so that only the auction counts.
  function w.item(id, price, qty, name)
    w.put(id, { name = name, commodity = true, vendor = 1, tiers = { { price, qty or 100 } }, days = 6, sold = 40 })
  end
  return w
end

local function recipe(id, profession, output, reagents, cooldown)
  return { id = id, profession = profession, itemID = output, min = 1, max = 1, reagents = reagents, cooldown = cooldown }
end

local function listed(w, args)
  args.P, args.farms, args.own = w.P, args.farms or {}, args.own or {}
  args.result = args.result or w.ns.Ranker.plays({ P = w.P, char = args.char, now = h.NOW, mode = "town" })
  args.ctx = { level = 60, minutes = 60, professions = args.char.professions, skillLines = args.char.skillLines }
  return w.ns.Trades.list(args)
end

local function character(professions, lines, recipes)
  return { professions = professions, skillLines = lines, recipes = recipes or {}, cooldowns = {} }
end

local function names(list)
  local out = {}
  for i, trade in ipairs(list) do out[i] = trade.key end
  return out
end

test("plays go to their profession, best first and at most four, with the shaker under Leatherworking", function()
  local w = world()
  w.item(1, 1000, 500)
  local recipes = {}
  for i = 1, 5 do
    w.item(10 + i, 2000 + i * 500, 100)
    recipes[i] = recipe(i, "Leder", 10 + i, { { 1, 1 } })
  end
  w.item(8150, 100)
  w.item(15409, 90000)
  local char = character({ Leder = 300 }, { Leder = LEATHER }, recipes)
  char.salt = { ready = 0 }
  local trade = listed(w, { char = char })[1]
  eq(#trade.entries, 4)
  eq(trade.entries[1].play.itemID, 15409)
  for i = 2, 4 do assert(trade.entries[i - 1].value >= trade.entries[i].value, "not best first") end
end)

test("a play another one took the goods from is offered as an alternative", function()
  local w = world()
  w.item(1, 20000, 500)
  w.item(2, 200000, 30)
  w.P.money = 1000000
  w.P.sold = function() return 0 end
  local char = character({ Cooking = 300, Alchemy = 300 }, { Cooking = COOK, Alchemy = 171 }, {
    recipe(1, "Alchemy", 2, { { 1, 1 } }), recipe(2, "Cooking", 2, { { 1, 2 } }) })
  local result = w.ns.Ranker.plays({ P = w.P, char = char, now = h.NOW, mode = "town" })
  eq(#result.ranked, 1)
  eq(#result.dropped, 1)
  local list = listed(w, { char = char, result = result })
  eq({ list[1].entries[1].alternative, list[2].entries[1].alternative }, { nil, true })
  eq(list[2].entries[1].play.recipeID, 2)
end)

local function place(key, kind, extra)
  local farm = { key = key, kind = kind, name = key, zone = "There", min = 55, max = 58, elite = false, drops = { 1 } }
  if kind ~= "mob" then farm.skill = 100 end
  for k, v in pairs(extra or {}) do farm[k] = v end
  return farm
end

local function keys(entries)
  local out = {}
  for i, entry in ipairs(entries) do out[i] = entry.farm and entry.farm.key or "craft" end
  return out
end

local function measured(n)
  return { runs = 3, seconds = 900, kills = 10, money = 0, loot = { [1] = n } }
end

test("a gathering profession lists measured farms first, and farms that only add fill the free places", function()
  local w = world()
  w.item(1, 10000, 1000)
  local farms = { place("told", "skin", { reported = { low = 40, high = 45 } }), place("own", "skin"),
    place("extra", "mob", { also = { SKIN, COOK } }) }
  local char = character({ Skinning = 300, Cooking = 300 }, { Skinning = SKIN, Cooking = COOK })
  local list = listed(w, { char = char, farms = farms, own = { own = measured(30) }, unread = { Cooking = true } })
  eq(names(list), { "Skinning", "Cooking" })
  eq(keys(list[1].entries), { "own", "told", "extra" })
  eq(list[1].status, "own")
  eq(keys(list[2].entries), { "extra" })
  eq({ list[2].status, list[2].entries[1].also }, { "unread", true })
  eq(listed(w, { char = char, farms = farms, own = { own = measured(30) } })[2].status, "nothing")
end)

test("paying professions come first, then other people's figures, then unread ones, then the rest", function()
  local w = world()
  w.item(1, 1000, 500)
  w.item(2, 9000, 100)
  local char = character({ Alchemy = 300, Cooking = 300, ["First Aid"] = 300, Fishing = 300, Mining = 300,
    Skinning = 300 }, {}, { recipe(1, "Alchemy", 2, { { 1, 1 } }) })
  local farms = { place("told", "skin", { reported = { low = 40, high = 45 } }), place("bare", "mine") }
  local list = listed(w, { char = char, farms = farms, unread = { Cooking = true } })
  eq(names(list), { "Alchemy", "Skinning", "Cooking", "Mining", "First Aid", "Fishing" })
  local status = {}
  for i, trade in ipairs(list) do status[i] = trade.status end
  eq(status, { "own", "told", "unread", "places", "nothing", "nothing" })
end)

-- A craft of item 9 from `n` of item 1: it sells for `sale`, and the material costs `cost` now.
local function craft(sale, cost, n)
  local w = world()
  w.item(1, cost, 100, "Leather")
  w.item(9, sale, 100, "Gloves")
  return w, recipe(5, "Leatherworking", 9, { { 1, n or 4 } })
end

local function offers(w, spec, unit)
  w.market.latest[1].tiers = { { unit, 100 } }
  return w.ns.Deals.craft(w.P, spec) ~= nil
end

test("a craft that nearly pays says the price at which it does, and no higher one does", function()
  local w, spec = craft(20000, 5000)
  local near = w.ns.Trades.nearly(w.P, { spec })
  eq(#near, 1)
  eq({ near[1].itemID, near[1].material }, { 9, 1 })
  assert(near[1].price >= 3500 and near[1].price < 5000, "price " .. near[1].price)
  eq(offers(w, spec, near[1].price), true)
  eq(offers(w, spec, near[1].price + 1), false)
end)

test("nothing nearly pays beyond a 30 percent fall, without a price, without gold or while it pays", function()
  local w, spec = craft(20000, 9000)
  eq(w.ns.Trades.nearly(w.P, { spec }), {})
  w, spec = craft(20000, 5000)
  w.market.latest[9] = nil
  eq(w.ns.Trades.nearly(w.P, { spec }), {})
  w, spec = craft(20000, 3000)
  eq(w.ns.Trades.nearly(w.P, { spec }), {})
  w.P.money = 100
  eq(w.ns.Trades.nearly(w.P, { spec }), {})
  w, spec = craft(20000, 5000)
  eq(w.ns.Trades.nearly(w.P, { spec }, 9), {})
end)

test("at most two crafts nearly pay, the smallest fall first", function()
  local w = world()
  w.item(1, 5000, 100)
  w.item(9, 20000, 100)
  w.item(8, 19000, 100)
  w.item(7, 21000, 100)
  local near = w.ns.Trades.nearly(w.P, { recipe(1, "x", 8, { { 1, 4 } }), recipe(2, "x", 9, { { 1, 4 } }),
    recipe(3, "x", 7, { { 1, 4 } }) })
  eq(#near, 2)
  eq({ near[1].itemID, near[2].itemID }, { 7, 9 })
end)

test("a craft that only gold stops is not said to wait for a price", function()
  local w, spec = craft(40000, 5000)
  w.P.money = 34000
  eq(w.ns.Deals.craft(w.P, spec), nil)
  eq(w.ns.Trades.nearly(w.P, { spec }), {})
end)

test("a test of an unproven vendor price never heads a profession", function()
  local w = world()
  local test_ = { kind = "craftvendor", test = true, recipeID = 1, itemID = 2, profession = "Alchemy", gain = 900,
    id = "craftvendor:1", buys = {} }
  local sure = { kind = "craft", recipeID = 2, itemID = 3, profession = "Alchemy", gain = 100, id = "craft:2", buys = {} }
  local char = character({ Alchemy = 300 }, {})
  local trade = listed(w, { char = char, result = { first = {}, ranked = { sure, test_ }, dropped = {} } })[1]
  eq(trade.entries[1].play.id, "craft:2")
  eq(trade.status, "own")
  trade = listed(w, { char = char, result = { first = {}, ranked = { test_ }, dropped = {} } })[1]
  eq(trade.status, "places")
end)

test("a craft beyond demand that the plan hides is not offered again", function()
  local w = world()
  w.item(1, 1000, 500)
  w.item(9, 200000, 30)
  local many = recipe(2, "Cooking", 9, { { 1, 1 } })
  many.min = 20
  local char = character({ Alchemy = 300, Cooking = 300 }, {}, { recipe(1, "Alchemy", 9, { { 1, 1 } }), many })
  eq(w.ns.Deals.craft(w.P, many).under, true)
  local result = w.ns.Ranker.plays({ P = w.P, char = char, now = h.NOW, mode = "town" })
  eq(#result.ranked, 1)
  eq(result.dropped, {})
end)

test("an unread cooldown leaves its profession unread, not without pay, and never nearly paying", function()
  local w = world()
  w.item(1, 5000, 100)
  w.item(9, 20000, 100)
  local old = recipe(17187, "Alchemy", 9, { { 1, 4 } })
  local hidden = recipe(2, "Cooking", 9, { { 1, 1 } }, true)
  hidden.unread = true
  local char = character({ Alchemy = 300, Cooking = 300 }, {}, { [17187] = old, [2] = hidden })
  local list = listed(w, { char = char })
  for _, trade in ipairs(list) do eq({ trade.status, trade.cooldown }, { "unread", true }, trade.name) end
  eq(w.ns.Trades.nearly(w.P, { old }), {})
end)
