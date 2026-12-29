local _, ns = ...

-- What each profession of one character can do now, taken from the plan the panel uses.
local Trades = {}
ns.Trades = Trades

local LEATHERWORKING = 165
local SHOWN, NEARLY = 4, 2
-- Percent the main material may have to fall for a craft to count as nearly paying.
local FALL_PERCENT = 30
local ORDER = { own = 1, told = 2, unread = 3, taken = 4, places = 5, nothing = 6 }

-- A test of an unproven vendor price comes after what is known, as in the panel.
local function byValue(a, b)
  if a.test ~= b.test then return b.test == true end
  if a.value ~= b.value then return a.value > b.value end
  return a.id < b.id
end

-- Crafts and cooldown plays, and the pinned plan, of one profession.
local function planned(args, name, line)
  local found, items = {}, {}
  local function mine(play)
    if play.recipeID then return play.profession == name end
    return line == LEATHERWORKING and play.kind == "cooldown"
  end
  local function add(play)
    found[#found + 1] = { play = play, value = play.gain, id = play.id, test = play.test }
    items[play.itemID] = true
  end
  for _, list in ipairs({ args.result.first, args.result.ranked }) do
    for _, play in ipairs(list) do
      if mine(play) then add(play) end
    end
  end
  -- Left out by the plan because another one sells the same item: only named, so that nothing is bought twice.
  local taken = {}
  for _, play in ipairs(args.result.dropped) do
    if mine(play) and not items[play.itemID] then
      taken[#taken + 1] = { taken = play.itemID, id = "taken:" .. play.itemID }
      items[play.itemID] = true
    end
  end
  local pin = args.pin
  local recipe = pin and pin.recipeID and args.char.recipes[pin.recipeID]
  if recipe and recipe.profession == name then
    found[#found + 1] = { pin = pin, value = pin.figures.profit, id = "pin" }
  end
  return found, taken
end

local function entries(args, name, line)
  local own, taken = planned(args, name, line)
  local places, also = {}, {}
  local farms = line and ns.Farms.forSkill(args.P, args.farms, args.own, args.ctx, line) or {}
  for _, found in ipairs(farms) do
    local farm, play = found.farm, found.play
    local primary = ns.Farms.GATHERING[farm.kind] == line
    -- A measured farm without an estimate has nothing to show in this time.
    if play or found.note then
      local entry = { farm = farm, play = play, value = play and play.gph, id = farm.key }
      if not primary then
        entry.also = true
        also[#also + 1] = entry
      elseif play then
        own[#own + 1] = entry
      else
        places[#places + 1] = entry
      end
    end
  end
  table.sort(own, byValue)
  for _, list in ipairs({ places, taken, also }) do
    for _, entry in ipairs(list) do own[#own + 1] = entry end
  end
  for i = #own, SHOWN + 1, -1 do own[i] = nil end
  return own
end

-- True when the plan leaves out a cooldown of the profession because it could not be read.
local function hiddenCooldown(args, name)
  for _, recipe in pairs(args.char.recipes) do
    if recipe.profession == name and ns.Cooldowns.has(recipe) and ns.Cooldowns.unread(recipe) then return true end
  end
end

-- The one line a profession is ranked and summed up by.
local function sum(trade)
  local best = trade.entries[1]
  -- A farm that only helps is no play of this profession, and neither is what another plan sells.
  if best and (best.also or best.taken) then best = nil end
  if best and best.test then return "places", 0 end
  if best and best.value then return "own", best.value end
  if best and best.farm.reported then return "told", best.farm.reported.low * 10000 end
  if trade.unread or trade.cooldown then return "unread", 0 end
  if best then return "places", 0 end
  for _, entry in ipairs(trade.entries) do
    if entry.taken then return "taken", 0 end
  end
  return "nothing", 0
end

-- args: P, char, result (the plan), farms, own, ctx, unread (names to open) and pin.
function Trades.list(args)
  local char, lines = args.char, args.char.skillLines or {}
  local list = {}
  for _, name in ipairs(ns.Stats.sortedKeys(char.professions or {})) do
    local line = lines[name] or ns.Farms.line(name)
    local trade = { key = name, name = name, rank = char.professions[name],
      icon = (char.skillIcons or {})[name], unread = args.unread and args.unread[name] or nil,
      cooldown = hiddenCooldown(args, name), entries = entries(args, name, line) }
    trade.status, trade.value = sum(trade)
    list[#list + 1] = trade
  end
  table.sort(list, function(a, b)
    if a.status ~= b.status then return ORDER[a.status] < ORDER[b.status] end
    if a.value ~= b.value then return a.value > b.value end
    return a.name < b.name
  end)
  return list
end

-- The auction material most of the cost goes to, or nil when a reagent has no price or a vendor caps this one.
local function mainMaterial(P, recipe)
  local main, most = nil, 0
  for _, reagent in ipairs(recipe.reagents) do
    local itemID = reagent[1]
    local shop, low = ns.VendorGoods and ns.VendorGoods[itemID], P:low(itemID)
    if not low and not shop then return nil end
    local unit = math.min(low or shop, shop or low)
    if reagent[2] * unit > most then
      main, most = itemID, reagent[2] * unit
    end
  end
  if not main or not P:low(main) then return nil end
  local shop = ns.VendorGoods and ns.VendorGoods[main]
  if shop and P:low(main) >= shop then return nil end
  return main
end

local function copy(from, changes)
  local result = {}
  for key, value in pairs(from) do result[key] = value end
  for key, value in pairs(changes) do result[key] = value end
  return setmetatable(result, getmetatable(from))
end

-- The same pricing with everything listed of one item at `unit`.
local function listedAt(P, itemID, unit)
  local entry = copy(P.market.latest[itemID], { tiers = { { unit, P.market.latest[itemID].qty } } })
  local latest = setmetatable({ [itemID] = entry }, { __index = P.market.latest })
  return copy(P, { market = setmetatable({ latest = latest }, { __index = P.market }) })
end

local function nearPrice(P, recipe, opts)
  local main = mainMaterial(P, recipe)
  if not main then return nil end
  local low = P:low(main)
  local function offers(unit)
    return ns.Deals.craft(listedAt(P, main, unit), recipe, opts) ~= nil
  end
  -- With no limit on gold it pays today: the gold stops it, not the price.
  local rich = copy(P, {})
  rich.money = nil
  if ns.Deals.craft(rich, recipe, opts) then return nil end
  local lowest = math.ceil(low * (100 - FALL_PERCENT) / 100)
  -- Offered at today's lowest price means the price is not what stops it.
  if not offers(lowest) or offers(low) then return nil end
  local yes, no = lowest, low
  while no - yes > 1 do
    local middle = math.floor((yes + no) / 2)
    if offers(middle) then yes = middle else no = middle end
  end
  return { itemID = recipe.itemID, material = main, price = yes, fall = (low - yes) / low, id = recipe.id }
end

-- Up to two of `recipes` that do not pay now but would at a lower price of their main material.
function Trades.nearly(P, recipes, pinned, opts)
  local found = {}
  for _, recipe in ipairs(recipes) do
    local pays = ns.Cooldowns.has(recipe) or recipe.itemID == pinned or ns.Deals.craft(P, recipe, opts)
      or ns.Deals.craftVendor(P, recipe, opts)
    local near = not pays and nearPrice(P, recipe, opts)
    if near then found[#found + 1] = near end
  end
  table.sort(found, function(a, b)
    if a.fall ~= b.fall then return a.fall < b.fall end
    return a.id < b.id
  end)
  for i = #found, NEARLY + 1, -1 do found[i] = nil end
  return found
end
