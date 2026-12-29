local _, ns = ...

-- A pinned plan: what it was when pinned and how far it has come. `have(itemID)` answers the units free to use,
-- in the bags, bank or mail.
local Pin = {}
ns.Pin = Pin

-- More materials than this are one step with a count.
local ONE_EACH = 2

local function count(value)
  return type(value) == "number" and value >= 0 and value < math.huge
end

local function all(values, check)
  for _, value in pairs(values) do
    if not check(value) then return false end
  end
  return true
end

local function mark(value)
  return type(value) == "boolean"
end

-- False for anything this version cannot work with.
function Pin.valid(pin)
  if type(pin) ~= "table" or pin.v ~= 1 or not count(pin.itemID) or not count(pin.qty) or pin.qty == 0 then
    return false
  end
  for _, key in ipairs({ "figures", "got", "manual", "materials" }) do
    if type(pin[key]) ~= "table" then return false end
  end
  if not (all(pin.got, count) and all(pin.manual, mark) and pin.materials[1]) then return false end
  if pin.recipeID ~= nil and not count(pin.recipeID) then return false end
  for _, key in ipairs({ "grown", "seen", "vendored", "posted" }) do
    if pin[key] ~= nil and not count(pin[key]) then return false end
  end
  for _, material in ipairs(pin.materials) do
    if type(material) ~= "table" or not (count(material.itemID) and count(material.need) and count(material.base)
      and count(material.buy) and count(material.vendor)) then
      return false
    end
  end
  return count(pin.figures.spend) and count(pin.figures.back) and type(pin.figures.profit) == "number"
    and count(pin.units) and count(pin.yield) and count(pin.crafted) and count(pin.listed)
end

-- What a play costs, returns and earns, rounded so that the shown figures add up. Own materials count as spent.
function Pin.figures(play)
  local spend, profit = play.cash + (play.ownedCost or 0), play.gain
  if spend + profit >= 10000 then
    spend, profit = math.floor((spend + 50) / 100) * 100, math.floor((profit + 50) / 100) * 100
  end
  return spend, spend + profit, profit
end

-- `figures` are what the plan showed; `recipe` is nil for goods bought to resell.
function Pin.new(play, recipe, figures, have, now)
  local buys, vendor, needs = {}, {}, {}
  for _, buy in ipairs(play.buys) do buys[buy.itemID] = (buys[buy.itemID] or 0) + buy.qty end
  for _, stock in ipairs(play.vendor or {}) do vendor[stock.itemID] = (vendor[stock.itemID] or 0) + stock.qty end
  if recipe then
    for _, reagent in ipairs(recipe.reagents) do
      needs[reagent[1]] = (needs[reagent[1]] or 0) + reagent[2] * play.qty
    end
  else
    needs[play.itemID] = play.qty
  end
  local materials = {}
  for _, itemID in ipairs(ns.Stats.sortedKeys(needs)) do
    materials[#materials + 1] = { itemID = itemID, need = needs[itemID], base = have(itemID), buy = buys[itemID] or 0,
      vendor = vendor[itemID] or 0 }
  end
  -- Auction purchases first: they have to come through the mail.
  table.sort(materials, function(a, b)
    if (a.buy > 0) ~= (b.buy > 0) then return a.buy > 0 end
    return a.itemID < b.itemID
  end)
  return { v = 1, kind = play.kind, recipeID = recipe and recipe.id, itemID = play.itemID, qty = play.qty,
    units = play.qty * (recipe and recipe.min or 1), yield = recipe and recipe.min or 1,
    toVendor = play.confidence == "vendor" or play.confidence == "listing", materials = materials,
    figures = figures, got = {}, manual = {}, crafted = 0, listed = 0, t = now }
end

-- Crafts made: those announced, or more when the bags show more of the product.
function Pin.crafted(pin)
  if not pin.recipeID or pin.yield == 0 then return pin.crafted end
  return math.max(pin.crafted, math.min(pin.qty, math.floor((pin.grown or 0) / pin.yield)))
end

-- Units of the product the plan has made or got.
function Pin.made(pin)
  if pin.recipeID then return Pin.crafted(pin) * pin.yield end
  return pin.got[pin.itemID] or 0
end

function Pin.left(pin)
  return math.max(0, pin.qty - Pin.crafted(pin))
end

-- Units of one material still wanted: a craft uses its share up.
function Pin.needs(pin, material)
  if not pin.recipeID then return material.need end
  return material.need / pin.qty * Pin.left(pin)
end

-- What is bought to resell is remembered, since listing takes it out of the bags again. A craft plan remembers
-- that its materials were once complete, and how much the product has grown since pinning.
function Pin.observe(pin, have, stock)
  if not pin.recipeID then
    for _, material in ipairs(pin.materials) do
      local id = material.itemID
      local got = math.min(material.need, have(id) - material.base)
      if got > (pin.got[id] or 0) then pin.got[id] = got end
    end
    return
  end
  local now = stock(pin.itemID)
  if pin.seen and now > pin.seen then pin.grown = (pin.grown or 0) + now - pin.seen end
  pin.seen = now
  if pin.stocked then return end
  for _, material in ipairs(pin.materials) do
    if Pin.missing(pin, material, have) > 0 then return end
  end
  pin.stocked = true
end

-- Units still to get.
function Pin.missing(pin, material, have)
  local had = pin.recipeID and have(material.itemID) or pin.got[material.itemID] or 0
  return math.max(0, Pin.needs(pin, material) - had)
end

-- True once anything was got for the plan.
function Pin.bought(pin, have)
  if next(pin.got) or Pin.crafted(pin) > 0 then return true end
  for _, material in ipairs(pin.materials) do
    if material.buy + material.vendor > 0 and have(material.itemID) > material.base then return true end
  end
  return false
end

-- The steps in order, each {key, kind, done, materials, qty}. inMail(itemID) counts what waits in the mail.
function Pin.steps(pin, have, inMail)
  local shopping, mailed = {}, {}
  for _, material in ipairs(pin.materials) do
    if material.buy + material.vendor > 0 then shopping[#shopping + 1] = material end
    if material.buy > 0 then mailed[#mailed + 1] = material end
  end
  local steps = {}
  local function add(key, kind, done, materials, qty)
    steps[#steps + 1] = { key = key, kind = kind, done = done, materials = materials, qty = qty }
  end

  local allBought = true
  local function buyStep(key, materials)
    local missing = 0
    -- Once complete, materials that went are not asked for again unless the step is unticked.
    if not pin.stocked or pin.manual[key] == false then
      for _, material in ipairs(materials) do missing = missing + Pin.missing(pin, material, have) end
    end
    allBought = allBought and missing == 0
    add(key, "buy", missing == 0, materials, missing)
  end
  if #shopping > ONE_EACH then
    buyStep("buy", shopping)
  else
    for _, material in ipairs(shopping) do buyStep("buy:" .. material.itemID, { material }) end
  end
  if mailed[1] then
    local waiting = 0
    for _, material in ipairs(mailed) do waiting = waiting + inMail(material.itemID) end
    add("mail", "mail", allBought and waiting == 0, mailed, waiting)
  end
  if pin.recipeID then add("craft", "craft", Pin.left(pin) == 0, nil, Pin.left(pin)) end
  add("sell", "sell", pin.listed >= pin.units, nil, math.max(0, pin.units - pin.listed))

  -- A later step that is done means the earlier ones are; a hand-made mark beats both.
  local later = false
  for i = #steps, 1, -1 do
    local step = steps[i]
    local manual = pin.manual[step.key]
    step.done = step.done or later
    if manual ~= nil then step.done = manual end
    if step.done and (step.kind == "craft" or step.kind == "sell") then later = true end
  end
  return steps
end

-- Units of each item the plan holds on to: its materials, and its product until it is listed or sold.
function Pin.reserved(pin, have)
  local reserved = {}
  local function reserve(itemID, qty)
    if qty > 0 then reserved[itemID] = (reserved[itemID] or 0) + qty end
  end
  if pin.listed >= pin.units then return reserved end
  if pin.recipeID then
    for _, material in ipairs(pin.materials) do
      reserve(material.itemID, math.min(have(material.itemID), Pin.needs(pin, material)))
    end
    reserve(pin.itemID, Pin.made(pin) - pin.listed)
  else
    for _, material in ipairs(pin.materials) do reserve(material.itemID, (pin.got[material.itemID] or 0) - pin.listed) end
  end
  return reserved
end
