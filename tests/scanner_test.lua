local mock = dofile("tests/wowmock.lua")

local function ready(opts)
  local ns, m = mock.boot(opts)
  m.fire("AUCTION_HOUSE_SHOW")
  return ns, m
end

local function market(ns)
  return ns.DB.market(ns.App.db, ns.App.marketKey())
end

local function deliver(m, rows)
  m.rows = rows
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  for _ = 1, 12 do m.update(1) end
end

test("scan needs an open auction house and a ready throttle", function()
  local ns, m = mock.boot()
  eq(ns.Scanner.scan(), false)
  m.fire("AUCTION_HOUSE_SHOW")
  m.throttleReady = false
  eq(ns.Scanner.scan(), false)
  eq(m.count("ReplicateItems"), 0)
end)

test("scan keeps tiers per item, divides stacks, skips unusable rows, one history record", function()
  local ns, m = ready()
  eq(ns.Scanner.scan(), true)
  deliver(m, { { 10, 5, 500 }, { 10, 1, 90 }, { 10, 2, 180 }, { 10, 1, 0 }, { 10, 0, 50 }, { 0, 1, 50 },
    { 11, 1, 700, name = "" } })
  local latest = market(ns).latest
  eq(latest[10].tiers, { { 90, 3 }, { 100, 5 } })
  eq(latest[10].qty, 8)
  eq(latest[11].tiers, { { 700, 1 } })
  eq(market(ns).history[10][ns.App.day()].low, 90)
  eq(#m.messages.SCAN_DONE, 1)
end)

test("only the six cheapest tiers are kept", function()
  local ns, m = ready()
  ns.Scanner.scan()
  local rows = {}
  for unit = 9, 1, -1 do rows[#rows + 1] = { 10, 1, unit } end
  deliver(m, rows)
  eq(#market(ns).latest[10].tiers, 6)
  eq(market(ns).latest[10].tiers[6], { 6, 1 })
  eq(market(ns).latest[10].qty, 9)
end)

test("400000 rows are spread over frames within the budget", function()
  local ns, m = ready()
  local rows = {}
  for i = 1, 400000 do rows[i] = { 1 + i % 500, 1, 100 + i % 37 } end
  m.rowMs = 0.01
  ns.Scanner.scan()
  m.rows = rows
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  local frames, worst = 0, 0
  while #m.messages.SCAN_DONE == 0 and frames < 5000 do
    local before = m.reads
    m.update(0.02)
    worst = math.max(worst, m.reads - before)
    frames = frames + 1
  end
  eq(#m.messages.SCAN_DONE, 1)
  -- The mock charges 0.01 ms a row, so 8 ms is 800 rows; two more reads fingerprint the list.
  eq(worst <= 800, true, "rows per frame " .. worst)
  eq(frames >= 500, true)
  eq(#market(ns).latest[1].tiers, 6)
end)

test("no answer ends in SCAN_FAILED after three tries", function()
  local ns, m = ready()
  ns.Scanner.scan()
  for _ = 1, 300 do m.update(1) end
  eq(m.count("ReplicateItems"), 3)
  eq(#m.messages.SCAN_FAILED, 1)
  eq(m.messages.SCAN_FAILED[1][1]:find("did not answer") ~= nil, true)
  eq(market(ns).lastScan, nil)
end)

test("a throttle that never gets ready still ends the scan", function()
  local ns, m = ready()
  ns.Scanner.scan()
  m.throttleReady = false
  for _ = 1, 300 do m.update(1) end
  eq(#m.messages.SCAN_FAILED, 1)
end)

test("15 minute lock and events for a list already read", function()
  local ns, m = ready()
  local rows = { { 10, 1, 90 } }
  ns.Scanner.scan()
  deliver(m, rows)
  local ok, left = ns.Scanner.canScan()
  eq(ok, false)
  eq(left > 800 and left <= 900, true)
  eq(ns.Scanner.scan(), false)
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  eq(#m.messages.SCAN_DONE, 1)

  m.advance(901)
  eq(ns.Scanner.scan(), true)
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.update(5)
  eq(#m.messages.SCAN_DONE, 1, "the old list is not a new answer")
  deliver(m, { { 10, 1, 80 }, { 12, 1, 5 } })
  eq(#m.messages.SCAN_DONE, 2)
  eq(market(ns).latest[10].tiers, { { 80, 1 } })
end)

test("closing the auction house halfway saves nothing", function()
  local ns, m = ready()
  local rows = {}
  for i = 1, 5000 do rows[i] = { 10, 1, 90 } end
  m.rowMs = 0.01
  ns.Scanner.scan()
  m.rows = rows
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.update()
  m.fire("AUCTION_HOUSE_CLOSED")
  for _ = 1, 20 do m.update(1) end
  eq(#m.messages.SCAN_FAILED, 1)
  eq(#m.messages.SCAN_DONE, 0)
  eq(market(ns).latest, {})
  eq(market(ns).history, {})
end)

test("the neutral house is its own market", function()
  local ns, m = ready()
  eq(ns.App.marketKey(), "3-Realm-Horde")
  m.mapID = 1434
  eq(ns.App.marketKey(), "3-Realm-Blackwater")
  eq(ns.App.marketKey(true), "3-Realm-Horde")
  m.mapID = 1446
  eq(ns.App.marketKey(), "3-Realm-Blackwater")
  ns.Scanner.scan()
  deliver(m, { { 10, 1, 90 } })
  eq(ns.App.db.markets["3-Realm-Blackwater"].latest[10].qty, 1)
  eq(ns.App.db.markets["3-Realm-Horde"].latest, {})
end)

test("live price replaces the tiers and leaves out own units", function()
  local ns, m = ready()
  m.itemInfo[10] = { name = "Herb" }
  eq(ns.Scanner.live(10), true)
  m.search = { { unitPrice = 40, quantity = 10, numOwnerItems = 4 }, { unitPrice = 45, quantity = 3, numOwnerItems = 0 } }
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 10)
  eq(market(ns).latest[10].tiers, { { 40, 6 }, { 45, 3 } })
  eq(market(ns).latest[10].qty, 9)
  eq(#m.messages.LIVE_PRICE, 1)
end)

test("neutral prices only while the auction house is open there", function()
  local ns, m = mock.boot()
  m.mapID = 1434
  eq(ns.App.marketKey(), "3-Realm-Horde")
  eq(#m.messages.DATA_CHANGED, 0)
  m.fire("AUCTION_HOUSE_SHOW")
  eq(ns.App.marketKey(), "3-Realm-Blackwater")
  eq(#m.messages.DATA_CHANGED, 1)
  m.fire("AUCTION_HOUSE_CLOSED")
  m.fire("AUCTION_HOUSE_CLOSED")
  eq(ns.App.marketKey(), "3-Realm-Horde")
  eq(#m.messages.DATA_CHANGED, 2)
  m.mapID = 1411
  m.fire("AUCTION_HOUSE_SHOW")
  m.fire("AUCTION_HOUSE_CLOSED")
  eq(#m.messages.DATA_CHANGED, 2)
end)

test("your own auctions are left out of the prices and counted as mine", function()
  local ns, m = ready()
  m.surname = "Ntress"
  ns.Scanner.scan()
  deliver(m, { { 10, 5, 50, owner = "Tester Ntress" }, { 10, 2, 200 }, { 11, 3, 30, owner = "Tester" },
    { 10, 1, 90, owner = "Other Person" } })
  local latest = market(ns).latest
  eq(latest[10].tiers, { { 90, 1 }, { 100, 2 } })
  eq({ latest[10].qty, latest[10].mine }, { 3, 5 })
  eq({ latest[11].qty, latest[11].tiers, latest[11].mine }, { 0, {}, 3 })
  eq(market(ns).history[11], nil)
end)

test("a live price keeps your own units as mine", function()
  local ns, m = ready()
  m.itemInfo[10] = { name = "Herb" }
  ns.Scanner.live(10)
  m.search = { { unitPrice = 40, quantity = 10, numOwnerItems = 4 } }
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 10)
  eq(market(ns).latest[10].mine, 4)
end)

test("auctions of your other characters stay buyable but are no rivals", function()
  local ns, m = ready()
  m.itemInfo[10] = { name = "Herb" }
  local function look(rows)
    ns.Scanner.live(10)
    m.search = rows
    m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 10)
    m.advance(5)
    return market(ns).latest[10]
  end
  local alt = { unitPrice = 40, quantity = 10, numOwnerItems = 0, containsAccountItem = true }
  local mine = { unitPrice = 45, quantity = 10, numOwnerItems = 4, containsAccountItem = true }
  local latest = look({ alt, mine, { unitPrice = 50, quantity = 3, numOwnerItems = 0 } })
  eq({ latest.tiers, latest.qty, latest.rival }, { { { 40, 10 }, { 45, 6 }, { 50, 3 } }, 19, 45 })
  eq({ latest.checked ~= nil, latest.part }, { true, nil })
  eq(look({ alt }).rival, false)
  eq(look({ { unitPrice = 50, quantity = 3, numOwnerItems = 0 } }).rival, nil)
end)

local function close(m)
  m.fire("AUCTION_HOUSE_CLOSED")
end

local function events(entry, name)
  local found = {}
  for _, event in ipairs(entry.events) do
    if event.e == name then found[#found + 1] = event end
  end
  return found
end

test("a second part of the list that arrives 5 s later is saved in the same scan", function()
  local ns, m = ready()
  ns.Scanner.scan()
  m.rows = { { 10, 1, 90 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  for _ = 1, 5 do m.update(1) end
  eq(#m.messages.SCAN_DONE, 0)
  m.rows = { { 10, 1, 90 }, { 11, 1, 70 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  for _ = 1, 9 do m.update(1) end
  eq(#m.messages.SCAN_DONE, 0, "the second part restarts the wait")
  for _ = 1, 3 do m.update(1) end
  eq(#m.messages.SCAN_DONE, 1)
  eq(market(ns).latest[11].tiers, { { 70, 1 } })
end)

test("closing during the wait saves no prices but leaves a log entry", function()
  local ns, m = ready()
  m.advance(4)
  ns.Scanner.scan()
  m.update(2)
  m.rows = { { 10, 1, 90, owner = "Other Person" } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  for _ = 1, 3 do m.update(1) end
  close(m)
  eq(market(ns).latest, {})
  eq(market(ns).lastScan, nil)
  local entry = ns.App.db.scanLog[1]
  eq(entry.sinceOpen, 4)
  eq(entry.sinceRequest, nil)
  eq(entry.firstRead, 3)
  eq(entry.finished, 5)
  eq(entry.rows, 1)
  eq(entry.gap, 2)
  eq(entry.outcome:find("closed") ~= nil, true)
  eq(entry.events[1], { t = 0, e = "send", ready = true })
  eq(events(entry, "list"), { { t = 2, e = "list", rows = 1, old = false } })
end)

test("the scan log keeps 10 scans, merges bursts and limits the events of one scan", function()
  local ns, m = ready()
  for _ = 1, 12 do
    ns.Scanner.scan()
    close(m)
    m.fire("AUCTION_HOUSE_SHOW")
    m.advance(2)
  end
  local log = ns.App.db.scanLog
  eq(#log, 10)
  eq(log[10].sinceRequest, 2)
  ns.Scanner.scan()
  for _ = 1, 500 do m.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED") end
  eq(events(log[10], "MESSAGE_QUEUED"), { { t = 0, e = "MESSAGE_QUEUED", n = 500, last = 0 } })
  for _ = 1, 100 do
    m.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    m.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  end
  eq(#log[10].events, 40)
  eq(log[10].dropped, 162)
end)

test("list events after the scan are logged for 5 minutes and change no prices", function()
  local ns, m = ready()
  ns.Scanner.scan()
  deliver(m, { { 10, 1, 90 } })
  local entry = ns.App.db.scanLog[1]
  eq(entry.outcome, "done")
  eq(entry.rows, 1)
  local before = #entry.events
  m.advance(100)
  m.rows = { { 10, 1, 1 }, { 11, 1, 1 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  eq(#entry.events, before + 1)
  eq(entry.events[before + 1], { t = 112, e = "list", rows = 2, old = false })
  eq(market(ns).latest[10].tiers, { { 90, 1 } })
  eq(market(ns).latest[11], nil)
  m.advance(300)
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  eq(#entry.events, before + 1)
end)

test("a damaged scan log does not stop a scan", function()
  for _, damaged in ipairs({ "x", 7, { "x" }, { { sentAt = "x" } } }) do
    local ns, m = mock.boot({ saved = { scanLog = damaged } })
    m.fire("AUCTION_HOUSE_SHOW")
    eq(ns.Scanner.scan(), true)
    deliver(m, { { 10, 1, 90 } })
    eq(#m.messages.SCAN_DONE, 1)
    local log = ns.App.db.scanLog
    eq(log[#log].outcome, "done")
  end
end)

test("a list the client already holds when Scan is pressed is not saved as a new one", function()
  local ns, m = ready()
  ns.Scanner.scan()
  m.rows = { { 10, 1, 90 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.update(1)
  m.rows = { { 10, 1, 90 }, { 11, 1, 70 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  close(m)
  m.fire("AUCTION_HOUSE_SHOW")
  m.advance(5)
  eq(ns.Scanner.scan(), true)
  deliver(m, m.rows)
  eq(#m.messages.SCAN_DONE, 0, "the held list is old")
  eq(market(ns).latest, {})
  deliver(m, { { 10, 1, 50 }, { 12, 1, 5 } })
  eq(#m.messages.SCAN_DONE, 1)
  eq(market(ns).latest[10].tiers, { { 50, 1 } })
  m.advance(901)
  eq(ns.Scanner.scan(), true)
  deliver(m, m.rows)
  eq(#m.messages.SCAN_DONE, 1, "the saved list is not a new answer")
end)

test("a list that empties before it is read keeps the old prices", function()
  local ns, m = ready()
  ns.Scanner.scan()
  deliver(m, { { 10, 1, 90 } })
  m.advance(901)
  ns.Scanner.scan()
  m.rows = { { 10, 1, 80 }, { 11, 1, 5 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.rows = {}
  for _ = 1, 12 do m.update(1) end
  eq(#m.messages.SCAN_DONE, 1)
  eq(#m.messages.SCAN_FAILED, 1)
  eq(market(ns).latest[10].tiers, { { 90, 1 } })
end)

test("a flood of throttle events leaves room for the sends and the list", function()
  local ns, m = ready()
  ns.Scanner.scan()
  for _ = 1, 100 do
    m.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    m.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  end
  for _ = 1, 80 do m.update(1) end
  m.rows = { { 10, 1, 90 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.update(1)
  m.rows = { { 10, 1, 90 }, { 11, 1, 70 } }
  m.update(1)
  local entry = ns.App.db.scanLog[1]
  eq(#events(entry, "send"), 2)
  eq(events(entry, "list")[1].n, 2, "repeats are still merged after events were dropped")
  eq(events(entry, "rows")[1].rows, 2)
end)
