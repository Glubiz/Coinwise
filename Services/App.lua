local addonName, ns = ...

local App = {}
ns.App = App

-- Stranglethorn Vale, Tanaris and Winterspring hold the neutral auction houses.
local NEUTRAL = { [1434] = true, [1446] = true, [1452] = true }
local reminded = {}
local openKey
local planned, plannedFor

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

function App.pricing()
  return ns.Pricing.new({ market = ns.DB.market(App.db, App.marketKey()), items = App.db.items,
    day = App.day(), now = time() })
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
  if openKey ~= App.marketKey(true) then ns.Events.fire("DATA_CHANGED") end
end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  local closed = openKey
  openKey = nil
  if closed and closed ~= App.marketKey(true) then ns.Events.fire("DATA_CHANGED") end
end)

local function forget()
  plannedFor = nil
end
ns.Events.listen("DATA_CHANGED", forget)
ns.Events.listen("LIVE_PRICE", forget)

ns.Events.listen("SCAN_DONE", function()
  remind()
  ns.Events.fire("DATA_CHANGED")
end)
