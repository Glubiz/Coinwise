local _, ns = ...

local Mail = {}
ns.Mail = Mail

local MATCH_SECONDS, MAIL_SECONDS = 180, 30 * 86400
local ATTACHMENTS = 12

-- The client's subject formats, such as "Auction expired: %s", turned into patterns.
local function subjectOf(format)
  return "^" .. format:gsub("%p", "%%%0"):gsub("%%%%s", ".+") .. "$"
end

local function returnedKind(subject)
  if not subject then return nil end
  if subject:find(subjectOf(AUCTION_EXPIRED_MAIL_SUBJECT)) then return "expired" end
  if subject:find(subjectOf(AUCTION_REMOVED_MAIL_SUBJECT)) then return "cancelled" end
end

local function attachments(index)
  local items = {}
  for slot = 1, ATTACHMENTS do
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
      -- The count is left out: taking one attachment of several must not make it a new mail.
      if items[1] then
        mail = { returned = returnedKind(subject), items = items, key = UnitName("player") .. "|" .. subject }
      end
    end
    if mail then
      mail.daysLeft, mail.expiry = daysLeft, math.floor(now + daysLeft * 86400)
      mails[#mails + 1] = mail
    end
  end
  return mails
end

-- daysLeft is fixed while the client keeps one list, so an equal value is the same mail however late it is read.
local function claim(seen, mail, claimed, exact)
  local best, bestGap
  for _, entry in ipairs(seen[mail.key] or {}) do
    local gap = math.abs(entry.expiry - mail.expiry)
    local fits = entry.daysLeft == mail.daysLeft or (not exact and gap <= MATCH_SECONDS)
    if fits and not claimed[entry] and (not bestGap or gap < bestGap) then best, bestGap = entry, gap end
  end
  if not best then return end
  claimed[best] = true
  mail.known = true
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
  table.insert(seen[mail.key], { expiry = mail.expiry, daysLeft = mail.daysLeft })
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

  local ids, added
  for _, mail in ipairs(mails) do
    if not mail.known and mail.returned then
      remember(market.seenMail, mail)
      for _, item in ipairs(mail.items) do
        ns.Events.fire("AUCTION_RETURNED", item.itemID, item.count, mail.returned)
      end
      added = true
    elseif not mail.known then
      ids = ids or idsByName()
      local itemID = ids[mail.name]
      if itemID then
        remember(market.seenMail, mail)
        market.sales[itemID] = market.sales[itemID] or {}
        table.insert(market.sales[itemID],
          { t = math.min(now, mail.expiry - MAIL_SECONDS), count = mail.count, gross = mail.gross })
        ns.Events.fire("AUCTION_SOLD", itemID, mail.count, mail.proceeds)
        added = true
      end
    end
  end
  if added then ns.Events.fire("DATA_CHANGED") end
end

ns.Events.on("MAIL_INBOX_UPDATE", read)
