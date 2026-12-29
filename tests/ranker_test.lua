local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test

local function setup()
  local w = h.world()
  w.put(100, { tiers = { { 9500, 500 } }, days = 6, sold = 400 })
  w.put(200, { tiers = { { 5500, 40 } } })
  w.put(300, { vendor = 100, proven = true, tiers = { { 60, 2 } } })
  w.char = {
    recipes = {
      [1] = { id = 1, itemID = 100, min = 1, reagents = { { 200, 1 } } },
      [2] = { id = 2, itemID = 100, min = 1, reagents = { { 200, 1 } }, cooldown = true },
    },
    cooldowns = {},
  }
  -- Stands in for Core/Farms.lua.
  w.ns.Farms = {
    candidates = function(farms) return farms end,
    estimate = function(_, farm, _, ctx)
      if not farm.gph then return nil end
      return { id = "farm:" .. farm.key, kind = "mob", gph = farm.gph, gain = farm.gph, seconds = ctx.minutes * 60,
        buys = {} }
    end,
    untried = function(_, farms) return { farms[2] } end,
  }
  return w
end

local function plays(w, mode, minutes)
  return w.ns.Ranker.plays({ P = w.P, char = w.char, mode = mode, minutes = minutes, ctx = {}, now = h.NOW,
    farms = { { key = "rich", gph = 99000000 }, { key = "new" } } })
end

local function ids(list)
  local out = {}
  for i, play in ipairs(list) do out[i] = play.id end
  return out
end

test("cooldowns come first, the rest is sorted by gold per hour", function()
  local result = plays(setup(), "farm", 60)
  eq(ids(result.first), { "cooldown:2" })
  eq(ids(result.ranked), { "farm:rich", "craft:1", "vendorflip:300" })
  eq(result.worthTrying, { { key = "new" } })
end)

test("town mode has no farms and nothing worth trying", function()
  local result = plays(setup(), "town", 60)
  eq(ids(result.ranked), { "craft:1", "vendorflip:300" })
  eq(result.worthTrying, {})
end)

test("plays fit in the minutes given", function()
  local result = plays(setup(), "town", 1)
  eq(ids(result.ranked), { "vendorflip:300" })
  eq(result.first, {})
end)

test("a buy list for every play", function()
  local w = setup()
  local buys = w.ns.Ranker.buys(plays(w, "town", 60))
  eq({ #buys, buys[1].play.id, buys[2].play.id, buys[3].itemID, buys[3].qty }, { 3, "cooldown:2", "craft:1", 300, 2 })
end)

test("skips say why", function()
  local w = setup()
  w.put(400, { tiers = { { 1000, 20 } }, days = 3 })
  w.put(500, { tiers = { { 1000, 20 } }, days = 6 })
  w.put(600, { bind = 1 })
  eq(w.ns.Ranker.skips(w.P, { 300, 400, 500, 600, 700 }), {
    { itemID = 400, reason = "Only 3 days of prices. Five are needed." },
    { itemID = 500, reason = "At 10s it is not cheap against the usual 10s." },
    { itemID = 600, reason = "Binds to you, so it cannot be resold." },
    { itemID = 700, reason = "Not listed right now." },
  })
end)

test("skips say when the return or the gold is too small", function()
  local w = h.world()
  w.put(1, { vendor = 105, proven = true, tiers = { { 100, 20 } } })
  w.put(2, { vendor = 200, proven = true, tiers = { { 100, 20 } } })
  w.put(3, { tiers = { { 500, 4 }, { 1000, 100 } }, usual = 1000, days = 6 })
  w.put(4, { tiers = { { 600, 4 }, { 860, 100 } }, usual = 1000, days = 6 })
  w.P.money = 99
  eq(w.ns.Ranker.skips(w.P, { 1, 2, 3, 4 }), {
    { itemID = 1, reason = "A vendor pays more, but under 10% more than it costs." },
    { itemID = 2, reason = "You do not carry enough gold to buy it." },
    { itemID = 3, reason = "You do not carry enough gold to buy it." },
    { itemID = 4, reason = "Cheap, but relisting would earn less than 10% on what it costs." },
  })
end)

test("an empty market gives empty lists", function()
  local w = h.world()
  local result = w.ns.Ranker.plays({ P = w.P, mode = "town", minutes = 60, now = h.NOW })
  eq({ result.first, result.ranked, w.ns.Ranker.buys(result) }, { {}, {}, {} })
end)

test("tests of unproven vendor prices rank last, six at most, and displace no auction play", function()
  local w = setup()
  for id = 1, 7 do w.put(id, { vendor = 100000 * id, tiers = { { 100, 10 } } }) end
  w.put(100, { vendor = 30000, tiers = { { 9500, 500 } }, days = 6, sold = 400 })
  local result = plays(w, "farm", 60)
  eq(ids(result.ranked), { "farm:rich", "craft:1", "vendorflip:300", "vendorflip:7", "vendorflip:6", "vendorflip:5", "vendorflip:4",
    "vendorflip:3", "vendorflip:2" })
end)

test("a dungeon with its own gold per hour is a farming play when a run fits", function()
  local w = h.world()
  w.ns.Farms = h.load({ "Core/Farms.lua" }).Farms
  local groups = { { key = "329", name = "Stratholme", gph = 500000, gold = 250000, done = 1800.4, finished = 3 },
    { key = "36", name = "Deadmines", finished = 2 } }
  local function dungeons(mode, minutes)
    local result = w.ns.Ranker.plays({ P = w.P, mode = mode, minutes = minutes, dungeons = groups, now = h.NOW })
    local found = {}
    for _, play in ipairs(result.ranked) do found[#found + 1] = play.dungeon end
    return found, result.ranked[1]
  end
  local found, play = dungeons("farm", 60)
  eq(found, { "329" })
  eq({ play.gph, play.seconds, play.runs, play.title }, { 500000, 1800, 3, "Stratholme" })
  eq(dungeons("farm", 20), {})
end)
