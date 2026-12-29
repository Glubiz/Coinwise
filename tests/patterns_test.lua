local h = dofile("tests/helper.lua")
local eq, near, test = h.eq, h.near, h.test

local ns = h.load({ "Core/Stats.lua", "Core/History.lua", "Core/Patterns.lua" })

-- 7 * 2857 + 1 = day 20000; find today's weekday rather than assume it.
local DAY = h.DAY
local weekday = ns.History.weekday

local function series(n, price)
  local out = {}
  for i = 1, 35 do
    local day = DAY - 35 + i
    out[i] = i > 35 - n and price(i, weekday(day)) or false
  end
  return out
end

local function analyse(n, price)
  return ns.Patterns.analyse(series(n, price), DAY)
end

local function flat() return 1000 end

test("learning under five days", function()
  local r = analyse(4, flat)
  eq({ r.kind, r.verdict }, { "learning", "Learning" })
  eq(analyse(2, function(i) return i == 35 and 500 or 1000 end).kind, "learning")
  eq(ns.Patterns.analyse(series(0, flat), DAY).kind, "learning")
end)

test("steady prices give no edge", function()
  local r = analyse(5, flat)
  eq({ r.kind, r.verdict }, { "steady", "No edge" })
end)

test("drop needs three days and is exactly 75% or lower", function()
  local r = analyse(3, function(i) return i == 35 and 750 or 1000 end)
  eq({ r.kind, r.verdict, r.seen, r.of, r.buyAt, r.sellAt }, { "drop", "Buy now", 0, 0, 750, 1000 })
  eq(analyse(10, function(i) return i == 35 and 760 or 1000 end).kind, "steady")
end)

test("a one-off earlier drop is one example, counted once", function()
  local r = analyse(20, function(i) return (i == 25 or i == 26 or i == 35) and 700 or 1000 end)
  eq({ r.kind, r.seen, r.of }, { "drop", 1, 1 })
  local stuck = analyse(35, function(i) return (i == 20 or i == 35) and 700 or (i > 20 and 900 or 1000) end)
  eq({ stuck.seen, stuck.of }, { 0, 1 })
end)

test("spike says sell", function()
  local r = analyse(10, function(i) return i == 35 and 1150 or 1000 end)
  eq({ r.kind, r.verdict, r.sellAt }, { "spike", "Sell yours", 1150 })
  near(r.strength, 0.15)
  eq(analyse(10, function(i) return i == 35 and 1140 or 1000 end).kind, "steady")
end)

test("climb and fall", function()
  local up = analyse(14, function(i) return 1000 + (i - 22) * 15 end)
  eq({ up.kind, up.verdict }, { "climb", "Hold yours" })
  local down = analyse(14, function(i) return 1200 - (i - 22) * 15 end)
  eq({ down.kind, down.verdict }, { "fall", "Wait" })
  eq(analyse(14, function(i) return 1000 + (i - 22) * 5 end).kind, "steady")
end)

local function weekend(_, wd)
  if wd == 6 or wd == 7 then return 1200 end
  return 1000
end

test("weekly needs three whole weeks before today", function()
  eq(analyse(21, weekend).kind, "steady")
  local r = analyse(22, weekend)
  eq({ r.kind, r.seen, r.of, r.sellDay >= 6, r.buyAt, r.sellAt }, { "weekly", 3, 3, true, 1000, 1200 })
end)

test("weekly verdict follows today's weekday and price", function()
  local today = weekday(DAY)
  local cheapToday = function(_, wd) return wd == today and 800 or (wd == today % 7 + 1 and 1100 or 950) end
  local r = analyse(35, cheapToday)
  eq({ r.kind, r.verdict, r.buyDay }, { "weekly", "Buy now", today })
  local dear = analyse(35, function(i, wd)
    if i == 35 then return 950 end
    return wd == today and 1100 or (wd == today % 7 + 1 and 850 or 950)
  end)
  eq({ dear.kind, dear.verdict }, { "weekly", "Hold yours" })
end)

test("spread under 12% is not a weekly pattern", function()
  eq(analyse(35, function(_, wd) return wd >= 6 and 1100 or 1000 end).kind, "steady")
end)

-- 2000 fixed-seed series of 35 days, prices uniform within +-15% and +-30% of 1000.
-- Measured: weekly reported for 0.0 to 0.5% of them.
test("random noise is rarely called weekly", function()
  local seed = 12345
  local function rnd()
    seed = (seed * 16807) % 2147483647
    return seed / 2147483647
  end
  for _, amplitude in ipairs({ 0.15, 0.30 }) do
    local found = 0
    for _ = 1, 2000 do
      local r = analyse(35, function() return math.floor(1000 * (1 + amplitude * (2 * rnd() - 1))) end)
      if r.kind == "weekly" then found = found + 1 end
    end
    eq(found <= 10, true, "false positives at " .. amplitude .. ": " .. found .. " of 2000")
  end
end)

test("a thin market gives no buy or sell verdict", function()
  local function dropped(i) return i == 35 and 500 or 1000 end
  local r = ns.Patterns.analyse(series(10, dropped), DAY, false)
  eq({ r.kind, r.verdict, r.reason }, { "learning", "Learning", "Too few are listed to trust the price." })
  eq(ns.Patterns.analyse(series(10, dropped), DAY, true).verdict, "Buy now")
  eq(ns.Patterns.analyse(series(10, flat), DAY, false).verdict, "Learning")
end)
