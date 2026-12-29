local _, ns = ...

local Scanner = {}
ns.Scanner = Scanner

local COOLDOWN, ANSWER_SECONDS, TRIES = 900, 75, 3
local BUDGET_MS, SETTLE_SECONDS, TIERS = 7, 10, 6
local CHECK_ANSWER_SECONDS, CHECK_ITEM_SECONDS = 15, 90

local frame = CreateFrame("Frame")
local open, scan, lastList = false, nil, nil
local lastSent, lastDone = 0, 0
local wanted = {}
-- The price check in progress: {ids, i, sent, more, deadline, limit}.
local checker, checking = CreateFrame("Frame"), nil

local function addTier(tiers, unit, qty)
  for i, tier in ipairs(tiers) do
    if tier[1] == unit then
      tier[2] = tier[2] + qty
      return
    end
    if unit < tier[1] then
      table.insert(tiers, i, { unit, qty })
      tiers[TIERS + 1] = nil
      return
    end
  end
  if #tiers < TIERS then tiers[#tiers + 1] = { unit, qty } end
end

local function ready()
  return C_AuctionHouse.IsThrottledMessageSystemReady() and GetTime() - lastSent >= 1
end

function Scanner.isOpen()
  return open
end

function Scanner.canScan()
  if not open or scan then return false, 0 end
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local left = math.max(market.lastScan or 0, lastDone) + COOLDOWN - time()
  if left > 0 then return false, left end
  return ready(), 0
end

local function stop(outcome)
  ns.ScanLog.finish(outcome, scan.count)
  scan = nil
  frame:SetScript("OnUpdate", nil)
end

local function fail(text)
  stop(text)
  ns.Events.fire("SCAN_FAILED", text)
end

local function request()
  scan.tries = scan.tries + 1
  scan.deadline = GetTime() + ANSWER_SECONDS
  lastSent = GetTime()
  ns.ScanLog.sent()
  C_AuctionHouse.ReplicateItems()
end

-- The old list keeps sending update events, so it is told apart by size and end rows.
local function fingerprint(count)
  local parts = { count }
  for _, index in ipairs({ 0, count - 1 }) do
    local row = { C_AuctionHouse.GetReplicateItemInfo(index) }
    parts[#parts + 1] = ("%s:%s:%s"):format(tostring(row[17]), tostring(row[3]), tostring(row[10]))
  end
  return table.concat(parts, "/")
end

-- The owner is named only on your own auctions, by first name or by first name and surname.
local function own(owner)
  if not owner then return false end
  local name, surname = UnitName("player")
  return owner == name or (surname ~= nil and owner == name .. " " .. surname)
end

local function readRow(index)
  local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID =
    C_AuctionHouse.GetReplicateItemInfo(index)
  if not itemID or itemID == 0 or not count or count < 1 then return end
  local mine = own(owner)
  if not mine and (not buyout or buyout < 1) then return end
  local entry = scan.items[itemID]
  if not entry then
    entry = { t = scan.t, qty = 0, tiers = {} }
    scan.items[itemID] = entry
    ns.Items.get(itemID)
  end
  if mine then
    entry.mine = (entry.mine or 0) + count
    return
  end
  entry.qty = entry.qty + count
  addTier(entry.tiers, math.ceil(buyout / count), count)
end

local function finish()
  local db, day = ns.App.db, ns.App.day()
  local market = ns.DB.market(db, scan.key)
  market.latest = scan.items
  for itemID, entry in pairs(scan.items) do
    ns.Pricing.watch(market, itemID, day, entry.tiers)
    if entry.tiers[1] then ns.History.record(market.history, itemID, day, entry.tiers[1][1], entry.qty) end
  end
  market.lastScan = time()
  lastDone = market.lastScan
  lastList = fingerprint(scan.count)
  stop("done")
  ns.Events.fire("SCAN_DONE")
end

-- Whole seconds since Scan was pressed, while no list has arrived.
function Scanner.waited()
  if scan and not scan.items then return math.floor(GetTime() - scan.started) end
end

local function update(_, elapsed)
  ns.ScanLog.frame(elapsed)
  if not scan.items then
    local waited = Scanner.waited()
    if waited ~= scan.waited then
      scan.waited = waited
      ns.Events.fire("SCAN_WAITING")
    end
    if GetTime() < scan.deadline then return end
    if scan.tries < TRIES and ready() then return request() end
    if scan.tries < TRIES and GetTime() < scan.deadline + ANSWER_SECONDS then return end
    return fail("The auction house did not answer. Wait a few minutes, then scan again.")
  end
  local start = debugprofilestop()
  local count = C_AuctionHouse.GetNumReplicateItems()
  if count ~= scan.count then
    scan.count, scan.readAt = count, nil
    ns.ScanLog.rows(count)
  end
  if count == 0 or count < scan.index then return fail("The auction list changed while it was read. Nothing was saved.") end
  if scan.index == 0 then ns.ScanLog.firstRead() end
  while scan.index < count do
    readRow(scan.index)
    scan.index = scan.index + 1
    if debugprofilestop() - start >= BUDGET_MS then break end
  end
  local fraction = scan.index / count
  if fraction ~= scan.fraction then
    scan.fraction = fraction
    ns.Events.fire("SCAN_PROGRESS", fraction)
  end
  if fraction < 1 then return end
  -- The list can come in parts, so it is saved only once it has stopped growing.
  scan.readAt = scan.readAt or GetTime()
  if GetTime() - scan.readAt >= SETTLE_SECONDS then finish() end
end

function Scanner.scan()
  local ok, left = Scanner.canScan()
  if not ok then
    if not open then return false, "Open the auction house first." end
    if scan then return false, "A scan is already running." end
    if left > 0 then return false, "The next scan is possible in " .. ns.Format.duration(left) .. "." end
    return false, "The auction house is busy. Try again in a moment."
  end
  -- A list the client already holds is old, also one that was never saved.
  local held = C_AuctionHouse.GetNumReplicateItems()
  if not ns.Events.secret(held) and held > 0 then lastList = fingerprint(held) end
  scan = { key = ns.App.marketKey(), tries = 0, started = GetTime() }
  ns.ScanLog.start(lastList)
  request()
  frame:SetScript("OnUpdate", update)
  return true
end

function Scanner.live(itemID)
  if not open or scan or not ready() then return false end
  if ns.Items.commodity(itemID) == false then return false end
  wanted[itemID] = true
  lastSent = GetTime()
  C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(itemID), {}, false)
  return true
end

ns.Events.on("REPLICATE_ITEM_LIST_UPDATE", function()
  if not scan and not ns.ScanLog.listening() then return end
  local count = C_AuctionHouse.GetNumReplicateItems()
  if ns.Events.secret(count) then return end
  local list = count > 0 and fingerprint(count) or nil
  ns.ScanLog.list(count, list)
  if not scan or scan.items or not list or list == lastList then return end
  lastList = list
  scan.items, scan.index, scan.count = {}, 0, count
  scan.t = time()
end)

function Scanner.cancelCheck()
  checking = nil
  checker:SetScript("OnUpdate", nil)
end

local function failCheck(text)
  Scanner.cancelCheck()
  ns.Events.fire("CHECK_FAILED", text .. " Nothing was bought.")
end

local function nextCheck()
  checking.i, checking.sent, checking.more = checking.i + 1, false, false
  if not checking.ids[checking.i] then
    Scanner.cancelCheck()
    return ns.Events.fire("CHECK_DONE")
  end
  checking.deadline, checking.limit = GetTime() + CHECK_ANSWER_SECONDS, GetTime() + CHECK_ITEM_SECONDS
  ns.Events.fire("CHECK_PROGRESS", checking.i, #checking.ids)
end

local function updateCheck()
  if scan then return failCheck("A scan started, so the check stopped.") end
  if GetTime() > math.min(checking.deadline, checking.limit) then
    return failCheck(checking.sent and "The auction house did not send all the prices. Check again."
      or "The auction house is busy. Check again.")
  end
  local itemID = checking.ids[checking.i]
  if not checking.sent then
    if Scanner.live(itemID) then
      checking.sent, checking.deadline = true, GetTime() + CHECK_ANSWER_SECONDS
    end
  elseif checking.more and ready() then
    checking.more, lastSent = false, GetTime()
    C_AuctionHouse.RequestMoreCommoditySearchResults(itemID)
  end
end

-- Asks for the price of each item in turn. CHECK_DONE follows only when every list arrived whole.
function Scanner.check(ids)
  if not open then return false, "Open the auction house first." end
  if scan then return false, "Wait for the scan to finish." end
  checking = { ids = ids, i = 0 }
  checker:SetScript("OnUpdate", updateCheck)
  nextCheck()
  return true
end

local function searched(itemID)
  if not wanted[itemID] then return end
  local tiers, qty, mine, rival, alts = {}, 0, 0, nil, false
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
    local row = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    local others = row and row.quantity - row.numOwnerItems or 0
    mine = mine + (row and row.numOwnerItems or 0)
    if others > 0 then
      addTier(tiers, row.unitPrice, others)
      qty = qty + others
      -- Auctions of your other characters are no rivals when you sell.
      if row.containsAccountItem and row.numOwnerItems == 0 then
        alts = true
      else
        rival = math.min(rival or row.unitPrice, row.unitPrice)
      end
    end
  end
  local latest = ns.DB.market(ns.App.db, ns.App.marketKey()).latest
  local full, before = C_AuctionHouse.HasFullCommoditySearchResults(itemID), latest[itemID]
  local current = checking ~= nil and checking.sent and checking.ids[checking.i] == itemID
  if current and not full then
    checking.more, checking.deadline = true, GetTime() + CHECK_ANSWER_SECONDS
  else
    wanted[itemID] = nil
  end
  -- Part of a list never replaces a whole one that still allows a purchase.
  if not full and not current and ns.Deals.fresh(before, time()) then
    return
  end
  if not full and before then
    qty = math.max(qty, before.qty)
    mine = math.max(mine, before.mine or 0)
  end
  local seller
  if alts then seller = rival or false end
  latest[itemID] = { t = time(), checked = full and time() or nil, part = not full or nil, qty = qty, tiers = tiers,
    mine = mine > 0 and mine or nil, rival = seller }
  ns.Pricing.watch(ns.DB.market(ns.App.db, ns.App.marketKey()), itemID, ns.App.day(), tiers)
  ns.Events.fire("LIVE_PRICE", itemID)
  if current and full then nextCheck() end
end

ns.Events.on("COMMODITY_SEARCH_RESULTS_UPDATED", searched)
ns.Events.on("COMMODITY_SEARCH_RESULTS_ADDED", searched)

ns.Events.on("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", function() lastSent = GetTime() end)

ns.Events.on("AUCTION_HOUSE_SHOW", function() open = true end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  open = false
  wanted = {}
  if checking then failCheck("The auction house closed before all prices were checked.") end
  if scan then fail("Scan stopped: the auction house closed. Nothing was saved.") end
end)
