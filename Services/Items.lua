local _, ns = ...

local Items = {}
ns.Items = Items

local requested = {}

local function request(id)
  if requested[id] then return end
  requested[id] = true
  C_Item.RequestLoadItemDataByID(id)
end

function Items.get(id)
  local known = ns.App.db.items[id]
  if known and known.name then return known end
  local name, _, _, _, _, _, _, stack, _, _, vendor, _, _, bind = C_Item.GetItemInfo(id)
  if name and name ~= "" then
    local item = { name = name, vendor = vendor, stack = stack, bind = bind }
    ns.App.db.items[id] = item
    return item
  end
  request(id)
  return nil
end

-- Icon and quality; either is nil until the client has the item.
function Items.look(id)
  local quality = C_Item.GetItemQualityByID(id)
  if not quality then request(id) end
  return C_Item.GetItemIconByID(id), quality
end

-- Stack size is only a guess until the auction house has answered, so the guess is not saved.
function Items.commodity(id)
  local item = Items.get(id)
  if not item then return nil end
  if item.commodity ~= nil then return item.commodity end
  local info = C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(id))
  if not info then return item.stack > 1 end
  item.commodity = info.isCommodity
  return item.commodity
end

ns.Events.on("ITEM_KEY_ITEM_INFO_RECEIVED", function(id)
  if ns.App.db.items[id] then Items.commodity(id) end
end)

ns.Events.on("ITEM_DATA_LOAD_RESULT", function(id, success)
  if requested[id] and success then Items.get(id) end
end)
