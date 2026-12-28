local _, ns = ...

-- What you paid for goods you still have, per market. A record is itemID to: qty and unit (units and gold paid
-- for each), listed (on the auction house), mail (waiting for you), away (vanished, not yet explained), and the
-- running totals a profit log needs: spent, sold, proceeds, soldCost, expired and cancelled. listed and mail have
-- batches in listedAt and mailAt, so that each ages from its own day.
local Holdings = {}
ns.Holdings = Holdings

local MAIL_SECONDS = 30 * 86400
local AUCTION_SECONDS = 2 * 86400
-- How long paid units that vanished for no known reason still count: longer than any auction runs.
local AWAY_SECONDS = 3 * 86400

local function record(records, itemID)
  records[itemID] = records[itemID] or { qty = 0, unit = 0 }
  return records[itemID]
end

local function add(entry, key, n)
  entry[key] = (entry[key] or 0) + n
end

local function batches(entry, key, now)
  local at = key .. "At"
  if not entry[at] then
    entry[at] = (entry[key] or 0) > 0 and { { n = entry[key], t = entry.t or now } } or {}
  end
  return entry[at]
end

-- Adds units to `listed` or `mail`.
local function put(entry, key, qty, now)
  if qty <= 0 then return end
  local list = batches(entry, key, now)
  add(entry, key, qty)
  list[#list + 1] = { n = qty, t = now }
end

-- Removes units, oldest first, and answers how many there were.
local function drop(entry, key, qty)
  local taken = math.min(qty, entry[key] or 0)
  if taken <= 0 then return 0 end
  local list, left = batches(entry, key, 0), taken
  entry[key] = entry[key] - taken
  while left > 0 and list[1] do
    local used = math.min(left, list[1].n)
    list[1].n, left = list[1].n - used, left - used
    if list[1].n == 0 then table.remove(list, 1) end
  end
  return taken
end

local function expire(entry, key, before, now)
  if (entry[key] or 0) <= 0 then return end
  local list = batches(entry, key, now)
  for i = #list, 1, -1 do
    if list[i].t < before then
      entry[key] = math.max(0, entry[key] - list[i].n)
      table.remove(list, i)
    end
  end
end

-- Units and cost still unexplained at `now`.
local function away(entry, now)
  local units, cost = 0, 0
  for _, batch in ipairs(entry.away or {}) do
    if not now or batch.t >= now - AWAY_SECONDS then units, cost = units + batch.n, cost + batch.c end
  end
  return units, cost
end

local function addPaid(entry, qty, total)
  if entry.qty + qty == 0 then return end
  entry.unit = (entry.unit * entry.qty + total) / (entry.qty + qty)
  entry.qty = entry.qty + qty
end

-- Removes paid units and answers what they cost.
local function take(entry, qty)
  local taken = math.min(qty, entry.qty)
  entry.qty = entry.qty - taken
  return taken * entry.unit
end

-- Takes unexplained units, oldest first, whichever market holds them. Answers how many and their cost.
local function takeAway(markets, itemID, qty, now)
  local got, cost = 0, 0
  for _, records in pairs(markets) do
    local list = records[itemID] and records[itemID].away
    for i = #(list or {}), 1, -1 do
      if list[i].t < now - AWAY_SECONDS then table.remove(list, i) end
    end
    while got < qty and list and list[1] do
      local batch = list[1]
      local used = math.min(qty - got, batch.n)
      local part = batch.c * used / batch.n
      got, cost = got + used, cost + part
      batch.n, batch.c = batch.n - used, batch.c - part
      if batch.n == 0 then table.remove(list, 1) end
    end
  end
  return got, cost
end

-- Bags that grew by something other than mail: `qty` crafted or bought at a vendor. What a bag update already took
-- for collected mail goes back.
local function credit(records, itemID, qty, now)
  local entry = records[itemID]
  if not entry then return end
  local back = math.min(qty, entry.drained or 0)
  if back > 0 then
    put(entry, "mail", back, now)
    entry.drained = entry.drained - back
  end
  if (entry.mail or 0) > 0 and entry.had then entry.had = entry.had + qty - back end
end

function Holdings.buy(records, itemID, qty, total, carried, now)
  local entry = record(records, itemID)
  addPaid(entry, qty, total)
  add(entry, "spent", total)
  if (entry.mail or 0) == 0 then entry.had = carried end
  put(entry, "mail", qty, now)
end

-- A purchase that turned out to have failed.
function Holdings.unbuy(records, itemID, qty, total)
  local entry = records[itemID]
  if not entry then return end
  drop(entry, "mail", qty)
  local left = math.max(0, entry.qty - qty)
  if left > 0 then entry.unit = math.max(0, entry.qty * entry.unit - total) / left end
  entry.qty = left
  entry.spent = math.max(0, (entry.spent or 0) - total)
end

-- Paid units in the bags: not the listed ones, nor those still in the mail.
local function inBags(entry)
  return entry and math.max(0, entry.qty - (entry.listed or 0) - (entry.mail or 0)) or 0
end

-- Takes up to `qty` paid units out of the bags, whichever market bought them. Answers how many and their cost.
local function takeBags(markets, itemID, qty)
  local got, cost = 0, 0
  for _, records in pairs(markets) do
    local taken = math.min(qty - got, inBags(records[itemID]))
    if taken > 0 then
      got, cost = got + taken, cost + take(records[itemID], taken)
    end
  end
  return got, cost
end

local function paidInBags(markets, itemID)
  local total = 0
  for _, records in pairs(markets) do total = total + inBags(records[itemID]) end
  return total
end

-- What the paid materials cost moves to the product. Farmed materials cost nothing and are used first, as the
-- plans count them.
function Holdings.craft(markets, home, recipe, carried, now)
  local moved, yield = 0, recipe.min or 1
  for _, reagent in ipairs(recipe.reagents) do
    local free = math.max(0, carried(reagent[1]) - paidInBags(markets, reagent[1]))
    local _, cost = takeBags(markets, reagent[1], math.max(0, reagent[2] - free))
    moved = moved + cost
  end
  for _, records in pairs(markets) do credit(records, recipe.itemID, yield, now) end
  if moved == 0 then return end
  addPaid(record(home, recipe.itemID), yield, moved)
end

-- `before` is what was listed when the post was clicked, so hearing of the auctions twice counts them once.
function Holdings.post(records, itemID, before, qty, now)
  local entry = record(records, itemID)
  put(entry, "listed", before + qty - (entry.listed or 0), now)
end

-- Your own auctions as the auction house lists them. Fewer than known means mail is on its way, so only raise.
function Holdings.seen(records, itemID, qty, now)
  if qty <= (records[itemID] and records[itemID].listed or 0) then return false end
  local entry = record(records, itemID)
  put(entry, "listed", qty - (entry.listed or 0), now)
  return true
end

-- `records` is the market that listed it; units another market bought are paid for there. What was never seen
-- listed is among the unexplained ones. Answers how many had a recorded cost, and that cost.
function Holdings.sale(markets, records, itemID, qty, proceeds, now)
  local entry = record(records, itemID)
  local paid, cost = takeAway(markets, itemID, qty - drop(entry, "listed", qty), now)
  local own = math.min(qty - paid, entry.qty)
  paid, cost = paid + own, cost + take(entry, own)
  for _, other in pairs(markets) do
    if paid < qty and other[itemID] and other ~= records then
      local more = math.min(qty - paid, inBags(other[itemID]))
      paid, cost = paid + more, cost + take(other[itemID], more)
    end
  end
  local more, lost = takeAway(markets, itemID, qty - paid, now)
  paid, cost = paid + more, cost + lost
  add(entry, "soldCost", cost)
  add(entry, "sold", qty)
  add(entry, "proceeds", proceeds)
  return paid, cost
end

-- Units got some other way than through the mail.
function Holdings.add(records, itemID, qty, total, now)
  credit(records, itemID, qty, now)
  local entry = record(records, itemID)
  addPaid(entry, qty, total)
  add(entry, "spent", total)
end

-- One record an item over all the markets, for the limits: your gold and your auctions are one character's.
-- Unexplained units count as listed.
function Holdings.merged(markets, now)
  local merged = {}
  for _, records in pairs(markets) do
    for itemID, entry in pairs(records) do
      local gone, cost = away(entry, now)
      local sum = merged[itemID]
      if not sum then
        sum = { qty = 0, unit = entry.unit, listed = 0 }
        merged[itemID] = sum
      end
      addPaid(sum, entry.qty + gone, entry.qty * entry.unit + cost)
      sum.listed = sum.listed + (entry.listed or 0) + gone
    end
  end
  return merged
end

-- What vendors sell was paid for even when the purchase was not seen: counts the rest at the vendor price.
function Holdings.assume(markets, home, goods, carried, now)
  for itemID, price in pairs(goods) do
    local known, waiting = 0, 0
    for _, records in pairs(markets) do
      local entry = records[itemID]
      if entry then
        known = known + entry.qty
        waiting = waiting + (entry.mail or 0) + (entry.listed or 0)
      end
    end
    local more = carried(itemID) + waiting - known
    if more > 0 then Holdings.add(home, itemID, more, more * price, now) end
  end
end

-- Only units you paid for, and not the listed ones, can be what a vendor got. Answers how
-- many, their cost and what they fetched.
function Holdings.vendored(markets, itemID, qty, proceeds)
  local units, spent, got = 0, 0, 0
  for _, records in pairs(markets) do
    local entry = records[itemID]
    local paid = math.min(qty, inBags(entry))
    if paid > 0 then
      local cost, part = take(entry, paid), math.floor(proceeds * paid / qty)
      add(entry, "soldCost", cost)
      add(entry, "sold", paid)
      add(entry, "proceeds", part)
      units, spent, got = units + paid, spent + cost, got + part
      qty, proceeds = qty - paid, proceeds - part
    end
    if qty == 0 then break end
  end
  return units, spent, got
end

-- Bought back from a vendor: the cost returns with the goods, and is the answer.
function Holdings.boughtBack(markets, itemID, qty, now)
  for _, records in pairs(markets) do credit(records, itemID, qty, now) end
  local returned = 0
  for _, records in pairs(markets) do
    local entry = records[itemID]
    local back = entry and math.min(qty, entry.sold or 0) or 0
    if back > 0 then
      local cost = (entry.soldCost or 0) * back / entry.sold
      entry.proceeds = math.floor((entry.proceeds or 0) * (entry.sold - back) / entry.sold)
      entry.sold, entry.soldCost = entry.sold - back, (entry.soldCost or 0) - cost
      addPaid(entry, back, cost)
      qty, returned = qty - back, returned + cost
    end
    if qty == 0 then break end
  end
  return returned
end

-- kind is "expired" or "cancelled": the goods come back by mail.
function Holdings.returned(records, itemID, qty, kind, carried, now)
  local entry = record(records, itemID)
  drop(entry, "listed", qty)
  add(entry, kind, qty)
  if (entry.mail or 0) == 0 then entry.had = carried end
  put(entry, "mail", qty, now)
end

-- Mail leaves the count as the bags grow by it. Neither mail, an auction nor an unexplained loss lasts for ever.
function Holdings.settle(records, carried, now)
  for itemID, entry in pairs(records) do
    entry.drained = nil
    expire(entry, "mail", now - MAIL_SECONDS, now)
    expire(entry, "listed", now - MAIL_SECONDS - AUCTION_SECONDS, now)
    if (entry.mail or 0) > 0 then
      local have = carried(itemID)
      local drained = drop(entry, "mail", math.max(0, have - (entry.had or have)))
      if drained > 0 then entry.drained = drained end
      entry.had = have
    end
    for i = #(entry.away or {}), 1, -1 do
      if entry.away[i].t < now - AWAY_SECONDS then table.remove(entry.away, i) end
    end
  end
end

-- Paid units of each item, and how many of them are in the mail or listed, over all markets.
local function counted(markets)
  local paid, waiting = {}, {}
  for _, records in pairs(markets) do
    for itemID, entry in pairs(records) do
      paid[itemID] = (paid[itemID] or 0) + entry.qty
      waiting[itemID] = (waiting[itemID] or 0) + (entry.mail or 0) + (entry.listed or 0)
    end
  end
  return paid, waiting
end

-- Paid units of one item that are nowhere to be seen.
function Holdings.missing(markets, itemID, carried)
  local paid, waiting = counted(markets)
  return math.max(0, (paid[itemID] or 0) - carried(itemID) - (waiting[itemID] or 0))
end

-- True when some paid units are nowhere to be seen.
function Holdings.over(markets, carried)
  local paid, waiting = counted(markets)
  for itemID, qty in pairs(paid) do
    if qty > 0 and qty > carried(itemID) + waiting[itemID] then return true end
  end
  return false
end

-- Sets paid units that are nowhere to be seen aside as unexplained. Counted over all markets: what one market's
-- auction house sold you can be listed at another.
function Holdings.trim(markets, carried, now)
  local paid, waiting = counted(markets)
  local changed = false
  for itemID, qty in pairs(paid) do
    local excess = qty > 0 and qty - carried(itemID) - waiting[itemID] or 0
    for _, records in pairs(markets) do
      local entry = records[itemID]
      local gone = entry and math.min(excess, entry.qty) or 0
      if gone > 0 then
        entry.away = entry.away or {}
        entry.away[#entry.away + 1] = { n = gone, t = now, c = take(entry, gone) }
        excess, changed = excess - gone, true
      end
    end
  end
  return changed
end

-- Gives unexplained units their place again: the same item seen, or else the product of one of your recipes, which
-- covers a craft that was never announced.
function Holdings.match(markets, home, recipes, carried, now)
  local paid, waiting = counted(markets)
  local changed = false
  for itemID, qty in pairs(paid) do
    local surplus = carried(itemID) + waiting[itemID] - qty
    for _, records in pairs(markets) do
      if surplus > 0 and records[itemID] then
        local got, cost = takeAway({ records }, itemID, surplus, now)
        if got > 0 then
          addPaid(records[itemID], got, cost)
          surplus, changed = surplus - got, true
        end
      end
    end
  end
  paid, waiting = counted(markets)
  for _, recipeID in ipairs(ns.Stats.sortedKeys(recipes)) do
    local recipe = recipes[recipeID]
    local itemID, yield = recipe.itemID, recipe.min or 1
    local surplus = carried(itemID) + (waiting[itemID] or 0) - (paid[itemID] or 0)
    if surplus > 0 then
      local moved = 0
      for _, reagent in ipairs(recipe.reagents) do
        local _, cost = takeAway(markets, reagent[1], reagent[2] * math.ceil(surplus / yield), now)
        moved = moved + cost
      end
      if moved > 0 then
        local units = math.min(surplus, yield * math.ceil(surplus / yield))
        addPaid(record(home, itemID), units, moved)
        paid[itemID], changed = (paid[itemID] or 0) + units, true
      end
    end
  end
  return changed
end

-- Gold paid for goods not yet sold or gone, over the given markets.
function Holdings.invested(markets, now)
  local total = 0
  for _, records in pairs(markets) do
    for _, entry in pairs(records) do
      local _, cost = away(entry, now)
      total = total + entry.qty * entry.unit + cost
    end
  end
  return total
end

-- Saved data from before holdings: `paid` records per market and `bought` goods still in the mail.
function Holdings.migrate(char, home)
  char.holdings = char.holdings or {}
  for key, records in pairs(char.paid or {}) do
    char.holdings[key] = records
    for _, entry in pairs(records) do entry.spent = entry.qty * entry.unit end
  end
  for itemID, bought in pairs(char.bought or {}) do
    local key = home
    for market, records in pairs(char.holdings) do
      if records[itemID] then key = market end
    end
    char.holdings[key] = char.holdings[key] or {}
    local entry = record(char.holdings[key], itemID)
    entry.mail, entry.had, entry.mailAt = bought.qty, bought.had, { { n = bought.qty, t = bought.t } }
  end
  char.paid, char.bought = nil, nil
end
