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
