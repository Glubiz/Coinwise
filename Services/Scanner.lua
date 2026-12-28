local _, ns = ...

local Scanner = {}
ns.Scanner = Scanner

local COOLDOWN, ANSWER_SECONDS, TRIES = 900, 75, 3
local BUDGET_MS, SETTLE_SECONDS, TIERS = 7, 1, 6

local frame = CreateFrame("Frame")
local open, scan, lastList = false, nil, nil
local lastSent, lastDone = 0, 0
local wanted = {}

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

local function stop()
  scan = nil
  frame:SetScript("OnUpdate", nil)
end

local function fail(text)
  stop()
  ns.Events.fire("SCAN_FAILED", text)
end

local function request()
  scan.tries = scan.tries + 1
  scan.deadline = GetTime() + ANSWER_SECONDS
  lastSent = GetTime()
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
    if entry.tiers[1] then ns.History.record(market.history, itemID, day, entry.tiers[1][1], entry.qty) end
  end
  market.lastScan = time()
  lastDone = market.lastScan
  lastList = fingerprint(scan.count)
  stop()
  ns.Events.fire("SCAN_DONE")
end

local function update()
  if not scan.items then
    if GetTime() < scan.deadline then return end
    if scan.tries < TRIES and ready() then return request() end
    if scan.tries < TRIES and GetTime() < scan.deadline + ANSWER_SECONDS then return end
    return fail("The auction house did not answer. Wait a few minutes, then scan again.")
  end
  local start = debugprofilestop()
  local count = C_AuctionHouse.GetNumReplicateItems()
  if count < scan.index then return fail("The auction list changed while it was read. Nothing was saved.") end
  if count ~= scan.count then
    scan.count = count
    scan.changed = GetTime()
  end
  while scan.index < count do
    readRow(scan.index)
    scan.index = scan.index + 1
    if debugprofilestop() - start >= BUDGET_MS then break end
  end
  ns.Events.fire("SCAN_PROGRESS", scan.index / count)
  if scan.index >= count and GetTime() - scan.changed >= SETTLE_SECONDS then finish() end
end

function Scanner.scan()
  local ok, left = Scanner.canScan()
  if not ok then
    if not open then return false, "Open the auction house first." end
    if scan then return false, "A scan is already running." end
    if left > 0 then return false, "The next scan is possible in " .. ns.Format.duration(left) .. "." end
    return false, "The auction house is busy. Try again in a moment."
  end
  scan = { key = ns.App.marketKey(), tries = 0 }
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
  if not scan or scan.items then return end
  local count = C_AuctionHouse.GetNumReplicateItems()
  if count == 0 then return end
  local list = fingerprint(count)
  if list == lastList then return end
  lastList = list
  scan.items, scan.index, scan.count = {}, 0, count
  scan.changed, scan.t = GetTime(), time()
end)

ns.Events.on("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemID)
  if not wanted[itemID] then return end
  wanted[itemID] = nil
  local tiers, qty, mine = {}, 0, 0
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
    local row = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    local others = row and row.quantity - row.numOwnerItems or 0
    mine = mine + (row and row.numOwnerItems or 0)
    if others > 0 then
      addTier(tiers, row.unitPrice, others)
      qty = qty + others
    end
  end
  local latest = ns.DB.market(ns.App.db, ns.App.marketKey()).latest
  if not C_AuctionHouse.HasFullCommoditySearchResults(itemID) and latest[itemID] then
    qty = math.max(qty, latest[itemID].qty)
    mine = math.max(mine, latest[itemID].mine or 0)
  end
  latest[itemID] = { t = time(), qty = qty, tiers = tiers, mine = mine > 0 and mine or nil }
  ns.Events.fire("LIVE_PRICE", itemID)
end)

ns.Events.on("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", function() lastSent = GetTime() end)

ns.Events.on("AUCTION_HOUSE_SHOW", function() open = true end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  open = false
  wanted = {}
  if scan then fail("Scan stopped: the auction house closed. Nothing was saved.") end
end)
