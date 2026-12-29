local _, ns = ...

-- What trading really earned, for one character. days holds one entry per item and day, total everything since the
-- log began, plans what Coinwise expected of goods not sold yet, posts your auctions with their price and deposit,
-- vendor the last vendor sales, which can still be bought back, and lost what coming back cost the goods still held.
local Ledger = {}
ns.Ledger = Ledger

Ledger.DAYS = 30
local DAY = 86400
-- An auction runs two days at most, and its mail is kept thirty.
Ledger.AUCTION_SECONDS = 2 * DAY
local POST_SECONDS, PLAN_SECONDS = 32 * DAY, 60 * DAY
local PLANS, BUYBACK = 100, 12
-- A plan is bought one material at a time, so another part of it this soon belongs to the same one.
local SAME_PLAN_SECONDS = DAY
-- Percent of the planned price under which a sale counts as cheaper than expected.
Ledger.CHEAP_PERCENT = 90

local FIELDS = { "qty", "cost", "got", "lost", "back", "rounds", "unknown", "planned", "expected", "plannedReal", "free",
  "freeGot" }

local function spent(markets)
  local total = 0
  for _, records in pairs(markets) do
    for _, entry in pairs(records) do total = total + (entry.spent or 0) end
  end
  return total
end

function Ledger.new(markets, now)
  return { since = now, spent = spent(markets), invested = ns.Holdings.invested(markets, now), days = {}, total = {},
    plans = {}, posts = {}, vendor = {} }
end

local function book(log, day, itemID, values)
  log.days[day] = log.days[day] or {}
  local entry = log.days[day][itemID] or {}
  log.days[day][itemID] = entry
  for field, value in pairs(values) do
    entry[field] = (entry[field] or 0) + value
    log.total[field] = (log.total[field] or 0) + value
  end
  return entry
end

-- What a play is expected to earn on `units` of its item. `part` is what was just bought or crafted for it.
function Ledger.plan(log, play, units, part, now)
  -- A test may earn nothing, so nothing is expected of it.
  if play.test or units <= 0 then return end
  local auction = play.confidence ~= "vendor" and play.confidence ~= "listing"
  -- A craft beyond demand names its price: not every unit is in its sum.
  local unit = auction and (play.unit or play.sum[1].copper / units) or nil
  for i = #log.plans, 1, -1 do
    local plan = log.plans[i]
    local same = plan.itemID == play.itemID and plan.recipeID == play.recipeID
    local fresh = same and plan.left == plan.units and now - plan.t <= SAME_PLAN_SECONDS
    if fresh and not plan.parts[part] then
      plan.parts[part] = true
      plan.units, plan.left, plan.each, plan.unit = units, units, play.gain / units, unit
      return
    end
  end
  log.plans[#log.plans + 1] = { itemID = play.itemID, recipeID = play.recipeID, units = units, left = units,
    each = play.gain / units, unit = unit, t = now, parts = { [part] = true } }
  if #log.plans > PLANS then table.remove(log.plans, 1) end
end

local function planOf(log, itemID)
  for _, plan in ipairs(log.plans) do
    if plan.itemID == itemID and plan.left > 0 then return plan end
  end
end

-- Takes sold units out of the plans, oldest first. Answers how many were planned and what was expected of them.
local function fulfil(log, itemID, qty)
  local planned, expected = 0, 0
  while planned < qty do
    local plan = planOf(log, itemID)
    if not plan then break end
    local used = math.min(plan.left, qty - planned)
    planned, expected = planned + used, expected + used * plan.each
    plan.left = plan.left - used
  end
  for i = #log.plans, 1, -1 do
    if log.plans[i].left <= 0 then table.remove(log.plans, i) end
  end
  return planned, expected
end

-- price and deposit are for one unit; either may be unknown.
function Ledger.post(log, itemID, key, qty, price, deposit, now)
  local lost = Ledger.lost(log, itemID)
  if lost.again > 0 then lost.again, lost.relisted = math.max(0, lost.again - qty), now end
  log.posts[itemID] = log.posts[itemID] or {}
  table.insert(log.posts[itemID], { n = qty, key = key, price = price, deposit = deposit, t = now })
end

local function takePost(log, itemID, index, qty)
  local list = log.posts[itemID]
  local used = math.min(qty, list[index].n)
  list[index].n = list[index].n - used
  if list[index].n <= 0 then table.remove(list, index) end
  if #list == 0 then log.posts[itemID] = nil end
  return used
end

-- The auction a sale came from: the one at its price, else the oldest.
local function soldFrom(list, unit)
  for i, post in ipairs(list) do
    if post.price and unit and math.abs(post.price - unit) < 1 then return i end
  end
  return 1
end

local function sold(log, day, itemID, qty, cost, got)
  local planned, expected = fulfil(log, itemID, qty)
  local plannedReal = qty > 0 and (got - cost) * planned / qty or 0
  local values = { qty = qty, cost = cost, got = got, planned = planned, expected = expected, plannedReal = plannedReal }
  book(log, day, itemID, values)
  return values
end

-- An auction sale of `qty`, of which `paid` had a recorded cost. `got` is after the cut. The deposit came back too.
function Ledger.sale(log, day, itemID, qty, paid, cost, got, unit)
  local left = qty
  while left > 0 and log.posts[itemID] do
    left = left - takePost(log, itemID, soldFrom(log.posts[itemID], unit), left)
  end
  local part = paid == qty and got or math.floor(got * paid / qty + 0.5)
  if paid > 0 then sold(log, day, itemID, paid, cost, part) end
  if paid < qty then book(log, day, itemID, { free = qty - paid, freeGot = got - part }) end
end

function Ledger.vendored(log, day, itemID, qty, paid, cost, got)
  local plan = planOf(log, itemID)
  local values = paid > 0 and sold(log, day, itemID, paid, cost, got) or { qty = 0, cost = 0 }
  table.insert(log.vendor, { itemID = itemID, day = day, n = qty, values = values,
    plan = plan and { recipeID = plan.recipeID, unit = plan.unit, t = plan.t } })
  if #log.vendor > BUYBACK then table.remove(log.vendor, 1) end
end

-- The vendor sale a buyback of `qty` undoes: one of just as many units if there is, and the dearest of those.
local function vendorSale(log, itemID, qty)
  local best
  for i, sale in ipairs(log.vendor) do
    if sale.itemID == itemID and sale.n >= qty then
      local other = best and log.vendor[best]
      local exact, before = sale.n == qty, other and other.n == qty
      if not other or exact and not before
        or exact == before and sale.values.cost / sale.n >= other.values.cost / other.n then
        best = i
      end
    end
  end
  return best
end

-- Bought back from a vendor: the sale did not happen. Answers how many units had been paid for and what they cost.
function Ledger.boughtBack(log, itemID, qty)
  local i = vendorSale(log, itemID, qty)
  if not i then return 0, 0 end
  local sale = log.vendor[i]
  local units = math.min(qty, sale.values.qty)
  sale.n = sale.n - qty
  if sale.n <= 0 then table.remove(log.vendor, i) end
  if units == 0 then return 0, 0 end
  local share, undo = units / sale.values.qty, {}
  for field, value in pairs(sale.values) do
    undo[field], sale.values[field] = -value * share, value * (1 - share)
  end
  if undo.planned < 0 and sale.plan then
    table.insert(log.plans, 1, { itemID = itemID, recipeID = sale.plan.recipeID, units = -undo.planned,
      left = -undo.planned, each = undo.expected / undo.planned, unit = sale.plan.unit, t = sale.plan.t, parts = {} })
  end
  -- Its day may be gone by now; the total still counts it.
  book(log, sale.day, itemID, undo)
  return units, -undo.cost
end

local NOTHING = { each = 0, lowered = 0, again = 0 }

-- What auctions coming back cost the units held: each (deposits lost, a unit), lowered (times cancelled), again
-- (cancelled units not listed anew yet), relisted (when units were last cancelled or listed again) and t.
function Ledger.lost(log, itemID)
  return log.lost and log.lost[itemID] or NOTHING
end

-- `held` units are left to earn `deposit` back. Cancelling twice within a day is one time.
function Ledger.lose(log, itemID, deposit, held, cancelled, now)
  log.lost = log.lost or {}
  local lost = log.lost[itemID] or { each = 0, lowered = 0, again = 0 }
  log.lost[itemID] = lost
  lost.each = lost.each + deposit / math.max(1, held)
  lost.t = now
  if cancelled == 0 then return end
  if not lost.relisted or now - lost.relisted >= DAY then lost.lowered = lost.lowered + 1 end
  lost.again, lost.relisted = lost.again + cancelled, now
end

-- None are held any more, so the next ones start afresh.
function Ledger.forgetLost(log, itemID)
  if log.lost then log.lost[itemID] = nil end
end

-- `qty` were bought on top of `held`: new units lost nothing yet.
function Ledger.restock(log, itemID, held, qty)
  local lost = log.lost and log.lost[itemID]
  if not lost then return end
  lost.each, lost.lowered = lost.each * held / (held + qty), 0
  if held == 0 then log.lost[itemID] = nil end
end

-- Auctions that expired or were cancelled: their deposit is gone. Answers how much was, and for how many units that
-- is not known.
function Ledger.returned(log, day, itemID, qty, now)
  local left, lost, unknown = qty, 0, 0
  while left > 0 and log.posts[itemID] do
    local deposit = log.posts[itemID][1].deposit
    local used = takePost(log, itemID, 1, left)
    left = left - used
    if deposit then lost = lost + deposit * used else unknown = unknown + used end
  end
  local today = log.days[day] and log.days[day][itemID]
  -- One mail can hold several stacks, and one look at the mailbox several mails: that is one round.
  local round = not (today and today.backAt == now) and 1 or 0
  local entry = book(log, day, itemID, { back = qty, lost = lost, unknown = unknown + left, rounds = round,
    plannedReal = planOf(log, itemID) and -lost or 0 })
  entry.backAt = now
  return lost, unknown + left
end

-- The highest price you ask among auctions still running in the market, and what one unit's deposit was. The third
-- result says that every auction seen has run out.
function Ledger.asked(log, itemID, key, now)
  local price, deposit, ended
  for _, post in ipairs(log.posts[itemID] or {}) do
    if post.key == key and now - post.t > Ledger.AUCTION_SECONDS then
      if ended == nil then ended = true end
    elseif post.key == key then
      ended = false
      if post.price and post.price > (price or 0) then price, deposit = post.price, post.deposit end
    end
  end
  return price, deposit, ended == true
end

-- Units that expired unsold. The same moment is one round.
function Ledger.miss(market, itemID, qty, now)
  market.misses = market.misses or {}
  market.misses[itemID] = market.misses[itemID] or {}
  local misses = market.misses[itemID]
  local last = misses[#misses]
  if last and last.t == now then
    last.n = last.n + qty
    return
  end
  misses[#misses + 1] = { t = now, n = qty }
end

-- Remembers a sale well under the planned price, and forgets it once one reaches it again.
function Ledger.compare(market, itemID, unit, planned, now)
  market.cheap = market.cheap or {}
  local wanted = planned or (market.cheap[itemID] and market.cheap[itemID].planned)
  if not wanted then return end
  if unit * 100 >= wanted * Ledger.CHEAP_PERCENT then
    market.cheap[itemID] = nil
    return
  end
  market.cheap[itemID] = { t = now, unit = math.floor(unit), planned = wanted }
end

function Ledger.plannedUnit(log, itemID)
  local plan = planOf(log, itemID)
  return plan and plan.unit
end

local function real(entry)
  return entry.got - entry.cost - entry.lost
end

-- The last `days` days: one row per item with a sale of paid goods or a returned auction, and their sum.
function Ledger.summary(log, day, days)
  local byItem, rows, sum = {}, {}, {}
  for _, field in ipairs(FIELDS) do sum[field] = 0 end
  for at = day - days + 1, day do
    for itemID, entry in pairs(log.days[at] or {}) do
      local row = byItem[itemID]
      if not row then
        row = { key = itemID, itemID = itemID }
        for _, field in ipairs(FIELDS) do row[field] = 0 end
        byItem[itemID], rows[#rows + 1] = row, row
      end
      row.last = at
      for _, field in ipairs(FIELDS) do
        row[field], sum[field] = row[field] + (entry[field] or 0), sum[field] + (entry[field] or 0)
      end
    end
  end
  local kept = {}
  for _, row in ipairs(rows) do
    row.real = real(row)
    if row.qty > 0 or row.back > 0 then kept[#kept + 1] = row end
  end
  table.sort(kept, function(a, b)
    if a.last ~= b.last then return a.last > b.last end
    return a.itemID < b.itemID
  end)
  sum.real = real(sum)
  return kept, sum
end

function Ledger.realTotal(log)
  local total = log.total
  return (total.got or 0) - (total.cost or 0) - (total.lost or 0)
end

-- What goods cost that left without being sold: used, given away or lost.
function Ledger.gone(log, markets, now)
  local left = log.invested + spent(markets) - log.spent - (log.total.cost or 0) - ns.Holdings.invested(markets, now)
  return math.max(0, math.floor(left + 0.5))
end

function Ledger.trim(log, day, now)
  for stored in pairs(log.days) do
    if stored <= day - Ledger.DAYS then log.days[stored] = nil end
  end
  for i = #log.plans, 1, -1 do
    if log.plans[i].t < now - PLAN_SECONDS then table.remove(log.plans, i) end
  end
  for itemID, posts in pairs(log.posts) do
    for i = #posts, 1, -1 do
      if posts[i].t < now - POST_SECONDS then table.remove(posts, i) end
    end
    if #posts == 0 then log.posts[itemID] = nil end
  end
  for itemID, lost in pairs(log.lost or {}) do
    if lost.t < now - PLAN_SECONDS then log.lost[itemID] = nil end
  end
end
