local _, ns = ...

local Farms = {}
ns.Farms = Farms

local MEASURED_SECONDS = 600
local FARMING_SECONDS = 600
local RARE_VALUE, RARE_SEEN = 10000, 3
local SAME_ZONE_TRAVEL, OTHER_ZONE_TRAVEL = 300, 720
local GATHERING = { herb = "Herbalism", mine = "Mining" }
local VERB = { mob = "Farm", herb = "Gather", mine = "Mine" }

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
  if farm.kind ~= "mob" then
    local skill = ctx.professions and ctx.professions[GATHERING[farm.kind]]
    return skill ~= nil and skill >= farm.skill and farm.min <= level + 5
  end
  if farm.elite then return farm.max <= level - 5 end
  return farm.max <= level + 1
end

function Farms.candidates(farms, ctx)
  local result = {}
  for _, farm in ipairs(farms) do
    if reachable(farm, ctx) then result[#result + 1] = farm end
  end
  return result
end

-- Places worth a first run. The value only orders them and is never shown.
function Farms.untried(P, farms, own, ctx)
  local found = {}
  for _, farm in ipairs(Farms.candidates(farms, ctx)) do
    if not measured(own[farm.key]) then
      local value = 0
      -- Only orders the list, so a listed vendor price that nobody has paid may still help here.
      for _, itemID in ipairs(farm.drops) do value = value + math.max(Farms.value(P, itemID), P:vendor(itemID) or 0) end
      found[#found + 1] = { farm = farm, value = value }
    end
  end
  table.sort(found, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.farm.key < b.farm.key
  end)
  local result = {}
  for i, entry in ipairs(found) do result[i] = { farm = entry.farm, note = "Not measured yet" } end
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
