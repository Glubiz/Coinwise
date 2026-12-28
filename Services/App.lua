local addonName, ns = ...

local App = {}
ns.App = App

-- Stranglethorn Vale, Tanaris and Winterspring hold the neutral auction houses.
local NEUTRAL = { [1434] = true, [1446] = true, [1452] = true }
local reminded = {}
local openKey
local planned, plannedFor
local counts, announced = {}, nil
local redrawQueued, moneyMissed = false, false
local MONEY_SECONDS = 5
local MAIL_SECONDS = 30 * 86400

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
  return char
end

-- Bags, bank, reagent bank and account bank.
local function carried(itemID)
  return C_Item.GetItemCount(itemID, true, false, true, true)
end

-- Purchases wait in the mail, where the client does not count them.
local function inMail(itemID)
  local bought = App.char().bought
  return bought and bought[itemID] and bought[itemID].qty or 0
end

local owned = setmetatable({}, { __index = function(_, itemID)
  counts[itemID] = counts[itemID] or carried(itemID) + inMail(itemID)
  return counts[itemID]
end })

function App.pricing()
  local key, paid = App.marketKey(), App.char().paid
  return ns.Pricing.new({ market = ns.DB.market(App.db, key), items = App.db.items,
    day = App.day(), now = time(), owned = owned, paid = paid and paid[key], money = GetMoney(),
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

-- A purchase leaves the mail count as the bags grow by it.
local function settleMail()
  local bought = App.char().bought or {}
  for itemID, entry in pairs(bought) do
    local have = carried(itemID)
    entry.qty = entry.qty - math.max(0, have - entry.had)
    entry.had = have
    if entry.qty <= 0 or time() - entry.t > MAIL_SECONDS then bought[itemID] = nil end
  end
end

-- A paid price covers only units you still have, so it never outlives the goods.
local function trimPaid()
  for _, records in pairs(App.char().paid or {}) do
    for itemID, record in pairs(records) do
      record.qty = math.min(record.qty, carried(itemID) + inMail(itemID))
      if record.qty <= 0 then records[itemID] = nil end
    end
  end
end

local function remember(itemID, qty, total)
  trimPaid()
  local char, key = App.char(), App.marketKey()
  char.paid = char.paid or {}
  char.paid[key] = char.paid[key] or {}
  local record = char.paid[key][itemID] or { qty = 0, unit = 0 }
  record.unit = (record.unit * record.qty + total) / (record.qty + qty)
  record.qty = record.qty + qty
  char.paid[key][itemID] = record
end

ns.Events.listen("BUY_DONE", function(itemID, qty, total)
  remember(itemID, qty, total)
  local char = App.char()
  char.bought = char.bought or {}
  local entry = char.bought[itemID] or { qty = 0, had = carried(itemID) }
  entry.qty, entry.t = entry.qty + qty, time()
  char.bought[itemID] = entry
  counts[itemID] = nil
  forget()
end)

ns.Events.on("BAG_UPDATE_DELAYED", function()
  settleMail()
  trimPaid()
  local changed = false
  for itemID, count in pairs(counts) do
    if carried(itemID) + inMail(itemID) ~= count then changed = true end
  end
  if not changed then return end
  counts = {}
  forget()
  if announced == GetTime() then return end
  announced = GetTime()
  ns.Events.fire("DATA_CHANGED")
end)

-- Planning is slow enough to hitch while looting, so only an open auction house redraws for coins.
-- One redraw covers a few seconds of them; a closed one catches up when it opens.
ns.Events.on("PLAYER_MONEY", function()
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
