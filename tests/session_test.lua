local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local ns = h.load({ "Core/Farms.lua", "Core/Session.lua" })
local Session = ns.Session

local P = {}
function P.sell(_, id) return id == 1 and 100 or nil end
function P.vendor(_, id) return id == 2 and 10 or nil end
function P.net(_, _, unit, qty) return unit * qty end
function P.vendorFloor(_, id) return id == 2 and 10 or 0 end

test("loot and coin over elapsed time", function()
  local s = Session.new("a", 1000)
  s:loot(1, 3)
  s:loot(2, 4)
  s:loot(1, 2)
  s:money(60)
  s:money(-500)
  eq(s:stats(P, 1600), { seconds = 600, value = 600, gph = 3600, kills = 0, coin = 60,
    loot = 540, unpriced = 0 })
end)

test("a source looted twice counts once", function()
  local s = Session.new("a", 0)
  s:kill("guid-1")
  s:kill("guid-1")
  s:kill("guid-2")
  eq(s.kills, 2)
end)

test("paused time and loot do not count", function()
  local s = Session.new("a", 0)
  s:loot(1, 1)
  s:pause(100)
  s:pause(150)
  s:loot(1, 50)
  s:money(50)
  s:kill("x")
  eq(s:stats(P, 500), { seconds = 100, value = 100, gph = 3600, kills = 0, coin = 0, loot = 100, unpriced = 0 })
  s:resume(400)
  s:resume(450)
  eq(s:stats(P, 500).seconds, 200)
end)

test("zero elapsed time gives zero per hour", function()
  local s = Session.new("a", 5)
  s:loot(1, 1)
  eq(s:stats(P, 5), { seconds = 0, value = 100, gph = 0, kills = 0, coin = 0, loot = 100, unpriced = 0 })
end)

test("runs are stored and merged", function()
  local farms = {}
  local s = Session.new("a", 0)
  s:kill("x")
  s:loot(1, 2)
  s:money(5)
  s:store(farms, 100)
  s = Session.new("a", 1000)
  s:kill("x")
  s:loot(1, 1)
  s:loot(2, 7)
  s:store(farms, 1050)
  eq(farms.a, { runs = 2, seconds = 150, kills = 2, money = 5, loot = { [1] = 3, [2] = 7 } })
end)

test("a run with nothing gained is not stored", function()
  local farms = {}
  Session.new("a", 0):store(farms, 100)
  eq(farms, {})
end)
