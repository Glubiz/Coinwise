local mock = dofile("tests/wowmock.lua")
local DAY = 86400

-- Item 1 is a herb, item 2 the potion made of two of them. `deposit` is what listing one unit costs.
local function boot(saved, deposit)
  local ns, m = mock.boot({ saved = saved })
  ns.VendorGoods = {}
  for id, name in pairs({ "Herb", "Potion" }) do
    ns.App.db.items[id] = { name = name, stack = 20, commodity = true }
  end
  ns.App.char().recipes[5] = { id = 5, itemID = 2, min = 1, reagents = { { 1, 2 } } }
  if deposit then C_AuctionHouse.CalculateCommodityDeposit = function(_, _, qty) return deposit * qty end end
  return ns, m
end

local function bags(m, counts)
  for id, n in pairs(counts) do m.bags[id] = n end
  m.fire("BAG_UPDATE_DELAYED")
  for _, timer in ipairs(m.timers) do
    if timer[1] < 5 then timer[2]() end
  end
  m.timers = {}
end

local function buy(ns, m, id, qty, total)
  m.money = m.money - total
  ns.Events.fire("BUY_DONE", id, qty, total)
end

local function post(m, id, qty, unit, deposit)
  C_AuctionHouse.PostCommodity({ itemID = id }, 2, qty, unit)
  m.money = m.money - deposit * qty
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
end

local function inbox(m, mails)
  m.advance(60)
  m.inbox = mails
  m.fire("MAIL_INBOX_UPDATE")
end

local function soldMail(name, qty, unit)
  return { name = name, bid = qty * unit, count = qty, daysLeft = 29.9 }
end

local function back(name, id, qty, kind)
  return { subject = "Auction " .. (kind or "expired") .. ": " .. name, daysLeft = 29.9, items = { { id, qty } } }
end

local function summary(ns, days)
  return ns.Ledger.summary(ns.App.char().profit, ns.App.day(), days or 7)
end

local function tied(ns)
  return ns.Holdings.invested(ns.App.char().holdings, time())
end

local PLAN = { kind = "craft", recipeID = 5, itemID = 2, qty = 5, gain = 500, confidence = "some", sum = { { copper = 2000 } } }

-- The invoice in the mock keeps 5 copper of every sale, whatever its size.
local CUT = 5

test("the log agrees with the gold in and out while goods are bought, crafted, sold, expired, vendored and used", function()
  local ns, m = boot(nil, 10)
  local start = m.money
  buy(ns, m, 1, 12, 1200)
  ns.Events.fire("PLAN_STARTED", PLAN, 1)
  bags(m, { [1] = 12 })
  for i = 1, 5 do
    m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", 5)
    bags(m, { [1] = 12 - 2 * i, [2] = i })
  end
  post(m, 2, 5, 400, 10)
  bags(m, { [2] = 0 })
  inbox(m, { soldMail("Potion", 3, 400) })
  m.money = m.money + 3 * 400 - CUT + 3 * 10

  -- Half way: two potions listed and two herbs left, none of it profit or loss.
  local rows, sum = summary(ns)
  eq({ #rows, rows[1].itemID, rows[1].qty, rows[1].cost, rows[1].got }, { 1, 2, 3, 600, 1195 })
  eq({ sum.real, sum.expected, sum.plannedReal }, { 595, 300, 595 })
  eq(tied(ns), 600)
  eq(m.money - start, sum.real - tied(ns) - 2 * 10)

  -- A reload in between keeps it all.
  local money = m.money
  ns, m = boot(ns.App.db, 10)
  m.money, m.now = money, m.now + 3600
  m.advance(11)
  bags(m, { [1] = 2, [2] = 0 })
  inbox(m, { back("Potion", 2, 2) })
  bags(m, { [2] = 2 })
  rows, sum = summary(ns)
  eq({ rows[1].back, rows[1].rounds, rows[1].lost, sum.real }, { 2, 1, 20, 575 })
  eq(m.money - start, sum.real - tied(ns))

  post(m, 2, 1, 300, 10)
  bags(m, { [2] = 1 })
  inbox(m, { back("Potion", 2, 1, "canceled") })
  bags(m, { [2] = 2 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 2, price = 100, qty = 2 } }
  m.fire("MERCHANT_UPDATE")
  m.money = m.money + 100
  bags(m, { [2] = 0 })
  rows, sum = summary(ns)
  eq({ rows[1].qty, rows[1].cost, rows[1].got, rows[1].lost }, { 5, 1000, 1295, 30 })
  eq({ sum.real, sum.expected, tied(ns) }, { 265, 500, 200 })
  eq(m.money - start, sum.real - tied(ns))
  eq(ns.Ledger.realTotal(ns.App.char().profit), sum.real)

  -- The two herbs are used up: neither profit nor loss, but still accounted for.
  bags(m, { [1] = 0 })
  local char = ns.App.char()
  eq(ns.Ledger.gone(char.profit, char.holdings, time()), 0, "not yet given up")
  m.advance(4 * DAY)
  local gone = ns.Ledger.gone(char.profit, char.holdings, time())
  eq({ gone, tied(ns) }, { 200, 0 })
  eq(m.money - start, ns.Ledger.realTotal(char.profit) - gone)
end)

test("a sale bought back from a vendor is taken out again", function()
  local ns, m = boot()
  buy(ns, m, 1, 10, 1000)
  ns.Events.fire("PLAN_STARTED", { kind = "vendorflip", itemID = 1, qty = 10, gain = 500, confidence = "listing", sum = {} }, 1)
  bags(m, { [1] = 10 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 1500, qty = 10 } }
  m.fire("MERCHANT_UPDATE")
  local _, sum = summary(ns)
  eq({ sum.real, sum.expected, tied(ns) }, { 500, 500, 0 })
  BuybackItem(1)
  local rows
  rows, sum = summary(ns)
  eq({ #rows, sum.real, sum.expected, tied(ns) }, { 0, 0, 0, 1000 })
  eq(ns.App.char().profit.plans[1].left, 10, "the plan is open again")
end)

test("goods bought back at another average cost still add up", function()
  local ns, m = boot()
  local start = m.money
  m.fire("MERCHANT_SHOW")
  local listed = {}
  for i, unit in ipairs({ 100, 200 }) do
    buy(ns, m, 1, 10, 10 * unit)
    bags(m, { [1] = 10 })
    listed[i] = { id = 1, price = 1500 + i, qty = 10 }
    m.buyback = listed
    m.fire("MERCHANT_UPDATE")
    m.money = m.money + 1500 + i
    bags(m, { [1] = 0 })
  end
  BuybackItem(2)
  m.money = m.money - 1502
  local _, sum = summary(ns)
  eq({ sum.real - tied(ns), sum.got }, { m.money - start, 1501 })
  local char = ns.App.char()
  eq(ns.Ledger.gone(char.profit, char.holdings, time()), 0)
end)

test("goods with no recorded cost are not counted as profit", function()
  local ns, m = boot()
  bags(m, { [1] = 5 })
  inbox(m, { soldMail("Herb", 5, 100) })
  local rows, sum = summary(ns)
  eq({ #rows, sum.real, sum.free, sum.freeGot }, { 0, 0, 5, 495 })
  buy(ns, m, 1, 5, 200)
  bags(m, { [1] = 5 })
  inbox(m, { soldMail("Herb", 10, 100) })
  rows, sum = summary(ns)
  eq({ rows[1].qty, rows[1].cost, sum.got, sum.freeGot }, { 5, 200, 498, 495 + 497 })
end)

test("a deposit the client does not tell is said to be unknown", function()
  local ns, m = boot()
  buy(ns, m, 1, 5, 500)
  bags(m, { [1] = 5 })
  post(m, 1, 5, 200, 0)
  bags(m, { [1] = 0 })
  inbox(m, { back("Herb", 1, 5) })
  local rows = summary(ns)
  eq({ rows[1].lost, rows[1].unknown }, { 0, 5 })
end)

test("several materials of one plan are one plan, and the next batch is another", function()
  local ns = boot()
  local log = ns.App.char().profit
  for part = 10, 12 do ns.Events.fire("PLAN_STARTED", PLAN, part) end
  ns.Events.fire("PLAN_STARTED", PLAN, "craft")
  eq({ #log.plans, log.plans[1].left, log.plans[1].each, log.plans[1].unit }, { 1, 5, 100, 400 })
  ns.Events.fire("PLAN_STARTED", PLAN, 10)
  eq(#log.plans, 2)
  ns.Events.fire("PLAN_STARTED", { test = true, itemID = 1, qty = 1, gain = 9, confidence = "listing", sum = {} }, 1)
  eq(#log.plans, 2, "a test promises nothing")
end)

test("mail teaches: returned goods and cheap sales are remembered, one mail once", function()
  local ns, m = boot(nil, 10)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey(true))
  buy(ns, m, 1, 10, 1000)
  ns.Events.fire("PLAN_STARTED", { kind = "flip", itemID = 1, qty = 10, gain = 500, confidence = "some",
    sum = { { copper = 2000 } } }, 1)
  bags(m, { [1] = 10 })
  local mail = back("Herb", 1, 3)
  mail.items[2] = { 1, 2 }
  inbox(m, { mail })
  inbox(m, { mail })
  eq({ #market.misses[1], market.misses[1][1].n }, { 1, 5 })
  eq(ns.App.pricing():lesson(1).share, 0.5)
  inbox(m, { soldMail("Herb", 2, 150) })
  eq({ market.cheap[1].unit, market.cheap[1].planned }, { 150, 200 })
  -- The neutral house learns from the same mail.
  m.mapID = 1434
  m.fire("AUCTION_HOUSE_SHOW")
  eq(ns.App.pricing():lesson(1).price, 150)
end)

test("saved data from before the log starts one now, and goods bought earlier keep their cost", function()
  local ns, m = boot()
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  ns.App.char().profit = nil
  local ns2, m2 = boot(ns.App.db)
  m2.advance(11)
  eq(ns2.App.char().profit.since <= time(), true)
  bags(m2, { [1] = 10 })
  inbox(m2, { soldMail("Herb", 10, 200) })
  local rows, sum = summary(ns2)
  eq({ rows[1].cost, sum.real, sum.planned }, { 1000, 995, 0 })
  local char = ns2.App.char()
  eq(ns2.Ledger.gone(char.profit, char.holdings, time()), 0)
end)

test("saved data stays bounded, and the total outlives the days", function()
  local ns = boot()
  local log = ns.App.char().profit
  local market = ns.DB.market(ns.App.db, ns.App.marketKey(true))
  local today, now = ns.App.day(), time()
  for ago = 0, 60 do
    ns.Ledger.sale(log, today - ago, 1, 1, 1, 10, 15, 15)
    ns.Ledger.miss(market, 1, 1, now - ago * DAY)
    ns.Ledger.post(log, 2, "k", 1, 5, 1, now - ago * DAY)
  end
  market.cheap = { [1] = { t = now - 31 * DAY, unit = 1, planned = 2 } }
  for _ = 1, 150 do ns.Ledger.plan(log, PLAN, 5, 1, now) end
  for _ = 1, 20 do ns.Ledger.vendored(log, today, 1, 1, 1, 1, 1) end
  eq({ #log.plans, #log.vendor }, { 100, 12 })
  log.plans[1].t = now - 61 * DAY
  ns.Ledger.lose(log, 1, 10, 5, 5, now - 61 * DAY)
  ns.Ledger.lose(log, 2, 10, 5, 5, now - 59 * DAY)
  local ns2 = boot(ns.App.db)
  local count = 0
  for _ in pairs(log.days) do count = count + 1 end
  eq({ count, #market.misses[1], #log.posts[2], next(market.cheap), #log.plans }, { 30, 31, 33, nil, 99 })
  eq({ log.lost[1], log.lost[2].each }, { nil, 2 })
  eq(ns2.Ledger.realTotal(log), 61 * 5)
end)

test("your goods are listed with advice, without bound copies", function()
  local ns, m = boot(nil, 10)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.latest[1] = { t = m.now, checked = m.now, qty = 100, tiers = { { 100, 100 } } }
  m.slots = { { itemID = 1, stackCount = 3, isBound = true }, { itemID = 1, stackCount = 2 } }
  m.bags[1] = 5
  eq(ns.App.goods()[1].qty, 2)
  buy(ns, m, 1, 5, 100)
  bags(m, { [1] = 10 })
  post(m, 1, 5, 120, 10)
  bags(m, { [1] = 5 })
  local item = ns.App.goods()[1]
  eq({ item.verdict, item.ask, item.listed }, { "lower", 120, 5 })
end)

test("a post that failed leaves nothing in the log, and the one after it is logged at its own price", function()
  local ns, m = boot(nil, 10)
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 2, 4, 111)
  m.advance(11)
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 2, 6, 222)
  m.bags[1] = 4
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
  local char = ns.App.char()
  local posts = char.profit.posts[1]
  eq({ #posts, posts[1].n, posts[1].price, posts[1].deposit }, { 1, 6, 222, 10 })
  eq(char.holdings[ns.App.marketKey()][1].listed, 6)
  m.advance(11)
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 2)
  eq(#char.profit.posts[1], 1)
end)

test("of two posts the one whose goods left is logged", function()
  local ns, m = boot(nil, 10)
  buy(ns, m, 1, 10, 1000)
  buy(ns, m, 2, 5, 1000)
  bags(m, { [1] = 10, [2] = 5 })
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 2, 4, 111)
  C_AuctionHouse.PostCommodity({ itemID = 2 }, 2, 5, 333)
  m.bags[2] = 0
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
  local posts = ns.App.char().profit.posts
  eq({ posts[1], #posts[2], posts[2][1].price }, { nil, 1, 333 })
end)

test("a sale of goods that had gone missing keeps their cost in the log", function()
  local ns, m = boot()
  ns.App.char().holdings[ns.App.marketKey()] = {}
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  bags(m, { [1] = 4 })
  -- Six are set aside, yet the auction house listed all ten.
  ns.Holdings.seen(ns.App.char().holdings[ns.App.marketKey()], 1, 10, time())
  local paid, cost = ns.Holdings.sale(ns.App.char().holdings, ns.App.char().holdings[ns.App.marketKey()], 1, 10, 2000, time())
  eq({ paid, cost }, { 10, 1000 })
end)

test("a vendor sale proves the price, dates it and enters the log at once", function()
  local ns, m = boot()
  m.itemInfo[1] = { name = "Herb", vendor = 150 }
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 1500, qty = 10 } }
  m.fire("MERCHANT_UPDATE")
  local _, sum = summary(ns)
  eq({ sum.real, ns.App.pricing():vendorProven(1) }, { 500, true })
  m.advance(8 * DAY)
  eq(ns.App.pricing():vendorProven(1), false)
end)

test("returned auctions still teach when the inbox was read empty first", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey(true))
  buy(ns, m, 1, 5, 500)
  bags(m, { [1] = 5 })
  inbox(m, {})
  local mail = back("Herb", 1, 5)
  inbox(m, { mail })
  inbox(m, {})
  inbox(m, { mail })
  eq({ #market.misses[1], market.misses[1][1].n }, { 1, 5 })
end)

test("only expired auctions teach, and a cancelled one is not called unsold", function()
  local ns, m = boot(nil, 10)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey(true))
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  inbox(m, { back("Herb", 1, 5, "canceled") })
  eq(market.misses, nil)
  inbox(m, { back("Herb", 1, 5) })
  eq(market.misses[1][1].n, 5)
end)

test("a post is recorded also when asking for its deposit fails", function()
  local ns, m = boot()
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  C_AuctionHouse.CalculateCommodityDeposit = function() error("bad item") end
  post(m, 1, 10, 200, 0)
  eq({ ns.App.char().holdings[ns.App.marketKey()][1].listed, ns.App.char().profit.posts[1][1].deposit }, { 10, nil })
end)

test("lost deposits stay with the goods until none are left", function()
  local ns, m = boot(nil, 10)
  local log = ns.App.char().profit
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 10 })
  post(m, 1, 5, 200, 10)
  bags(m, { [1] = 5 })
  inbox(m, { back("Herb", 1, 5) })
  bags(m, { [1] = 10 })
  eq({ ns.Ledger.lost(log, 1).each, ns.Ledger.lost(log, 1).lowered }, { 5, 0 })
  -- One the addon never saw is counted at the deposit the game names.
  ns.App.char().holdings[ns.App.marketKey()][1].listed = 5
  bags(m, { [1] = 5 })
  inbox(m, { back("Herb", 1, 5, "canceled") })
  bags(m, { [1] = 10 })
  eq({ ns.Ledger.lost(log, 1).each, ns.Ledger.lost(log, 1).lowered, ns.Ledger.lost(log, 1).again }, { 10, 1, 5 })
  post(m, 1, 10, 200, 10)
  bags(m, { [1] = 0 })
  inbox(m, { soldMail("Herb", 9, 200) })
  eq(ns.Ledger.lost(log, 1).each, 10)
  inbox(m, { soldMail("Herb", 1, 200) })
  eq(ns.Ledger.lost(log, 1).each, 0)
end)

-- 30 days with rivals `cut` cheaper every `every` days. The goods sell, `rate` a day, only while nobody asks less.
-- With `follow` the player does what the Sell tab says each day; without, lists all at the first price, and
-- again at that price when they come back. Answers deposits lost, what was made if the rest went at the last price, and the largest deposit.
local function month(follow, qty, cut, every, unit, deposit, rate)
  local ns, m = boot(nil, deposit)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local low, up, serial, spare = 20000, {}, 0, qty
  local lost, made, most = 0, 0, 0
  buy(ns, m, 1, qty, qty * unit)
  bags(m, { [1] = qty })
  local function advice()
    m.advance(1)
    for _, item in ipairs(ns.App.goods()) do if item.itemID == 1 then return item end end
    return {}
  end
  local function list(n, price)
    post(m, 1, n, price, deposit)
    spare = spare - n
    bags(m, { [1] = spare })
    up[#up + 1], most = { n = n, price = price, day = m.now }, math.max(most, n * deposit)
  end
  local function back_(kind, n)
    serial = serial + 1
    local mail = back("Herb", 1, n, kind)
    mail.daysLeft = 29.9 - serial / 1000
    inbox(m, { mail })
    spare, lost = spare + n, lost + n * deposit
    bags(m, { [1] = spare })
  end
  for day = 1, 30 do
    market.latest[1] = { t = time(), checked = time(), qty = 50, tiers = { { low, 50 } } }
    ns.History.record(market.history, 1, ns.App.day(), low, 50)
    local wanted = rate
    for i = #up, 1, -1 do
      local n = up[i].price <= low and math.min(wanted, up[i].n) or 0
      if n > 0 then
        wanted = 0
        local mail = soldMail("Herb", n, up[i].price)
        mail.daysLeft, serial = 28.9 - serial / 1000, serial + 1
        inbox(m, { mail })
        made, up[i].n = made + n * up[i].price * 0.95, up[i].n - n
      end
      if up[i].n > 0 and m.now - up[i].day >= 2 * DAY then back_("expired", up[i].n) up[i].n = 0 end
      if up[i].n == 0 then table.remove(up, i) end
    end
    local item = advice()
    if follow then
      if item.verdict == "lower" then
        local count, price = item.count, item.price
        for i = #up, 1, -1 do back_("canceled", up[i].n) up[i] = nil end
        item = advice()
        eq({ item.verdict, item.price, item.count >= count }, { "list", price, true }, "the next advice agrees: " .. item.headline)
      end
      if item.verdict == "list" then list(item.count, item.price) end
    elseif spare > 0 then
      list(spare, 20000)
    end
    m.now = m.now + DAY
    if day % every == 0 then low = math.floor(low * (1 - cut)) end
  end
  local left = spare
  for _, auction in ipairs(up) do left = left + auction.n end
  return lost, made - lost + left * low * 0.95, most
end

test("a month of following the Sell tab costs at most two deposits more than waiting", function()
  local relisted = false
  for _, cut in ipairs({ 0.01, 0.05, 0.1, 0.2 }) do
    for _, unit in ipairs({ 10, 5000, 15000 }) do
      for _, deposit in ipairs({ 10, 300, 1800 }) do
        for run = 0, 7 do
          local every, rate, qty = run % 4 + 1, run > 3 and 2 or 0, run % 2 == 0 and 10 or 1
          local lost, made, most = month(true, qty, cut, every, unit, deposit, rate)
          local lostWaiting, madeWaiting, whole = month(false, qty, cut, every, unit, deposit, rate)
          local label = table.concat({ qty, cut, every, unit, deposit, rate, lost, lostWaiting, made, madeWaiting }, " ")
          assert(lost <= lostWaiting + 2 * math.max(most, whole), "deposits: " .. label)
          assert(made >= madeWaiting - 2 * math.max(most, whole), "gold: " .. label)
          relisted = relisted or lost > 0
          if os.getenv("SHOW") then print(label) end
        end
      end
    end
  end
  eq(relisted, true)
end)

test("units bought on top lost nothing yet", function()
  local ns, m = boot(nil, 10)
  local log = ns.App.char().profit
  buy(ns, m, 1, 5, 500)
  bags(m, { [1] = 5 })
  for i, kind in ipairs({ "expired", "expired", "canceled" }) do
    post(m, 1, 5, 200, 10)
    bags(m, { [1] = 0 })
    m.advance(DAY)
    local mail = back("Herb", 1, 5, kind)
    mail.daysLeft = 29.9 - i / 1000
    inbox(m, { mail })
    bags(m, { [1] = 5 })
  end
  local lost = ns.Ledger.lost(log, 1)
  eq({ lost.each, lost.lowered }, { 30, 1 })
  buy(ns, m, 1, 10, 1000)
  bags(m, { [1] = 15 })
  eq({ lost.each, lost.lowered }, { 10, 0 })
end)

test("goods bought back cost what they did, not the average of all earlier sales", function()
  local ns, m = boot()
  buy(ns, m, 1, 100, 10000)
  bags(m, { [1] = 100 })
  post(m, 1, 100, 9000, 0)
  bags(m, { [1] = 0 })
  inbox(m, { soldMail("Herb", 100, 9000) })
  buy(ns, m, 1, 20, 160000)
  bags(m, { [1] = 20 })
  eq(tied(ns), 160000)
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 10000, qty = 20 } }
  m.fire("MERCHANT_UPDATE")
  bags(m, { [1] = 0 })
  eq(tied(ns), 0)
  BuybackItem(1)
  bags(m, { [1] = 20 })
  eq(tied(ns), 160000)
end)

test("goods that cost nothing still cost nothing after a buyback", function()
  local ns, m = boot()
  buy(ns, m, 1, 5, 500)
  bags(m, { [1] = 5 })
  post(m, 1, 5, 200, 0)
  bags(m, { [1] = 0 })
  inbox(m, { soldMail("Herb", 5, 200) })
  bags(m, { [1] = 5 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 50, qty = 5 } }
  m.fire("MERCHANT_UPDATE")
  bags(m, { [1] = 0 })
  BuybackItem(1)
  bags(m, { [1] = 5 })
  eq({ tied(ns), ns.Ledger.realTotal(ns.App.char().profit) }, { 0, 495 })
end)

test("a buyback matches the sale of as many units, and the dearest of several", function()
  local function after(dear, cheap, back_)
    local ns, m = boot()
    m.fire("MERCHANT_SHOW")
    local listed = {}
    for i, lot in ipairs({ { dear, 40000 }, { cheap, 2000 } }) do
      buy(ns, m, 1, lot[1], lot[2])
      bags(m, { [1] = lot[1] })
      listed[i] = { id = 1, price = 10 * lot[1], qty = lot[1] }
      m.buyback = listed
      m.fire("MERCHANT_UPDATE")
      bags(m, { [1] = 0 })
    end
    BuybackItem(back_)
    return tied(ns)
  end
  eq({ after(5, 20, 1), after(5, 20, 2) }, { 40000, 2000 })
  eq(after(20, 20, 1), 40000, "the game does not say which, so the dearer one")
end)

test("crafted units and units from a merchant lost nothing yet either", function()
  local ns, m = boot()
  local log = ns.App.char().profit
  ns.Ledger.lose(log, 2, 60, 2, 2, time())
  ns.Ledger.lose(log, 1, 60, 2, 2, time())
  bags(m, { [1] = 2, [2] = 2 })
  m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", 5)
  eq({ ns.Ledger.lost(log, 2).each, ns.Ledger.lost(log, 2).lowered }, { 20, 0 })
  m.goods = { { itemID = 1, price = 50, stackCount = 1, numAvailable = -1 } }
  BuyMerchantItem(1, 4)
  m.money = m.money - 200
  m.fire("PLAYER_MONEY")
  eq({ ns.Ledger.lost(log, 1).each, ns.Ledger.lost(log, 1).lowered }, { 10, 0 })
end)
