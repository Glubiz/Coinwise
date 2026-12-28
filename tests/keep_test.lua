local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local mock = dofile("tests/wowmock.lua")

local GOLD = 10000

local function keeping(w, money, keep, extra)
  local context = { market = w.market, items = w.items, day = h.DAY, now = h.NOW, money = money, keep = keep }
  for key, value in pairs(extra or {}) do context[key] = value end
  return w.ns.Pricing.new(context)
end

test("kept gold is never spendable, and zero, huge and invalid amounts are safe", function()
  local w = h.world()
  local function cash(kept) return keeping(w, 260 * GOLD, { gold = kept }):cash() end
  eq({ cash(100 * GOLD), cash(0), cash(260 * GOLD), cash(1e15), cash(math.huge) }, { 160 * GOLD, 260 * GOLD, 0, 0, 0 })
  eq({ cash(-5), cash("100"), cash(0 / 0), cash(nil) }, { 260 * GOLD, 260 * GOLD, 260 * GOLD, 260 * GOLD })
  eq(keeping(w, 260 * GOLD):cash(), 260 * GOLD)
end)

test("the limits are taken from carried plus invested less kept, and never get looser", function()
  local w = h.world()
  eq(keeping(w, 100 * GOLD, { gold = 40 * GOLD }, { invested = 20 * GOLD }):room(), 20 * GOLD)
  w.put(1, { tiers = { { 100, 50 } } })
  -- 10% of 100g less 50g kept is 5g.
  local P = keeping(w, 100 * GOLD, { gold = 50 * GOLD })
  eq({ P:fits(1, 1, 5 * GOLD, 0), P:fits(1, 1, 6 * GOLD, 0) }, { true, false })
  -- More kept than carried leaves no room, however much is invested.
  P = keeping(w, 10 * GOLD, { gold = 50 * GOLD }, { invested = 20 * GOLD })
  eq({ P:cash(), P:room() < 0, P:fits(1, 1, GOLD, 0) }, { 0, true, false })
end)

test("a vendor price test stays within 1% of the gold that is not kept", function()
  local w = h.world()
  w.put(1, { tiers = { { 100, 50 } }, vendor = 200 })
  assert(w.ns.Deals.vendorFlip(keeping(w, 20000), 1), "fits without keeping")
  eq(w.ns.Deals.vendorFlip(keeping(w, 20000, { gold = 15000 }), 1), nil)
end)

test("kept units are not materials, and a partly kept stack counts the rest", function()
  local w = h.world()
  local function owned(keep) return keeping(w, nil, { items = { [1] = keep } }, { owned = { [1] = 30 } }):owned(1) end
  eq({ owned(nil), owned(20), owned(30), owned(99), owned("all"), owned("junk") }, { 30, 10, 0, 0, 0, 0 })
end)

test("kept units still count as held and invested", function()
  local w = h.world()
  w.put(1, { tiers = { { 1000, 50 } } })
  local extra = { owned = { [1] = 20 }, paid = { [1] = { qty = 20, unit = 1000 } } }
  local free = keeping(w, 100000, nil, extra)
  local kept = keeping(w, 100000, { items = { [1] = "all" } }, extra)
  eq({ kept:held(1), kept.invested, kept:room() }, { free:held(1), free.invested, free:room() })
  eq(kept:fits(1, 1, 1000, 0, false), false)
end)

test("nothing is planned that sells an item all of which is kept", function()
  local w = h.world()
  w.put(1, { tiers = { { 100, 20 }, { 1000, 200 } }, usual = 1000, days = 6 })
  assert(w.ns.Deals.flip(keeping(w), 1), "a flip without keeping")
  eq(w.ns.Deals.flip(keeping(w, nil, { items = { [1] = "all" } }), 1), nil)
  assert(w.ns.Deals.flip(keeping(w, nil, { items = { [1] = 5 } }), 1), "a number only keeps those")
  w.put(2, { tiers = { { 1000, 50 } }, usual = 1000, days = 6 })
  w.put(3, { tiers = { { 100, 500 } } })
  local recipe = { id = 9, itemID = 2, min = 1, reagents = { { 3, 1 } } }
  assert(w.ns.Deals.craft(keeping(w), recipe), "a craft without keeping")
  local P = keeping(w, nil, { items = { [2] = "all" } })
  eq({ w.ns.Deals.craft(P, recipe), w.ns.Deals.cooldown(P, recipe, nil, h.NOW) }, {})
end)

test("amounts typed in the window", function()
  local Keep = h.world().ns.Keep
  eq({ Keep.parseGold("100"), Keep.parseGold(" 0 "), Keep.parseGold(""), Keep.parseGold("99999999999999") },
    { 100 * GOLD, 0, 0, Keep.MAX_GOLD * GOLD })
  eq({ Keep.parseGold("abc"), Keep.parseGold("-5"), Keep.parseGold("1e9"), Keep.parseGold("2.5") }, {})
  eq({ Keep.parseAmount("All"), Keep.parseAmount(" all "), Keep.parseAmount("20"), Keep.parseAmount("99999999999") },
    { "all", "all", 20, Keep.MAX_AMOUNT })
  eq({ Keep.parseAmount(""), Keep.parseAmount("0"), Keep.parseAmount("-1"), Keep.parseAmount("x") }, {})
  eq(Keep.nothing(5 * GOLD, 8 * GOLD), "You carry 5g and keep 8g, so there is nothing to spend.")
  eq({ Keep.nothing(9 * GOLD, 8 * GOLD), Keep.nothing(0, 0) }, {})
end)

test("what is kept belongs to the character and survives a reload; old data has none", function()
  local ns, m = mock.boot()
  m.bags[10] = 8
  eq(ns.App.pricing():owned(10), 8)
  ns.App.char().keep = { gold = 5 * GOLD, items = { [10] = 3 } }
  local reloaded, m2 = mock.boot({ saved = ns.App.db })
  m2.bags[10] = 8
  eq({ reloaded.App.pricing():owned(10), reloaded.App.pricing():cash() }, { 5, m2.money - 5 * GOLD })
  reloaded.App.db.chars["Realm-Other"] = { professions = {}, recipes = {}, cooldowns = {} }
  eq(reloaded.App.char().keep.gold, 5 * GOLD)
  _G.UnitName = function() return "Other" end
  eq({ reloaded.App.pricing():owned(10), reloaded.App.pricing():cash() }, { 8, m2.money })
end)

local function quoted(money, kept)
  local ns, m = mock.boot()
  m.money = money
  if kept then ns.App.char().keep = { gold = kept, items = {} } end
  m.fire("AUCTION_HOUSE_SHOW")
  eq(ns.Buyer.start(10, 5, 1000), true)
  m.fire("COMMODITY_PRICE_UPDATED", 100, 500)
  return ns, m
end

test("kept gold raised between the quote and the confirm blocks it", function()
  local ns, m = quoted(10000)
  ns.App.char().keep = { gold = 9800, items = {} }
  eq(ns.Buyer.confirm(500), false)
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
  eq(m.count("CancelCommoditiesPurchase"), 1)
  eq(m.messages.BUY_FAILED[1][2], "You keep 98s, so your gold does not cover the total. Nothing was bought.")
end)

test("any rise in kept gold after the quote blocks, even when the total is still covered", function()
  local ns, m = quoted(10000, 100)
  ns.App.char().keep.gold = 200
  eq(ns.Buyer.confirm(500), false)
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
  eq(m.messages.BUY_FAILED[1][2], "You keep more gold now than at the quote. Nothing was bought.")
end)

test("a quote that reaches into kept gold is refused", function()
  local ns, m = quoted(10000, 9600)
  eq({ m.count("CancelCommoditiesPurchase"), m.messages.BUY_FAILED[1][2] },
    { 1, "You keep 96s, so your gold does not cover the total. Nothing was bought." })
  eq(ns.Buyer.confirm(500), false)
end)

test("kept items are not advised in the Sell tab", function()
  local ns, m = mock.boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[10] = { name = "Herb", stack = 20, commodity = true, bind = 0 }
  market.latest[10] = { t = m.now, qty = 50, tiers = { { 1000, 50 } } }
  m.bags[10] = 8
  local function goods() return ns.App.goods()[1] end
  eq(goods().qty, 8)
  ns.App.char().keep = { items = { [10] = 5 } }
  eq({ goods().qty, goods().free, goods().inBags }, { 3, 3, 3 })
  ns.App.char().keep.items[10] = 20
  eq(goods(), nil)
  ns.App.char().keep.items[10] = "all"
  eq(goods(), nil)
end)

test("Discoveries leaves out what is all kept", function()
  local w = h.world()
  w.put(1, { tiers = { { 1000, 50 } }, usual = 1000, days = 6 })
  local args = { day = h.DAY, merchants = { [7] = { name = "Vera", items = { [1] = { price = 100 } } } } }
  args.P = keeping(w)
  eq(#w.ns.Scout.find(args), 1)
  args.P = keeping(w, nil, { items = { [1] = "all" } })
  eq(w.ns.Scout.find(args), {})
end)

test("crafting refuses to use up kept materials", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = { info = { learned = true }, schematic = { name = "Potion", outputItemID = 100, quantityMin = 1,
    quantityMax = 1, reagentSlotSchematics = { { reagentType = 1, quantityRequired = 3,
      reagents = { { itemID = 10 } } } } } } }
  m.fire("TRADE_SKILL_SHOW")
  m.bags[10] = 6
  ns.App.char().keep = { items = { [10] = 2 } }
  eq({ ns.Professions.craft(1, 2) }, { false, "That would use items you keep back or pinned." })
  eq(m.count("CraftRecipe"), 0)
  eq(ns.Professions.craft(1, 1), true)
  ns.App.char().keep.items[10] = nil
  eq(ns.Professions.craft(1, 2), true)
end)
