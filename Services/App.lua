local addonName, ns = ...

local App = {}
ns.App = App

-- Stranglethorn Vale, Tanaris and Winterspring hold the neutral auction houses.
local NEUTRAL = { [1434] = true, [1446] = true, [1452] = true }
local reminded = {}
local openKey
local planned, plannedFor
local counts, announced = {}, nil
local redrawQueued, moneyMissed, trimQueued = false, false, false
local posting
local merchantBuys = {}
-- Reagents crafted away that the bag counts may not show yet.
local used = {}
local MERCHANT_SECONDS = 10
local MONEY_SECONDS = 5
-- The game removes goods and reports why in no fixed order, so a paid record waits before it shrinks.
local TRIM_SECONDS = 3

function App.day(t)
  t = t or time()
  local here = date("*t", t)
  here.isdst = false
  local offset = time(here) - time(date("!*t", t))
  return math.floor((t + offset) / 86400)
end

-- home: the faction market. The neutral one only counts while its auction house is open.
function App.marketKey(home)
  local faction = UnitFactionGroup("player")
  if not home and ns.Scanner.isOpen() and NEUTRAL[C_Map.GetBestMapForUnit("player") or 0] then faction = "Blackwater" end
  return GetCurrentRegion() .. "-" .. GetRealmName() .. "-" .. faction
end

function App.char()
  local char = ns.DB.char(App.db, GetRealmName() .. "-" .. UnitName("player"))
  char.level = UnitLevel("player")
  if not char.holdings or char.paid or char.bought then ns.Holdings.migrate(char, App.marketKey(true)) end
  return char
end

-- Bags, bank, reagent bank and account bank.
local function carried(itemID)
  return C_Item.GetItemCount(itemID, true, false, true, true)
end

-- Purchases and returned auctions wait in the mail, where the client does not count them.
local function inMail(itemID)
  local total = 0
  for _, records in pairs(App.char().holdings) do
    total = total + (records[itemID] and records[itemID].mail or 0)
  end
  return total
end

local function holdings(key)
  local all = App.char().holdings
  all[key] = all[key] or {}
  return all[key]
end

-- The market whose records list the item; the faction one otherwise.
local function listedIn(itemID)
  local home = App.marketKey(true)
  for key, records in pairs(App.char().holdings) do
    local listed = records[itemID] and records[itemID].listed or 0
    local atHome = App.char().holdings[home]
    if listed > 0 and (key == home or not (atHome and atHome[itemID] and (atHome[itemID].listed or 0) > 0)) then
      return records
    end
  end
  return holdings(home)
end

local owned = setmetatable({}, { __index = function(_, itemID)
  counts[itemID] = counts[itemID] or carried(itemID) + inMail(itemID)
  return counts[itemID]
end })

function App.pricing()
  local key, all = App.marketKey(), App.char().holdings
  return ns.Pricing.new({ market = ns.DB.market(App.db, key), items = App.db.items,
    day = App.day(), now = time(), owned = owned, paid = ns.Holdings.merged(all), invested = ns.Holdings.invested(all),
    money = GetMoney(),
    vendorSeen = App.db.vendorSeen, unpriced = ns.Items.unpriced, neutral = key:find("Blackwater$") ~= nil })
end

function App.context(minutes)
  local char = App.char()
  local place = ns.Waypoint.here()
  return { level = char.level, professions = char.professions, zone = place and place.zone,
    minutes = minutes or App.db.settings.minutes }
end

local function farms()
  local all = {}
  for _, farm in ipairs(ns.FarmData or {}) do all[#all + 1] = farm end
  for _, key in ipairs(ns.Stats.sortedKeys(App.db.customFarms)) do all[#all + 1] = App.db.customFarms[key] end
  return all
end

-- GetTime only moves between frames, so windows redrawing after one change share the result.
function App.plays(mode, minutes)
  mode, minutes = mode or App.db.settings.mode, minutes or App.db.settings.minutes
  local request = GetTime() .. mode .. ":" .. minutes
  if plannedFor == request then return planned end
  local ctx = App.context(minutes)
  planned = ns.Ranker.plays({ P = App.pricing(), char = App.char(), farms = farms(), ownFarms = App.db.farms,
    mode = mode, minutes = ctx.minutes, ctx = ctx, now = time() })
  plannedFor = request
  return planned
end

function App.discoveries()
  local P = App.pricing()
  return ns.Scout.find({ P = P, market = P.market, day = P.day, char = App.char(), merchants = App.db.merchants,
    observed = App.db.observed, farms = farms() })
end

local function reminderText(P, itemID, reminder)
  local name = P:name(itemID)
  if reminder.weekday then
    if reminder.weekday ~= ns.History.weekday(P.day) then return nil end
    return "today is the day you chose for " .. name .. "."
  end
  local low = P:low(itemID)
  if not low then return nil end
  local limit = reminder.below or reminder.above
  if reminder.below and low > limit then return nil end
  if reminder.above and low < limit then return nil end
  return name .. " was " .. ns.Format.money(low) .. " at the last scan, " ..
    (reminder.below and "at or under " or "at or over ") .. ns.Format.money(limit) .. "."
end

local function remind()
  local P = App.pricing()
  for itemID, reminder in pairs(App.db.reminders) do
    local text = not reminded[itemID] and reminderText(P, itemID, reminder)
    if text then
      reminded[itemID] = true
      print("Coinwise: " .. text)
    end
  end
end

ns.Events.on("ADDON_LOADED", function(name)
  if name ~= addonName then return end
  CoinwiseDB = ns.DB.init(CoinwiseDB)
  App.db = CoinwiseDB
end)

ns.Events.on("PLAYER_LOGIN", function()
  ns.DB.trim(App.db, App.day(), time())
  remind()
end)

ns.Events.on("AUCTION_HOUSE_SHOW", function()
  openKey = App.marketKey()
  if moneyMissed or openKey ~= App.marketKey(true) then ns.Events.fire("DATA_CHANGED") end
  moneyMissed = false
end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  local closed = openKey
  openKey = nil
  if closed and closed ~= App.marketKey(true) then ns.Events.fire("DATA_CHANGED") end
end)

local function forget()
  plannedFor = nil
end

-- Recounts what is owned on the next look and tells the windows.
local function changed()
  counts = {}
  forget()
  ns.Events.fire("DATA_CHANGED")
end

local function settle()
  for _, records in pairs(App.char().holdings) do ns.Holdings.settle(records, carried, time()) end
end

local function trim(check)
  return ns.Holdings.trim(App.char().holdings, carried, check)
end

ns.Events.listen("BUY_DONE", function(itemID, qty, total)
  trim()
  ns.Holdings.buy(holdings(App.marketKey()), itemID, qty, total, carried(itemID), time())
  counts[itemID] = nil
  forget()
end)

ns.Events.listen("AUCTION_SOLD", function(itemID, qty, proceeds)
  ns.Holdings.sale(App.char().holdings, listedIn(itemID), itemID, qty, proceeds)
  forget()
end)

ns.Events.listen("AUCTION_RETURNED", function(itemID, qty, kind)
  ns.Holdings.returned(listedIn(itemID), itemID, qty, kind, carried(itemID), time())
  counts[itemID] = nil
  forget()
end)

ns.Events.listen("VENDOR_SOLD", function(itemID, qty, proceeds)
  ns.Holdings.vendored(App.char().holdings, itemID, qty, proceeds)
  forget()
end)

-- The created event names no item, so the post call is remembered for it.
local function post(location, _, qty)
  posting = { itemID = C_Item.GetItemID(location), qty = qty }
end

hooksecurefunc(C_AuctionHouse, "PostItem", post)
hooksecurefunc(C_AuctionHouse, "PostCommodity", post)

ns.Events.on("AUCTION_HOUSE_AUCTION_CREATED", function()
  if not posting then return end
  ns.Items.get(posting.itemID)
  ns.Holdings.post(holdings(App.marketKey()), posting.itemID, posting.qty, time())
  posting = nil
  changed()
end)

ns.Events.on("OWNED_AUCTIONS_UPDATED", function()
  local active = {}
  for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
    if auction.status == Enum.AuctionStatus.Active then
      local itemID = auction.itemKey.itemID
      active[itemID] = (active[itemID] or 0) + auction.quantity
    end
  end
  local records, raised = holdings(App.marketKey()), false
  for itemID, qty in pairs(active) do raised = ns.Holdings.seen(records, itemID, qty, time()) or raised end
  if raised then changed() end
end)

ns.Events.on("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
  if unit ~= "player" or ns.Events.secret(spellID) then return end
  local recipe = App.char().recipes[spellID]
  if not recipe then return end
  ns.Holdings.craft(App.char().holdings, holdings(App.marketKey()), recipe,
    function(itemID) return carried(itemID) - (used[itemID] or 0) end)
  for _, reagent in ipairs(recipe.reagents) do used[reagent[1]] = (used[reagent[1]] or 0) + reagent[2] end
  forget()
end)

-- A merchant purchase counts once the gold is gone. Vendor goods are counted from the bags instead.
hooksecurefunc("BuyMerchantItem", function(index, quantity)
  local info, itemID = C_MerchantFrame.GetItemInfo(index), GetMerchantItemID(index)
  if not info or not itemID or ns.VendorGoods[itemID] or info.price <= 0 then return end
  local qty = quantity or info.stackCount
  merchantBuys[#merchantBuys + 1] = { itemID = itemID, qty = qty,
    cost = math.floor(info.price * qty / info.stackCount), money = GetMoney(), t = GetTime() }
end)

local function confirmMerchantBuys()
  while merchantBuys[1] do
    local buy = merchantBuys[1]
    local paid = GetMoney() <= buy.money - buy.cost
    if not paid and GetTime() - buy.t <= MERCHANT_SECONDS then return end
    table.remove(merchantBuys, 1)
    if paid then
      ns.Holdings.add(holdings(App.marketKey()), buy.itemID, buy.qty, buy.cost)
      for _, later in ipairs(merchantBuys) do later.money = later.money - buy.cost end
      forget()
    end
  end
end

ns.Events.on("BAG_UPDATE_DELAYED", function()
  used = {}
  settle()
  ns.Holdings.assume(App.char().holdings, holdings(App.marketKey()), ns.VendorGoods, carried)
  if not trimQueued and trim(true) then
    trimQueued = true
    C_Timer.After(TRIM_SECONDS, function()
      trimQueued = false
      if trim() then changed() end
    end)
  end
  local differs = false
  for itemID, count in pairs(counts) do
    if carried(itemID) + inMail(itemID) ~= count then differs = true end
  end
  if not differs then return end
  counts = {}
  forget()
  if announced == GetTime() then return end
  announced = GetTime()
  ns.Events.fire("DATA_CHANGED")
end)

-- Planning is slow enough to hitch while looting, so only an open auction house redraws for coins.
-- One redraw covers a few seconds of them; a closed one catches up when it opens.
ns.Events.on("PLAYER_MONEY", function()
  confirmMerchantBuys()
  forget()
  if not ns.Scanner.isOpen() then
    moneyMissed = true
    return
  end
  if redrawQueued then return end
  redrawQueued = true
  C_Timer.After(MONEY_SECONDS, function()
    redrawQueued = false
    ns.Events.fire("DATA_CHANGED")
  end)
end)

ns.Events.listen("DATA_CHANGED", forget)
ns.Events.listen("LIVE_PRICE", forget)

ns.Events.listen("SCAN_DONE", function()
  remind()
  ns.Events.fire("DATA_CHANGED")
end)
