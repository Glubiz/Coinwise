local mock = dofile("tests/wowmock.lua")

test("first login with empty data plans nothing and does not fail", function()
  local ns = mock.boot()
  local result = ns.App.plays("farm", 60)
  eq(result.first, {})
  eq(result.ranked, {})
  eq(ns.App.discoveries(), {})
  eq(CoinwiseDB.version, 1)
  eq(CoinwiseDB.markets["3-Realm-Horde"].latest, {})
end)

test("nothing derived is saved", function()
  local ns = mock.boot()
  ns.App.plays()
  ns.App.discoveries()
  local keys = {}
  for key in pairs(CoinwiseDB) do keys[#keys + 1] = key end
  table.sort(keys)
  eq(keys, { "chars", "customFarms", "dungeonBosses", "farms", "items", "markets", "merchants", "observed", "reminders", "settings",
    "vendorSeen", "vendorSold", "version" })
end)

test("App.plays passes the custom farms along with the starter list", function()
  local ns = mock.boot()
  ns.App.db.customFarms["custom:1:Camp"] = { key = "custom:1:Camp" }
  local seen
  ns.Ranker.plays = function(args) seen = args return {} end
  ns.App.plays("farm", 30)
  eq(seen.farms[#seen.farms], { key = "custom:1:Camp" })
  eq(seen.ctx.minutes, 30)
  eq(seen.ctx.zone, "Durotar")
end)

test("reminders fire once per login, at login or on scan", function()
  local ns, m = mock.boot()
  local saved = ns.App.db
  local low = ns.DB.market(saved, ns.App.marketKey())
  low.latest[10] = { t = m.now, qty = 1, tiers = { { 90, 1 } } }
  saved.items[10] = { name = "Herb" }
  saved.reminders = { [10] = { below = 100 }, [11] = { below = 100 } }

  local ns2, m2 = mock.boot({ saved = saved })
  eq(#m2.printed, 1)
  eq(m2.printed[1], "Coinwise: Herb was 90c at the last scan, at or under 1s.")
  ns2.Events.fire("SCAN_DONE")
  eq(#m2.printed, 1)
  eq(#m2.messages.DATA_CHANGED, 1)
  ns2.DB.market(saved, ns2.App.marketKey()).latest[11] = { t = m2.now, qty = 1, tiers = { { 50, 1 } } }
  ns2.Events.fire("SCAN_DONE")
  eq(#m2.printed, 2)
end)

test("waypoint: known zone sets a pin, unknown zone or missing spot returns false", function()
  local ns, m = mock.boot()
  eq(ns.Waypoint.set({ zone = "Durotar", x = 50, y = 20 }), true)
  eq(m.calls[#m.calls][2], { uiMapID = 1411, x = 0.5, y = 0.2 })
  eq(ns.Waypoint.set({ zone = "Nowhere", x = 50, y = 20 }), false)
  eq(ns.Waypoint.set({ zone = "Durotar" }), false)
end)

test("items load once and are saved when the data arrives", function()
  local ns, m = mock.boot()
  eq(ns.Items.get(5), nil)
  eq(ns.Items.get(5), nil)
  eq(m.count("RequestLoadItemDataByID"), 1)
  m.itemInfo[5] = { name = "Ore", stack = 1, vendor = 7 }
  m.fire("ITEM_DATA_LOAD_RESULT", 5, true)
  eq(ns.App.db.items[5], { name = "Ore", vendor = 7, stack = 1, bind = 0 })
end)

test("commodity comes from the item key; the stack guess is not saved", function()
  local ns, m = mock.boot()
  m.itemInfo[5] = { name = "Ore", stack = 1 }
  eq(ns.Items.commodity(5), false)
  eq(ns.App.db.items[5].commodity, nil)
  m.keyInfo[5] = { isCommodity = true }
  m.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 5)
  eq(ns.App.db.items[5].commodity, true)
  m.keyInfo[5] = nil
  eq(ns.Items.commodity(5), true)

  m.itemInfo[6] = { name = "Bag", stack = 20 }
  m.keyInfo[6] = { isCommodity = false }
  eq(ns.Items.commodity(6), false)
  m.fire("AUCTION_HOUSE_SHOW")
  eq(ns.Buyer.start(6, 1, 100), false)
  eq(ns.Scanner.live(6), false)
end)

test("a bought reagent counts as owned while it is still in the mail", function()
  local ns, m = mock.boot()
  m.bags[10] = 2
  ns.Events.fire("BUY_DONE", 10, 5, 500)
  eq(ns.App.pricing():owned(10), 7)
  m.bags[10] = 7
  m.fire("BAG_UPDATE_DELAYED")
  eq(ns.App.pricing():owned(10), 7)
  eq(ns.App.char().holdings[ns.App.marketKey()][10].mail, 0)
end)

test("bag changes refresh owned counts and announce it once per frame", function()
  local ns, m = mock.boot()
  eq(ns.App.pricing():owned(10), 0)
  m.fire("BAG_UPDATE_DELAYED")
  eq(#m.messages.DATA_CHANGED, 0)
  m.bags[10] = 3
  m.fire("BAG_UPDATE_DELAYED")
  eq(ns.App.pricing():owned(10), 3)
  m.bags[10] = 4
  m.fire("BAG_UPDATE_DELAYED")
  eq(ns.App.pricing():owned(10), 4)
  eq(#m.messages.DATA_CHANGED, 1)
end)

-- 2 A + 1 B makes one product. 20 A are listed at 500, then 1500, against a usual 1000.
local function cheapReagent()
  local ns, m = mock.boot()
  ns.VendorGoods = {}
  local market, today = ns.DB.market(ns.App.db, ns.App.marketKey()), ns.App.day()
  local function put(id, usual, tiers)
    ns.App.db.items[id] = { name = "Thing " .. id, stack = 20, commodity = true }
    local qty = 0
    for _, tier in ipairs(tiers) do qty = qty + tier[2] end
    market.latest[id] = { t = m.now, qty = qty, tiers = tiers }
    for ago = 0, 5 do ns.History.record(market.history, id, today - ago, usual, qty) end
  end
  put(1, 1000, { { 500, 20 }, { 1500, 200 } })
  put(2, 100, { { 100, 500 } })
  put(3, 2000, { { 2000, 100 } })
  return ns, m, market
end

local RECIPE = { id = 9, itemID = 3, min = 1, reagents = { { 1, 2 }, { 2, 1 } } }

local function buyCheap(ns, market)
  eq(ns.Deals.craft(ns.App.pricing(), RECIPE).gain, 3225)
  table.remove(market.latest[1].tiers, 1)
  ns.Events.fire("BUY_DONE", 1, 20, 10000)
end

local function onlyB(ns)
  local play = ns.Deals.craft(ns.App.pricing(), RECIPE)
  eq({ play.qty, #play.buys, play.buys[1].itemID, play.gain }, { 10, 1, 2, 3225 })
end

local function paid(ns)
  local record = ns.App.char().holdings[ns.App.marketKey()][1]
  if record and record.qty > 0 then return { qty = record.qty, unit = record.unit } end
end

-- Lets the delayed shrinking of paid records run.
local function bags(m)
  m.fire("BAG_UPDATE_DELAYED")
  for _, timer in ipairs(m.timers) do timer[2]() end
  m.timers = {}
end

test("goods bought as asked cost what was paid, also after a relog and after the mail is taken", function()
  local ns, _, market = cheapReagent()
  buyCheap(ns, market)
  onlyB(ns)
  local ns2, m2 = mock.boot({ saved = ns.App.db })
  ns2.VendorGoods = {}
  onlyB(ns2)
  m2.bags[1] = 20
  m2.fire("BAG_UPDATE_DELAYED")
  eq(ns2.App.char().holdings[ns2.App.marketKey()][1].mail, 0)
  eq(paid(ns2), { qty = 20, unit = 500 })
  onlyB(ns2)
end)

test("the plan survives buying with the last of the gold, in the mail and after", function()
  local ns, m, market = cheapReagent()
  -- The gold cap alone: the limit on unsold goods has its own tests.
  ns.Pricing.RISK_PERCENT, ns.Pricing.INVESTED_PERCENT = 100, 100
  m.money = 11000
  buyCheap(ns, market)
  m.money = 1000
  m.fire("PLAYER_MONEY")
  onlyB(ns)
  m.bags[1] = 20
  m.fire("BAG_UPDATE_DELAYED")
  onlyB(ns)
end)

test("a gold change replans at once and redraws once for a burst", function()
  local ns, m, market = cheapReagent()
  ns.Pricing.INVESTED_PERCENT = 100
  market.sales[3] = { { t = m.now, count = 200, gross = 0 } }
  ns.App.char().recipes[9] = RECIPE
  local function crafts() return ns.App.plays("town", 60).ranked[1] end
  m.fire("AUCTION_HOUSE_SHOW")
  m.money = 0
  eq(crafts(), nil)
  m.money = 1100
  m.fire("PLAYER_MONEY")
  eq(crafts().qty, 1)
  m.money = 2200
  m.fire("PLAYER_MONEY")
  eq(crafts().qty, 2)
  eq({ #m.messages.DATA_CHANGED, #m.timers }, { 0, 1 })
  m.timers[1][2]()
  eq(#m.messages.DATA_CHANGED, 1)
  m.fire("PLAYER_MONEY")
  eq(#m.timers, 2)
end)

test("away from the auction house a gold change waits for it to open", function()
  local ns, m, market = cheapReagent()
  ns.Pricing.INVESTED_PERCENT = 100
  market.sales[3] = { { t = m.now, count = 200, gross = 0 } }
  ns.App.char().recipes[9] = RECIPE
  m.money = 0
  eq(ns.App.plays("town", 60).ranked[1], nil)
  m.money = 1100
  m.fire("PLAYER_MONEY")
  eq(ns.App.plays("town", 60).ranked[1].qty, 1)
  eq({ #m.messages.DATA_CHANGED, #m.timers }, { 0, 0 })
  m.fire("AUCTION_HOUSE_SHOW")
  eq(#m.messages.DATA_CHANGED, 1)
  m.fire("AUCTION_HOUSE_CLOSED")
  m.fire("AUCTION_HOUSE_SHOW")
  eq(#m.messages.DATA_CHANGED, 1)
end)

test("a craft held to 10% of your gold stays whole after buying a reagent", function()
  local ns, m, market = cheapReagent()
  m.money = 40000
  local function craft()
    local p = ns.Deals.craft(ns.App.pricing(), RECIPE)
    return { p.qty, p.cash }
  end
  eq(craft(), { 3, 3300 })
  market.latest[1].tiers[1][2] = 14
  m.money = 37000
  ns.Events.fire("BUY_DONE", 1, 6, 3000)
  eq(craft(), { 3, 300 })
  m.bags[1] = 6
  m.fire("BAG_UPDATE_DELAYED")
  eq(craft(), { 3, 300 })
end)

test("the neutral market is planned with its own cut", function()
  local ns, m = mock.boot()
  eq(ns.App.pricing().cut, 0.05)
  m.mapID = 1434
  m.fire("AUCTION_HOUSE_SHOW")
  eq(ns.App.pricing().cut, 0.15)
end)

test("a saved vendor price is refreshed once a session, without asking the server again", function()
  local ns, m = mock.boot()
  ns.App.db.items[5] = { name = "Ore", vendor = 900, stack = 20, commodity = true }
  eq(ns.Items.get(5).vendor, 900)
  m.itemInfo[5] = { name = "Ore", vendor = 7 }
  eq({ ns.Items.get(5).vendor, ns.Items.get(5).commodity, #m.messages.DATA_CHANGED }, { 7, true, 0 })
  m.timers[1][2]()
  eq(#m.messages.DATA_CHANGED, 1)
  m.itemInfo[5] = { name = "Ore", vendor = 9 }
  eq({ ns.Items.get(5).vendor, m.count("RequestLoadItemDataByID") }, { 7, 0 })
end)

test("the paid record shrinks with the stock and never outlives it", function()
  local ns, m, market = cheapReagent()
  buyCheap(ns, market)
  m.bags[1] = 20
  bags(m)
  m.bags[1] = 4
  bags(m)
  eq(paid(ns), { qty = 4, unit = 500 })
  local P = ns.App.pricing()
  eq(P:ownedValue(1, 4), 2000)
  -- Past the days a vanished unit is still counted.
  m.advance(4 * 86400)
  m.bags[1] = 10
  bags(m)
  P = ns.App.pricing()
  eq(P:ownedValue(1, 10), 2000 + P:net(1, P:sell(1), 6, true, 1))
  m.bags[1] = 0
  bags(m)
  eq(paid(ns), nil)
end)

test("saved data without a paid record still plans", function()
  local ns, m, market = cheapReagent()
  table.remove(market.latest[1].tiers, 1)
  ns.App.char().bought = { [1] = { qty = 20, had = 0, t = m.now } }
  local P = ns.App.pricing()
  eq(P:ownedValue(1, 20), P:net(1, P:sell(1), 20, true, 1))
  m.fire("BAG_UPDATE_DELAYED")
  eq(paid(ns), nil)
end)
