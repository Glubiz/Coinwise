-- A small fake of the game APIs Coinwise uses. It proves the logic, not the client.
local Mock = {}

local SERVICES = { "Events", "Items", "ScanLog", "Scanner", "Buyer", "Professions", "Mail", "Waypoint", "LootTracker",
  "Merchant", "Dungeon", "DungeonRuns", "App", "Pins" }
local CORE = { "Stats", "Format", "Ladder", "History", "Patterns", "Pricing", "Deals", "Farms", "Session", "Runs",
  "Ranker", "Scout", "DB", "Holdings", "Ledger", "Seller", "Keep", "Cooldowns", "Pin", "Trades" }

local function install(m)
  local frames = {}
  _G.CreateFrame = function()
    local frame = { events = {}, scripts = {} }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(name, fn) self.scripts[name] = fn end
    frames[#frames + 1] = frame
    return frame
  end

  function m.fire(event, ...)
    for _, frame in ipairs(frames) do
      if frame.events[event] then frame.scripts.OnEvent(frame, event, ...) end
    end
  end

  -- One rendered frame, `seconds` later.
  function m.update(seconds)
    m.clock = m.clock + (seconds or 0.02)
    m.now = m.now + (seconds or 0.02)
    for _, frame in ipairs(frames) do
      if frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, seconds or 0.02) end
    end
  end

  function m.advance(seconds)
    m.clock = m.clock + seconds
    m.now = m.now + seconds
  end

  _G.time = function(t) if t then return os.time(t) end return math.floor(m.now) end
  _G.date = os.date
  _G.GetTime = function() return m.clock end
  _G.debugprofilestop = function() return m.ms end
  -- Only the addon's chat lines are captured; the test runner keeps printing.
  CoinwisePrint = CoinwisePrint or print
  _G.print = function(text, ...)
    if type(text) ~= "string" or text:sub(1, 10) ~= "Coinwise: " then return CoinwisePrint(text, ...) end
    m.printed[#m.printed + 1] = text
  end

  _G.issecretvalue = function(v) return type(v) == "table" and v.secret == true end

  _G.hooksecurefunc = function(object, name, hook)
    if type(object) == "string" then object, name, hook = _G, object, name end
    local original = object[name]
    object[name] = function(...)
      original(...)
      hook(...)
    end
  end

  local function call(name, ...)
    m.calls[#m.calls + 1] = { name, ... }
  end

  function m.count(name)
    local n = 0
    for _, entry in ipairs(m.calls) do
      if entry[1] == name then n = n + 1 end
    end
    return n
  end

  _G.C_AuctionHouse = {
    IsThrottledMessageSystemReady = function() return m.throttleReady end,
    ReplicateItems = function() call("ReplicateItems") end,
    GetNumReplicateItems = function() return #m.rows end,
    GetReplicateItemInfo = function(index)
      m.ms = m.ms + m.rowMs
      m.reads = m.reads + 1
      local row = m.rows[index + 1]
      if not row then return nil end
      return row.name or "x", nil, row[2], 1, true, 1, nil, 0, 0, row[3], 0, nil, nil, row.owner, row.owner, 0, row[1],
        row.name ~= ""
    end,
    MakeItemKey = function(itemID) return { itemID = itemID } end,
    GetItemKeyInfo = function(key) return m.keyInfo[key.itemID] end,
    SendSearchQuery = function(key) call("SendSearchQuery", key.itemID) end,
    GetNumCommoditySearchResults = function() return #m.search end,
    GetCommoditySearchResultInfo = function(_, i) return m.search[i] end,
    HasFullCommoditySearchResults = function() return m.fullSearch end,
    RequestMoreCommoditySearchResults = function(id) call("RequestMoreCommoditySearchResults", id) end,
    StartCommoditiesPurchase = function(id, qty) call("StartCommoditiesPurchase", id, qty) end,
    ConfirmCommoditiesPurchase = function(id, qty) call("ConfirmCommoditiesPurchase", id, qty) end,
    CancelCommoditiesPurchase = function() call("CancelCommoditiesPurchase") end,
    GetQuoteDurationRemaining = function() return m.quoteSeconds end,
    PostItem = function() end,
    PostCommodity = function() end,
    GetOwnedAuctions = function() return m.auctions end,
  }

  _G.C_Container = {
    GetItemCooldown = function(id)
      local cooldown = m.itemCooldowns[id]
      if cooldown then return cooldown[1], cooldown[2], 1 end
      return 0, 0, 1
    end,
    GetContainerNumSlots = function(bag) return bag == 0 and math.max(m.backpack, #m.slots) or 0 end,
    GetContainerItemInfo = function(_, slot) return m.slots[slot] end,
    UseContainerItem = function() end,
    PickupContainerItem = function(_, slot) m.cursor = not m.cursor and m.slots[slot] and m.slots[slot].itemID or nil end,
  }
  _G.PickupMerchantItem = function() m.cursor = nil end
  _G.BuyMerchantItem = function() end
  _G.BuybackItem = function() end
  _G.ClearCursor = function() m.cursor = nil end
  _G.GetCursorInfo = function() if m.cursor then return "item", m.cursor end end
  _G.ERR_VENDOR_NOT_INTERESTED = "The merchant doesn't want that item."
  _G.GetNumBuybackItems = function() return #m.buyback end
  _G.GetBuybackItemInfo = function(i) return "x", nil, m.buyback[i].price, m.buyback[i].qty end
  _G.C_TooltipInfo = {
    GetItemByID = function(id)
      call("GetItemByID", id)
      return { lines = m.tooltips[id] or { { type = 11 } } }
    end,
  }

  _G.C_Spell = { GetSpellInfo = function(id) return m.spells[id] end }

  _G.C_Item = {
    GetItemID = function(location) return location.itemID end,
    GetItemCount = function(id) return m.bags[id] or 0 end,
    GetItemInfo = function(id)
      local item = m.itemInfo[id]
      if not item then return nil end
      return item.name, nil, 1, 1, 1, "", "", item.stack or 20, "", 0, item.vendor or 1, 7, 0, item.bind or 0
    end,
    GetItemInfoInstant = function(id)
      local item = m.itemInfo[id] or {}
      return id, nil, nil, nil, nil, item.class or (item.stack == 1 and 4 or 7), 0
    end,
    GetItemIconByID = function(id) return m.icons[id] end,
    GetItemQualityByID = function(id) return m.quality[tonumber(id) or tonumber(id:match("item:(%d+)"))] end,
    GetItemQualityColor = function(quality)
      local rgb = ({ [0] = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 0.12, 1, 0 }, { 0, 0.44, 0.87 },
        { 0.64, 0.21, 0.93 } })[quality]
      return rgb[1], rgb[2], rgb[3], "ffffffff"
    end,
    RequestLoadItemDataByID = function(id) call("RequestLoadItemDataByID", id) end,
  }

  _G.C_TradeSkillUI = {
    IsDataSourceChanging = function() return false end,
    IsTradeSkillGuild = function() return m.guildWindow end,
    IsNPCCrafting = function() return false end,
    GetBaseProfessionInfo = function() return { professionName = m.openProfession } end,
    GetFilteredRecipeIDs = function()
      local ids = {}
      for id in pairs(m.recipes) do ids[#ids + 1] = id end
      table.sort(ids)
      return ids
    end,
    GetRecipeInfo = function(id) return m.recipes[id].info end,
    GetRecipeSchematic = function(id) return m.recipes[id].schematic end,
    GetRecipeCooldown = function(id) return m.recipes[id].cooldown, false, 0, 0 end,
    CraftRecipe = function(id, n) call("CraftRecipe", id, n) end,
  }

  _G.GetProfessions = function() return 1, nil, 2 end
  _G.GetProfessionInfo = function(i)
    local skill = m.skills[i]
    return skill[1], nil, skill[2], 300, 0, 0, skill[3]
  end

  _G.GetCurrentRegion = function() return 3 end
  _G.GetRealmName = function() return "Realm" end
  _G.UnitFactionGroup = function() return "Horde" end
  _G.UnitName = function(unit) if unit == "player" then return "Tester", m.surname end return m.unitName[unit] end
  _G.UnitGUID = function(unit) return m.unitGUID[unit] end
  _G.UnitLevel = function() return m.level end
  _G.GetMoney = function() return m.money end
  -- As in the client's FormattingUtil.lua: a coin picture after each part that is not zero.
  _G.GetMoneyString = function(copper, separateThousands)
    local parts = {}
    local function part(n, letter, coin)
      if separateThousands then n = tostring(n):reverse():gsub("(%d%d%d)(%d)", "%1,%2"):reverse() end
      parts[#parts + 1] = n .. (m.colorblind and letter or "|TInterface\\MoneyFrame\\UI-" .. coin .. "Icon:0:0:2:0|t")
    end
    local gold, silver = math.floor(copper / 10000), math.floor(copper / 100) % 100
    if gold > 0 then part(gold, "g", "Gold") end
    if silver > 0 then part(silver, "s", "Silver") end
    if copper % 100 > 0 or #parts == 0 then part(copper % 100, "c", "Copper") end
    return table.concat(parts, " ")
  end
  m.timers = {}
  _G.C_Timer = { After = function(seconds, fn) m.timers[#m.timers + 1] = { seconds, fn } end }
  _G.IsInInstance = function() return m.instance end
  _G.GetInstanceInfo = function()
    return m.place.name, m.place.kind, 1, "Normal", 5, 0, false, m.place.id, 5
  end
  _G.IsMouseButtonDown = function() return m.mouseDown == true end
  _G.UnitIsDeadOrGhost = function() return m.dead end
  _G.GetRepairAllCost = function() return m.repairCost, true end
  _G.GetNumGroupMembers = function() return m.group end
  _G.GetInventoryItemID = function(_, slot) return m.worn[slot] end
  _G.LOOT_ITEM_SELF = "You receive loot: %s."
  _G.LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
  _G.INSTANCE_RESET_SUCCESS = "%s has been reset."
  _G.GetSubZoneText = function() return m.subzone end

  _G.Enum = { UIMapType = { Zone = 3 }, TooltipDataLineType = { SellPrice = 11 },
    AuctionStatus = { Active = 0, Sold = 1 } }
  _G.C_Map = {
    GetBestMapForUnit = function() return m.mapID end,
    GetMapInfo = function(id) return { mapID = id, name = m.zones[id] } end,
    GetPlayerMapPosition = function() return m.position end,
    GetMapChildrenInfo = function()
      local maps = {}
      for id, name in pairs(m.zones) do maps[#maps + 1] = { mapID = id, name = name } end
      return maps
    end,
    CanSetUserWaypointOnMap = function() return true end,
    SetUserWaypoint = function(point)
      call("SetUserWaypoint", point)
      return true
    end,
  }
  _G.UiMapPoint = { CreateFromCoordinates = function(mapID, x, y) return { uiMapID = mapID, x = x, y = y } end }

  _G.GetInboxNumItems = function() return #m.inbox end
  _G.AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
  _G.AUCTION_REMOVED_MAIL_SUBJECT = "Auction canceled: %s"
  _G.GetInboxHeaderInfo = function(i)
    return nil, nil, nil, m.inbox[i].subject or "", 0, 0, m.inbox[i].daysLeft
  end
  _G.GetInboxItem = function(i, slot)
    local item = (m.inbox[i].items or {})[slot]
    if item then return "x", item[1], nil, item[2] end
  end
  _G.GetInboxInvoiceInfo = function(i)
    local mail = m.inbox[i]
    if mail.items then return nil end
    return mail.kind or "seller", mail.name, mail.buyer, mail.bid, mail.bid, 10, 5, 0, 0, 0, mail.count or 1
  end

  _G.GetNumLootItems = function() return #m.loot end
  _G.GetLootSlotInfo = function(i)
    local slot = m.loot[i]
    return nil, nil, 1, nil, 1, false, false, nil, false, slot.coin == true
  end
  _G.GetLootSlotLink = function(i)
    local id = m.loot[i].item
    return id and ("|Hitem:" .. id .. "::|h[x]|h") or nil
  end
  _G.GetLootSourceInfo = function(i) return unpack(m.loot[i].sources) end

  _G.GetMerchantNumItems = function() return #m.goods end
  _G.GetMerchantItemID = function(i) return m.goods[i].itemID end
  _G.C_MerchantFrame = {
    GetItemInfo = function(i) return m.goods[i] end,
    GetBuybackItemID = function(i) return m.buyback[i].id end,
  }
end

-- Loads the addon into a fresh namespace and logs in. opts.saved is CoinwiseDB.
function Mock.boot(opts)
  opts = opts or {}
  local m = { itemCooldowns = {}, now = 1800000000, clock = 100, ms = 0, rowMs = 0, reads = 0, throttleReady = true, rows = {},
    calls = {}, printed = {}, search = {}, keyInfo = {}, fullSearch = true, quoteSeconds = 30, itemInfo = {}, recipes = {},
    skills = { { "Alchemy", 100 }, { "Cooking", 50 } }, unitName = {}, unitGUID = {}, level = 30, money = 1000000000,
    instance = false, place = { name = "Azeroth", kind = "none", id = 0 }, repairCost = 250, group = 0, worn = {}, dead = false,
    subzone = "Camp", mapID = 1411, zones = { [1411] = "Durotar", [1434] = "Stranglethorn Vale" },
    position = { x = 0.5, y = 0.25 }, inbox = {}, loot = {}, goods = {}, openProfession = "Alchemy",
    guildWindow = false, auctions = {}, backpack = 16, bags = {}, spells = {}, slots = {}, buyback = {}, tooltips = {}, icons = {}, quality = {}, colorblind = false }
  install(m)
  _G.CoinwiseDB = opts.saved
  _G.AuctionHouseFrame = nil

  local paths = {}
  for _, name in ipairs(CORE) do paths[#paths + 1] = "Core/" .. name .. ".lua" end
  paths[#paths + 1] = "Data/VendorGoods.lua"
  paths[#paths + 1] = "Data/VendorRefused.lua"
  for _, name in ipairs(SERVICES) do paths[#paths + 1] = "Services/" .. name .. ".lua" end
  local ns = _G.load(paths)

  m.messages = {}
  for _, name in ipairs({ "SCAN_PROGRESS", "SCAN_DONE", "SCAN_FAILED", "LIVE_PRICE", "BUY_QUOTE", "BUY_DONE",
    "BUY_FAILED", "DATA_CHANGED", "SESSION_UPDATED",
    "DUNGEON_UPDATED" }) do
    m.messages[name] = {}
    ns.Events.listen(name, function(...) table.insert(m.messages[name], { ... }) end)
  end
  m.fire("ADDON_LOADED", "Coinwise")
  m.fire("PLAYER_LOGIN")
  return ns, m
end

return Mock
