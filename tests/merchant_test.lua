local mock = dofile("tests/wowmock.lua")

local function ready()
  local ns, m = mock.boot()
  m.unitGUID.npc = "Creature-0-1-0-2-3000-0000AB"
  m.unitName.npc = "Trader"
  return ns, m
end

local function good(itemID, price, extra)
  local offer = { itemID = itemID, price = price, stackCount = 1, numAvailable = -1, hasExtendedCost = false }
  for key, value in pairs(extra or {}) do offer[key] = value end
  return offer
end

test("goods are stored per unit; unlimited, limited and sold out are told apart", function()
  local ns, m = ready()
  m.goods = { good(1, 500, { stackCount = 5 }), good(2, 90, { numAvailable = 3 }), good(3, 80, { numAvailable = 0 }),
    good(4, 70, { hasExtendedCost = true }), good(5, 0) }
  m.fire("MERCHANT_SHOW")
  m.fire("MERCHANT_UPDATE")
  local merchant = ns.App.db.merchants[3000]
  eq(merchant.items, { [1] = { price = 100 }, [2] = { price = 90, stock = 3 }, [3] = { price = 80, stock = 0 } })
  eq({ merchant.name, merchant.zone, merchant.x, merchant.t }, { "Trader", "Durotar", 50, m.now })
end)

test("a later visit overwrites the price", function()
  local ns, m = ready()
  m.goods = { good(1, 100) }
  m.fire("MERCHANT_SHOW")
  m.goods = { good(1, 90) }
  m.fire("MERCHANT_SHOW")
  eq(ns.App.db.merchants[3000].items[1].price, 90)
end)

test("a secret NPC GUID records nothing", function()
  local ns, m = ready()
  m.unitGUID.npc = { secret = true }
  m.goods = { good(1, 100) }
  m.fire("MERCHANT_SHOW")
  eq(ns.App.db.merchants, {})
end)

local function sell(m, id, price, qty)
  m.buyback[#m.buyback + 1] = { id = id, price = price, qty = qty }
  m.fire("MERCHANT_UPDATE")
end

test("a sale proves the price paid per unit, and the newest observation wins", function()
  local ns, m = ready()
  m.itemInfo[5530] = { name = "Thing", vendor = 100 }
  m.fire("MERCHANT_SHOW")
  sell(m, 5530, 500, 5)
  eq({ ns.App.db.vendorSeen[5530], ns.App.pricing():vendor(5530), #m.messages.DATA_CHANGED }, { 100, 100, 1 })
  m.slots[1] = { itemID = 5530 }
  C_Container.UseContainerItem(0, 1)
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  eq(ns.App.pricing():vendorRefused(5530), true)
  sell(m, 5530, 500, 5)
  eq(ns.App.pricing():vendorProven(5530), true)
end)

test("buying and mail money prove nothing", function()
  local ns, m = ready()
  m.fire("MERCHANT_SHOW")
  m.money = m.money - 500
  m.fire("PLAYER_MONEY")
  m.fire("MERCHANT_UPDATE")
  m.fire("MERCHANT_CLOSED")
  m.money = m.money + 9000
  m.fire("PLAYER_MONEY")
  m.buyback[2] = { id = 8, price = 50, qty = 1 }
  m.fire("MERCHANT_UPDATE")
  eq(ns.App.db.vendorSeen, {})
end)

test("a refusal is recorded only for an item that can be identified", function()
  local ns, m = ready()
  m.slots[1] = { itemID = 7 }
  m.fire("MERCHANT_SHOW")
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  C_Container.UseContainerItem(0, 1)
  m.advance(10)
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  C_Container.UseContainerItem(0, 1)
  m.fire("UI_ERROR_MESSAGE", 1, "You cannot sell items to this merchant")
  eq(ns.App.db.vendorSeen, {})
  -- Dragged onto the merchant after a while.
  C_Container.PickupContainerItem(0, 1)
  m.advance(10)
  PickupMerchantItem(0)
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  eq(ns.App.db.vendorSeen, { [7] = 0 })
  m.cursor = 8
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  eq(ns.App.db.vendorSeen[8], 0)
end)

test("a bag item without value is refused", function()
  local ns, m = ready()
  m.slots = { { itemID = 3 }, { itemID = 4, hasNoValue = true } }
  m.fire("BAG_UPDATE_DELAYED")
  eq(ns.App.db.vendorSeen, { [4] = 0 })
end)

test("a loaded item whose tooltip has no sell price is not offered to a vendor", function()
  local ns, m = ready()
  for id = 1, 2 do
    m.itemInfo[id] = { name = "Thing " .. id }
    ns.App.db.items[id] = { name = "Thing " .. id, vendor = 500 }
  end
  m.tooltips[2] = { { type = 0 } }
  local P = ns.App.pricing()
  eq(m.count("GetItemByID"), 0)
  -- Before any tooltip has shown a sell price, a missing one says nothing.
  eq(P:vendorSellable(2), true)
  eq({ P:vendorSellable(1), P:vendorSellable(2), P:vendorSellable(2) }, { true, false, false })
  eq({ P:vendor(2), m.count("GetItemByID") }, { 0, 3 })
end)

test("a sale made as the last merchant closed is learned at the next, without undoing a refusal", function()
  local ns, m = ready()
  ns.App.db.vendorSeen[8] = 0
  m.buyback = { { id = 7, price = 50, qty = 1 }, { id = 8, price = 60, qty = 1 } }
  m.fire("MERCHANT_SHOW")
  eq(ns.App.db.vendorSeen, { [7] = 50, [8] = 0 })
end)

test("two attempts at once leave a refusal unrecorded", function()
  local ns, m = ready()
  m.slots = { { itemID = 7 }, { itemID = 8 } }
  m.fire("MERCHANT_SHOW")
  C_Container.UseContainerItem(0, 1)
  C_Container.UseContainerItem(0, 2)
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  eq(ns.App.db.vendorSeen, {})
  m.advance(10)
  C_Container.PickupContainerItem(0, 2)
  m.advance(10)
  PickupMerchantItem(4)
  m.fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_NOT_INTERESTED)
  eq(ns.App.db.vendorSeen, { [8] = 0 })
end)
