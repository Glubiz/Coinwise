local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local ns = h.load({ "Core/Format.lua", "Core/Farms.lua", "Core/Session.lua" })
local Farms, Session = ns.Farms, ns.Session

-- Net is the price itself, so the worked numbers stay readable.
local function pricing(sell, vendor, demand)
  local P = {}
  function P.demand(_, id) return (demand or {})[id] or math.huge end
  function P.sell(_, id) return sell[id] end
  function P.vendor(_, id) return (vendor or {})[id] end
  function P.vendorFloor(_, id) return (vendor or {})[id] or 0 end
  function P.net(_, _, unit, qty) return unit * qty end
  function P.name(_, id) return "item " .. id end
  return P
end

local farm = { key = "mob:a", kind = "mob", name = "Trolls", zone = "Here", min = 57, max = 59, elite = false, drops = { 1, 2 } }
local here = { zone = "Here", minutes = 60, level = 60 }

local function own(seconds, loot, extra)
  local o = { runs = 1, seconds = seconds, kills = 10, money = 0, loot = loot }
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

test("9 min 59 s is not measured, 10 min is", function()
  local P = pricing({ [1] = 100 })
  eq(Farms.estimate(P, farm, own(599, { [1] = 90 }), here), nil)
  eq(Farms.estimate(P, farm, own(600, { [1] = 90 }), here).gph, 49500)
  eq(Farms.estimate(P, farm, nil, here), nil)
end)

test("measured loot fills the session minus the trip, and gph counts the trip", function()
  local P = pricing({ [1] = 100 })
  -- (30 * 100 + 600) copper over 900 s, farmed for 3600 - 300 s
  local play = Farms.estimate(P, farm, own(900, { [1] = 30 }, { money = 600 }), here)
  eq(play.gph, 13200)
  eq(play.gain, 13200)
  eq(play.seconds, 3600)
  eq({ play.low, play.high }, { 9240, 17160 })
  eq(play.confidence, "some")
  eq(play.sum, { { label = "item 1", copper = 11000 }, { label = "Coin", copper = 2200 } })
  -- another zone: 3600 - 720 s of farming
  eq(Farms.estimate(P, farm, own(900, { [1] = 30 }, { money = 600 }), { zone = "There", minutes = 60 }).gph, 11520)
end)

test("three runs narrow the range", function()
  local play = Farms.estimate(pricing({ [1] = 100 }), farm, own(900, { [1] = 36 }, { runs = 3 }), here)
  eq({ play.gph, play.low, play.high, play.confidence }, { 13200, 11220, 15180, "own" })
end)

test("valuable loot seen under three times is rare and left out", function()
  local P = pricing({ [1] = 100, [2] = 20000, [3] = 10000 })
  local play = Farms.estimate(P, farm, own(900, { [1] = 36, [2] = 2 }), here)
  eq(play.gph, 13200)
  eq(play.rare, { { itemID = 2, seen = 2, value = 20000 } })
  eq(Farms.estimate(P, farm, own(900, { [2] = 3 }), here).gph, 220000)
  -- exactly 1g is not rare
  eq(Farms.estimate(P, farm, own(900, { [3] = 1 }), here).gph, 36666)
end)

test("unpriced or bound items are worth the vendor price", function()
  local play = Farms.estimate(pricing({}, { [1] = 50 }), farm, own(900, { [1] = 24 }), here)
  eq(play.gph, 4400)
end)

test("a run with nothing priced is still shown, with what is missing", function()
  local play = Farms.estimate(pricing({}), farm, own(900, { [1] = 24 }), here)
  eq({ play.gain, play.split }, { 0, "Coins 0c, loot about 0c. 1 item without a price" })
end)

test("a session shorter than the trip gives no play", function()
  eq(Farms.estimate(pricing({ [1] = 100 }), farm, own(900, { [1] = 24 }), { zone = "Here", minutes = 5 }), nil)
end)

test("level and gathering skill filter the candidates", function()
  local farms = {
    { key = "low", kind = "mob", min = 10, max = 11, elite = false },
    { key = "high", kind = "mob", min = 11, max = 12, elite = false },
    { key = "elite", kind = "mob", min = 6, max = 6, elite = true },
    { key = "herb", kind = "herb", min = 10, max = 20, skill = 50 },
    { key = "herbHigh", kind = "herb", min = 10, max = 20, skill = 51 },
    { key = "mine", kind = "mine", min = 1, max = 10, skill = 1 },
    { key = "far", kind = "herb", min = 16, max = 20, skill = 1 },
  }
  local keys = {}
  for i, f in ipairs(Farms.candidates(farms, { level = 10, professions = { Herbalism = 50 } })) do keys[i] = f.key end
  eq(keys, { "low", "herb" })
end)

test("untried places are ordered by drop value and carry no gold figure", function()
  local function place(key, drops) return { key = key, kind = "mob", min = 1, max = 1, elite = false, drops = drops } end
  local farms = { place("cheap", { 1 }), place("dear", { 1, 2 }), place("unknown", { 9 }), place("done", { 2 }),
    place("short", { 3 }) }
  local seen = { done = own(600, {}), short = own(599, {}) }
  local list = Farms.untried(pricing({ [1] = 10, [2] = 500, [3] = 100 }), farms, seen, { level = 60 })
  eq(list, { { farm = farms[2], note = "Not measured yet" }, { farm = farms[5], note = "Not measured yet" },
    { farm = farms[1], note = "Not measured yet" }, { farm = farms[3], note = "Not measured yet" } })
end)

test("a custom farm is named after the place", function()
  local f = Farms.custom({ mapID = 1423, zone = "Eastern Plaguelands", subzone = "Zul'Mashar", x = 61, y = 13 }, { level = 60 })
  eq({ f.key, f.name, f.zone, f.mapID, f.min, f.max }, { "custom:1423:Zul'Mashar", "Zul'Mashar", "Eastern Plaguelands", 1423, 60, 60 })
  eq(Farms.custom({ mapID = 1423, zone = "Eastern Plaguelands", subzone = "" }, {}).key, "custom:1423:Eastern Plaguelands")
end)

test("later runs at the same place merge and become measured", function()
  local P, stored = pricing({ [1] = 100 }), {}
  local place = { mapID = 1423, zone = "Here", subzone = "Ruins" }
  for i = 1, 2 do
    local f = Farms.custom(place, here)
    local s = Session.new(f.key, 0)
    s:loot(1, 12)
    s:store(stored, 300)
    place.x, place.y = i, i
  end
  local f = Farms.custom(place, here)
  eq(stored[f.key], { runs = 2, seconds = 600, kills = 0, money = 0, loot = { [1] = 24 } })
  eq(Farms.estimate(P, f, stored[f.key], here).gph, 13200)
end)

test("loot beyond demand is worth the vendor price", function()
  -- 3300 s of farming from 900 s measured is 110 units of item 1; only 10 of them sell at auction.
  local P = pricing({ [1] = 100 }, { [1] = 5 }, { [1] = 10 })
  local play = Farms.estimate(P, farm, own(900, { [1] = 30 }), here)
  eq({ play.gain, play.sum[1].copper }, { 1500, 1500 })
end)

test("no farm play when the trip leaves under 10 minutes", function()
  local P = pricing({ [1] = 100 })
  eq(Farms.estimate(P, farm, own(900, { [1] = 30 }), { zone = "Here", minutes = 14 }), nil)
  eq(Farms.estimate(P, farm, own(900, { [1] = 30 }), { zone = "Here", minutes = 15 }).gain, 2000)
end)
