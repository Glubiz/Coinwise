local _, ns = ...

local TRIED_SECONDS = 3
-- The buyback list as last read while a merchant is open, and the bag item last used or picked up there.
local sold, tried

local function learn(itemID, unit)
  if ns.App.db.vendorSeen[itemID] == unit then return false end
  ns.App.db.vendorSeen[itemID] = unit
  return true
end

local function buyback()
  local entries = {}
  for i = 1, GetNumBuybackItems() do
    local itemID = C_MerchantFrame.GetBuybackItemID(i)
    local _, _, price, quantity = GetBuybackItemInfo(i)
    if itemID and itemID > 0 and price and price > 0 and quantity and quantity > 0 then
      local key = itemID .. ":" .. quantity .. ":" .. price
      entries[key] = entries[key] or { itemID = itemID, unit = math.floor(price / quantity), count = 0 }
      entries[key].count = entries[key].count + 1
    end
  end
  return entries
end

-- Only a sale puts something new in the buyback list, at the price the vendor paid.
local function checkSales()
  if not sold then return end
  local now, changed = buyback(), false
  for key, entry in pairs(now) do
    if entry.count > (sold[key] and sold[key].count or 0) then
      changed = learn(entry.itemID, entry.unit) or changed
      tried = nil
    end
  end
  sold = now
  if changed then ns.Events.fire("DATA_CHANGED") end
end

-- The client marks bag items no vendor will take.
local function checkBags()
  local changed = false
  for bag = 0, 5 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.hasNoValue then changed = learn(info.itemID, 0) or changed end
    end
  end
  if changed then ns.Events.fire("DATA_CHANGED") end
end

local function try(bag, slot)
  local info = sold and C_Container.GetContainerItemInfo(bag, slot)
  if info then tried = { itemID = info.itemID, t = GetTime() } end
end

hooksecurefunc(C_Container, "UseContainerItem", try)
hooksecurefunc(C_Container, "PickupContainerItem", try)
-- Dropping a dragged item on the merchant.
hooksecurefunc("PickupMerchantItem", function(index)
  if index == 0 and tried then tried.t = GetTime() end
end)

ns.Events.on("UI_ERROR_MESSAGE", function(_, message)
  if not sold or ns.Events.secret(message) or message ~= ERR_VENDOR_NOT_INTERESTED then return end
  local itemID = tried and GetTime() - tried.t <= TRIED_SECONDS and tried.itemID
  if not itemID then
    local kind, held = GetCursorInfo()
    itemID = kind == "item" and held
  end
  tried = nil
  if itemID and learn(itemID, 0) then ns.Events.fire("DATA_CHANGED") end
end)

ns.Events.on("MERCHANT_SHOW", function()
  sold, tried = buyback(), nil
  checkBags()
end)
ns.Events.on("MERCHANT_UPDATE", checkSales)
ns.Events.on("PLAYER_MONEY", checkSales)
ns.Events.on("MERCHANT_CLOSED", function() sold, tried = nil, nil end)
ns.Events.on("BAG_UPDATE_DELAYED", checkBags)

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
