local _, ns = ...

-- Profession cooldowns of every character, from what each last saved.
local Cooldowns = {}
ns.Cooldowns = Cooldowns

Cooldowns.TRANSMUTES = { [11479] = true, [11480] = true, [17187] = true, [17559] = true, [17560] = true,
  [17561] = true, [17562] = true, [17563] = true, [17564] = true, [17565] = true, [17566] = true, [25146] = true,
  [1317279] = true }
-- The Salt Shaker is an item with its own cooldown, not a recipe.
Cooldowns.SHAKER = 15846
Cooldowns.SALT = { itemID = 15409, min = 1, reagents = { { 8150, 1 } } }

-- A recipe saved before its ID was known as a transmute counts too.
function Cooldowns.has(recipe)
  return recipe.cooldown or Cooldowns.TRANSMUTES[recipe.id] == true
end

-- A transmute saved as a normal recipe has never had its cooldown read.
function Cooldowns.unread(recipe)
  return recipe.unread or not recipe.cooldown and Cooldowns.TRANSMUTES[recipe.id] == true
end

-- What one use earns: nil without a price for it or its materials, false when it does not pay.
local function profit(P, recipe)
  local needs = {}
  for _, reagent in ipairs(recipe.reagents) do needs[reagent[1]] = (needs[reagent[1]] or 0) + reagent[2] end
  local basket = ns.Deals.shop(P, needs)
  if not basket then return nil end
  local itemID, yield = recipe.itemID, recipe.min or 1
  local unit = P:sell(itemID)
  local worth = unit and P:net(itemID, unit, yield) or nil
  local floor = P:vendorFloor(itemID) * yield
  if floor > 0 and (not worth or floor > worth) then worth = floor end
  if not worth then return nil end
  local gain = worth - basket.cost
  return ns.Deals.pays(gain, basket.cost) and gain
end

-- The ready cooldowns of one character, each as the recipes that share it.
local function groups(char, current, now)
  local shared, cooling = {}, {}
  if not current then
    for _, recipeID in ipairs(ns.Stats.sortedKeys(char.recipes)) do
      local recipe = char.recipes[recipeID]
      local professions = char.professions
      local known = not recipe.profession or not next(professions) or professions[recipe.profession] ~= nil
      if Cooldowns.has(recipe) and known then
        local transmute = Cooldowns.TRANSMUTES[recipeID] or (recipe.name or ""):find("^Transmute")
        local group = transmute and "transmute" or recipeID
        shared[group] = shared[group] or {}
        table.insert(shared[group], recipe)
        if Cooldowns.unread(recipe) or (char.cooldowns[recipeID] or 0) > now then cooling[group] = true end
      end
    end
  end
  if char.salt and char.salt.ready <= now then shared.salt = { Cooldowns.SALT } end
  for group in pairs(cooling) do shared[group] = nil end
  return shared
end

local function better(a, b)
  if (a.profit == nil) ~= (b.profit == nil) then return a.profit ~= nil end
  if a.profit ~= b.profit then return a.profit > b.profit end
  if a.name ~= b.name then return a.name < b.name end
  return a.itemID < b.itemID
end

-- args: P (market prices only), chars, now, realm, faction and current, the key of the character whose recipe
-- cooldowns the plan already shows. Rows are {name, itemID, profit (nil without a price), current, salt}.
function Cooldowns.ready(args)
  local rows = {}
  for key, char in pairs(args.chars) do
    if char.realm == args.realm and char.faction == args.faction then
      local current = key == args.current
      for group, recipes in pairs(groups(char, current, args.now)) do
        local best
        for _, recipe in ipairs(recipes) do
          local gain = profit(args.P, recipe)
          if gain ~= false then
            local row = { name = key:sub(#args.realm + 2), itemID = recipe.itemID, profit = gain, current = current,
              salt = group == "salt" }
            if not best or better(row, best) then best = row end
          end
        end
        rows[#rows + 1] = best
      end
    end
  end
  table.sort(rows, better)
  return rows
end
