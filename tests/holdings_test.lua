local mock = dofile("tests/wowmock.lua")
local HALF = "Half your gold is in unsold goods. Sell some before buying more."
local G = 10000

-- Lets the delayed shrinking of paid records run.
local function bags(m, counts)
  for id, n in pairs(counts or {}) do m.bags[id] = n end
  m.fire("BAG_UPDATE_DELAYED")
  for _, timer in ipairs(m.timers) do
    if timer[1] < 5 then timer[2]() end
  end
  m.timers = {}
end

local function boot(money, saved)
  local ns, m = mock.boot({ saved = saved })
  ns.VendorGoods = {}
  m.money = money or 100 * G
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local function put(id, tiers, usual)
    ns.App.db.items[id] = { name = "Thing " .. id, stack = 20, commodity = true }
    local qty = 0
    for _, tier in ipairs(tiers) do qty = qty + tier[2] end
    market.latest[id] = { t = m.now, qty = qty, tiers = tiers }
    for ago = 0, 6 do ns.History.record(market.history, id, ns.App.day() - ago, usual or tiers[1][1], qty) end
  end
  return ns, m, put, market
end

local function held(ns, id)
  local records = ns.App.char().holdings[ns.App.marketKey()]
  local r = records and records[id]
  return r and { r.qty, r.unit, r.listed or 0, r.mail or 0 }
end

local function craftNow(m, id, times)
  for _ = 1, times or 1 do m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id) end
end

local function post(m, id, qty, commodity)
  C_AuctionHouse[commodity == false and "PostItem" or "PostCommodity"]({ itemID = id }, 1, qty, 100)
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
end

local function inbox(m, mails)
  m.inbox = mails
  m.fire("MAIL_INBOX_UPDATE")
end

-- An empty inbox is believed only once it has stayed empty.
local function emptied(m)
  inbox(m, {})
  local timers = m.timers
  m.timers = {}
  for _, timer in ipairs(timers) do timer[2]() end
end

local function returned(subject, id, count)
  return { subject = subject, daysLeft = 29.9, items = { { id, count } } }
end

test("goods are followed from buying through crafting, selling, expiry, relisting, cancelling and reload", function()
  local ns, m = boot()
  ns.App.db.items[1] = { name = "Herb", stack = 20, commodity = true }
  ns.App.db.items[2] = { name = "Potion", stack = 20, commodity = true }
  ns.App.char().recipes[5] = { id = 5, itemID = 2, min = 1, reagents = { { 1, 2 } } }
  ns.Events.fire("BUY_DONE", 1, 10, 1000)
  eq(held(ns, 1), { 10, 100, 0, 10 })
  -- Four farmed ones join the ten bought: they are used first and cost nothing.
  bags(m, { [1] = 14 })
  eq(held(ns, 1), { 10, 100, 0, 0 })
  for left = 12, 8, -2 do
    craftNow(m, 5)
    bags(m, { [1] = left, [2] = (14 - left) / 2 })
  end
  eq({ held(ns, 1)[1], held(ns, 2) }, { 8, { 1, 200, 0, 0 } })

  post(m, 1, 6)
  bags(m, { [1] = 2 })
  eq(held(ns, 1), { 8, 100, 6, 0 })
  inbox(m, { { name = "Herb", bid = 1000, count = 4, daysLeft = 29.9 } })
  local r = ns.App.char().holdings[ns.App.marketKey()][1]
  eq({ r.qty, r.listed, r.sold, r.soldCost, r.proceeds }, { 4, 2, 4, 400, 995 })

  inbox(m, { returned("Auction expired: Herb", 1, 2) })
  eq({ held(ns, 1), r.expired }, { { 4, 100, 0, 2 }, 2 })
  eq(ns.App.pricing():owned(1), 4, "2 in the bags, 2 in the mail")
  inbox(m, { returned("Auction expired: Herb", 1, 2) })
  eq(r.expired, 2, "the same mail counts once")
  bags(m, { [1] = 4 })
  eq(held(ns, 1), { 4, 100, 0, 0 })

  post(m, 1, 4)
  bags(m, { [1] = 0 })
  eq(held(ns, 1), { 4, 100, 4, 0 })
  inbox(m, { returned("Auction canceled: Herb", 1, 4) })
  eq({ held(ns, 1), r.cancelled, r.spent }, { { 4, 100, 0, 4 }, 4, 1000 })

  local ns2, m2 = boot(nil, ns.App.db)
  eq(held(ns2, 1), { 4, 100, 0, 4 })
  eq(held(ns2, 2), { 1, 200, 0, 0 })
  -- Used up, vendored or lost: the record follows the count down, never below zero.
  m2.advance(11)
  bags(m2, { [1] = 4, [2] = 1 })
  bags(m2, { [1] = 1 })
  eq({ held(ns2, 1)[1], held(ns2, 2)[1] }, { 1, 1 })
  bags(m2, { [1] = 0, [2] = 0 })
  eq({ held(ns2, 1)[1], held(ns2, 2)[1] }, { 0, 0 })
  m2.advance(4 * 86400)
  bags(m2, { [1] = 9 })
  eq(held(ns2, 1)[1], 0, "no cost is invented")
end)

test("casts that outrun the bag counts still carry the cost over", function()
  local ns, m = boot()
  ns.App.char().recipes[5] = { id = 5, itemID = 2, min = 1, reagents = { { 1, 1 } } }
  ns.Events.fire("BUY_DONE", 1, 3, 300)
  bags(m, { [1] = 3 })
  craftNow(m, 5, 3)
  bags(m, { [1] = 0, [2] = 3 })
  eq({ held(ns, 1)[1], held(ns, 2) }, { 0, { 3, 100, 0, 0 } })
end)

test("a vendor sale records what it fetched", function()
  local ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 10, 1000)
  bags(m, { [1] = 10 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 1500, qty = 10 } }
  m.fire("MERCHANT_UPDATE")
  local r = ns.App.char().holdings[ns.App.marketKey()][1]
  eq({ r.qty, r.sold, r.soldCost, r.proceeds }, { 0, 10, 1000, 1500 })
end)

test("goods just listed count at once, also ones the auction house only reports", function()
  local ns, m, put = boot()
  put(1, { { 100, 500 } })
  local wanted = ns.App.pricing():wanted(1)
  post(m, 1, 5)
  eq({ ns.App.pricing():held(1), ns.App.pricing():wanted(1) }, { 5, wanted - 5 })
  post(m, 2, 1, false)
  eq(ns.App.pricing():held(2), 1)
  m.auctions = { { status = 0, quantity = 8, itemKey = { itemID = 1 } }, { status = 1, quantity = 3,
    itemKey = { itemID = 1 } } }
  m.fire("OWNED_AUCTIONS_UPDATED")
  eq(ns.App.pricing():held(1), 8)
  m.auctions = {}
  m.fire("OWNED_AUCTIONS_UPDATED")
  eq(ns.App.pricing():held(1), 8, "gone from the list but not yet read in the mail")
end)

test("saved paid records and mailed goods survive", function()
  local ns, m = boot()
  local char = ns.App.char()
  char.holdings = nil
  char.paid = { [ns.App.marketKey()] = { [1] = { qty = 20, unit = 500 } } }
  char.bought = { [1] = { qty = 20, had = 0, t = m.now } }
  eq(ns.App.pricing():owned(1), 20)
  eq({ held(ns, 1), ns.App.char().paid, ns.App.char().bought }, { { 20, 500, 0, 20 } })
end)

-- Item 100 is crafted from two vendor materials; `spent` is what eight rounds of following the plan cost.
test("vendor materials count as paid, so replanning does not get another 10%", function()
  local ns, m, put = boot()
  put(100, { { 5 * G, 3000 } })
  ns.VendorGoods = { [300] = G / 2 }
  local recipe = { id = 1, itemID = 100, min = 1, reagents = { { 300, 2 } } }
  ns.App.char().recipes[1] = recipe
  for _ = 1, 8 do
    m.advance(1)
    local plan = ns.App.plays("town", 600).ranked[1]
    if not plan or plan.cash == 0 then break end
    local more = math.max(0, plan.qty * 2 - (m.bags[300] or 0))
    m.money = m.money - more * G / 2
    bags(m, { [300] = (m.bags[300] or 0) + more })
  end
  eq(m.money, 90 * G)
end)

test("a merchant purchase is recorded once the gold is gone", function()
  local ns, m = boot()
  m.goods = { { itemID = 7, price = 300, stackCount = 1, numAvailable = 2 } }
  BuyMerchantItem(1, 2)
  eq(held(ns, 7), nil)
  m.money = m.money - 600
  m.fire("PLAYER_MONEY")
  eq(held(ns, 7), { 2, 300, 0, 0 })
  BuyMerchantItem(1, 1)
  m.advance(11)
  m.fire("PLAYER_MONEY")
  m.money = m.money - 300
  m.fire("PLAYER_MONEY")
  eq(held(ns, 7)[1], 2, "one that never cost anything is forgotten")
end)

test("a purchase in the game's own window is recorded, and Coinwise's own only once", function()
  local ns, m, put = boot()
  put(1, { { 100, 500 } })
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  C_AuctionHouse.ConfirmCommoditiesPurchase(1, 10)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(held(ns, 1), { 10, 100, 0, 10 })
  -- Without a quote the units cost today's price.
  C_AuctionHouse.ConfirmCommoditiesPurchase(1, 5)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(held(ns, 1), { 15, 100, 0, 15 })
  m.fire("AUCTION_HOUSE_SHOW")
  ns.Buyer.start(1, 5, 200)
  m.fire("COMMODITY_PRICE_UPDATED", 100, 500)
  ns.Buyer.confirm(500)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(held(ns, 1)[1], 20)
end)

test("a chain uses the parts you hold and stays within the limit over rounds", function()
  local ns, m, put = boot()
  put(100, { { 5 * G, 3000 } })
  put(200, { { G, 5000 } })
  put(300, { { 2 * G, 5000 } })
  ns.App.char().recipes = { { id = 1, itemID = 100, min = 1, reagents = { { 300, 1 } } },
    { id = 2, itemID = 300, min = 1, reagents = { { 200, 1 } } } }
  for _ = 1, 8 do
    m.advance(1)
    local found
    for _, find in ipairs(ns.App.discoveries()) do
      if find.kind == "chain" then found = find end
    end
    if not found then break end
    local n = tonumber(found.unit:match("%d+")) - (m.bags[300] or 0)
    if n <= 0 then break end
    m.money = m.money - n * G
    ns.Events.fire("BUY_DONE", 200, n, n * G)
    bags(m, { [200] = n })
    for left = n - 1, 0, -1 do
      craftNow(m, 2)
      bags(m, { [200] = left, [300] = (m.bags[300] or 0) + 1 })
    end
  end
  eq(m.money, 90 * G)
  eq(held(ns, 300), { 10, G, 0, 0 })
end)

test("buying one reagent neither shrinks nor removes the plan when you hold product and farmed reagents", function()
  local ns, m, put = boot()
  put(100, { { 5 * G, 3000 } })
  put(200, { { G, 5000 } })
  put(300, { { 10, 5000 } })
  ns.App.char().recipes[1] = { id = 1, itemID = 100, min = 1, reagents = { { 200, 1 }, { 300, 1 } } }
  bags(m, { [100] = 5, [200] = 10 })
  local before = ns.App.plays("town", 600).ranked[1]
  for _, buy in ipairs(before.buys) do
    if buy.itemID == 200 then
      m.money = m.money - buy.cost
      ns.Events.fire("BUY_DONE", 200, buy.qty, buy.cost)
      bags(m, { [200] = 10 + buy.qty })
    end
  end
  m.advance(1)
  eq(ns.App.plays("town", 600).ranked[1].qty, before.qty)
end)

test("expired auctions not yet read in the mail stay held, so the item is not bought again", function()
  local ns, m, put, market = boot()
  put(1, { { G, 10 }, { 20 * G, 3000 } }, 20 * G)
  local flip = ns.App.plays("town", 60).ranked[1]
  m.money = m.money - flip.cash
  ns.Events.fire("BUY_DONE", 1, flip.qty, flip.cash)
  bags(m, { [1] = flip.qty })
  post(m, 1, flip.qty)
  bags(m, { [1] = 0 })
  market.latest[1] = { t = m.now, qty = 3010, tiers = { { G, 10 }, { 20 * G, 3000 } } }
  ns.Events.fire("DATA_CHANGED")
  m.advance(1)
  eq({ ns.App.pricing():held(1), #ns.App.plays("town", 60).ranked }, { flip.qty, 0 })
end)

test("both markets count towards one limit", function()
  local ns, m, put, market = boot()
  put(1, { { G, 100 } })
  local home = ns.App.marketKey()
  m.mapID = 1434
  m.fire("AUCTION_HOUSE_SHOW")
  ns.App.db.markets[ns.App.marketKey()] = market
  ns.Events.fire("BUY_DONE", 1, 10, 10 * G)
  bags(m, { [1] = 10 })
  post(m, 1, 4)
  bags(m, { [1] = 6 })
  m.fire("AUCTION_HOUSE_CLOSED")
  m.mapID = 1411
  m.advance(1)
  local P = ns.App.pricing()
  eq({ ns.App.marketKey() == home, P:held(1), P.invested, P.paid[1].unit }, { true, 10, 10 * G, G })
  -- Listed at home what the other market sold: the cost stays.
  post(m, 1, 6)
  bags(m, { [1] = 0 })
  eq(ns.App.pricing().invested, 10 * G)
end)

-- A flip of `id` costing 10g, on an item your own sales vouch for.
local function flipping(m, put, market, id)
  put(id, { { G, 10 }, { 20 * G, 3000 } }, 20 * G)
  market.sales[id] = { { t = m.now, count = 400, gross = 0 } }
end

test("at most half your gold goes into unsold goods, over all items, and a begun plan stays", function()
  local ns, m, put, market = boot(20 * G)
  ns.VendorGoods = {}
  for id = 1, 3 do flipping(m, put, market, id) end
  local function flip(id) return ns.Deals.flip(ns.App.pricing(), id) end
  eq(flip(1).cash, 10 * G)
  -- Half of 20g is 10g: buying part of the plan leaves the rest of it whole.
  m.money = 16 * G
  ns.Events.fire("BUY_DONE", 1, 4, 4 * G)
  bags(m, { [1] = 4 })
  eq(ns.App.pricing():room(), 6 * G)
  local P = ns.App.pricing()
  eq(P:fits(1, 6, 6 * G, 0, true), true)
  local none, why = flip(2)
  eq({ none, why }, { nil, "Limited so that at most half your gold is in unsold goods." })
  m.money = 10 * G
  ns.Events.fire("BUY_DONE", 1, 6, 6 * G)
  bags(m, { [1] = 10 })
  none, why = flip(2)
  eq({ ns.App.pricing():full(), none, why }, { true, nil, HALF })
  -- A plan that costs nothing and a proven vendor sale are not held back.
  eq(ns.App.pricing():fits(2, 1, 0, 0, true), true)
  put(4, { { 100, 50 } })
  ns.App.db.items[4].vendor, ns.App.db.vendorSeen[4] = 200, 200
  ns.App.db.vendorSold[4] = { t = time(), claim = 200 }
  eq(ns.Deals.vendorFlip(ns.App.pricing(), 4).qty, 50)
end)

test("units without a paid record are taken to cost what you paid last", function()
  local ns, m, put = boot()
  put(1, { { G, 100 } })
  ns.Events.fire("BUY_DONE", 1, 1, 9 * G)
  bags(m, { [1] = 1 })
  bags(m, { [1] = 0 })
  bags(m, { [1] = 1 })
  -- One held at 9g and one more for 1g make 10g, over 10% of 101g with the 9g in it.
  eq(ns.App.pricing():fits(1, 1, 2 * G, 0), false)
end)

local function rec(ns, id)
  return ns.App.char().holdings[ns.App.marketKey()][id]
end

local function invested(ns)
  return ns.App.pricing().invested
end

local DAYS = 86400

test("a quote must stay near the plan, keep its return and pass the limits at its real total", function()
  local ns = boot()
  local P = ns.Pricing.new({ market = { latest = {}, history = {}, sales = {} }, items = {}, day = 1, now = 1,
    money = 1000 })
  local buy = { cost = 100 }
  local function refused(play, total, pricing)
    return ns.Deals.quoted(pricing or P, play, buy, total) ~= nil
  end
  local play = { itemID = 1, cash = 100, cost = 100, gain = 50 }
  eq({ refused(play, 105), refused(play, 106) }, { false, true })
  eq(refused({ itemID = 1, cash = 100, cost = 100, gain = 13 }, 104), true, "return under 10%")
  eq(refused({ itemID = 1, cash = 998, cost = 998, gain = 500 }, 104), true, "gold")
  local risk = { itemID = 1, cash = 100, cost = 100, gain = 50, risk = { units = 1, cash = 100, sunk = 0 } }
  eq({ refused(risk, 100), refused(risk, 101) }, { false, true }, "10% of gold")
end)

test("the buyer refuses what its check refuses", function()
  local ns, m, put = boot()
  put(1, { { 100, 50 } })
  m.fire("AUCTION_HOUSE_SHOW")
  ns.Buyer.start(1, 5, 1000, function(total) return total > 500 and "Too dear." or nil end)
  m.fire("COMMODITY_PRICE_UPDATED", 110, 550)
  eq({ m.messages.BUY_QUOTE[1], m.count("CancelCommoditiesPurchase") }, { { 1, 550, false, "Too dear." }, 1 })
  eq(ns.Buyer.confirm(550), false)
end)

test("crafting does not pass for collected mail, whichever is heard first", function()
  for _, bagsFirst in ipairs({ false, true }) do
    local ns, m = boot()
    ns.App.char().recipes[5] = { id = 5, itemID = 2, min = 1, reagents = { { 1, 1 } } }
    ns.Events.fire("BUY_DONE", 2, 2, 200)
    ns.Events.fire("BUY_DONE", 1, 3, 300)
    bags(m, { [1] = 3 })
    for i = 1, 3 do
      if bagsFirst then bags(m, { [1] = 3 - i, [2] = i }) end
      craftNow(m, 5)
      bags(m, { [1] = 3 - i, [2] = i })
    end
    eq({ rec(ns, 2).qty, rec(ns, 2).mail, invested(ns) }, { 5, 2, 500 }, tostring(bagsFirst))
  end
end)

test("a merchant purchase does not pass for collected mail", function()
  local ns, m = boot()
  m.goods = { { itemID = 7, price = 300, stackCount = 1 } }
  ns.Events.fire("BUY_DONE", 7, 2, 200)
  BuyMerchantItem(1, 1)
  bags(m, { [7] = 1 })
  m.money = m.money - 300
  m.fire("PLAYER_MONEY")
  eq({ rec(ns, 7).qty, rec(ns, 7).mail }, { 3, 2 })
end)

test("a plan needing a reagent sold one auction at a time is not offered", function()
  local ns, _, put = boot()
  put(100, { { 5 * G, 3000 } })
  put(200, { { G, 5000 } })
  local recipe = { id = 1, itemID = 100, min = 1, reagents = { { 200, 1 } } }
  eq(ns.Deals.craft(ns.App.pricing(), recipe) ~= nil, true)
  ns.App.db.items[200].commodity = false
  eq(ns.Deals.craft(ns.App.pricing(), recipe), nil)
end)

-- A purchase confirmed for 1000, then the window closed before the answer.
local function lost(saved)
  local ns, m, put = boot(nil, saved)
  put(1, { { 100, 500 } })
  m.fire("AUCTION_HOUSE_SHOW")
  ns.Buyer.start(1, 10, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  ns.Buyer.confirm(1000)
  m.fire("AUCTION_HOUSE_CLOSED")
  return ns, m
end

test("a purchase with no answer counts as bought until it is known to have failed", function()
  local ns, m = lost()
  eq(invested(ns), 1000)
  m.money = m.money - 1000
  m.fire("PLAYER_MONEY")
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  m.advance(61)
  emptied(m)
  eq({ invested(ns), rec(ns, 1).qty }, { 1000, 10 })

  ns, m = lost()
  emptied(m)
  eq(invested(ns), 1000, "too soon to tell")
  m.advance(61)
  emptied(m)
  eq({ invested(ns), rec(ns, 1).mail }, { 0, 0 })

  ns, m = lost()
  m.advance(61)
  inbox(m, { { daysLeft = 29.9, items = { { 1, 10 } } } })
  eq(invested(ns), 1000, "waiting in the mail")

  ns, m = lost()
  local money = m.money - 1000
  local ns2, m2 = mock.boot({ saved = ns.App.db })
  m2.money = money
  m2.fire("PLAYER_MONEY")
  m2.advance(61)
  emptied(m2)
  eq(invested(ns2), 1000, "a reload keeps it")
end)

test("a purchase reported failed is taken back", function()
  local ns, m, put = boot()
  put(1, { { 100, 500 } })
  m.fire("AUCTION_HOUSE_SHOW")
  ns.Buyer.start(1, 10, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  ns.Buyer.confirm(1000)
  m.fire("COMMODITY_PURCHASE_FAILED")
  C_AuctionHouse.ConfirmCommoditiesPurchase(1, 5)
  m.fire("COMMODITY_PURCHASE_FAILED")
  eq({ invested(ns), rec(ns, 1).qty, rec(ns, 1).mail }, { 0, 0, 0 })
end)

test("all sixteen attachments of a returned auction are read", function()
  local ns, m = boot()
  post(m, 1, 320)
  local items = {}
  for i = 1, 16 do items[i] = { 1, 20 } end
  inbox(m, { { subject = "Auction expired: Herb", daysLeft = 29.9, items = items } })
  eq({ rec(ns, 1).listed, rec(ns, 1).mail }, { 0, 320 })
end)

test("a later returned mail is not taken for an earlier one", function()
  local ns, m = boot()
  local function expired(count) return { returned("Auction expired: Herb", 1, count) } end
  post(m, 1, 10)
  inbox(m, expired(10))
  m.advance(DAYS)
  post(m, 1, 10)
  inbox(m, expired(10))
  eq(rec(ns, 1).expired, 20, "the same daysLeft a day later")
  -- Collected, and another like it within three minutes.
  emptied(m)
  post(m, 1, 10)
  m.advance(60)
  inbox(m, { { subject = "Auction expired: Herb", daysLeft = 29.9 + 30 / DAYS, items = { { 1, 10 } } } })
  eq(rec(ns, 1).expired, 30)
  -- Taking part of one leaves the same mail.
  inbox(m, { { subject = "Auction expired: Herb", daysLeft = 29.9 + 20 / DAYS, items = { { 1, 4 } } } })
  eq(rec(ns, 1).expired, 30)
end)

test("a listing ages from its own day, however busy the item stays", function()
  local ns, m = boot()
  post(m, 1, 5)
  m.advance(20 * DAYS)
  post(m, 1, 2)
  m.advance(13 * DAYS)
  m.fire("BAG_UPDATE_DELAYED")
  eq(rec(ns, 1).listed, 2)
end)

test("units that vanish unexplained still count for three days, and take their cost back if seen", function()
  local ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 10, 1000)
  bags(m, { [1] = 10 })
  bags(m, { [1] = 4 })
  eq({ rec(ns, 1).qty, invested(ns), ns.App.pricing():held(1) }, { 4, 1000, 10 })
  bags(m, { [1] = 10 })
  eq({ rec(ns, 1).qty, invested(ns) }, { 10, 1000 })
  m.advance(11)
  bags(m, { [1] = 0 })
  m.advance(3 * DAYS + 1)
  eq({ invested(ns), ns.App.pricing():held(1) }, { 0, 0 })
end)

test("a craft that was never announced still carries its cost to the product", function()
  local ns, m = boot()
  ns.App.char().recipes[5] = { id = 5, itemID = 2, min = 1, reagents = { { 1, 2 } } }
  ns.Events.fire("BUY_DONE", 1, 10, 1000)
  bags(m, { [1] = 10 })
  bags(m, { [1] = 4 })
  bags(m, { [2] = 3 })
  eq({ rec(ns, 2).qty, invested(ns) }, { 3, 1000 })
  m.advance(4 * DAYS)
  eq(invested(ns), 1000)
end)

test("an unannounced post counts, and hearing of it twice in either order counts once", function()
  for _, order in ipairs({ { "owned", "created" }, { "created", "owned" }, {} }) do
    local ns, m = boot()
    ns.Events.fire("BUY_DONE", 1, 10, 1000)
    bags(m, { [1] = 10 })
    m.auctions = { { status = 0, quantity = 6, itemKey = { itemID = 1 } } }
    C_AuctionHouse.PostCommodity({ itemID = 1 }, 1, 6, 100)
    for _, heard in ipairs(order) do
      m.fire(heard == "owned" and "OWNED_AUCTIONS_UPDATED" or "AUCTION_HOUSE_AUCTION_CREATED", 1)
    end
    bags(m, { [1] = 4 })
    m.advance(4 * DAYS)
    eq({ rec(ns, 1).listed, rec(ns, 1).qty, invested(ns) }, { 6, 10, 1000 }, table.concat(order, " "))
  end
end)

test("missing mail subjects and a secret unit are survived", function()
  local ns, m = boot()
  ns.App.db.items[1] = { name = "Herb" }
  AUCTION_EXPIRED_MAIL_SUBJECT, AUCTION_REMOVED_MAIL_SUBJECT = nil, nil
  inbox(m, { { subject = "Anything", daysLeft = 29, items = { { 1, 1 } } },
    { name = "Herb", bid = 500, count = 5, daysLeft = 29 } })
  eq(rec(ns, 1).sold, 5)
  m.fire("UNIT_SPELLCAST_SUCCEEDED", { secret = true }, "g", 5)
end)

test("counts that all read as nothing just after login change nothing", function()
  local ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 10, 1000)
  bags(m, { [1] = 10 })
  local ns2, m2 = boot(nil, ns.App.db)
  bags(m2)
  eq({ rec(ns2, 1).qty, rec(ns2, 1).away }, { 10, nil })
  m2.advance(11)
  bags(m2)
  eq(rec(ns2, 1).qty, 0)
  eq(ns.App.char().holdings ~= nil, true)
end)

test("goods bought back from a vendor take their cost back", function()
  local ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 10, 1000)
  bags(m, { [1] = 10 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 1500, qty = 10 } }
  m.fire("MERCHANT_UPDATE")
  eq(invested(ns), 0)
  BuybackItem(1)
  eq({ rec(ns, 1).qty, rec(ns, 1).sold, invested(ns) }, { 10, 0, 1000 })
end)

test("only your own returned mails count as collected, and only from a loaded or lasting empty inbox", function()
  local ns, m = boot()
  local name, who = UnitName, "Tester"
  UnitName = function(unit) if unit == "player" then return who end return name(unit) end
  local mail = { returned("Auction expired: Herb", 1, 10) }
  ns.App.db.items[1] = { name = "Herb" }
  post(m, 1, 10)
  inbox(m, mail)
  who = "Alt"
  inbox(m, { { subject = "hello", daysLeft = 20 } })
  who = "Tester"
  m.advance(DAYS)
  mail[1].daysLeft = mail[1].daysLeft - 1
  inbox(m, mail)
  eq(rec(ns, 1).expired, 10, "after the alt")
  -- Empty before the list arrives, and closed before it could.
  inbox(m, {})
  m.fire("MAIL_CLOSED")
  local timers = m.timers
  m.timers = {}
  for _, timer in ipairs(timers) do timer[2]() end
  inbox(m, mail)
  eq(rec(ns, 1).expired, 10, "not loaded yet")
  -- Really emptied: the next one like it is new.
  emptied(m)
  post(m, 1, 10)
  mail[1].daysLeft = mail[1].daysLeft + 60 / DAYS
  inbox(m, mail)
  eq(rec(ns, 1).expired, 20)
  UnitName = name
end)

test("a failed post is not taken for the next one", function()
  local ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 20, 2000)
  ns.Events.fire("BUY_DONE", 2, 5, 500)
  bags(m, { [1] = 20, [2] = 5 })
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 1, 20, 100)
  m.advance(600)
  post(m, 2, 5)
  eq({ rec(ns, 1).listed or 0, rec(ns, 2).listed }, { 0, 5 }, "old")
  -- Failed a moment ago: the goods that left say which was posted.
  ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 20, 2000)
  ns.Events.fire("BUY_DONE", 2, 5, 500)
  bags(m, { [1] = 20, [2] = 5 })
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 1, 20, 100)
  C_AuctionHouse.PostCommodity({ itemID = 2 }, 1, 5, 100)
  m.bags[2] = 0
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
  eq({ rec(ns, 1).listed or 0, rec(ns, 2).listed }, { 0, 5 }, "recent")
  -- A retry of the same item counts once.
  ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 20, 2000)
  bags(m, { [1] = 20 })
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 1, 8, 100)
  m.advance(30)
  post(m, 1, 8)
  eq(rec(ns, 1).listed, 8, "retry")
end)

test("goods bought back while more wait in the mail lose no cost", function()
  local ns, m = boot()
  ns.Events.fire("BUY_DONE", 1, 65, 6500)
  bags(m, { [1] = 33 })
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 1, price = 4600, qty = 23 } }
  bags(m, { [1] = 10 })
  m.fire("MERCHANT_UPDATE")
  BuybackItem(1)
  bags(m, { [1] = 33 })
  eq(rec(ns, 1).mail, 32)
  m.advance(4 * 86400)
  bags(m)
  eq({ rec(ns, 1).qty, invested(ns) }, { 65, 6500 })
end)
