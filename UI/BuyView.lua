local _, ns = ...

local Theme = ns.Theme

local PAD = 18
local TIERS, TIER_HEIGHT, LEAST_TIERS, SKIPS = 6, 22, 3, 3
local ROW_HEIGHT, LIST_TOP = 84, 74
-- A plan taking more than this percent of your gold says what can be lost.
local BIG_PERCENT = 25

local list, request, wanted
local w = { tiers = {}, skips = {} }
-- The purchase in progress: stage is nil, "checking", "waiting", "quoted", "confirming" or "done"; item is the list entry it
-- was started from and money the gold it was planned with.
local buying = {}
-- Purchases whose outcome is unknown: itemID to {text=, seen=}. Outlives the window.
local unknown = {}

-- A confirmed purchase cannot be taken back, so its state stays until the server answers.
local function reset()
  if buying.stage == "confirming" then return end
  if buying.stage == "waiting" or buying.stage == "quoted" then ns.Buyer.cancel() end
  if buying.stage == "checking" then ns.Scanner.cancelCheck() end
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
  if not low or not usual or usual.n < 5 or low >= usual.mid or P:moved(itemID) then return nil end
  return math.floor((1 - low / usual.mid) * 100 + 0.5) .. "% cheaper than usual"
end

-- What the purchase is for, in a few words.
local function purpose(P, play)
  if play.kind == "flip" then return "To resell" end
  if Theme.unconfirmed(P, play) and play.kind == "vendorflip" then return "For a vendor, price not confirmed" end
  if play.kind == "vendorflip" then return "To sell to a vendor" end
  return "For " .. Theme.name(P, play.itemID)
end

local function buildRow(row, width)
  row.icon = Theme.icon(row, 46)
  Theme.place(row.icon, row, 10, 19)
  row.name = Theme.text(row, 17, "text", width - 78, true)
  row.name:SetMaxLines(2)
  row.purpose = Theme.text(row, 15, "secondary", width - 78, true)
  row.purpose:SetMaxLines(2)
  row.cost = Theme.text(row, 17, "text", 116, false, "RIGHT")
  row:SetScript("OnClick", function(self) pick(self.item) end)
end

local function fillRow(row, item)
  row.icon:SetItem(item.buy.itemID, item.buy.qty)
  row.name:SetText(item.name)
  Theme.nameColor(row.name, item.buy.itemID)
  row.cost:SetText(Theme.money(item.buy.cost))
  row.purpose:SetText(item.purpose)
  -- The cost stands beside the second line, which gets the room it leaves.
  local cost = math.ceil(row.cost:GetUnboundedStringWidth()) + 2
  row.cost:SetWidth(cost)
  row.purpose:SetWidth(row:GetWidth() - 86 - cost)
  local name = row.name:GetStringHeight()
  local top = math.floor((ROW_HEIGHT - name - row.purpose:GetStringHeight() - 2) / 2)
  Theme.place(row.name, row, 68, top)
  Theme.place(row.purpose, row, 68, top + name + 2)
  Theme.place(row.cost, row, row:GetWidth() - 10 - cost, top + name)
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
  elseif not buying.stage and unknown[itemID] and not unknown[itemID].seen then
    unknown[itemID].seen = true
  elseif not buying.stage then
    w.message = nil
    local stale = ns.Deals.stale(ns.App.pricing(), item.play)
    if stale[1] then
      buying = { key = item.key, stage = "checking", item = item, progress = "Checking prices..." }
      local ok, text = ns.Scanner.check(stale)
      if not ok then buying, w.message = {}, text end
      return request()
    end
    for id, entry in pairs(unknown) do
      if entry.seen then unknown[id] = nil end
    end
    buying = { key = item.key, itemID = itemID, qty = item.buy.qty, maxUnit = item.buy.maxUnit, stage = "waiting",
      item = item, money = w.carried }
    local ok, text = ns.Buyer.start(itemID, buying.qty, buying.maxUnit, function(total)
      return ns.Deals.quoted(ns.App.pricing(), item.play, item.buy, total)
    end)
    if not ok then buying, w.message = {}, text end
  end
  request()
end

local function clickSecond()
  if buying.stage == "quoted" or buying.stage == "waiting" or buying.stage == "checking" then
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
  local left, x, detail = Theme.split(width, PAD)
  local rows = math.max(3, math.floor((height - LIST_TOP - 150) / (ROW_HEIGHT + 6)))
  w.buyTitle = Theme.text(page, 20, "text", 142)
  w.buyTitle:SetText("Buy now")
  Theme.place(w.buyTitle, page, PAD, 4)
  w.have = Theme.text(page, 15, "secondary", left - 142, false, "RIGHT")
  Theme.place(w.have, page, PAD + 142, 8)
  w.spend = Theme.text(page, 15, "secondary", left, true)
  Theme.place(w.spend, page, PAD, 32)
  list = Theme.list(page, left, ROW_HEIGHT, rows, buildRow, fillRow)
  Theme.place(list.frame, page, PAD, LIST_TOP)
  w.skipTitle = Theme.text(page, 17, "accent", left)
  w.skipTitle:SetText("Skip today")
  w.skipTop = LIST_TOP + rows * (ROW_HEIGHT + 6) + 20
  w.page, w.height, w.detailHeight = page, height - PAD, height
  Theme.place(w.skipTitle, page, PAD, w.skipTop)
  for i = 1, SKIPS do
    w.skips[i] = Theme.text(page, 15, "secondary", left, true)
    w.skips[i]:SetMaxLines(4)
  end

  local panel = CreateFrame("Frame", nil, page)
  panel:SetSize(detail, height)
  Theme.place(panel, page, x, 0)
  w.detail, w.flow = panel, Theme.flow(panel, 0)
  w.icon = Theme.icon(panel, 60)
  Theme.place(w.icon, panel, 0, 0)
  w.name = Theme.text(panel, 21, "text", detail - 74, true)
  w.name:SetMaxLines(2)
  w.deal = Theme.text(panel, 16, "profit", detail - 74)
  w.why = Theme.text(panel, 16, "text", detail, true)

  w.listed = Theme.card(panel, detail, 100)
  w.listed.title = Theme.text(w.listed, 16, "text", 100)
  w.listed.title:SetText("Listed now")
  Theme.place(w.listed.title, w.listed, 12, 8)
  w.usual = Theme.text(w.listed, 15, "secondary", detail - 124, false, "RIGHT")
  Theme.place(w.usual, w.listed, 112, 9)
  w.barWidth = detail - 98 - 126
  for i = 1, TIERS do
    local tier = CreateFrame("Frame", nil, w.listed)
    tier:SetSize(detail, TIER_HEIGHT)
    Theme.place(tier, w.listed, 0, 30 + (i - 1) * TIER_HEIGHT)
    tier.price = Theme.text(tier, 15, "text", 86, false, "RIGHT")
    Theme.place(tier.price, tier, 4, 2)
    tier.take = tier:CreateTexture(nil, "ARTWORK")
    tier.take:SetColorTexture(Theme.rgb("profit"))
    tier.take:SetPoint("TOPLEFT", tier, "TOPLEFT", 98, -3)
    tier.rest = tier:CreateTexture(nil, "ARTWORK")
    tier.rest:SetColorTexture(Theme.rgb("line"))
    tier.note = Theme.text(tier, 15, "secondary", 112)
    Theme.place(tier.note, tier, detail - 120, 2)
    w.tiers[i] = tier
  end
  w.limit = Theme.text(panel, 15, "secondary", detail, true)
  w.planTitle = Theme.text(panel, 16, "text", detail - 150)
  w.planTitle:SetText("The whole plan")
  w.pin = Theme.button(panel, 140, 24, "control", "Pin this plan", function()
    ns.Pins.pin(w.current.play)
    w.message = "Pinned. Its steps are in the panel."
    request()
  end)
  w.figures = Theme.figuresCard(panel, detail)
  w.note = Theme.text(panel, 15, "secondary", detail, true)
  w.sure = Theme.text(panel, 16, "text", detail, true)

  w.status = Theme.text(panel, 15, "secondary", detail, true)
  w.status:SetMaxLines(3)
  w.mail = Theme.text(panel, 15, "warn", detail - 100, true)
  w.loss = Theme.text(panel, 15, "warn", detail, true)
  w.dismiss = Theme.button(page, 90, 34, "control", "Dismiss", function()
    unknown = {}
    request()
  end)
  w.main = Theme.button(panel, detail - 118, 48, "accent", "", clickMain)
  w.main:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 18)
  w.second = Theme.button(panel, 110, 48, "control", "Next item", clickSecond)
  w.second:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", 0, 18)
  w.none = Theme.text(page, 17, "secondary", detail, true)
  Theme.place(w.none, page, x, 6)
end

-- A running pinned plan's own purchases: no other plan is listed with these items.
function ns.AuctionView.pinnedBuys(state)
  local own = state and not state.pin.paused and state.play
  return own and own.buys or {}, own
end

local function buyItems(P, result)
  local items, counted, summed, used = {}, {}, {}, {}
  local spend, make, risked = 0, 0, 0
  -- The pinned plan's purchases come first, and no other plan asks for the same item.
  local pinned = {}
  local buys, own = ns.AuctionView.pinnedBuys(ns.Pins.state())
  for _, buy in ipairs(buys) do
    items[#items + 1] = { key = "pin:" .. buy.itemID, play = own,
      buy = { itemID = buy.itemID, qty = buy.qty, cost = buy.cost, maxUnit = buy.maxUnit, play = own },
      name = Theme.name(P, buy.itemID), purpose = "Your pinned plan" }
    counted[buy.itemID], pinned[buy.itemID] = true, true
  end
  local others = {}
  for _, buy in ipairs(ns.Ranker.buys(result)) do
    if not pinned[buy.itemID] then others[#others + 1] = buy end
  end
  for _, buy in ipairs(others) do
    local play = buy.play
    items[#items + 1] = { key = play.id .. ":" .. buy.itemID, buy = buy, play = play,
      name = Theme.name(P, buy.itemID), purpose = purpose(P, play) }
    counted[buy.itemID] = true
  end
  -- Totals skip a play that wants listings or own materials already counted, or gold the plays above it spend.
  for _, plays in ipairs({ result.first, result.ranked }) do
    for _, play in ipairs(plays) do
      -- A test is one unit that may earn nothing, so it is in neither total.
      local free = play.buys[1] ~= nil and not play.test
      for _, buy in ipairs(play.buys) do
        if summed[buy.itemID] then free = false end
      end
      for _, held in ipairs(play.owned or {}) do
        if used[held.itemID] then free = false end
      end
      local risk = play.risk and play.risk.sales and play.cash or 0
      if free and spend + play.cash <= P:cash() and (risk == 0 or risked + risk <= P:room()) then
        for _, buy in ipairs(play.buys) do summed[buy.itemID] = true end
        for _, held in ipairs(play.owned or {}) do used[held.itemID] = true end
        spend, make, risked = spend + play.cash, make + play.gain, risked + risk
      end
    end
  end
  return items, spend, make, counted
end

local function find(items, key, qty)
  for i, item in ipairs(items) do
    if item.key == key and (not qty or item.buy.qty == qty) then return i end
  end
end

-- The planned quantity follows the gold carried, so a waiting purchase is judged by the gold it was started with.
local function stillPlanned(P, items)
  if P.money == buying.money then return find(items, buying.key, buying.qty) ~= nil end
  local before = ns.App.pricing()
  before.money = buying.money
  local result = ns.Ranker.plays({ P = before, char = ns.App.char(), mode = "town",
    minutes = ns.App.db.settings.minutes, now = time() })
  return find((buyItems(before, result)), buying.key, buying.qty) ~= nil
end

-- Keeps the purchase in progress on screen as it was started, or cancels it when it no longer holds.
local function keepPurchase(P, items)
  if buying.stage == "checking" and not find(items, buying.key) then items[#items + 1] = buying.item end
  if buying.stage ~= "waiting" and buying.stage ~= "quoted" then return end
  local short = buying.stage == "quoted" and buying.total > P:cash()
  if short or not stillPlanned(P, items) then
    reset()
    w.message = short and "Your gold no longer covers the total, so the purchase was cancelled."
      or "Prices changed, so the purchase was cancelled."
    return
  end
  items[find(items, buying.key) or #items + 1] = buying.item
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

-- How many price steps the purchase reaches into.
local function stepsUsed(tiers, buy)
  local used, left = 0, buy.qty
  for i, tier in ipairs(tiers) do
    if left <= 0 or tier[1] > buy.maxUnit then break end
    used, left = i, left - tier[2]
  end
  return used
end

local function drawTiers(tiers, buy, room)
  local top, left, shown = 1, buy.qty, 0
  for i = 1, math.min(room, #tiers) do top = math.max(top, tiers[i][2]) end
  for i, frame in ipairs(w.tiers) do
    local tier = i <= room and tiers[i] or nil
    frame:SetShown(tier ~= nil)
    if tier then
      shown = i
      local take = tier[1] <= buy.maxUnit and math.min(tier[2], left) or 0
      left = left - take
      local taken, rest = w.barWidth * take / top, w.barWidth * (tier[2] - take) / top
      frame.price:SetText(Theme.shortMoney(tier[1]))
      frame.take:SetShown(take > 0)
      frame.take:SetSize(math.max(1, taken), 16)
      frame.rest:SetShown(rest > 0)
      frame.rest:SetSize(math.max(1, rest), 16)
      frame.rest:ClearAllPoints()
      frame.rest:SetPoint("TOPLEFT", frame, "TOPLEFT", 98 + taken, -3)
      frame.note:SetText(take == 0 and (tier[2] .. ", skip") or
        ("buy " .. take .. (take < tier[2] and " of " .. tier[2] or "")))
      Theme.color(frame.note, take > 0 and "text" or "secondary")
    end
  end
  w.listed:SetHeight(36 + shown * TIER_HEIGHT)
end

local function drawButtons(item)
  local itemID = item.buy.itemID
  local info = ns.Items.get(itemID)
  local open, stage = ns.Scanner.isOpen(), buying.stage
  w.native = info ~= nil and not info.commodity
  local label, active = "Buy " .. item.buy.qty .. " for about " .. Theme.money(item.buy.cost), true
  if w.native then
    label = "Show in auction house"
  elseif stage == "waiting" then
    label, active = "Asking for a price...", false
  elseif stage == "quoted" then
    w.quoted = buying.total
    label = "Confirm " .. Theme.money(buying.total)
  elseif stage == "confirming" then
    label, active = "Buying...", false
  elseif stage == "done" then
    label, active = "Bought", false
  elseif stage == "checking" then
    label, active = buying.progress, false
  elseif unknown[itemID] and not unknown[itemID].seen then
    label = "I checked my mail"
  elseif #ns.Deals.stale(ns.App.pricing(), item.play) > 0 then
    label = "Check prices"
  end
  if not open then label, active = "Open the auction house to buy", false end
  w.main:SetLabel(label)
  w.main:SetActive(active)
  w.second:SetLabel((stage == "checking" or stage == "waiting" or stage == "quoted") and "Cancel" or "Next item")
  w.second:SetActive(stage ~= "confirming")
end

local LIMITS = { [ns.Deals.NO_GOLD] = true, [ns.Deals.RISKY] = true, [ns.Deals.HALF] = true,
  [ns.Deals.NEAR_HALF] = true }

-- A proven vendor sale carries no risk, so it has nothing to say. A quoted total replaces the planned one.
local function lossWarning(P, item)
  local play, cash = item.play, item.play.cash
  if buying.stage == "quoted" and buying.key == item.key then cash = cash - item.buy.cost + buying.total end
  if not play.risk or not P.money or cash * 100 <= P.money * BIG_PERCENT then return nil end
  return "If nothing sells, you lose up to " .. Theme.money(cash) .. " (" ..
    math.floor(cash * 100 / P.money + 0.5) .. "% of your gold)."
end

local function drawDetail(P, item)
  local buy, play, flow = item.buy, item.play, w.flow
  w.icon:SetItem(buy.itemID, buy.qty)
  w.name:SetText(item.name)
  Theme.nameColor(w.name, buy.itemID)
  local deal = percentBelow(P, buy.itemID)
  w.deal:SetText(deal or "")
  local name = w.name:GetStringHeight()
  local top = deal and math.max(0, math.floor((40 - name) / 2)) or math.floor((60 - name) / 2)
  Theme.place(w.name, w.detail, 74, top)
  Theme.place(w.deal, w.detail, 74, top + name + 2)
  flow.y = math.max(60, top + name + (deal and 21 or 0)) + 12
  local aim = "Buy " .. buy.qty .. " to resell. "
  if play.kind == "vendorflip" then
    aim = "Buy " .. buy.qty .. (Theme.unconfirmed(P, play) and " to try at a vendor. " or " to sell to a vendor. ")
  elseif play.recipeID then
    aim = "Buy " .. buy.qty .. " to craft " .. play.qty .. " " .. Theme.name(P, play.itemID) ..
      (play.profession and " with " .. play.profession or "") .. ". "
  elseif play.kind == "cooldown" then
    aim = "Buy " .. buy.qty .. " for your Salt Shaker. "
  end
  flow.say(w.why, Theme.coins(aim .. play.reason), 10)

  -- Everything below the price list is measured first; the list gets the rows that still fit. When the steps the
  -- purchase uses do not, the window grows.
  local latest = P.market.latest[buy.itemID]
  local tiers = latest and latest.tiers or {}
  local used = stepsUsed(tiers, buy)
  local limit = "Pays at most " .. Theme.money(buy.maxUnit) .. " each on average. A higher quote is refused."
  if used > TIERS then limit = "And " .. (used - TIERS) .. " more price steps. " .. limit end
  w.limit:SetText(limit)
  w.figures:SetPlay(play)
  local note = Theme.figuresNote(play)
  if LIMITS[play.limitWhy] or play.under then note = (note == "" and "" or note .. " ") .. play.limitWhy end
  w.note:SetText(note)
  w.sure:SetText(Theme.coins(play.sure))
  local below = w.limit:GetStringHeight() + 10 + 24 + Theme.FIGURES_HEIGHT + 8 +
    (note == "" and 0 or w.note:GetStringHeight() + 6) + w.sure:GetStringHeight()
  -- From the buttons upwards: the status of this purchase, then the mail notice.
  local said = w.status:IsShown()
  local statusTop = w.detailHeight - 74 - (said and math.max(18, w.status:GetStringHeight()) or 0)
  local mailTop = statusTop
  if w.mail:IsShown() then mailTop = statusTop - (said and 6 or 0) - math.max(34, w.mail:GetStringHeight()) end
  local loss = lossWarning(P, item)
  w.loss:SetShown(loss ~= nil)
  w.loss:SetText(loss or "")
  local lossTop = mailTop
  if loss then lossTop = mailTop - 6 - w.loss:GetStringHeight() end
  local room = math.floor((lossTop - 8 - below - flow.y - 36 - 8) / TIER_HEIGHT)
  local least = math.min(TIERS, math.max(LEAST_TIERS, used))
  local extra = math.max(0, math.min(least, #tiers) - room) * TIER_HEIGHT
  ns.AuctionView.stretch(extra)
  w.detail:SetHeight(w.detailHeight + extra)
  statusTop, mailTop, lossTop = statusTop + extra, mailTop + extra, lossTop + extra
  Theme.place(w.loss, w.detail, 0, lossTop)
  drawTiers(tiers, buy, math.max(least, room))
  local usual = P:usual(buy.itemID)
  w.usual:SetText(usual and ("Usually " .. Theme.shortMoney(usual.mid) .. ", " .. usual.n .. " days") or
    "No history yet")
  flow.put(w.listed, w.listed:GetHeight(), 8)
  flow.put(w.limit, w.limit:GetStringHeight(), 10)
  Theme.place(w.pin, w.detail, w.detail:GetWidth() - 140, flow.y - 3)
  -- A pin follows buying and recipes, not the Salt Shaker.
  w.pin:SetShown(play.id ~= "pin" and (play.kind ~= "cooldown" or play.recipeID ~= nil))
  flow.put(w.planTitle, 18, 6)
  flow.put(w.figures, Theme.FIGURES_HEIGHT, 8)
  flow.say(w.note, note)
  flow.put(w.sure, w.sure:GetStringHeight())
  Theme.place(w.status, w.detail, 0, statusTop)
  Theme.place(w.mail, w.detail, 0, mailTop)
  Theme.place(w.dismiss, w.detail, w.detail:GetWidth() - 90, mailTop)
  drawButtons(item)
end

-- Stacked under the list; one that does not fit whole is left out.
local function drawSkips(P, skips)
  local y = w.skipTop + 26
  w.skipTitle:SetShown(skips[1] ~= nil)
  for i, line in ipairs(w.skips) do
    local skip = skips[i]
    line:SetText(skip and (Theme.name(P, skip.itemID) .. ": " .. Theme.coins(skip.reason)) or "")
    local bottom = skip and y + line:GetStringHeight()
    line:SetShown(bottom ~= nil and bottom <= w.height)
    if bottom then
      Theme.place(line, w.page, PAD, y)
      y = bottom + 4
    end
  end
end

-- Every unknown purchase not yet cleared, each under its item's name.
local function mailNotice(P)
  local lines = {}
  for _, itemID in ipairs(ns.Stats.sortedKeys(unknown)) do
    lines[#lines + 1] = Theme.name(P, itemID) .. ": " .. unknown[itemID].text
  end
  return lines[1] and table.concat(lines, "\n")
end

local function drawBuy()
  local P = ns.App.pricing()
  -- Farms buy nothing, so either mode gives the same list, and the panel's result is reused.
  local result = ns.App.plays()
  local items, spend, make, counted = buyItems(P, result)
  keepPurchase(P, items)
  if w.checked then
    if not find(items, w.checked.key) then
      w.message = w.checked.name .. ": " .. Theme.coins(ns.Deals.gone(P, w.checked.play)) .. " Nothing was bought."
    end
    w.checked = nil
  end
  if wanted then
    for i, item in ipairs(items) do
      if item.key == wanted then list.selected, list.offset = wanted, i - 1 end
    end
    wanted = nil
  end
  local current = list.set(items)
  if current and buying.stage and buying.key ~= current.key then reset() end
  w.current, w.carried = current, P.money
  w.detail:SetHeight(w.detailHeight)
  w.have:SetText("You have " .. Theme.shortMoney(GetMoney()))
  local totals = current and ("Spend about " .. Theme.money(spend) .. " to make about " .. Theme.money(make) ..
    ", if it all sells.") or ""
  local nothing = ns.Keep.nothing(P.money, P.kept)
  nothing = nothing and Theme.coins(nothing)
  w.spend:SetText(nothing or P:full() and ns.Deals.HALF or totals)

  -- A tested item you still hold comes first: selling it costs nothing and proves the price.
  local skips = {}
  for _, itemID in ipairs(ns.Stats.sortedKeys(result.sellFirst or {})) do
    skips[#skips + 1], counted[itemID] = { itemID = itemID, reason = ns.Deals.SELL_FIRST }, true
  end
  for _, skip in ipairs(ns.Ranker.skips(P, skipIDs(counted))) do skips[#skips + 1] = skip end
  drawSkips(P, skips)

  w.detail:SetShown(current ~= nil)
  w.none:SetShown(current == nil)
  local mail = mailNotice(P)
  w.dismiss:SetShown(mail ~= nil)
  w.mail:SetText(mail or "")
  w.mail:SetShown(mail ~= nil)
  if current then
    local note = w.message
    local _, color = Theme.age()
    -- Prices just checked are newer than any scan.
    if not note and color == "warn" and ns.Deals.stale(P, current.play)[1] then note = "These prices are old. Scan again before you buy." end
    w.status:SetShown(note ~= nil or mail == nil)
    w.status:SetText(note or "You confirm the total before paying.")
    Theme.color(w.status, not note and "secondary" or buying.stage == "done" and "text" or "warn")
    return drawDetail(P, current)
  end
  -- Without a detail panel the button keeps its place in the corner and the notice is part of this text.
  Theme.place(w.dismiss, w.detail, w.detail:GetWidth() - 90, w.detailHeight - 108)
  if not P.market.lastScan then return w.none:SetText("Scan at the auction house first.") end
  local text = "Nothing is worth buying at these prices."
  if nothing then text = nothing end
  if mail then text = mail .. "\n" .. text end
  if w.message then text = w.message .. " " .. text end
  local hint = ns.Professions.hint()
  if hint then text = text .. " " .. hint end
  w.none:SetText(text)
end

-- A quote was planned with what was kept then.
ns.Events.listen("KEEP_CHANGED", function()
  if buying.stage ~= "waiting" and buying.stage ~= "quoted" then return end
  reset()
  w.message = "What you keep changed, so the purchase was cancelled."
end)

ns.Events.listen("CHECK_PROGRESS", function(i, n)
  if buying.stage ~= "checking" then return end
  buying.progress = "Checking " .. i .. " of " .. n
  request()
end)

ns.Events.listen("CHECK_DONE", function()
  if buying.stage ~= "checking" then return end
  w.checked, buying = buying.item, {}
  request()
end)

ns.Events.listen("CHECK_FAILED", function(text)
  if buying.stage ~= "checking" then return end
  w.message, buying = text, {}
  request()
end)

local function quoteFor(itemID)
  return buying.itemID == itemID and (buying.stage == "waiting" or buying.stage == "quoted")
end

ns.Events.listen("BUY_QUOTE", function(itemID, total, ok, why)
  if not quoteFor(itemID) then return end
  if ok then
    buying.stage, buying.total = "quoted", total
  elseif why then
    w.message = "Refused. " .. why .. " Nothing was bought. Scan again for a new plan."
    buying = {}
  else
    w.message = "Refused. The price is now " .. Theme.money(total) .. " for " .. buying.qty ..
      ", above the limit of " .. Theme.money(buying.maxUnit) .. " each. Nothing was bought."
    buying = {}
  end
  request()
end)

ns.Events.listen("BUY_DONE", function(itemID, qty, total)
  if buying.itemID ~= itemID then return end
  ns.Events.fire("PLAN_STARTED", buying.item.play, itemID)
  w.message = "Bought " .. qty .. " for " .. Theme.money(total) .. ". It arrives by mail."
  buying.stage = "done"
  if request then request() end
end)

ns.Events.listen("BUY_FAILED", function(itemID, text, lost)
  if buying.itemID ~= itemID then return end
  if lost then
    unknown[itemID] = { text = text }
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
    w.message, w.checked = nil, nil
  end,
  opened = function()
    if w.current then ns.Scanner.live(w.current.buy.itemID) end
  end,
  want = function(itemID, playID)
    wanted = playID .. ":" .. itemID
    ns.Scanner.live(itemID)
  end,
})
