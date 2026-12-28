local _, ns = ...

local function offers(known)
  for index = 1, GetMerchantNumItems() do
    local info = C_MerchantFrame.GetItemInfo(index)
    local itemID = GetMerchantItemID(index)
    local plainGold = info and not info.hasExtendedCost and not info.currencyID and info.price > 0
    if itemID and plainGold then
      -- The shown price is for the whole stack; numAvailable is negative when stock is unlimited.
      local offer = { price = math.ceil(info.price / info.stackCount) }
      if info.numAvailable >= 0 then offer.stock = info.numAvailable end
      known[itemID] = offer
      ns.Items.get(itemID)
    end
  end
end

local function read()
  local guid = UnitGUID("npc")
  local _, npcID = ns.LootTracker.sourceID(guid)
  if not npcID then return end
  local merchant = ns.App.db.merchants[npcID] or { items = {} }
  offers(merchant.items)
  if not next(merchant.items) then return end
  ns.App.db.merchants[npcID] = merchant

  local name = UnitName("npc")
  if name and not ns.Events.secret(name) then merchant.name = name end
  local place = ns.Waypoint.here()
  if place then
    merchant.zone, merchant.mapID, merchant.x, merchant.y = place.zone, place.mapID, place.x, place.y
  end
  merchant.t = time()
  ns.Events.fire("DATA_CHANGED")
end

ns.Events.on("MERCHANT_SHOW", read)
ns.Events.on("MERCHANT_UPDATE", read)
