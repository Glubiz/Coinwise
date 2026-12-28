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
  eq(keys, { "chars", "customFarms", "farms", "items", "markets", "merchants", "observed", "reminders", "settings",
    "version" })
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
  eq(ns.App.char().bought[10], nil)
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
