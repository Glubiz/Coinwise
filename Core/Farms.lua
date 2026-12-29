local _, ns = ...

local Farms = {}
ns.Farms = Farms

local MEASURED_SECONDS = 600
local FARMING_SECONDS = 600
local RARE_VALUE, RARE_SEEN = 10000, 3
local SAME_ZONE_TRAVEL, OTHER_ZONE_TRAVEL = 300, 720
-- Skill line IDs, with the English names that older saved data is keyed by.
local PROFESSIONS = { [129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy",
  [182] = "Herbalism", [185] = "Cooking", [186] = "Mining", [197] = "Tailoring", [202] = "Engineering",
  [333] = "Enchanting", [356] = "Fishing", [393] = "Skinning" }
local GATHERING = { herb = 182, mine = 186, skin = 393, fish = 356 }
Farms.GATHERING = GATHERING
local VERB = { mob = "Farm", herb = "Gather", mine = "Mine", skin = "Skin", fish = "Fish" }
-- A farm this far below the player's level no longer fits them well.
local BELOW = 5

-- The player's rank in a profession: by the saved skill line of each name, else by the English name.
function Farms.skill(ctx, line)
  local ranks = ctx.professions or {}
  for name, saved in pairs(ctx.skillLines or {}) do
    if saved == line then return ranks[name] end
  end
  return ranks[PROFESSIONS[line]]
end

-- The skill line of an English profession name, for a client that gives none.
function Farms.line(name)
  for line, english in pairs(PROFESSIONS) do
    if english == name then return line end
  end
end

-- Expected copper for one unit: the auction, but never less than a vendor is known to pay. 0 when unknown.
function Farms.value(P, itemID)
  local vendor = P:vendorFloor(itemID)
  local price = P:sell(itemID)
  if not price then return vendor end
  return math.max(vendor, P:net(itemID, price, 1))
end

local function measured(own)
  return own ~= nil and own.seconds >= MEASURED_SECONDS
end

function Farms.estimate(P, farm, own, ctx)
  if not measured(own) then return nil end
  local travel = farm.zone == ctx.zone and SAME_ZONE_TRAVEL or OTHER_ZONE_TRAVEL
  local seconds = (ctx.minutes or 60) * 60
  local farming = seconds - travel
  if farming < FARMING_SECONDS then return nil end

  -- Measured loot is scaled to the farming left after the trip.
  local scale = farming / own.seconds
  local coin = own.money * scale
  local drops, rare, total, unpriced = {}, {}, coin, 0
  for itemID, n in pairs(own.loot) do
    local value = Farms.value(P, itemID)
    if value > RARE_VALUE and n < RARE_SEEN then
      rare[#rare + 1] = { itemID = itemID, seen = n, value = value }
    elseif value == 0 then
      unpriced = unpriced + 1
    else
      local units = n * scale
      local sold = math.min(units, P:demand(itemID))
      local copper = sold * value + (units - sold) * P:vendorFloor(itemID)
      drops[#drops + 1] = { itemID = itemID, units = units, copper = copper }
      total = total + copper
    end
  end
  local gain = math.floor(total)
  if gain <= 0 and unpriced == 0 then return nil end

  table.sort(drops, function(a, b)
    if a.copper ~= b.copper then return a.copper > b.copper end
    return a.itemID < b.itemID
  end)
  table.sort(rare, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.itemID < b.itemID
  end)

  local sum, rest = {}, 0
  for i, drop in ipairs(drops) do
    if i <= 3 then
      sum[i] = { label = P:name(drop.itemID), copper = math.floor(drop.copper) }
    else
      rest = rest + drop.copper
    end
  end
  if rest > 0 then sum[#sum + 1] = { label = "Other drops", copper = math.floor(rest) } end
  if own.money > 0 then sum[#sum + 1] = { label = "Coin", copper = math.floor(coin) } end

  local top = drops[1]
  local gph = math.floor(gain * 3600 / seconds)
  local confidence, spread, lead = "some", 0.3, "Less sure."
  if own.runs >= 3 then confidence, spread, lead = "own", 0.15, "Fairly sure." end
  local coins = math.floor(coin * 3600 / seconds)
  local split = ns.Format.split(coins, math.max(0, gph - coins))
  if unpriced > 0 then split = split .. ". " .. ns.Format.unpriced(unpriced) end
  local reason = ("Measured over %d min of your own farming, plus %d min of travel."):format(own.seconds / 60, travel / 60)
  if top then reason = reason .. " Most of the value is " .. P:name(top.itemID) .. "." end

  return { id = "farm:" .. farm.key, kind = farm.kind, title = VERB[farm.kind] .. " " .. farm.name .. " in " .. farm.zone,
    reason = reason, itemID = top and top.itemID, qty = top and math.floor(top.units), gain = gain, seconds = seconds,
    gph = gph, low = math.floor(gph * (1 - spread) + 0.5), high = math.floor(gph * (1 + spread) + 0.5), confidence = confidence,
    sure = lead .. " Based on " .. own.runs .. (own.runs == 1 and " run" or " runs") .. " of your own here.",
    town = false, farm = farm, buys = {}, sum = sum, rare = rare, split = split }
end

local function reachable(farm, ctx)
  local level = ctx.level or 0
  if farm.faction and ctx.faction and farm.faction ~= ctx.faction then return false end
  if farm.kind ~= "mob" then
    local rank = Farms.skill(ctx, GATHERING[farm.kind])
    if not rank or rank < farm.skill then return false end
    -- Skinning and `kills` farms follow the mob rules below; the rest only needs a zone you can walk.
    if farm.kind ~= "skin" and not farm.kills then return farm.min <= level + 5 end
  end
  if farm.elite and not farm.group then return farm.max <= level - 5 end
  return farm.max <= level + 1
end

function Farms.candidates(farms, ctx)
  local result = {}
  for _, farm in ipairs(farms) do
    if reachable(farm, ctx) then result[#result + 1] = farm end
  end
  return result
end

-- Best first: your level, a timed report over a worked out one over none, its low end, professions that add to the
-- farm, this zone, then today's value.
local FIT = { "level", "report", "low", "also", "here", "value" }

local function fitsBetter(a, b)
  for _, field in ipairs(FIT) do
    if a[field] ~= b[field] then return a[field] > b[field] end
  end
  return a.farm.key < b.farm.key
end

-- Places worth a first run. The value only orders them and is never shown.
function Farms.untried(P, farms, own, ctx)
  local found = {}
  for _, farm in ipairs(Farms.candidates(farms, ctx)) do
    if not measured(own[farm.key]) then
      local value, also = 0, {}
      -- Only orders the list, so a listed vendor price that nobody has paid may still help here.
      for _, itemID in ipairs(farm.drops) do value = value + math.max(Farms.value(P, itemID), P:vendor(itemID) or 0) end
      for _, line in ipairs(farm.also or {}) do
        if Farms.skill(ctx, line) then also[#also + 1] = PROFESSIONS[line] end
      end
      local reported = farm.reported
      found[#found + 1] = { farm = farm, names = also, also = #also, value = value,
        report = not reported and 0 or reported.estimated and 1 or 2,
        level = farm.max >= (ctx.level or 0) - BELOW and 1 or 0,
        here = farm.zone == ctx.zone and 1 or 0,
        low = reported and reported.low or 0 }
    end
  end
  table.sort(found, fitsBetter)

  local result = {}
  for i, entry in ipairs(found) do
    result[i] = { farm = entry.farm, note = "Not measured yet", also = entry.names[1] and entry.names or nil }
  end
  return result
end

local function uses(farm, line)
  if GATHERING[farm.kind] == line then return true end
  for _, other in ipairs(farm.also or {}) do
    if other == line then return true end
  end
  return false
end

local function byPlay(a, b)
  local first, second = a.play and a.play.gph or 0, b.play and b.play.gph or 0
  if first ~= second then return first > second end
  return a.farm.key < b.farm.key
end

-- The player's farms for one skill line, best first: measured ones, each with its play when the time allows one,
-- then the rest as in `untried`.
function Farms.forSkill(P, farms, own, ctx, line)
  if not Farms.skill(ctx, line) then return {} end
  local result, rest = {}, {}
  for _, farm in ipairs(Farms.candidates(farms, ctx)) do
    if uses(farm, line) then
      if measured(own[farm.key]) then
        result[#result + 1] = { farm = farm, play = Farms.estimate(P, farm, own[farm.key], ctx) }
      else
        rest[#rest + 1] = farm
      end
    end
  end
  table.sort(result, byPlay)
  for _, entry in ipairs(Farms.untried(P, rest, own, ctx)) do result[#result + 1] = entry end
  return result
end

-- place = {mapID=,zone=,subzone=,x=,y=}
function Farms.custom(place, ctx)
  local name = place.zone or "map " .. place.mapID
  if place.subzone and place.subzone ~= "" then name = place.subzone end
  local level = ctx.level or 1
  return { key = "custom:" .. place.mapID .. ":" .. name, kind = "mob", name = name, zone = place.zone or name,
    mapID = place.mapID, x = place.x, y = place.y, min = level, max = level, elite = false, drops = {} }
end
