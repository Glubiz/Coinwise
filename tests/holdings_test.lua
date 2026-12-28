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

local function craftNow(ns, m, id, times)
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
    craftNow(ns, m, 5)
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
  bags(m2, { [1] = 4, [2] = 1 })
  bags(m2, { [1] = 1 })
  eq({ held(ns2, 1)[1], held(ns2, 2)[1] }, { 1, 1 })
  bags(m2, { [1] = 0, [2] = 0 })
  eq({ held(ns2, 1)[1], held(ns2, 2)[1] }, { 0, 0 })
  bags(m2, { [1] = 9 })
  eq(held(ns2, 1)[1], 0, "no cost is invented")
end)

test("casts that outrun the bag counts still carry the cost over", function()
  local ns, m = boot()
  ns.App.char().recipes[5] = { id = 5, itemID = 2, min = 1, reagents = { { 1, 1 } } }
  ns.Events.fire("BUY_DONE", 1, 3, 300)
  bags(m, { [1] = 3 })
  craftNow(ns, m, 5, 3)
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
      craftNow(ns, m, 2)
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
local function flipping(ns, m, put, market, id)
  put(id, { { G, 10 }, { 20 * G, 3000 } }, 20 * G)
  market.sales[id] = { { t = m.now, count = 400, gross = 0 } }
end

test("at most half your gold goes into unsold goods, over all items, and a begun plan stays", function()
  local ns, m, put, market = boot(20 * G)
  ns.VendorGoods = {}
  for id = 1, 3 do flipping(ns, m, put, market, id) end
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
