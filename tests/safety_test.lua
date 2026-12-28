local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local Mock = dofile("tests/wowmock.lua")

local DAY = 86400

-- A vendor pays 200 for item 1; 50 are listed at 100.
local function vendorWorld()
  local w = h.world()
  w.put(1, { vendor = 200, proven = true, tiers = { { 100, 50 } } })
  return w
end

local function play(w)
  return w.ns.Deals.vendorFlip(w.P, 1)
end

test("a vendor sale proves the price for exactly 7 days", function()
  local w = vendorWorld()
  w.db.vendorSold[1].t = h.NOW - 7 * DAY
  eq({ w.P:vendorProven(1), play(w).qty }, { true, 50 })
  w.db.vendorSold[1].t = h.NOW - 7 * DAY - 1
  local p = play(w)
  eq({ w.P:vendorProven(1), w.P:vendorFloor(1), p.test, p.qty }, { false, 0, true, 1 })
  w.db.vendorSold[1].t = h.NOW - 9 * DAY
  eq(play(w).reason, "You last sold this to a vendor 9 days ago. Sell one again first.")
end)

test("a proof without a date, or with another client price, is old", function()
  local w = vendorWorld()
  w.db.vendorSold[1] = nil
  eq({ play(w).test, play(w).reason },
    { true, "You sold this to a vendor before, on an unknown day. Sell one again first." })
  w = vendorWorld()
  w.items[1].vendor = 201
  eq({ play(w).test, play(w).reason },
    { true, "The game's vendor price changed since you sold this. Sell one again first." })
  w.items[1].vendor = nil
  eq(w.P:vendorProven(1), false)
  w = vendorWorld()
  w.db.vendorSold[1].claim = nil
  eq(w.P:vendorProven(1), false)
end)

test("an old vendor sale does not make your own materials cheaper to use", function()
  local w = vendorWorld()
  local before = w.P:saleValue(1, 3)
  w.db.vendorSold[1].t = h.NOW - 30 * DAY
  eq(w.P:saleValue(1, 3) >= before, true)
end)

test("a sale at a vendor is dated with the client price, and lasts over a reload", function()
  local ns, m = Mock.boot()
  m.itemInfo[7] = { name = "Thing", vendor = 100 }
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 7, price = 500, qty = 5 } }
  m.fire("MERCHANT_UPDATE")
  eq(ns.App.db.vendorSold[7], { t = m.now, claim = 100 })
  local again = Mock.boot({ saved = ns.App.db })
  eq(again.App.pricing():vendorProven(7), true)
end)

-- Ten scanned days at 1000, then a fresh price of `price` with `qty` units.
local function market(price, qty)
  local w = h.world()
  w.put(1, { tiers = { { price, qty } }, usual = 1000, qty = 100, days = 1 })
  w.market.history[1] = {}
  for ago = 1, 10 do w.ns.History.record(w.market.history, 1, h.DAY - ago, 1000, 100) end
  w.ns.Pricing.watch(w.market, 1, h.DAY, w.market.latest[1].tiers)
  w.ns.History.record(w.market.history, 1, h.DAY, price, 100)
  return w
end

local function later(w, days)
  local P = w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY + days, now = h.NOW + days * DAY })
  return P:moved(1)
end

test("a price more than 30% from the last week's stops flips until 3 newer scan days", function()
  eq(market(700, 100).P:moved(1), false)
  eq(market(1300, 100).P:moved(1), false)
  eq(market(1301, 100).P:moved(1), true)
  local w = market(500, 100)
  eq({ w.ns.Deals.flip(w.P, 1) }, { nil, "The price has moved a lot. Waiting for new data." })
  eq(w.ns.Ranker.skips(w.P, { 1 })[1].reason, "The price has moved a lot. Waiting for new data.")
  eq(later(w, 30), true, "days without a scan do not count")
  for day = 1, 2 do w.ns.History.record(w.market.history, 1, h.DAY + day, 500, 100) end
  eq(later(w, 2), true)
  w.ns.History.record(w.market.history, 1, h.DAY + 3, 500, 100)
  eq(later(w, 3), false)
end)

test("one or two dear units move nothing, and no history says nothing", function()
  eq(market(2000, 2).P:moved(1), false)
  eq(market(2000, 3).P:moved(1), true)
  local w = h.world()
  w.put(1, { tiers = { { 100, 50 } } })
  w.ns.Pricing.watch(w.market, 1, h.DAY, w.market.latest[1].tiers)
  eq(w.P:moved(1), false)
end)

test("a moved price gives no pattern, and a craft still sells at the lower price", function()
  local w = market(2000, 100)
  w.put(2, { tiers = { { 10, 100 } } })
  local p = w.ns.Deals.craft(w.P, { id = 1, itemID = 1, min = 1, reagents = { { 2, 1 } } })
  eq({ w.P:sell(1), p.sure }, { 1000, "The price has moved a lot. Waiting for new data." })
  local series = w.ns.History.series(w.market.history, 1, h.DAY, 35)
  eq(w.ns.Patterns.analyse(series, h.DAY, true, w.P:moved(1)).reason, "The price has moved a lot. Waiting for new data.")
end)

-- Ten days of 100 listed at 1000, so a quarter of the normal listing is 25 units.
local function ladder(tiers)
  local w = h.world()
  w.put(1, { tiers = tiers })
  for ago = 1, 10 do w.ns.History.record(w.market.history, 1, h.DAY - ago, 1000, 100) end
  w.ns.Pricing.watch(w.market, 1, h.DAY, tiers)
  w.ns.History.record(w.market.history, 1, h.DAY, tiers[1][1], 100)
  return w
end

test("a few cheap units over normal ones are a bargain, and only they are bought", function()
  local w = ladder({ { 600, 5 }, { 1000, 95 } })
  local p = w.ns.Deals.flip(w.P, 1)
  eq({ w.P:moved(1), p.qty, p.buys[1].maxUnit }, { false, 5, 600 })
end)

test("the whole ladder down 40% pauses resale", function()
  local w = ladder({ { 600, 100 } })
  eq({ w.P:moved(1), w.ns.Deals.flip(w.P, 1) }, { true, nil, "The price has moved a lot. Waiting for new data." })
end)

test("a fall counts from the unit a quarter of the normal listing deep", function()
  local w = ladder({ { 600, 24 }, { 1000, 76 } })
  eq({ w.P:moved(1), w.P:resalePaused(1) }, { false, false })
  w = ladder({ { 600, 25 }, { 1000, 75 } })
  eq({ w.P:moved(1), w.P:resalePaused(1) }, { true, true })
end)

test("resale pauses when the depth cannot be told", function()
  -- Fewer listed than a quarter of normal, all cheap.
  local w = ladder({ { 600, 5 } })
  eq({ w.P:moved(1), w.ns.Deals.flip(w.P, 1) }, { false, nil, "The price has moved a lot. Waiting for new data." })
  -- No scan in the last week.
  w = h.world()
  w.put(1, { tiers = { { 600, 5 }, { 1000, 95 } } })
  for ago = 8, 20 do w.ns.History.record(w.market.history, 1, h.DAY - ago, 1000, 100) end
  eq({ w.ns.Deals.flip(w.P, 1) }, { nil, "The price has moved a lot. Waiting for new data." })
end)

test("price steps reaching the usual price show the bulk is there, past what is kept", function()
  -- 100 listed, so 25 units deep; the kept steps stop at 15 units.
  local w = ladder({ { 500, 10 }, { 1000, 5 } })
  w.market.latest[1].qty = 100
  eq(w.P:resalePaused(1), false)
  w.market.latest[1].tiers = { { 500, 10 }, { 600, 5 } }
  eq(w.P:resalePaused(1), true)
end)

test("a time ahead of the clock is stale, for checks and vendor proofs", function()
  local w = vendorWorld()
  local craft = { buys = { { itemID = 2 } }, itemID = 2, confidence = "some" }
  w.market.latest[2] = { checked = h.NOW + 1 }
  eq(w.ns.Deals.stale(w.P, craft), { 2 })
  w.market.latest[2] = { checked = h.NOW }
  eq(w.ns.Deals.stale(w.P, craft), {})
  w.db.vendorSold[1].t = h.NOW + 1
  eq({ w.P:vendorProven(1), play(w).test }, { false, true })
end)

local function house()
  local ns, m = Mock.boot()
  m.fire("AUCTION_HOUSE_SHOW")
  local said = {}
  for _, name in ipairs({ "CHECK_PROGRESS", "CHECK_DONE", "CHECK_FAILED" }) do
    ns.Events.listen(name, function(a, b) said[#said + 1] = { name, a, b } end)
  end
  m.search = { { unitPrice = 100, quantity = 5, numOwnerItems = 0 } }
  local function latest(id) return ns.DB.market(ns.App.db, ns.App.marketKey()).latest[id] end
  -- Frames a second apart until the next search has been sent.
  local function sent(id)
    for _ = 1, 3 do
      m.update(1.1)
      local call = m.calls[#m.calls]
      if call and call[1] == "SendSearchQuery" and call[2] == id then return true end
    end
    return false
  end
  return ns, m, said, latest, sent
end

test("a check asks for one item at a time and reports when all have answered", function()
  local ns, m, said, latest, sent = house()
  eq(ns.Scanner.check({ 1, 2 }), true)
  eq(sent(1), true)
  eq(m.count("SendSearchQuery"), 1)
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  eq(sent(2), true)
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2)
  eq(said, { { "CHECK_PROGRESS", 1, 2 }, { "CHECK_PROGRESS", 2, 2 }, { "CHECK_DONE" } })
  eq({ latest(1).checked ~= nil, latest(2).checked ~= nil }, { true, true })
end)

test("part of a list is asked for again, and never counts as checked", function()
  local ns, m, said, latest, sent = house()
  m.fullSearch = false
  ns.Scanner.check({ 1 })
  sent(1)
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  eq({ latest(1).checked, latest(1).part }, { nil, true })
  m.update(1.1)
  eq(m.count("RequestMoreCommoditySearchResults"), 1)
  m.fullSearch = true
  m.fire("COMMODITY_SEARCH_RESULTS_ADDED", 1)
  eq({ latest(1).checked ~= nil, said[#said][1], latest(1).part }, { true, "CHECK_DONE" })
  -- A later partial answer does not throw the whole one away.
  local whole = latest(1)
  m.fullSearch = false
  m.update(1.1)
  ns.Scanner.live(1)
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  eq(latest(1), whole)
end)

test("a throttled or unanswered search fails the check", function()
  local ns, m, said, latest = house()
  m.throttleReady = false
  ns.Scanner.check({ 1 })
  m.update(16)
  eq(said[#said], { "CHECK_FAILED", "The auction house is busy. Check again. Nothing was bought." })
  m.throttleReady = true
  ns.Scanner.check({ 1 })
  m.update(1.1)
  m.update(16)
  eq(said[#said],
    { "CHECK_FAILED", "The auction house did not send all the prices. Check again. Nothing was bought." })
  eq(latest(1), nil)
end)

test("partial answers cannot keep a check of one item going past 90 seconds", function()
  local ns, m, said, latest, sent = house()
  m.fullSearch = false
  ns.Scanner.check({ 1 })
  sent(1)
  local seconds = 0
  while said[#said][1] ~= "CHECK_FAILED" and seconds < 200 do
    m.fire("COMMODITY_SEARCH_RESULTS_ADDED", 1)
    m.update(10)
    seconds = seconds + 10
  end
  eq({ seconds <= 100, seconds >= 80, latest(1).checked }, { true, true })
  eq(said[#said][2], "The auction house did not send all the prices. Check again. Nothing was bought.")
end)

test("closing the auction house or scanning stops a check", function()
  local ns, m, said = house()
  ns.Scanner.check({ 1 })
  m.fire("AUCTION_HOUSE_CLOSED")
  eq(said[#said],
    { "CHECK_FAILED", "The auction house closed before all prices were checked. Nothing was bought." })
  eq({ ns.Scanner.check({ 1 }) }, { false, "Open the auction house first." })
  m.fire("AUCTION_HOUSE_SHOW")
  ns.Scanner.check({ 1 })
  ns.Scanner.scan()
  m.update(1.1)
  eq(said[#said], { "CHECK_FAILED", "A scan started, so the check stopped. Nothing was bought." })
end)

test("what a play must check: what it buys and what it sells at auction, older than 10 minutes", function()
  local w = vendorWorld()
  local craft = { buys = { { itemID = 2 }, { itemID = 3 } }, itemID = 4, confidence = "some" }
  eq(w.ns.Deals.checks(craft), { 2, 3, 4 })
  eq(w.ns.Deals.checks(play(w)), { 1 })
  w.market.latest[2] = { checked = h.NOW - 600 }
  w.market.latest[3] = { checked = h.NOW - 601 }
  eq(w.ns.Deals.stale(w.P, craft), { 3, 4 })
end)

test("coins and loot are counted apart, and unknown prices are only counted", function()
  local ns = Mock.boot()
  local db = ns.App.db
  db.items[1], db.items[2] = { name = "Hide", vendor = 500, stack = 20 }, { name = "Tusk", vendor = 300, stack = 20 }
  db.vendorSeen[2], db.vendorSold[2] = 300, { t = time(), claim = 300 }
  local session = ns.Session.new("here", 0)
  session:loot(1, 4)
  session:loot(2, 2)
  session:money(40000)
  local stats = session:stats(ns.App.pricing(), 3600)
  eq({ stats.coin, stats.loot, stats.value, stats.unpriced }, { 40000, 600, 40600, 1 })
  eq(ns.Format.split(stats.coin, stats.loot), "Coins 4g, loot about 6s")

  -- A run saved before this holds counts, not gold, so it is valued the same way.
  local own = { runs = 1, seconds = 900, kills = 1, money = 9000, loot = { [1] = 30 } }
  local farm = { key = "a", kind = "mob", name = "A", zone = "Here" }
  local estimate = ns.Farms.estimate(ns.App.pricing(), farm, own, { zone = "Here", minutes = 60 })
  eq(estimate.split, "Coins 3g, loot about 0c. 1 item without a price")
end)
