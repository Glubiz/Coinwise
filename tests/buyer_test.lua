local mock = dofile("tests/wowmock.lua")

local function ready()
  local ns, m = mock.boot()
  m.itemInfo[10] = { name = "Herb" }
  m.fire("AUCTION_HOUSE_SHOW")
  ns.DB.market(ns.App.db, ns.App.marketKey()).latest[10] = { t = m.now, qty = 12, tiers = { { 90, 3 }, { 100, 9 } } }
  return ns, m
end

test("a good quote can be confirmed once and leaves the stored tiers", function()
  local ns, m = ready()
  eq(ns.Buyer.start(10, 5, 100), true)
  eq(ns.Buyer.confirm(), false, "no quote yet")
  m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
  eq(m.messages.BUY_QUOTE[1], { 10, 470, true })
  eq(ns.Buyer.confirm(470), true)
  eq(ns.Buyer.confirm(470), false)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(m.messages.BUY_DONE[1], { 10, 5, 470 })
  local latest = ns.DB.market(ns.App.db, ns.App.marketKey()).latest[10]
  eq(latest.tiers, { { 100, 7 } })
  eq(latest.qty, 7)
  eq(m.count("ConfirmCommoditiesPurchase"), 1)
  eq(#m.messages.BUY_FAILED, 0)
end)

test("a quote above the limit is cancelled", function()
  local ns, m = ready()
  ns.Buyer.start(10, 5, 90)
  m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
  eq(m.messages.BUY_QUOTE[1], { 10, 470, false })
  eq(m.count("CancelCommoditiesPurchase"), 1)
  eq(ns.Buyer.confirm(), false)
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
end)

test("confirming a total that is no longer the quote buys nothing", function()
  local ns, m = ready()
  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 80, 400)
  m.fire("COMMODITY_PRICE_UPDATED", 99, 495)
  local ok, text = ns.Buyer.confirm(400)
  eq(ok, false)
  eq(text, "The price changed. Check the new total, then confirm again.")
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
  eq(ns.Buyer.confirm(), false)
  eq(ns.Buyer.confirm(495), true)
end)

test("only one purchase at a time", function()
  local ns, m = ready()
  ns.Buyer.start(10, 5, 100)
  eq(ns.Buyer.start(10, 1, 100), false)
  eq(m.count("StartCommoditiesPurchase"), 1)
end)

test("another caller's purchase is never confirmed as ours", function()
  local ns, m = ready()
  ns.Buyer.start(10, 5, 100)
  C_AuctionHouse.StartCommoditiesPurchase(99, 1)
  eq(#m.messages.BUY_FAILED, 1)
  m.fire("COMMODITY_PRICE_UPDATED", 3, 3)
  eq(ns.Buyer.confirm(), false)
  eq(m.count("CancelCommoditiesPurchase"), 0, "cancelling would cancel theirs")
end)

test("a quote that does not fit our quantity is refused", function()
  local ns, m = ready()
  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 3, 3)
  eq(ns.Buyer.confirm(), false)
  eq(#m.messages.BUY_QUOTE, 0)
end)

test("purchase events that are not ours change nothing", function()
  local ns, m = ready()
  m.fire("COMMODITY_PRICE_UPDATED", 3, 3)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  m.fire("COMMODITY_PURCHASE_FAILED")
  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(#m.messages.BUY_DONE, 0)
  eq(#m.messages.BUY_FAILED, 0)
end)

test("unavailable, failed, expired and closed all end the purchase", function()
  local ns, m = ready()
  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UNAVAILABLE")
  eq(#m.messages.BUY_FAILED, 1)

  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
  ns.Buyer.confirm(470)
  m.fire("COMMODITY_PURCHASE_FAILED")
  eq(#m.messages.BUY_FAILED, 2)

  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
  m.quoteSeconds = 0
  eq(ns.Buyer.confirm(470), false)
  eq(#m.messages.BUY_FAILED, 3)

  ns.Buyer.start(10, 5, 100)
  m.fire("AUCTION_HOUSE_CLOSED")
  eq(#m.messages.BUY_FAILED, 4)
  eq(ns.Buyer.confirm(), false)
  eq(ns.Buyer.start(10, 5, 100), false)
end)

test("openNative searches in Blizzard's frame", function()
  local ns = ready()
  local searched, clicked
  AuctionHouseFrame = { SetSearchText = function(_, text) searched = text return true end,
    SearchBar = { SearchButton = { Click = function() clicked = true end } } }
  eq(ns.Buyer.openNative(10), true)
  eq({ searched, clicked }, { "Herb", true })
  AuctionHouseFrame = nil
end)

test("only a purchase replaced or cut off while confirming has an unknown outcome", function()
  local function failed(confirming, finish)
    local ns, m = ready()
    ns.Buyer.start(10, 5, 100)
    m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
    if confirming then ns.Buyer.confirm(470) end
    finish(ns, m)
    return m.messages.BUY_FAILED[1][3] == true
  end
  local function replaced() C_AuctionHouse.StartCommoditiesPurchase(99, 1) end
  local function closed(_, m) m.fire("AUCTION_HOUSE_CLOSED") end
  eq({ failed(true, replaced), failed(true, closed), failed(false, replaced), failed(false, closed) },
    { true, true, false, false })
  eq(failed(true, function(_, m) m.fire("COMMODITY_PURCHASE_FAILED") end), false)
end)

test("a quote the carried gold does not cover is refused, also at the confirm click", function()
  local ns, m = ready()
  m.money = 469
  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
  eq(m.messages.BUY_QUOTE, {})
  eq(m.messages.BUY_FAILED[1][2], "Your gold does not cover the total. Nothing was bought.")
  eq(m.count("CancelCommoditiesPurchase"), 1)
  m.money = 470
  ns.Buyer.start(10, 5, 100)
  m.fire("COMMODITY_PRICE_UPDATED", 94, 470)
  m.money = 469
  eq(ns.Buyer.confirm(470), false)
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
end)
