local _, ns = ...

local DB = {}
ns.DB = DB

local SALES_SECONDS = 30 * 86400
local OBSERVED_LIMIT = 400

local function fill(target, defaults)
  for key, value in pairs(defaults) do
    if target[key] == nil then target[key] = value end
  end
  return target
end

function DB.init(saved)
  local db = fill(saved or {}, {
    version = 1, markets = {}, items = {}, chars = {}, farms = {}, reminders = {}, settings = {},
    customFarms = {}, observed = {}, merchants = {}, vendorSeen = {}, vendorSold = {},
    dungeonBosses = {},
  })
  fill(db.settings, { mode = "town", minutes = 60, minimapAngle = 225 })
  return db
end

function DB.market(db, key)
  db.markets[key] = db.markets[key] or { latest = {}, history = {}, sales = {}, seenMail = {} }
  return db.markets[key]
end

function DB.char(db, key)
  db.chars[key] = db.chars[key] or { professions = {}, recipes = {}, cooldowns = {} }
  return db.chars[key]
end

local function trimMarket(market, day, now)
  for itemID, days in pairs(market.history) do
    for stored in pairs(days) do
      if stored <= day - ns.History.DAYS then days[stored] = nil end
    end
    if not next(days) then market.history[itemID] = nil end
  end
  for itemID, sales in pairs(market.sales) do
    local kept = {}
    for _, sale in ipairs(sales) do
      if sale.t >= now - SALES_SECONDS then kept[#kept + 1] = sale end
    end
    market.sales[itemID] = #kept > 0 and kept or nil
  end
end

-- Returned auctions and cheap sales, created when the first one happens.
local function trimLessons(market, now)
  for itemID, misses in pairs(market.misses or {}) do
    for i = #misses, 1, -1 do
      if misses[i].t < now - SALES_SECONDS then table.remove(misses, i) end
    end
    if #misses == 0 then market.misses[itemID] = nil end
  end
  for itemID, cheap in pairs(market.cheap or {}) do
    if cheap.t < now - SALES_SECONDS then market.cheap[itemID] = nil end
  end
end

local function trimObserved(observed)
  local ids = {}
  for npcID in pairs(observed) do ids[#ids + 1] = npcID end
  if #ids <= OBSERVED_LIMIT then return end
  table.sort(ids, function(a, b)
    local seenA, seenB = observed[a].t or 0, observed[b].t or 0
    if seenA ~= seenB then return seenA > seenB end
    return a < b
  end)
  for i = OBSERVED_LIMIT + 1, #ids do observed[ids[i]] = nil end
end

function DB.trim(db, day, now)
  for _, market in pairs(db.markets) do
    trimMarket(market, day, now)
    trimLessons(market, now)
  end
  for _, char in pairs(db.chars) do
    if char.profit then ns.Ledger.trim(char.profit, day, now) end
    ns.Keep.repair(char)
    ns.Runs.mend(char)
    if type(char.read) ~= "table" then char.read = nil end
    if type(char.salt) ~= "table" or type(char.salt.ready) ~= "number" then char.salt = nil end
    if char.pin and not ns.Pin.valid(char.pin) then char.pin = nil end
  end
  if type(db.dungeonBosses) ~= "table" then db.dungeonBosses = {} end
  for id, known in pairs(db.dungeonBosses) do
    if type(known) ~= "table" then db.dungeonBosses[id] = nil end
  end
  trimObserved(db.observed)
end
