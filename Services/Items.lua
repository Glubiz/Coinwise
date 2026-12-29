local _, ns = ...

local Items = {}
ns.Items = Items

local requested, refreshed = {}, {}
local sellLineSeen, changeQueued = false, false

local function request(id)
  if requested[id] then return end
  requested[id] = true
  C_Item.RequestLoadItemDataByID(id)
end

function Items.get(id)
  local known = ns.App.db.items[id]
  if known and known.name and refreshed[id] then return known end
  local name, _, _, _, _, _, _, stack, _, _, vendor, _, _, bind = C_Item.GetItemInfo(id)
  if name and name ~= "" then
    -- Saved data is checked against the client once a session, as the game changes prices.
    refreshed[id] = true
    local item = known or {}
    local claim = item.vendor
    item.name, item.vendor, item.stack, item.bind = name, vendor, stack, bind
    ns.App.db.items[id] = item
    -- Windows look items up while drawing, so they hear of it afterwards.
    if claim and claim ~= vendor and not changeQueued then
      changeQueued = true
      C_Timer.After(0, function()
        changeQueued = false
        ns.Events.fire("DATA_CHANGED")
      end)
    end
    return item
  end
  if known and known.name then return known end
  request(id)
  return nil
end

local function sellLine(data)
  for _, line in ipairs(data.lines) do
    if line.type == Enum.TooltipDataLineType.SellPrice then return true end
  end
  return false
end

-- True for a loaded item whose own tooltip offers no sell price. Kept for the session once certain.
Items.unpriced = setmetatable({}, { __index = function(cache, id)
  if not C_Item.GetItemInfo(id) then return request(id) end
  local data = C_TooltipInfo.GetItemByID(id)
  if not data then return nil end
  local priced = sellLine(data)
  sellLineSeen = sellLineSeen or priced
  -- A missing line only means something once the client has shown that it lists sell prices at all.
  if not sellLineSeen then return nil end
  cache[id] = not priced
  return cache[id]
end })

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
