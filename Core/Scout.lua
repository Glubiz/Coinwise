local _, ns = ...

local Scout = {}
ns.Scout = Scout

local TRUST_DAYS = 5
local SCARCE_SCANS, SCARCE_SHARE = 7, 0.5
local MOB_CORPSES, MOB_CREATURES, MOB_FACTOR = 30, 5, 1.5
local RARE_SEEN, RARE_VALUE = 3, 10000
local QUIET_PLAYS, QUIET_SHARE = 5, 0.2
local MOB_TOP, MOB_SCORE_CORPSES = 3, 100
-- Linen, wool, silk, mageweave and runecloth drop from too many creatures to identify a place.
local CLOTH = { [2589] = true, [2592] = true, [4306] = true, [4338] = true, [14047] = true }

local money = ns.Format.money

-- Auction price Scout is willing to build on: several days of it and a real market.
local function price(P, itemID)
  if P:moved(itemID) then return nil end
  local usual = P:usual(itemID)
  if not usual or usual.n < TRUST_DAYS then return nil end
  return P:sell(itemID)
end

local function named(seen)
  return seen.name or "an unnamed creature"
end

local function place(seen)
  return { name = seen.name, zone = seen.zone, mapID = seen.mapID, x = seen.x, y = seen.y }
end

-- The first recipe for each item, cooldowns aside.
local function recipesByItem(recipes)
  local byItem = {}
  for _, recipeID in ipairs(ns.Stats.sortedKeys(recipes)) do
    local recipe = recipes[recipeID]
    if not ns.Cooldowns.has(recipe) then byItem[recipe.itemID] = byItem[recipe.itemID] or recipe end
  end
  return byItem
end

-- The player's own profitable auction plays, used to judge how crowded an item is.
local function ownPlays(a)
  local plays = {}
  for _, recipeID in ipairs(ns.Stats.sortedKeys(a.char.recipes)) do
    local recipe = a.char.recipes[recipeID]
    if not ns.Cooldowns.has(recipe) and price(a.P, recipe.itemID) then
      plays[#plays + 1] = ns.Deals.craft(a.P, recipe)
    end
  end
  -- Order between flips does not matter: each item has at most one.
  for itemID in pairs(a.market.latest) do
    local flip = ns.Deals.flip(a.P, itemID)
    plays[#plays + 1] = flip and price(a.P, itemID) and flip or nil
  end
  return plays
end

-- Median of the sorted list with one occurrence of `value` left out.
local function medianWithout(sorted, value)
  local low, high = 1, #sorted
  while low < high do
    local middle = math.floor((low + high) / 2)
    if sorted[middle] < value then low = middle + 1 else high = middle end
  end
  local function at(i) return sorted[i < low and i or i + 1] end
  return (at(math.floor(#sorted / 2)) + at(math.floor(#sorted / 2 + 0.5))) / 2
end

local function crowd(a, itemID)
  if not a.mid then return "some" end
  local listed = a.P:listed(itemID)
  if listed < 0.5 * a.mid then return "few" end
  if listed > 2 * a.mid then return "many" end
  return "some"
end

-- score ranks finds on one basis: a day's demand or 100 corpses. gain keeps the unit named in unit.
local function find(a, fields)
  if a.P:keptAll(fields.itemID) then return end
  fields.score = fields.score or fields.gain
  fields.confidence = fields.confidence or a.P:confidence(fields.itemID)
  fields.crowd = fields.crowd or crowd(a, fields.itemID)
  a.finds[#a.finds + 1] = fields
end

-- How many of a vendor's item, up to `most`, the gold and the limit on unsold goods allow, and why not all.
local function affordable(a, itemID, each, most)
  local qty, why = most, nil
  if each * qty > a.P:cash() then qty, why = math.floor(a.P:cash() / each), ns.Deals.NO_GOLD end
  if qty < 1 or a.P:fits(itemID, qty, each * qty, 0, true) then return qty, why end
  local low, high = 0, qty - 1
  while low < high do
    local middle = math.ceil((low + high) / 2)
    if a.P:fits(itemID, middle, each * middle, 0, true) then low = middle else high = middle - 1 end
  end
  return low, ns.Deals.blocked(a.P, each * qty)
end

-- How this player can get the item at a profit, or nil.
local function source(a, itemID, unit)
  local recipe = a.recipeOf[itemID]
  local play = recipe and ns.Deals.craft(a.P, recipe)
  if play then
    return { gain = play.gain, unit = "for " .. play.qty, play = play, how = "You know how to make it." }
  end
  local net = a.P:net(itemID, unit, 1)
  local demand = math.floor(a.P:wanted(itemID))
  local item, seller = a.offers[itemID], a.sellers[itemID]
  if item and demand > 0 and ns.Deals.pays(net - item.price, item.price) then
    local qty, short = affordable(a, itemID, item.price, item.stock and math.min(demand, item.stock) or demand)
    if qty > 0 then
      return { gain = net - item.price, unit = "each", score = (net - item.price) * qty, place = place(seller),
        how = (seller.name or "A vendor") .. " sells it." .. (short and " " .. short or "") }
    end
  end
  local mob = a.droppedBy[itemID]
  if mob and demand > 0 then
    return { gain = net, unit = "each", score = net * demand, place = place(mob),
      how = "You have looted it from " .. named(mob) .. "." }
  end
end

local function scarce(a, itemID)
  local days = a.market.history[itemID]
  local now = days and days[a.day]
  if not now then return end
  -- Skips the sorting unless half the earlier days had enough listed for today to count as short.
  local history, first = a.market.history, a.day - ns.History.DAYS + 1
  local scanned, plenty = ns.History.tally(history, itemID, first, a.day - 1, "qty", now.qty / SCARCE_SHARE)
  if scanned + 1 < SCARCE_SCANS or 2 * plenty < scanned then return end
  local _, dearer = ns.History.tally(history, itemID, first, a.day, "low", now.low + 1)
  if 2 * dearer > scanned + 1 then return end

  local before = ns.History.values(history, itemID, first, a.day - 1, "qty")
  local today, normal = now.qty, ns.Stats.median(before)
  if today > SCARCE_SHARE * normal then return end
  local usual = ns.History.summary(ns.History.values(history, itemID, first, a.day - 1, "low"))
  if now.low < usual.mid then return end
  local unit = price(a.P, itemID)
  local from = unit and source(a, itemID, unit)
  if not from then return end

  find(a, {
    kind = "scarce", itemID = itemID, gain = from.gain, unit = from.unit, score = from.score, play = from.play, place = from.place,
    title = a.P:name(itemID) .. " is running short",
    why = "About " .. math.floor(normal) .. " are usually listed, now " .. today .. ", and the price has not fallen. " ..
      from.how,
    evidence = (#before + 1) .. " scans",
  })
end

-- Crafting the reagents that are cheaper to make than to buy. One level deep, and never in a circle.
local function makeable(a, recipe, itemID)
  local sub = a.recipeOf[itemID]
  if not sub or sub.id == recipe.id then return nil end
  for _, reagent in ipairs(sub.reagents) do
    if reagent[1] == itemID or reagent[1] == recipe.itemID then return nil end
  end
  return sub
end

local function chainBasket(a, recipe, crafts)
  local needs, made = {}, {}
  local function need(itemID, qty)
    needs[itemID] = (needs[itemID] or 0) + qty
  end
  for _, reagent in ipairs(recipe.reagents) do
    local itemID, qty = reagent[1], reagent[2] * crafts
    local sub = makeable(a, recipe, itemID)
    -- What you already hold is used, so only the rest is bought or made.
    local held, parts = sub and math.min(qty, a.P:owned(itemID)) or 0, {}
    local missing = qty - held
    if sub then
      local subCrafts = math.ceil(missing / (sub.min or 1))
      for _, part in ipairs(sub.reagents) do parts[part[1]] = (parts[part[1]] or 0) + part[2] * subCrafts end
    end
    local bought = missing > 0 and ns.Deals.shop(a.P, { [itemID] = missing })
    local crafted = sub and missing > 0 and ns.Deals.shop(a.P, parts)
    if crafted and (not bought or crafted.cost < bought.cost) then
      made[#made + 1] = itemID
      need(itemID, held)
      for partID, partQty in pairs(parts) do need(partID, partQty) end
    else
      need(itemID, qty)
    end
  end
  return ns.Deals.shop(a.P, needs), made
end

local function chain(a, recipe)
  local yield = recipe.min or 1
  local unit = not ns.Cooldowns.has(recipe) and price(a.P, recipe.itemID)
  if not unit then return end
  local anyMakeable = false
  for _, reagent in ipairs(recipe.reagents) do anyMakeable = anyMakeable or makeable(a, recipe, reagent[1]) ~= nil end
  if not anyMakeable then return end

  local limit = math.min(ns.Deals.MAX_CRAFTS, math.floor(a.P:wanted(recipe.itemID) / yield))
  local crafts, cost, worth, made, short = 0, 0, 0, nil, nil
  while crafts < limit do
    local basket, parts = chainBasket(a, recipe, crafts + 1)
    if not basket then break end
    local units = (crafts + 1) * yield
    local nextWorth = a.P:net(recipe.itemID, unit, units, false, a.P:stepDeposit(recipe.itemID, units))
    local added = basket.cost - cost
    if not ns.Deals.pays(nextWorth - worth - added, added) then break end
    local cash = basket.cost - basket.ownedCost
    if cash > a.P:cash() then
      short = ns.Deals.NO_GOLD
    elseif not a.P:fits(recipe.itemID, units, cash, basket.paidCost, true) then
      short = ns.Deals.blocked(a.P, cash)
    end
    if short then break end
    crafts, cost, worth, made = crafts + 1, basket.cost, nextWorth, parts
  end
  if not made or #made == 0 then return end
  worth = a.P:net(recipe.itemID, unit, crafts * yield)
  if not ns.Deals.pays(worth - cost, cost) then return end

  local names = {}
  for i, itemID in ipairs(made) do names[i] = a.P:name(itemID) end
  local list = table.concat(names, " and ")
  find(a, {
    kind = "chain", itemID = recipe.itemID, gain = worth - cost, unit = "for " .. crafts * yield,
    title = "Make " .. list .. " yourself for " .. a.P:name(recipe.itemID),
    why = "Crafting " .. list .. " costs less than buying it. " .. crafts .. " crafts sold at about " ..
      money(unit) .. " each." .. (short and " " .. short or ""),
    evidence = a.P:usual(recipe.itemID).n .. " days of prices",
  })
end

local function merchantFind(a, itemID)
  local item, seller = a.offers[itemID], a.sellers[itemID]
  local unit = item and price(a.P, itemID)
  if not unit then return end

  local qty = math.floor(a.P:wanted(itemID))
  if item.stock then qty = math.min(qty, item.stock) end
  local short
  qty, short = affordable(a, itemID, item.price, qty)
  if qty < 1 then return end
  local gain = a.P:net(itemID, unit, qty) - item.price * qty
  if not ns.Deals.pays(gain, item.price * qty) then return end

  local why = (seller.name or "A vendor") .. " sells it for " .. money(item.price) .. ", the auction house pays about " ..
    money(unit) .. "."
  if item.stock then why = why .. " Stock is limited to " .. item.stock .. " at a time." end
  if short then why = why .. " " .. short end
  find(a, {
    kind = "merchant", itemID = itemID, gain = gain, unit = "for " .. qty, place = place(seller), why = why,
    title = "Buy " .. qty .. " x " .. a.P:name(itemID) .. " from a vendor and sell it",
    evidence = "seen at " .. (seller.name or "a vendor") .. " in " .. (seller.zone or "an unknown zone"),
  })
end

local function corpseValue(a, mob)
  local total, top, topValue = mob.money or 0, nil, 0
  for _, itemID in ipairs(ns.Stats.sortedKeys(mob.loot)) do
    local count = mob.loot[itemID]
    local unit = price(a.P, itemID)
    local value = a.P:vendorFloor(itemID)
    if unit then value = math.max(value, a.P:net(itemID, unit, 1)) end
    if count >= RARE_SEEN or value <= RARE_VALUE then
      total = total + count * value
      if count * value > topValue then top, topValue = itemID, count * value end
    end
  end
  return total / mob.corpses, top
end

-- Two shared drops, or one that is not cloth, mean the list already covers this creature.
local function inStarterList(farms, mob)
  for _, farm in ipairs(farms) do
    if farm.kind == "mob" and farm.zone == mob.zone then
      local shared, telling = 0, false
      for _, itemID in ipairs(farm.drops) do
        if mob.loot[itemID] then
          shared = shared + 1
          telling = telling or not CLOTH[itemID]
        end
      end
      if telling or shared > 1 then return true end
    end
  end
  return false
end

local function mobs(a)
  local eligible, values = {}, {}
  for _, npcID in ipairs(a.npcIDs) do
    local mob = a.observed[npcID]
    if mob.corpses >= MOB_CORPSES then
      local value, top = corpseValue(a, mob)
      eligible[#eligible + 1] = { npcID = npcID, mob = mob, value = value, top = top }
      values[#values + 1] = value
    end
  end
  if #eligible < MOB_CREATURES then return end

  local median = ns.Stats.median(values)
  table.sort(eligible, function(x, y)
    if x.value ~= y.value then return x.value > y.value end
    return x.npcID < y.npcID
  end)
  for rank = 1, MOB_TOP do
    local entry = eligible[rank]
    local mob = entry.mob
    if entry.top and entry.value >= MOB_FACTOR * median and not inStarterList(a.farms, mob) then
      find(a, {
        kind = "mob", itemID = entry.top, gain = math.floor(entry.value), unit = "per corpse",
        score = math.floor(entry.value) * MOB_SCORE_CORPSES, place = place(mob),
        title = (mob.name or "A creature") .. " in " .. (mob.zone or "an unknown zone") .. " pays well",
        why = "About " .. money(math.floor(entry.value)) .. " per looted corpse, against " ..
          money(math.floor(median)) .. " for the middle of the creatures you have looted. Most of it is " ..
          a.P:name(entry.top) .. ".",
        evidence = mob.corpses .. " corpses",
      })
    end
  end
end

-- The same play within your gold and limit, or nil when not even one unit fits.
local function payable(a, play)
  if play.kind == "flip" then
    local flip = ns.Deals.flip(a.P, play.itemID)
    return flip
  end
  return ns.Deals.craft(a.P, a.char.recipes[play.recipeID])
end

local function quiet(a)
  if #a.plays < QUIET_PLAYS then return end
  for _, any in ipairs(a.plays) do
    local listed = a.P:listed(any.itemID)
    local others = medianWithout(a.listed, listed)
    local play = listed < QUIET_SHARE * others and payable(a, any)
    if play then
      find(a, {
        kind = "quiet", itemID = play.itemID, gain = play.gain, unit = "for " .. play.qty, play = play, crowd = "few",
        title = "Few others are listing " .. a.P:name(play.itemID),
        why = listed .. " are listed, against about " .. math.floor(others) .. " for your other profitable plays.",
        evidence = a.P:usual(play.itemID).n .. " days of prices",
      })
    end
  end
end

function Scout.find(args)
  local a = {
    P = args.P, market = args.market or args.P.market, day = args.day, char = args.char or {},
    merchants = args.merchants or {}, observed = args.observed or {}, farms = args.farms or {}, finds = {},
  }
  a.recipeOf = recipesByItem(a.char.recipes)
  a.npcIDs = ns.Stats.sortedKeys(a.observed)
  a.droppedBy = {}
  for _, npcID in ipairs(a.npcIDs) do
    for itemID in pairs(a.observed[npcID].loot) do a.droppedBy[itemID] = a.droppedBy[itemID] or a.observed[npcID] end
  end
  -- The cheapest vendor offer in stock for each item.
  a.offers, a.sellers = {}, {}
  for _, npcID in ipairs(ns.Stats.sortedKeys(a.merchants)) do
    for itemID, item in pairs(a.merchants[npcID].items) do
      if item.stock ~= 0 and (not a.offers[itemID] or item.price < a.offers[itemID].price) then
        a.offers[itemID], a.sellers[itemID] = item, a.merchants[npcID]
      end
    end
  end
  -- How crowded a market is does not depend on gold, so these plays are planned without the limit.
  local carried = a.P.money
  a.P.money = nil
  a.plays, a.listed = ownPlays(a), {}
  a.P.money = carried
  for i, play in ipairs(a.plays) do a.listed[i] = a.P:listed(play.itemID) end
  table.sort(a.listed)
  a.mid = ns.Stats.median(a.listed)

  for itemID in pairs(a.market.latest) do scarce(a, itemID) end
  for _, recipeID in ipairs(ns.Stats.sortedKeys(a.char.recipes)) do chain(a, a.char.recipes[recipeID]) end
  for itemID in pairs(a.offers) do merchantFind(a, itemID) end
  mobs(a)
  quiet(a)

  table.sort(a.finds, function(x, y)
    if x.score ~= y.score then return x.score > y.score end
    if x.kind ~= y.kind then return x.kind < y.kind end
    return x.itemID < y.itemID
  end)
  return a.finds
end
