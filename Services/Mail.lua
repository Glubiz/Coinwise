local _, ns = ...

local Mail = {}
ns.Mail = Mail

local MATCH_SECONDS, MAIL_SECONDS = 180, 30 * 86400

local function saleMails(now)
  local mails = {}
  for i = 1, GetInboxNumItems() do
    local kind, name, _, bid, buyout, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(i)
    local daysLeft = select(7, GetInboxHeaderInfo(i))
    if kind == "seller" and name and daysLeft then
      count = count or 1
      mails[#mails + 1] = { name = name, count = count, gross = bid > 0 and bid or buyout, daysLeft = daysLeft,
        expiry = math.floor(now + daysLeft * 86400),
        key = table.concat({ UnitName("player"), name, count, bid, buyout, deposit, consignment }, "|") }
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
  return ids
end

local function read()
  local now = time()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey(true))
  local mails = saleMails(now)
  prune(market.seenMail, now)

  local claimed = {}
  for _, exact in ipairs({ true, false }) do
    for _, mail in ipairs(mails) do
      if not mail.known then claim(market.seenMail, mail, claimed, exact) end
    end
  end

  local ids, added
  for _, mail in ipairs(mails) do
    if not mail.known then
      ids = ids or idsByName()
      local itemID = ids[mail.name]
      if itemID then
        market.seenMail[mail.key] = market.seenMail[mail.key] or {}
        table.insert(market.seenMail[mail.key], { expiry = mail.expiry, daysLeft = mail.daysLeft })
        market.sales[itemID] = market.sales[itemID] or {}
        table.insert(market.sales[itemID],
          { t = math.min(now, mail.expiry - MAIL_SECONDS), count = mail.count, gross = mail.gross })
        added = true
      end
    end
  end
  if added then ns.Events.fire("DATA_CHANGED") end
end

ns.Events.on("MAIL_INBOX_UPDATE", read)
