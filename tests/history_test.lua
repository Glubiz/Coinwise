local h = dofile("tests/helper.lua")
local eq, near, test = h.eq, h.near, h.test

local ns = h.load({ "Core/Stats.lua", "Core/History.lua" })
local History = ns.History

test("day 0 was a Thursday and Monday is 1", function()
  eq(History.weekday(0), 4)
  eq(History.weekday(3), 7)
  eq(History.weekday(4), 1)
  eq(History.weekday(-1), 3)
end)

test("keeps the lowest low of a day", function()
  local history = {}
  History.record(history, 1, 10, 500, 8)
  History.record(history, 1, 10, 700, 5)
  History.record(history, 1, 10, 400, 3)
  eq(history[1][10], { low = 400, qty = 3 })
end)

test("series has gaps, ends today and drops the day before the window", function()
  local history = {}
  History.record(history, 1, 95, 900, 1)
  History.record(history, 1, 96, 100, 2)
  History.record(history, 1, 98, 300, 4)
  History.record(history, 1, 100, 200, 6)
  eq(History.series(history, 1, 100, 5), { 100, false, 300, false, 200 })
  eq(History.values(history, 1, 96, 100, "qty"), { 2, 4, 6 })
  eq(History.series(history, 2, 100, 3), { false, false, false })
end)

test("usual skips gaps and is nil with nothing scanned", function()
  eq(History.usual({ false, 100, false, 200, 400, 300 }), { mid = 250, low = 175, high = 325, n = 4 })
  eq(History.usual({ false, false }), nil)
  eq(History.usual({}), nil)
end)

test("weekday deviations", function()
  -- Day 4 is a Monday, so these seven are Monday to Sunday.
  local deviations = History.weekdays({ 121, 100, 100, 100, 100, false, 79 }, 10)
  near(deviations[1], 0.21)
  near(deviations[7], -0.21)
  eq(deviations[6], false)
end)
