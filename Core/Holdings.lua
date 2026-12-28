local _, ns = ...

-- What you paid for goods you still have, per market. A record is itemID to: qty and unit (units and gold paid
-- for each), listed (on the auction house), mail (waiting for you), and the running totals a profit log needs:
-- spent, sold, proceeds, soldCost, expired and cancelled.
local Holdings = {}
ns.Holdings = Holdings

local MAIL_SECONDS = 30 * 86400
local AUCTION_SECONDS = 2 * 86400

local function record(records, itemID)
  records[itemID] = records[itemID] or { qty = 0, unit = 0 }
  return records[itemID]
end

local function add(entry, key, n)
  entry[key] = (entry[key] or 0) + n
end

local function unlist(entry, qty)
  entry.listed = math.max(0, (entry.listed or 0) - qty)
end

local function intoMail(entry, qty, carried, now)
  if (entry.mail or 0) == 0 then entry.had = carried end
  add(entry, "mail", qty)
  entry.t = now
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

function Holdings.buy(records, itemID, qty, total, carried, now)
  local entry = record(records, itemID)
  addPaid(entry, qty, total)
  add(entry, "spent", total)
  intoMail(entry, qty, carried, now)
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
function Holdings.craft(markets, home, recipe, carried)
  local moved = 0
  for _, reagent in ipairs(recipe.reagents) do
    local free = math.max(0, carried(reagent[1]) - paidInBags(markets, reagent[1]))
    local _, cost = takeBags(markets, reagent[1], math.max(0, reagent[2] - free))
    moved = moved + cost
  end
  if moved == 0 then return end
  addPaid(record(home, recipe.itemID), recipe.min or 1, moved)
end

function Holdings.post(records, itemID, qty, now)
  local entry = record(records, itemID)
  add(entry, "listed", qty)
  entry.t = now
end

-- Your own auctions as the auction house lists them. Fewer than known means mail is on its way, so only raise.
function Holdings.seen(records, itemID, qty, now)
  if qty <= (records[itemID] and records[itemID].listed or 0) then return false end
  local entry = record(records, itemID)
  entry.listed, entry.t = qty, now
  return true
end

-- `records` is the market that listed it; units another market bought are paid for there.
function Holdings.sale(markets, records, itemID, qty, proceeds)
  local entry = record(records, itemID)
  unlist(entry, qty)
  local paid = math.min(qty, entry.qty)
  local cost = take(entry, paid)
  for _, other in pairs(markets) do
    if paid < qty and other[itemID] and other ~= records then
      local more = math.min(qty - paid, inBags(other[itemID]))
      paid, cost = paid + more, cost + take(other[itemID], more)
    end
  end
  add(entry, "soldCost", cost)
  add(entry, "sold", qty)
  add(entry, "proceeds", proceeds)
end

-- Units got some other way than through the mail.
function Holdings.add(records, itemID, qty, total)
  local entry = record(records, itemID)
  addPaid(entry, qty, total)
  add(entry, "spent", total)
end

-- One record an item over all the markets, for the limits: your gold and your auctions are one character's.
function Holdings.merged(markets)
  local merged = {}
  for _, records in pairs(markets) do
    for itemID, entry in pairs(records) do
      local sum = merged[itemID]
      if not sum then
        merged[itemID] = { qty = entry.qty, unit = entry.unit, listed = entry.listed or 0 }
      else
        addPaid(sum, entry.qty, entry.qty * entry.unit)
        sum.listed = sum.listed + (entry.listed or 0)
      end
    end
  end
  return merged
end

-- What vendors sell was paid for even when the purchase was not seen: counts the rest at the vendor price.
function Holdings.assume(markets, home, goods, carried)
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
    if more > 0 then Holdings.add(home, itemID, more, more * price) end
  end
end

-- Only units you paid for, and not the listed ones, can be what a vendor got.
function Holdings.vendored(markets, itemID, qty, proceeds)
  for _, records in pairs(markets) do
    local entry = records[itemID]
    local paid = math.min(qty, inBags(entry))
    if paid > 0 then
      add(entry, "soldCost", take(entry, paid))
      add(entry, "sold", paid)
      add(entry, "proceeds", math.floor(proceeds * paid / qty))
      qty, proceeds = qty - paid, proceeds - math.floor(proceeds * paid / qty)
    end
    if qty == 0 then return end
  end
end

-- kind is "expired" or "cancelled": the goods come back by mail.
function Holdings.returned(records, itemID, qty, kind, carried, now)
  local entry = record(records, itemID)
  unlist(entry, qty)
  add(entry, kind, qty)
  intoMail(entry, qty, carried, now)
end

-- Mail leaves the count as the bags grow by it. Neither mail nor an auction lasts for ever.
function Holdings.settle(records, carried, now)
  for itemID, entry in pairs(records) do
    local age = now - (entry.t or now)
    if (entry.mail or 0) > 0 then
      local have = carried(itemID)
      entry.mail = math.max(0, entry.mail - math.max(0, have - (entry.had or have)))
      entry.had = have
      if age > MAIL_SECONDS then entry.mail = 0 end
    end
    if age > MAIL_SECONDS + AUCTION_SECONDS then entry.listed = 0 end
  end
end

-- Paid units never outnumber what you carry, have in the mail or have listed. With `check`, only says so.
-- Counted over all markets: what one market's auction house sold you can be listed at another.
function Holdings.trim(markets, carried, check)
  local paid, waiting = {}, {}
  for _, records in pairs(markets) do
    for itemID, entry in pairs(records) do
      paid[itemID] = (paid[itemID] or 0) + entry.qty
      waiting[itemID] = (waiting[itemID] or 0) + (entry.mail or 0) + (entry.listed or 0)
    end
  end
  local over = false
  for itemID, qty in pairs(paid) do
    local excess = qty > 0 and qty - carried(itemID) - waiting[itemID] or 0
    if excess > 0 then
      over = true
      if check then break end
      for _, records in pairs(markets) do
        if records[itemID] then
          local before = records[itemID].qty
          take(records[itemID], excess)
          excess = excess - (before - records[itemID].qty)
        end
      end
    end
  end
  return over
end

-- Gold paid for goods not yet sold or gone, over the given markets.
function Holdings.invested(markets)
  local total = 0
  for _, records in pairs(markets) do
    for _, entry in pairs(records) do total = total + entry.qty * entry.unit end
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
    entry.mail, entry.had, entry.t = bought.qty, bought.had, bought.t
  end
  char.paid, char.bought = nil, nil
end
