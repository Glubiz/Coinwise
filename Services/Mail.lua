local _, ns = ...

local Mail = {}
ns.Mail = Mail

local MATCH_SECONDS, MAIL_SECONDS = 180, 30 * 86400
-- A kept inbox list gives the same daysLeft when read again; past this long it is a newer mail.
local SAME_LIST_SECONDS = 5400
local EMPTY_SECONDS = 5
-- Counts mailbox visits; waiting is the visit an empty inbox is being rechecked in.
local visit, waiting = 0, nil

-- The client's subject formats, such as "Auction expired: %s", turned into patterns.
local function subjectOf(format)
  return "^" .. format:gsub("%p", "%%%0"):gsub("%%%%s", ".+") .. "$"
end

local function returnedKind(subject)
  if not subject then return nil end
  if AUCTION_EXPIRED_MAIL_SUBJECT and subject:find(subjectOf(AUCTION_EXPIRED_MAIL_SUBJECT)) then return "expired" end
  if AUCTION_REMOVED_MAIL_SUBJECT and subject:find(subjectOf(AUCTION_REMOVED_MAIL_SUBJECT)) then
    return "cancelled"
  end
end

local function attachments(index)
  local items = {}
  for slot = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
    local _, itemID, _, count = GetInboxItem(index, slot)
    if itemID then items[#items + 1] = { itemID = itemID, count = count or 1 } end
  end
  return items
end

-- Sales and returned auctions.
local function auctionMails(now)
  local mails = {}
  for i = 1, GetInboxNumItems() do
    local kind, name, _, bid, buyout, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(i)
    local _, _, _, subject, _, _, daysLeft = GetInboxHeaderInfo(i)
    local mail
    if kind == "seller" and name and daysLeft then
      count = count or 1
      local gross = bid > 0 and bid or buyout
      mail = { name = name, count = count, gross = gross, proceeds = gross - consignment,
        key = table.concat({ UnitName("player"), name, count, bid, buyout, deposit, consignment }, "|") }
    elseif daysLeft and returnedKind(subject) then
      local items = attachments(i)
      if items[1] then
        local total = 0
        for _, item in ipairs(items) do total = total + item.count end
        mail = { returned = returnedKind(subject), items = items, total = total,
          key = UnitName("player") .. "|" .. subject }
      end
    end
    if mail then
      mail.daysLeft, mail.expiry = daysLeft, math.floor(now + daysLeft * 86400)
      mails[#mails + 1] = mail
    end
  end
  return mails
end

-- daysLeft is fixed while the client keeps one list, so an equal value soon after is the same mail. A returned
-- mail only ever holds less than before, and one that left the inbox cannot have become a slightly different one.
local function claim(seen, mail, claimed, exact)
  local best, bestGap
  for _, entry in ipairs(seen[mail.key] or {}) do
    local gap = math.abs(entry.expiry - mail.expiry)
    local fits
    if exact then
      fits = entry.daysLeft == mail.daysLeft and gap <= SAME_LIST_SECONDS
    else
      fits = gap <= MATCH_SECONDS and not entry.gone
    end
    if (mail.total or 0) > (entry.total or math.huge) then fits = false end
    if fits and not claimed[entry] and (not bestGap or gap < bestGap) then best, bestGap = entry, gap end
  end
  if not best then return end
  claimed[best] = true
  mail.known = true
  best.total, best.gone = mail.total, nil
  if exact then return end
  best.daysLeft, best.expiry = mail.daysLeft, mail.expiry
end

local function prune(seen, now)
  for key, entries in pairs(seen) do
    for i = #entries, 1, -1 do
      if entries[i].expiry < now - 86400 then table.remove(entries, i) end
    end
    if #entries == 0 then seen[key] = nil end
  end
end

local function idsByName()
  local ids = {}
  for id, item in pairs(ns.App.db.items) do
    if item.name then
      if ids[item.name] == nil then ids[item.name] = id else ids[item.name] = false end
    end
  end
  -- A shared name means the one you have listed.
  for _, records in pairs(ns.App.char().holdings) do
    for id, entry in pairs(records) do
      local item = ns.App.db.items[id]
      if (entry.listed or 0) > 0 and item and item.name then ids[item.name] = id end
    end
  end
  return ids
end

local function remember(seen, mail)
  seen[mail.key] = seen[mail.key] or {}
  local entry = { expiry = mail.expiry, daysLeft = mail.daysLeft, total = mail.total }
  table.insert(seen[mail.key], entry)
  return entry
end

-- Only this character's mails can be judged from this inbox.
local function markGone(seen, claimed)
  local mine = UnitName("player") .. "|"
  for key, entries in pairs(seen) do
    for _, entry in ipairs(entries) do
      if key:sub(1, #mine) == mine and entry.total and not claimed[entry] then entry.gone = true end
    end
  end
end

-- An inbox not loaded yet reads as empty too, so an empty one is believed only when it stays so.
local function recheckEmpty()
  if waiting == visit then return end
  waiting = visit
  local asked = visit
  C_Timer.After(EMPTY_SECONDS, function()
    waiting = nil
    local shown, total = GetInboxNumItems()
    if asked ~= visit or (total or shown) > 0 then return end
    markGone(ns.DB.market(ns.App.db, ns.App.marketKey(true)).seenMail, {})
    ns.Events.fire("INBOX_READ", {}, true)
  end)
end

local function read()
  local now = time()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey(true))
  local mails = auctionMails(now)
  prune(market.seenMail, now)

  local claimed = {}
  for _, exact in ipairs({ true, false }) do
    for _, mail in ipairs(mails) do
      if not mail.known then claim(market.seenMail, mail, claimed, exact) end
    end
  end

  -- What the inbox still holds. With all of it listed, a returned mail that is missing has been collected.
  local shown, total = GetInboxNumItems()
  local empty = (total or shown) == 0
  local whole = not empty and (total or shown) <= shown
  local attached = {}
  for i = 1, shown do
    for _, item in ipairs(attachments(i)) do attached[item.itemID] = (attached[item.itemID] or 0) + item.count end
  end

  local ids, drops, added
  for _, mail in ipairs(mails) do
    if not mail.known and mail.returned then
      claimed[remember(market.seenMail, mail)] = true
      for _, item in ipairs(mail.items) do
        ns.Events.fire("AUCTION_RETURNED", item.itemID, item.count, mail.returned)
      end
      added = true
    elseif not mail.known then
      ids = ids or idsByName()
      drops = drops or ns.DungeonRuns.names()
      local itemID, dropID = ids[mail.name], ids[mail.name] == nil and drops[mail.name]
      if itemID then
        remember(market.seenMail, mail)
        market.sales[itemID] = market.sales[itemID] or {}
        table.insert(market.sales[itemID],
          { t = math.min(now, mail.expiry - MAIL_SECONDS), count = mail.count, gross = mail.gross })
        ns.Events.fire("AUCTION_SOLD", itemID, mail.count, mail.proceeds, mail.gross)
        added = true
      elseif dropID then
        -- Gear sold under its full name, such as "of the Bear", is known only from the dungeon that dropped it.
        remember(market.seenMail, mail)
        ns.DungeonRuns.auctioned(dropID, mail.count, 0, mail.proceeds)
      end
    end
  end
  if whole then markGone(market.seenMail, claimed) end
  if empty then recheckEmpty() end
  ns.Events.fire("INBOX_READ", attached, whole)
  if added then ns.Events.fire("DATA_CHANGED") end
end

ns.Events.on("MAIL_INBOX_UPDATE", read)
ns.Events.on("MAIL_CLOSED", function() visit = visit + 1 end)
