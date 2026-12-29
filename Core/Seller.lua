local _, ns = ...

-- What to do with goods you hold or have listed.
local Seller = {}
ns.Seller = Seller

local money = ns.Format.money
local DAY_NAMES = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }
local ORDER = { list = 1, lower = 2, vendor = 3, test = 4, wait = 5, none = 6 }
-- Days of prices before a price is called usual, and percent of it under which waiting is better.
local USUAL_DAYS, LOW_PERCENT = 5, 90
local MOVED = "The price moved a lot lately, so the usual price and weekly peaks do not count for now."
-- A price older than this may be out of date.
Seller.OLD_SECONDS = 3600
-- However badly an item sells, no more than three lost deposits are counted for one sale.
local LEAST_CHANCE = 0.25
-- Listing again costs a deposit: only when others are this much cheaper, once a day, and twice for the same goods.
local UNDERCUT_PERCENT, RELIST_SECONDS, MOST_LOWERED = 95, 86400, 2

-- From 1g on prices are shown in whole silver.
local function shown(price)
  return price and price >= 10000 and price - price % 100 or price
end

-- The lowest price for one unit that still leaves a profit on `cost`, after the cut and the deposits expected to be
-- lost before it sells.
function Seller.breakEven(P, itemID, qty, cost)
  local chance = math.max(LEAST_CHANCE, P:saleChance(itemID))
  local deposits = P:deposit(itemID, qty) / qty * (1 - chance) / chance
  local unit = math.floor((cost + deposits) / (1 - P.cut) + 1e-6) + 1
  -- What is shown has to be enough.
  return unit >= 10000 and math.ceil(unit / 100) * 100 or unit
end

-- Units with a recorded cost over all markets, what one cost, and how many wait in the mail.
local function recorded(holdings, itemID)
  local qty, cost, mail = 0, 0, 0
  for _, records in pairs(holdings) do
    local entry = records[itemID]
    if entry then
      qty, cost, mail = qty + entry.qty, cost + entry.qty * entry.unit, mail + (entry.mail or 0)
    end
  end
  return qty, qty > 0 and cost / qty or nil, mail
end

local function weeklyPeak(P, itemID, low)
  local series = ns.History.series(P.market.history, itemID, P.day, ns.History.DAYS)
  local pattern = ns.Patterns.analyse(series, P.day, true)
  if pattern.kind ~= "weekly" or pattern.verdict == "Sell yours" then return nil end
  if pattern.sellAt * LOW_PERCENT <= low * 100 then return nil end
  return pattern
end

local function verdict(item, kind, headline, reason, how)
  item.verdict, item.headline, item.reason, item.how = kind, headline, reason, how
  return item
end

-- Fills in what `qty` units bring at `unit` each after `cut`, less a deposit already lost.
local function figures(item, qty, unit, cut, lost)
  item.count, item.back = qty, math.floor(unit * qty * (1 - cut) - (lost or 0))
  if item.unit and item.paid >= item.qty then
    item.spent = math.floor(item.unit * qty + 0.5)
    item.gain = item.back - item.spent
  end
end

-- True when the item's price was not seen lately, by a scan or on its own.
function Seller.old(P, itemID)
  local latest = P.market.latest[itemID]
  return not latest or not latest.t or latest.t > P.now or P.now - latest.t > Seller.OLD_SECONDS
end

-- The headline and reason to show, whether a price to list at is too old to act on, and a note on an old price.
function Seller.said(P, item)
  local old = Seller.old(P, item.itemID)
  if old and item.price ~= nil then return "Scan before you list", "This price may be out of date.", true end
  local note = old and item.verdict == "wait" and "This price may be out of date. Scan again before you list."
  return item.headline, item.reason, false, note or nil
end

-- The cheapest ask of anyone but your own characters.
local function rivalLow(P, itemID)
  local latest = P.market.latest[itemID]
  if latest and latest.rival ~= nil then return latest.rival or nil end
  return P:low(itemID)
end

-- The same, as exact as a price to list at is shown.
function Seller.lowest(P, itemID)
  return shown(rivalLow(P, itemID))
end

-- `price` is what a vendor pays, or is said to pay, for one.
local function vendorWins(P, item, qty, low, price)
  if qty <= 0 or not price then return false end
  -- Against the better of today's and the usual price: a poor day is a reason to wait, not to give up.
  local unit = item.usual and not item.moved and math.max(low, item.usual.mid) or low
  -- At a loss, only when even a sure sale at the auction house brings less.
  if item.unit and price < item.unit then return price > unit * (1 - P.cut) end
  return price * qty > math.max(0, P:net(item.itemID, unit, qty, true, P:deposit(item.itemID, qty)))
end

-- Why your auctions are better left alone although others ask `low`; nil when listing them again is worth `lost`,
-- the deposit of one.
local function whyLeave(P, item, low, lost, now)
  local itemID, n, relisted = item.itemID, item.relist, item.lost.relisted
  if low * 100 > shown(item.ask) * UNDERCUT_PERCENT then return "That is close to your price, so a new deposit is not worth it." end
  if relisted and now - relisted < RELIST_SECONDS then return "You changed the price less than a day ago. Give them time to sell." end
  if item.lost.lowered >= MOST_LOWERED then return "You already listed them again twice, and each time cost a deposit." end
  local again = P:net(itemID, low, n, true, P:deposit(itemID, n)) - lost * n
  local stay = item.ask * n * (1 - P.cut) * LEAST_CHANCE + P:vendorFloor(itemID) * n * (1 - LEAST_CHANCE)
  local cost = (item.unit or 0) + item.lost.each + lost * n / item.qty
  if again <= stay or low < Seller.breakEven(P, itemID, item.lot, cost) or vendorWins(P, item, item.qty, low, P:vendor(itemID)) then
    return "Listing again costs a new deposit, and too little would be left."
  end
end

-- `low` is what others ask, as far as the shown price is exact.
local function advise(P, item, args)
  local itemID, low, usual = item.itemID, item.low, item.usual
  low = shown(low)
  if not P:commodity(itemID) then
    return verdict(item, "none", "No advice yet", "Versions of this item share an ID, so there is no single price for it.")
  end
  if not low then
    return verdict(item, "none", "No advice yet", "Nobody else listed it at the last scan, so today's price is missing." ..
      (usual and not item.moved and " It usually goes for " .. money(usual.mid) .. "." or ""))
  end
  local price = P:vendor(itemID)
  if vendorWins(P, item, item.free, low, price) and not P:vendorProven(itemID) and P:vendorSellable(itemID) then
    return verdict(item, "test", "Sell 1 to a vendor first", "The game lists " .. money(price) ..
      " each. If a vendor really pays that, it beats an auction.", "Sell one to any vendor, then look here again.")
  end
  if P:vendorProven(itemID) and vendorWins(P, item, item.free, low, price) then
    figures(item, item.free, price, 0)
    return verdict(item, "vendor", "Sell " .. item.free .. " to a vendor", "A vendor has paid you " .. money(price) ..
      " each before. An auction is expected to bring less." ..
      (item.unit and price < item.unit and " You lose " .. money(math.ceil(item.unit - price)) .. " on each." or ""),
      (item.inBags < item.free and "Collect your mail, then sell" or "Sell") .. " them to any vendor.")
  end
  if not P:proven(itemID) then
    return verdict(item, "none", "No advice yet", "Too few are listed to trust the price.")
  end

  figures(item, item.qty, low, P.cut)
  local stay = item.listed > 0 and " Leave yours listed." or ""
  if low < item.least then
    return verdict(item, "wait", "Wait for " .. money(item.least) .. " or more", "Others ask " .. money(low) .. ". " ..
      (item.lost.each > 0 and "With the deposits you lost, you need more than that" or "You need more than that") ..
      (item.unit and " to make a profit." or " to get your deposits back.") .. stay)
  end
  local peak = not item.moved and weeklyPeak(P, itemID, low)
  if peak then
    return verdict(item, "wait", "Wait for " .. DAY_NAMES[peak.sellDay], "It tends to be dearest then, near " ..
      money(peak.sellAt) .. ". Seen in " .. peak.seen .. " of " .. peak.of .. " weeks." .. stay)
  end
  local known = usual and usual.n >= USUAL_DAYS and not item.moved
  if known and low * 100 < usual.mid * LOW_PERCENT then
    return verdict(item, "wait", "Wait for a better price", "Today's lowest is " .. money(low) .. ". It usually goes for " ..
      money(usual.mid) .. "." .. stay)
  end

  local ask, deposit, ended = ns.Ledger.asked(args.log, itemID, args.key, args.now)
  -- What is listed is the Sell tab's to advise on.
  local mine = not item.limited and item.listed > 0
  if mine and ended then
    return verdict(item, "wait", "Check your mail", "The auctions Coinwise saw you list have run out.")
  end
  if mine and ask and low < shown(ask) then
    if item.relist == 0 then
      return verdict(item, "wait", "Leave them listed", "Others ask " .. money(low) ..
        ". You keep these back, so listing them again is not advised.")
    end
    local lost = deposit or P:deposit(itemID, item.listed) / item.listed
    local why = whyLeave(P, item, low, lost, args.now)
    if why then return verdict(item, "wait", "Leave them listed", "Others ask " .. money(low) .. ". " .. why) end
    -- A scan does not tell whose auctions these are.
    local latest = P.market.latest[itemID]
    if not latest.checked and not latest.part then
      return verdict(item, "wait", "Check the price first", "Others ask " .. money(low) ..
        ", but that may be your own other character. Click this item in the list to look it up.")
    end
    figures(item, item.relist, low, P.cut, lost * item.relist)
    item.price, item.lostDeposit = low, true
    return verdict(item, "lower", "List " .. item.relist .. " again at " .. money(low) .. " each", "You ask " .. money(ask) ..
      ", others ask " .. money(low) .. ". Cancelling loses the deposit, " .. (deposit and "" or "about ") ..
      money(math.max(1, math.floor(lost * item.relist + 0.5))) .. ".",
      "Cancel yours in the Auctions tab, collect the mail, then list them again for 48 hours.")
  end

  local room = math.floor(P:demand(itemID)) - item.listed
  if item.free == 0 or (item.listed > 0 and room < 1) then
    if item.free > 0 then
      return verdict(item, "wait", "Wait until some sell", "You already list " .. item.listed ..
        ", about as many as sell in a day.")
    end
    if not ask then
      return verdict(item, "wait", "Compare your price", "Coinwise did not see what you ask. Others ask " .. money(low) .. ".")
    end
    return verdict(item, "wait", "Leave them listed", "Nobody asks less than you. Give them time to sell.")
  end
  -- What was cancelled to be listed again all goes back.
  local n = math.min(item.free, math.max(1, room, item.lost.again))
  figures(item, n, low, P.cut)
  item.price = low
  local reason = "The price is about as usual."
  if item.moved then
    reason = "Others ask " .. money(low) .. "."
  elseif not known then
    local days = usual and usual.n or 0
    reason = "A first guess, from only " .. days .. (days == 1 and " day" or " days") .. " of prices."
  elseif low > usual.mid then
    reason = "The price is above usual."
  end
  if n < item.free then reason = reason .. " Only about " .. n .. " more will sell in a day, so keep the rest for later." end
  return verdict(item, "list", "List " .. n .. " now at " .. money(low) .. " each", reason,
    (item.inBags < n and "Collect your mail first. " or "") .. "Use the Sell tab of the auction house: " .. n .. " at " ..
      money(low) .. " each, for 48 hours.")
end

local function describe(P, itemID, args)
  if P:bound(itemID) then return nil end
  local record = args.holdings[args.key] and args.holdings[args.key][itemID]
  local latest = P.market.latest[itemID]
  local listed = record and record.listed or latest and latest.mine or 0
  local paid, unit, mail = recorded(args.holdings, itemID)
  if P:keptAll(itemID) then return nil end
  local inBags = args.count(itemID)
  local onHand = inBags + mail
  -- What is kept comes out of the units on hand, and they count as paid for first: no profit is claimed on a guess.
  local kept = math.min(ns.Keep.units(P.keep, itemID), inBags + mail)
  local free = inBags + mail - kept
  -- A pin advises on its own units alone: those in hand, never more than it has left, and none that are listed.
  if args.limit then free = math.min(free, args.limit) end
  inBags = math.min(inBags, free)
  mail = free - inBags
  local qty = free + (args.limit and 0 or listed)
  if qty <= 0 then return nil end
  local item = { key = itemID, itemID = itemID, qty = qty, inBags = inBags, mail = mail, free = free,
    listed = listed, limited = args.limit ~= nil, paid = math.max(0, math.min(paid - kept, qty)), unit = unit, low = rivalLow(P, itemID),
    usual = P:usual(itemID), sold = P:sold(itemID), moved = P:moved(itemID), lost = ns.Ledger.lost(args.log, itemID) }
  -- Cancelled auctions would come back to hand, where what is still kept is taken first.
  item.relist = math.max(0, listed - math.max(0, ns.Keep.units(P.mine, itemID) - onHand))
  item.lot = math.min(qty, math.max(1, listed, math.floor(P:demand(itemID)), item.lost.again))
  item.least = Seller.breakEven(P, itemID, item.lot, (unit or 0) + item.lost.each)
  item.breakEven = unit and item.least
  item.ask = listed > 0 and ns.Ledger.asked(args.log, itemID, args.key, args.now) or nil
  item.place = listed == qty and "Listed" or listed > 0 and "Partly listed" or inBags == 0 and "In the mail" or "Not listed"
  advise(P, item, args)
  local priced = item.verdict == "list" or item.verdict == "lower" or item.verdict == "wait"
  if item.moved and priced then item.reason = item.reason .. " " .. MOVED end
  -- Without a price there is nothing to say about goods that cost nothing and are not for sale.
  if item.verdict == "none" and not unit and listed == 0 then return nil end
  -- A vendor's claim is only a hint until one has paid it lately.
  local claim = P:vendor(itemID)
  local better = claim and item.low and not P:vendorProven(itemID) and claim > item.low * (1 - P.cut)
  if better or item.verdict == "test" then
    item.hint = P:vendorStale(itemID) or "The game lists a vendor price of " .. money(claim) .. ", but no vendor has paid it to you yet."
  end
  return item
end

-- The advice for one item, or nil when there is nothing to say about it.
Seller.item = describe

-- args: holdings (all markets), key (this market), log, now and count(itemID), the units carried or in the bank.
function Seller.list(P, args)
  local ids, items = {}, {}
  for _, known in ipairs({ P.market.latest, P.market.history }) do
    for itemID in pairs(known) do ids[itemID] = true end
  end
  for _, records in pairs(args.holdings) do
    for itemID in pairs(records) do ids[itemID] = true end
  end
  for itemID in pairs(ids) do items[#items + 1] = describe(P, itemID, args) end
  table.sort(items, function(a, b)
    if ORDER[a.verdict] ~= ORDER[b.verdict] then return ORDER[a.verdict] < ORDER[b.verdict] end
    local first, second = (a.low or 0) * a.qty, (b.low or 0) * b.qty
    if first ~= second then return first > second end
    return a.itemID < b.itemID
  end)
  return items
end

-- One line for each item whose own sales made the advice more careful.
function Seller.learned(P)
  local ids, lines = {}, {}
  for itemID in pairs(P.lessons.misses or {}) do ids[itemID] = true end
  for itemID in pairs(P.lessons.cheap or {}) do ids[itemID] = true end
  for _, itemID in ipairs(ns.Stats.sortedKeys(ids)) do
    local lesson = P:lesson(itemID)
    if lesson then
      local text = P:name(itemID) .. ": "
      if lesson.back > 0 then
        text = text .. lesson.back .. " came back unsold, so " ..
          (P:demand(itemID) < 1 and "none are suggested for now." or "fewer are suggested.")
      end
      if lesson.price then
        text = text .. (lesson.back > 0 and " Sold" or "sold") .. " for less than planned, so " .. money(lesson.price) ..
          " is now expected."
      end
      lines[#lines + 1] = text
    end
  end
  return lines
end
