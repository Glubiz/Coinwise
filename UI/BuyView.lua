local _, ns = ...

local Theme = ns.Theme

local PAD = 20
local TIERS, SUMS, SKIPS = 6, 6, 3
local ROW_HEIGHT = 88

local list, request, wanted
local w = { tiers = {}, sums = {}, skips = {} }
-- The purchase in progress: stage is nil, "waiting", "quoted", "confirming" or "done".
local buying = {}
-- A purchase whose outcome is unknown: {itemID=, text=, seen=}. Outlives the window.
local unknown

-- A confirmed purchase cannot be taken back, so its state stays until the server answers.
local function reset()
  if buying.stage == "confirming" then return end
  if buying.stage == "waiting" or buying.stage == "quoted" then ns.Buyer.cancel() end
  buying = {}
end

local function pick(item)
  reset()
  w.message = nil
  list.selected = item.key
  ns.Scanner.live(item.buy.itemID)
  request()
end

local function percentBelow(P, itemID)
  local usual, low = P:usual(itemID), P:low(itemID)
  if not low or not usual or usual.n < 5 or low >= usual.mid then return nil end
  return math.floor((1 - low / usual.mid) * 100 + 0.5) .. "% below usual"
end

local function buildRow(row, width)
  row.title = Theme.text(row, 17, "text", width - 24, true)
  row.title:SetMaxLines(2)
  Theme.place(row.title, row, 12, 8)
  row.reason = Theme.text(row, 14, "secondary", width - 154, true)
  row.reason:SetMaxLines(2)
  Theme.place(row.reason, row, 12, 50)
  row.gain = Theme.text(row, 17, "accent", 120, false, "RIGHT")
  Theme.place(row.gain, row, width - 132, 48)
  row.deal = Theme.text(row, 14, "secondary", 120, false, "RIGHT")
  Theme.place(row.deal, row, width - 132, 70)
  row:SetScript("OnClick", function(self) pick(self.item) end)
end

local function fillRow(row, item)
  row.title:SetText(item.label)
  row.reason:SetText(item.play.title)
  row.gain:SetText((item.repeated and "same " or "") .. Theme.gain(item.play.gain))
  row.deal:SetText(item.deal)
end

local function clickMain()
  local item = w.current
  if not item then return end
  local itemID = item.buy.itemID
  if w.native then
    local ok, text = ns.Buyer.openNative(itemID)
    w.message = ok and nil or text
  elseif buying.stage == "quoted" then
    buying.stage = "confirming"
    local ok, text = ns.Buyer.confirm(w.quoted)
    if not ok and buying.stage == "confirming" then buying.stage, w.message = text and "quoted", text end
  elseif not buying.stage and unknown and unknown.itemID == itemID and not unknown.seen then
    unknown.seen = true
  elseif not buying.stage then
    w.message = nil
    if unknown and unknown.itemID ~= itemID then unknown = nil end
    buying = { key = item.key, itemID = itemID, qty = item.buy.qty, maxUnit = item.buy.maxUnit, stage = "waiting" }
    local ok, text = ns.Buyer.start(itemID, buying.qty, buying.maxUnit)
    if not ok then buying, w.message = {}, text end
  end
  request()
end

local function clickSecond()
  if buying.stage == "quoted" or buying.stage == "waiting" then
    reset()
    w.message = "Cancelled. Nothing was bought."
    return request()
  end
  for i, item in ipairs(list.items) do
    if item.key == list.selected then
      return pick(list.items[i + 1] or list.items[1])
    end
  end
end

local function buildBuy(page, width, height, redraw)
  request = redraw
  local left = math.floor(width * 0.4)
  local detail = width - left - 2 * PAD
  local rows = math.max(3, math.floor((height - 76 - 172) / (ROW_HEIGHT + 6)))
  w.buyTitle = Theme.text(page, 22, "text", left - 2 * PAD)
  w.buyTitle:SetText("What to buy now")
  Theme.place(w.buyTitle, page, PAD, 10)
  w.spend = Theme.text(page, 14, "secondary", left - 2 * PAD, true)
  Theme.place(w.spend, page, PAD, 38)
  list = Theme.list(page, left - 2 * PAD, ROW_HEIGHT, rows, buildRow, fillRow)
  Theme.place(list.frame, page, PAD, 76)
  w.skipTitle = Theme.text(page, 15, "text", left - 2 * PAD)
  w.skipTitle:SetText("Leave these today")
  w.skipTop = 76 + rows * (ROW_HEIGHT + 6) + 22
  w.page, w.height = page, height
  Theme.place(w.skipTitle, page, PAD, w.skipTop)
  for i = 1, SKIPS do
    w.skips[i] = Theme.text(page, 14, "secondary", left - 2 * PAD, true)
    w.skips[i]:SetMaxLines(4)
  end

  local panel = CreateFrame("Frame", nil, page)
  panel:SetSize(detail, height)
  Theme.place(panel, page, left + PAD, 0)
  w.detail = panel
  w.name = Theme.text(panel, 24, "text", detail)
  Theme.place(w.name, panel, 0, 10)
  w.why = Theme.text(panel, 15, "secondary", detail, true)
  w.why:SetMaxLines(3)
  Theme.place(w.why, panel, 0, 40)
  w.listed = Theme.text(panel, 15, "text", math.floor(detail / 2))
  w.listed:SetText("Listed now, cheapest first")
  Theme.place(w.listed, panel, 0, 98)
  w.usual = Theme.text(panel, 14, "secondary", math.floor(detail / 2), false, "RIGHT")
  Theme.place(w.usual, panel, detail - math.floor(detail / 2), 98)
  w.barWidth = detail - 90 - 150
  for i = 1, TIERS do
    local tier = CreateFrame("Frame", nil, panel)
    tier:SetSize(detail, 20)
    Theme.place(tier, panel, 0, 98 + i * 22)
    tier.price = Theme.text(tier, 14, "text", 80, false, "RIGHT")
    Theme.place(tier.price, tier, 0, 2)
    tier.take = tier:CreateTexture(nil, "ARTWORK")
    tier.take:SetColorTexture(Theme.rgb("accent"))
    tier.take:SetPoint("TOPLEFT", tier, "TOPLEFT", 90, 0)
    tier.rest = tier:CreateTexture(nil, "ARTWORK")
    tier.rest:SetColorTexture(Theme.rgb("rest"))
    tier.note = Theme.text(tier, 14, "secondary", 140)
    Theme.place(tier.note, tier, detail - 140, 2)
    w.tiers[i] = tier
  end
  w.limit = Theme.text(panel, 15, "text", detail, true)
  Theme.place(w.limit, panel, 0, 256)
  for i = 1, SUMS do
    local line = { label = Theme.text(panel, 14, "secondary", detail - 130),
      value = Theme.text(panel, 14, "text", 120, false, "RIGHT") }
    Theme.place(line.label, panel, 0, 298 + (i - 1) * 19)
    Theme.place(line.value, panel, detail - 120, 298 + (i - 1) * 19)
    w.sums[i] = line
  end
  w.makeLabel = Theme.text(panel, 18, "text", detail - 170)
  Theme.place(w.makeLabel, panel, 0, 416)
  w.make = Theme.text(panel, 20, "accent", 160, false, "RIGHT")
  Theme.place(w.make, panel, detail - 160, 416)
  w.sure = Theme.text(panel, 14, "secondary", detail, true)
  w.sure:SetMaxLines(2)
  Theme.place(w.sure, panel, 0, 444)
  w.status = Theme.text(panel, 15, "accent", detail, true)
  w.status:SetMaxLines(2)
  Theme.place(w.status, panel, 0, height - 98)
  w.statusWidth = detail
  w.dismiss = Theme.button(page, 90, 34, "control", "Dismiss", function()
    unknown = nil
    request()
  end)
  Theme.place(w.dismiss, page, left + PAD + detail - 90, height - 100)
  w.main = Theme.button(panel, detail - 140, 46, "accent", "", clickMain)
  Theme.place(w.main, panel, 0, height - 58)
  w.second = Theme.button(panel, 130, 46, "control", "Next item", clickSecond)
  Theme.place(w.second, panel, detail - 130, height - 58)
  w.none = Theme.text(page, 17, "secondary", detail, true)
  Theme.place(w.none, page, left + PAD, 40)
end

local function buyItems(P, result)
  local items, seen, counted, summed = {}, {}, {}, {}
  local spend, make = 0, 0
  for _, buy in ipairs(ns.Ranker.buys(result)) do
    local play = buy.play
    items[#items + 1] = { key = play.id .. ":" .. buy.itemID, buy = buy, play = play, repeated = seen[play.id],
      label = Theme.name(P, buy.itemID) .. " x " .. buy.qty,
      deal = percentBelow(P, buy.itemID) or ("about " .. ns.Format.money(buy.cost)) }
    seen[play.id] = true
    counted[buy.itemID] = true
  end
  -- Totals skip a play that wants listings already counted, or gold the plays above it spend.
  for _, plays in ipairs({ result.first, result.ranked }) do
    for _, play in ipairs(plays) do
      local free = play.buys[1] ~= nil
      for _, buy in ipairs(play.buys) do
        if summed[buy.itemID] then free = false end
      end
      if free and spend + play.cash <= P:cash() then
        for _, buy in ipairs(play.buys) do summed[buy.itemID] = true end
        spend, make = spend + play.cash, make + play.gain
      end
    end
  end
  return items, spend, make, counted
end

local function skipIDs(counted)
  local set, ids = {}, {}
  for _, recipe in pairs(ns.App.char().recipes) do
    for _, reagent in ipairs(recipe.reagents) do
      if not ns.VendorGoods[reagent[1]] then set[reagent[1]] = true end
    end
  end
  for itemID in pairs(ns.App.db.reminders) do set[itemID] = true end
  for itemID in pairs(set) do
    if not counted[itemID] then ids[#ids + 1] = itemID end
  end
  table.sort(ids)
  return ids
end

local function drawTiers(P, buy)
  local latest = P.market.latest[buy.itemID]
  local tiers = latest and latest.tiers or {}
  local top, left = 1, buy.qty
  for _, tier in ipairs(tiers) do top = math.max(top, tier[2]) end
  for i, frame in ipairs(w.tiers) do
    local tier = tiers[i]
    frame:SetShown(tier ~= nil)
    if tier then
      local take = tier[1] <= buy.maxUnit and math.min(tier[2], left) or 0
      left = left - take
      local taken, rest = w.barWidth * take / top, w.barWidth * (tier[2] - take) / top
      frame.price:SetText(ns.Format.money(tier[1]))
      frame.take:SetShown(take > 0)
      frame.take:SetSize(math.max(1, taken), 18)
      frame.rest:SetShown(rest > 0)
      frame.rest:SetSize(math.max(1, rest), 18)
      frame.rest:ClearAllPoints()
      frame.rest:SetPoint("TOPLEFT", frame, "TOPLEFT", 90 + taken, 0)
      frame.note:SetText(take > 0 and ("buy " .. take .. " of " .. tier[2]) or (tier[2] .. " listed, skip"))
    end
  end
end

local function drawButtons(item)
  local itemID = item.buy.itemID
  local info = ns.Items.get(itemID)
  local open, stage = ns.Scanner.isOpen(), buying.stage
  w.native = info ~= nil and not info.commodity
  local label, active = "Buy " .. item.buy.qty .. " for about " .. ns.Format.money(item.buy.cost), true
  if w.native then
    label = "Show in auction house"
  elseif stage == "waiting" then
    label, active = "Asking for a price...", false
  elseif stage == "quoted" then
    w.quoted = buying.total
    label = "Confirm " .. ns.Format.money(buying.total)
  elseif stage == "confirming" then
    label, active = "Buying...", false
  elseif stage == "done" then
    label, active = "Bought", false
  elseif unknown and unknown.itemID == itemID and not unknown.seen then
    label = "I checked my mail"
  end
  if not open then label, active = "Open the auction house to buy", false end
  w.main:SetLabel(label)
  w.main:SetActive(active)
  w.second:SetLabel((stage == "waiting" or stage == "quoted") and "Cancel" or "Next item")
  w.second:SetActive(stage ~= "confirming")
end

local function drawDetail(P, item)
  local buy, play = item.buy, item.play
  w.name:SetText(item.label)
  w.why:SetText(play.reason)
  local usual = P:usual(buy.itemID)
  local text = usual and ("Usually " .. ns.Format.money(usual.mid) .. ", " .. usual.n .. " days")
  w.usual:SetText(text or "No history yet")
  drawTiers(P, buy)
  w.limit:SetText("Pay up to " .. ns.Format.money(buy.maxUnit) ..
    " each, on average. That is the dearest price in this plan; a higher quote is refused.")
  for i, line in ipairs(w.sums) do
    local entry = play.sum[i]
    line.label:SetText(entry and entry.label or "")
    line.value:SetText(entry and ns.Format.money(entry.copper) or "")
  end
  w.makeLabel:SetText("You make, for the whole play")
  w.make:SetText(Theme.gain(play.gain))
  w.sure:SetText("How sure is this? " .. play.sure)
  drawButtons(item)
end

-- Stacked under the list; one that does not fit whole is left out.
local function drawSkips(P, skips)
  local y = w.skipTop + 22
  w.skipTitle:SetShown(skips[1] ~= nil)
  for i, line in ipairs(w.skips) do
    local skip = skips[i]
    line:SetText(skip and (Theme.name(P, skip.itemID) .. ". " .. skip.reason) or "")
    local bottom = skip and y + line:GetStringHeight()
    line:SetShown(bottom ~= nil and bottom <= w.height)
    if bottom then
      Theme.place(line, w.page, PAD, y)
      y = bottom + 4
    end
  end
end

local function drawBuy()
  local P = ns.App.pricing()
  -- Farms buy nothing, so either mode gives the same list, and the panel's result is reused.
  local result = ns.App.plays()
  local items, spend, make, counted = buyItems(P, result)
  -- A purchase in progress stays on screen even when new prices drop it from the list.
  if buying.stage and buying.stage ~= "done" then
    local still = false
    for _, item in ipairs(items) do
      if item.key == buying.key and item.buy.qty == buying.qty then still = true end
    end
    if not still and buying.stage ~= "confirming" then
      reset()
      w.message = "Prices changed, so the purchase was cancelled."
    end
  end
  if wanted then
    for i, item in ipairs(items) do
      if item.key == wanted then list.selected, list.offset = wanted, i - 1 end
    end
    wanted = nil
  end
  local current = list.set(items)
  if current and buying.stage and buying.key ~= current.key then reset() end
  w.current = current
  w.spend:SetText(current and ("Spend about " .. ns.Format.money(spend) .. " to make about " ..
    ns.Format.money(make) .. ", if it sells as estimated.") or "")

  local skips = ns.Ranker.skips(P, skipIDs(counted))
  drawSkips(P, skips)

  w.detail:SetShown(current ~= nil)
  w.none:SetShown(current == nil)
  w.dismiss:SetShown(unknown ~= nil)
  w.status:SetWidth(unknown and w.statusWidth - 100 or w.statusWidth)
  if current then
    drawDetail(P, current)
    local note = w.message or unknown and unknown.text
    local _, color = Theme.age()
    if not note and color == "above" then note = "These prices are old. Scan again before you buy." end
    w.status:SetText(note or "")
    return
  end
  if not P.market.lastScan then return w.none:SetText("Scan at the auction house first.") end
  local text = "Nothing is worth buying at these prices."
  local note = w.message or unknown and unknown.text
  if note then text = note .. " " .. text end
  if not next(ns.App.char().recipes) then
    text = text .. " Open your profession window once so Coinwise can read your recipes."
  end
  w.none:SetText(text)
end

local function quoteFor(itemID)
  return buying.itemID == itemID and (buying.stage == "waiting" or buying.stage == "quoted")
end

ns.Events.listen("BUY_QUOTE", function(itemID, total, ok)
  if not quoteFor(itemID) then return end
  if ok then
    buying.stage, buying.total = "quoted", total
  else
    w.message = "Refused. The price is now " .. ns.Format.money(total) .. " for " .. buying.qty ..
      ", above the limit of " .. ns.Format.money(buying.maxUnit) .. " each. Nothing was bought."
    buying = {}
  end
  request()
end)

ns.Events.listen("BUY_DONE", function(itemID, qty, total)
  if buying.itemID ~= itemID then return end
  w.message = "Bought " .. qty .. " for " .. ns.Format.money(total) .. ". It arrives by mail."
  buying.stage = "done"
  if request then request() end
end)

ns.Events.listen("BUY_FAILED", function(itemID, text, lost)
  if buying.itemID ~= itemID then return end
  if lost then
    unknown = { itemID = itemID, text = text }
  else
    w.message = text
  end
  buying = {}
  if request then request() end
end)

ns.AuctionView.addTab({
  title = "What to buy",
  build = buildBuy,
  draw = drawBuy,
  leave = function()
    reset()
    w.message = nil
  end,
  opened = function()
    if w.current then ns.Scanner.live(w.current.buy.itemID) end
  end,
  want = function(itemID, playID)
    wanted = playID .. ":" .. itemID
    ns.Scanner.live(itemID)
  end,
})
