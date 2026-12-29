local _, ns = ...

local Theme = ns.Theme
local View = {}
ns.ProfessionsView = View

local WIDTH, PAD, TOP, LEAST = 818, 18, 66, 580
local TRADES, ROW_HEIGHT = 6, 66
local PLAYS, NEARLY = 4, 2
local BUTTON = 108

local window, request, list, flow, detail, message, scanned
-- Of this drawing: the pinned plan's state while it has a step to do, and why nothing can be bought.
local running, held
local w = { plays = {}, nearly = {} }

local function amount(copper)
  return (copper > 0 and "+" or "") .. Theme.shortMoney(copper)
end

local function reportedAmount(reported)
  local low, high = reported.low, reported.high
  return Theme.coins(low == high and low .. "g" or low .. "-" .. high .. "g") .. " an hour"
end

-- The one line a profession is summed up by, and whether it is money.
local function summary(trade)
  local best = trade.entries[1]
  if trade.status == "told" then
    local reported = best.farm.reported
    return reportedAmount(reported) .. (reported.estimated and ", estimated" or ", reported"), true
  end
  if trade.status == "unread" then return trade.unread and "Not read yet" or "Cooldown not read" end
  if trade.status == "places" then return best.test and "A test to try" or "Places to try" end
  if trade.status == "taken" then return "Used by another plan" end
  if trade.status == "nothing" then return scanned and (held and "Buying is on hold" or "Nothing pays today") or "No scan yet" end
  if best.pin then return "Pinned plan" end
  if best.farm then return Theme.shortMoney(best.value) .. " an hour, yours", true end
  return amount(best.value) .. " now", true
end

local function buildRow(row, width)
  row.icon = Theme.icon(row, 46)
  Theme.place(row.icon, row, 10, 10)
  row.name = Theme.text(row, 17, "text", width - 68 - 48, true)
  row.name:SetMaxLines(2)
  row.rank = Theme.text(row, 15, "secondary", 38, false, "RIGHT")
  Theme.place(row.rank, row, width - 48, 10)
  row.line = Theme.text(row, 15, "secondary", width - 76)
  row:SetScript("OnClick", function(self)
    list.selected, message = self.item.key, nil
    request()
  end)
end

local function fillRow(row, trade)
  row.icon:SetFile(trade.icon)
  row.name:SetText(trade.name)
  row.rank:SetText(trade.rank)
  local text, money = summary(trade)
  row.line:SetText(text)
  Theme.color(row.line, money and "profit" or "secondary")
  local tall = row.name:GetStringHeight()
  local top = math.max(4, math.floor((ROW_HEIGHT - tall - row.line:GetStringHeight() - 2) / 2))
  Theme.place(row.name, row, 68, top)
  Theme.place(row.line, row, 68, top + tall + 2)
end

local function buildPlay(width)
  local card = Theme.card(detail, width, ROW_HEIGHT)
  local room = width - 68 - BUTTON - 20
  card.icon = Theme.icon(card, 46)
  Theme.place(card.icon, card, 10, 10)
  card.title = Theme.text(card, 17, "text", room, true)
  card.title:SetMaxLines(3)
  card.figure = Theme.text(card, 17, "profit", room)
  card.reason = Theme.text(card, 15, "secondary", room, true)
  card.act = Theme.button(card, BUTTON, 36, "control", "")
  return card
end

local function buildNear(width)
  local row = CreateFrame("Frame", nil, detail)
  Theme.place(row, detail, 0, 0)
  local line = row:CreateTexture(nil, "BACKGROUND")
  line:SetColorTexture(Theme.rgb("line"))
  line:SetSize(width, 1)
  Theme.place(line, row, 0, 0)
  row.icon = Theme.icon(row, 34)
  Theme.place(row.icon, row, 0, 8)
  row.name = Theme.text(row, 16, "text", width - 46, true)
  row.name:SetMaxLines(2)
  row.about = Theme.text(row, 15, "secondary", width - 46, true)
  return row
end

local function build()
  window = Theme.window("CoinwiseProfessions", WIDTH, LEAST, "professions", { "CENTER", 0, 0 })
  tinsert(UISpecialFrames, "CoinwiseProfessions")
  local title = Theme.text(window, 22, "accent", 300)
  title:SetText("Professions")
  Theme.place(title, window, PAD, 20)
  local close = Theme.button(window, 32, 32, "plain", "X", function() window:Hide() end)
  Theme.place(close, window, WIDTH - 46, 14)
  w.age = Theme.text(window, 15, "secondary", 300, false, "RIGHT")
  Theme.place(w.age, window, WIDTH - 358, 22)

  local left, x, right = Theme.split(WIDTH, PAD)
  list = Theme.list(window, left, ROW_HEIGHT, TRADES, buildRow, fillRow)
  Theme.place(list.frame, window, PAD, TOP)
  w.foot = Theme.text(window, 15, "secondary", left, true)
  w.foot:SetText("Profit is after the auction cut.")
  w.empty = Theme.text(window, 18, "secondary", WIDTH - 2 * PAD, true)

  detail = CreateFrame("Frame", nil, window)
  detail:SetSize(right, LEAST - TOP)
  Theme.place(detail, window, x, TOP)
  flow = Theme.flow(detail, 0)
  w.icon = Theme.icon(detail, 50)
  Theme.place(w.icon, detail, 0, 0)
  w.name = Theme.text(detail, 20, "text", right - 64, true)
  w.name:SetMaxLines(2)
  w.about = Theme.text(detail, 15, "secondary", right - 64)
  w.note = Theme.text(detail, 17, "text", right, true)
  w.scan = Theme.scanWidget(detail, right)
  for i = 1, PLAYS do w.plays[i] = buildPlay(right) end
  w.nearTitle = Theme.text(detail, 17, "accent", right)
  w.nearTitle:SetText("Nearly pays")
  for i = 1, NEARLY do w.nearly[i] = buildNear(right) end
  w.message = Theme.text(detail, 16, "accent", right, true)

  request = Theme.watch(window, View.draw, 30)
  w.scan.changed = request
end

-- The top craft of the panel's town page.
local function headline(result)
  for _, play in ipairs(result.ranked) do
    if not play.farm and not play.dungeon then return play end
  end
end

local function showPanel(what)
  return function() ns.Panel.show(what) end
end

-- The buy view leaves out a play that needs what a running pinned plan is buying.
local function listed(play)
  for _, own in ipairs((ns.AuctionView.pinnedBuys(running))) do
    for _, buy in ipairs(play.buys) do
      if buy.itemID == own.itemID then return false end
    end
  end
  return true
end

-- Where a play is shown today; without such a place it is pinned, which shows its steps in the panel.
local function way(play, result)
  local shop = play.buys[1] ~= nil and ns.Scanner.isOpen()
  if shop and listed(play) then
    return "Show plan", function() ns.AuctionView.show(play.buys[1].itemID, play.id) end
  end
  if play.kind == "cooldown" then return "Show plan", showPanel("ready") end
  if not shop and play == headline(result) then return "Show plan", showPanel() end
  return running and "Replace plan" or "Pin", function()
    ns.Pins.pin(play)
    ns.Panel.show("pinned")
  end
end

-- The play as the plan has it now; nil when it is gone or its amount has changed.
local function latest(play)
  local result = ns.App.plays()
  for _, plays in ipairs({ result.first, result.ranked }) do
    for _, found in ipairs(plays) do
      if found.id == play.id and found.qty == play.qty then return found, result end
    end
  end
end

-- A button acts on the plan as it is at the click, and only redraws when what it showed is gone.
local function planButton(play, result)
  local label = way(play, result)
  return label, function()
    local found, now = latest(play)
    if not found then return request() end
    local _, act = way(found, now)
    act()
  end
end

local function reason(P, entry)
  local play = entry.play
  if Theme.unconfirmed(P, play) then return "The vendor price is not confirmed." end
  if play.kind == "cooldown" then return "Ready now." end
  -- A craft beyond demand says how little of it sells.
  if play.under then return play.limitWhy end
  if play.kind == "craftvendor" then return "A vendor pays more than it costs." end
  if play.sure == ns.Deals.MOVED then return play.sure end
  return "Sells for about " .. Theme.money(P:sell(play.itemID)) .. " each."
end

local function planContent(P, entry, result)
  local play = entry.play
  local name = Theme.name(P, play.itemID)
  local title = play.title
  if play.kind == "cooldown" and not play.recipeID then title = "Use your Salt Shaker" end
  if play.kind == "cooldown" and play.recipeID then title = "Craft " .. name end
  local label, onClick = planButton(play, result)
  return play.itemID, title, amount(play.gain), reason(P, entry), label, onClick
end

local function pinContent(P, pin)
  return pin.itemID, "Craft " .. pin.qty .. " x " .. Theme.name(P, pin.itemID), amount(pin.figures.profit),
    "Your pinned plan.", "Show plan", showPanel("pinned")
end

local function farmAbout(entry)
  local farm, reported = entry.farm, entry.farm.reported
  local parts = {}
  if entry.play then
    local runs = ns.App.db.farms[farm.key].runs
    parts[1] = "Your own result, " .. runs .. (runs == 1 and " run." or " runs.")
  elseif reported then
    parts[1] = (reported.estimated and "Estimated (" or "Others report this (") .. reported.when .. ")."
  else
    parts[1] = "Not measured yet."
  end
  if farm.elite and farm.group then parts[#parts + 1] = "Elite, bring a group." end
  if entry.also then parts[#parts + 1] = "Helps this profession." end
  return table.concat(parts, " ")
end

local function farmContent(P, entry)
  local farm, play = entry.farm, entry.play
  local itemID = play and play.itemID or farm.drops[1]
  if itemID then Theme.name(P, itemID) end
  local figure = play and Theme.money(play.gph) .. " an hour" or farm.reported and reportedAmount(farm.reported)
  local label, onClick = "Start", function()
    local ok, text = ns.LootTracker.start(farm)
    message = not ok and text or nil
    request()
  end
  if farm.x then
    label, onClick = "Map", function()
      message = ns.Waypoint.set(farm) and "Pin set on your map." or "A pin could not be set there."
      request()
    end
  end
  return itemID, farm.name .. ", " .. farm.zone, figure, farmAbout(entry), label, onClick
end

local function fillPlay(card, style, itemID, title, figure, about, label, onClick)
  if itemID then card.icon:SetItem(itemID) else card.icon:SetCoin() end
  card.title:SetText(title)
  card.figure:SetText(figure or "")
  card.figure:SetShown(figure ~= nil)
  card.reason:SetText(Theme.coins(about))
  local y = 8
  Theme.place(card.title, card, 68, y)
  y = y + card.title:GetStringHeight() + 2
  if figure then
    Theme.place(card.figure, card, 68, y)
    y = y + card.figure:GetStringHeight() + 2
  end
  Theme.place(card.reason, card, 68, y)
  local height = math.max(ROW_HEIGHT, y + card.reason:GetStringHeight() + 8)
  card:SetHeight(height)
  Theme.place(card.act, card, card:GetWidth() - BUTTON - 10, math.floor((height - 36) / 2))
  card.act:SetShown(label ~= nil)
  card.act:SetStyle(style)
  card.act:SetLabel(label)
  card.act:SetScript("OnClick", onClick)
  flow.put(card, height, 6)
end

local function fillNear(row, P, near)
  row.icon:SetItem(near.itemID)
  row.name:SetText(Theme.name(P, near.itemID))
  row.about:SetText("Pays if you can buy " .. Theme.name(P, near.material) .. " at " ..
    GetMoneyString(near.price, true) .. " or less.")
  local tall, small = row.name:GetStringHeight(), row.about:GetStringHeight()
  Theme.place(row.name, row, 46, 8)
  Theme.place(row.about, row, 46, 8 + tall + 2)
  local height = 8 + math.max(34, tall + 2 + small) + 6
  row:SetSize(detail:GetWidth(), height)
  flow.put(row, height)
end

local function nearly(P, trade)
  local recipes, char = {}, ns.App.char()
  for _, id in ipairs(ns.Stats.sortedKeys(char.recipes)) do
    if char.recipes[id].profession == trade.name then recipes[#recipes + 1] = char.recipes[id] end
  end
  return ns.Trades.nearly(P, recipes, running and running.pin.itemID, { seconds = ns.App.db.settings.minutes * 60 })
end

local function subtitle(trade)
  if trade.status == "unread" then return trade.unread and "Recipes not read yet" or "Cooldown not read yet" end
  if trade.status == "taken" then return "Used by another plan" end
  if trade.status == "nothing" then return scanned and (held and "Buying is on hold" or "Nothing pays today") or "No scan yet" end
  return "Best plays now"
end

-- The sentence above the plays, and whether the scan button goes with it.
local function advice(trade, old)
  if trade.unread then return "Open " .. trade.name .. " once so Coinwise can read your recipes." end
  if not scanned then return "Scan at the auction house first.", true end
  if trade.status == "unread" then return "Open " .. trade.name .. " once so Coinwise can read its cooldowns." end
  if trade.status == "nothing" and held then return held end
  if trade.status == "nothing" then return "Scan again later.", true end
  if old then return "These prices are old.", true end
end

local function drawNote(trade, old)
  local text, scan = advice(trade, old)
  local width = detail:GetWidth()
  w.note:SetWidth(scan and width - 136 or width)
  w.note:SetText(text or "")
  w.note:SetShown(text ~= nil)
  w.scan.button:SetShown(scan == true)
  w.scan.note:Hide()
  if not text then return end
  local tall = w.note:GetStringHeight()
  local height = scan and math.max(36, tall) or tall
  if scan then
    w.scan:update()
    Theme.place(w.scan.button, detail, width - 124, flow.y)
  end
  flow.put(w.note, height, 10)
  if scan then
    flow.y = flow.y - 6
    flow.say(w.scan.note, w.scan.note:GetText(), 10)
  end
end

local function drawDetail(P, result, trade, old)
  w.icon:SetFile(trade.icon)
  w.name:SetText(trade.name)
  local tall = w.name:GetStringHeight()
  local top = math.max(0, math.floor((50 - tall - 19) / 2))
  Theme.place(w.name, detail, 64, top)
  Theme.place(w.about, detail, 64, top + tall + 2)
  w.about:SetText(subtitle(trade))
  flow.y = math.max(50, top + tall + 2 + w.about:GetStringHeight()) + 12
  drawNote(trade, old)

  for i, card in ipairs(w.plays) do
    local entry = trade.entries[i]
    card:Hide()
    if entry then
      local style = i == 1 and "accent" or "control"
      if entry.taken then
        fillPlay(card, style, entry.taken, Theme.name(P, entry.taken), nil, "Another plan already sells this item.")
      elseif entry.pin then
        fillPlay(card, style, pinContent(P, entry.pin))
      elseif entry.farm then
        fillPlay(card, style, farmContent(P, entry))
      else
        fillPlay(card, style, planContent(P, entry, result))
      end
    end
  end

  local near = scanned and nearly(P, trade) or {}
  w.nearTitle:SetShown(near[1] ~= nil)
  if near[1] then
    flow.y = flow.y + 8
    flow.put(w.nearTitle, w.nearTitle:GetStringHeight(), 6)
  end
  for i, row in ipairs(w.nearly) do
    row:Hide()
    if near[i] then fillNear(row, P, near[i]) end
  end
  flow.say(w.message, message, 0)
end

function View.draw()
  local P, result, char = ns.App.pricing(), ns.App.plays(), ns.App.char()
  scanned = P.market.lastScan ~= nil
  local state = ns.Pins.state()
  running, held = state and state.current and state or nil, Theme.limit(P)
  local unread = {}
  for _, name in ipairs(ns.Professions.unread()) do unread[name] = true end
  local trade = list.set(ns.Trades.list({ P = P, char = char, result = result, farms = ns.App.farms(),
    own = ns.App.db.farms, ctx = ns.App.context(), unread = unread, pin = running and running.pin }))

  local age, color = Theme.age()
  w.age:SetText(age)
  Theme.color(w.age, color)
  list.frame:SetShown(trade ~= nil)
  w.foot:SetShown(trade ~= nil)
  detail:SetShown(trade ~= nil)
  w.empty:SetShown(trade == nil)
  w.empty:SetText("No professions found. Learn one and Coinwise lists it here.")
  Theme.place(w.empty, window, PAD, TOP)

  local height = 160
  if trade then
    drawDetail(P, result, trade, color == "warn")
    local under = TOP + #list.items * (ROW_HEIGHT + 6) + (#list.items > TRADES and 20 or 0) + 6
    under = math.min(under, TOP + TRADES * (ROW_HEIGHT + 6) + 26)
    Theme.place(w.foot, window, PAD, under)
    height = math.max(LEAST, TOP + flow.y + PAD)
    detail:SetHeight(height - TOP)
  end
  window:SetHeight(height)
  window:SetScale(math.min(1, (UIParent:GetHeight() - 20) / height))
end

function View.toggle()
  if not window then build() end
  if window:IsShown() then return window:Hide() end
  message = nil
  window:Show()
end
