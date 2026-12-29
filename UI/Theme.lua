local _, ns = ...

local Theme = {}
ns.Theme = Theme

local COLORS = {
  window = "10151d", edge = "45536a", card = "1d2531", line = "364254", control = "2b3646", accent = "ffcb47",
  ink = "1c1503", text = "ffffff", secondary = "c3ccd9", profit = "55dd8e", warn = "ff9d7a",
  chart = "5aa9ec", above = "e5894a",
}
-- background, edge and label of each button style; "plain" has only a label.
local STYLES = {
  accent = { "accent", "accent", "ink" }, control = { "control", "edge", "text" },
  tab = { "card", "card", "text" }, selected = { "card", "card", "accent" },
}
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local NAME_SECONDS = 1
local scanWidgets = {}
-- Items drawn without a name or quality, so that only their arrival redraws.
local waiting = {}
Theme.scan = { running = false }

function Theme.rgb(name)
  local hex = COLORS[name]
  return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

function Theme.place(region, parent, x, y)
  region:ClearAllPoints()
  region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

-- A filled frame with a border, which highlight() can recolour.
function Theme.surface(frame, color, edge)
  frame.edge = frame:CreateTexture(nil, "BACKGROUND")
  frame.edge:SetAllPoints(frame)
  frame.bg = frame:CreateTexture(nil, "BORDER")
  frame.bg:SetColorTexture(Theme.rgb(color))
  Theme.highlight(frame, edge, 1)
end

function Theme.highlight(frame, edge, thickness)
  frame.edge:SetColorTexture(Theme.rgb(edge))
  frame.bg:ClearAllPoints()
  frame.bg:SetPoint("TOPLEFT", frame, "TOPLEFT", thickness, -thickness)
  frame.bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -thickness, thickness)
end

function Theme.card(parent, width, height)
  local card = CreateFrame("Frame", nil, parent)
  card:SetSize(width, height)
  Theme.surface(card, "card", "card")
  return card
end

function Theme.color(text, color)
  text:SetTextColor(Theme.rgb(color))
end

-- Part of a string in another colour.
function Theme.paint(text, color)
  return "|cff" .. COLORS[color] .. text .. "|r"
end

-- Every string has a width: one line is cut off by the client, wrapped text grows downwards.
function Theme.text(parent, size, color, width, wrap, justify)
  local text = parent:CreateFontString(nil, "OVERLAY")
  -- Friz Quadrata on Latin clients; other clients name their own readable file here.
  text:SetFont((GameFontNormal:GetFont()), size, "")
  Theme.color(text, color)
  text:SetWidth(width)
  text:SetWordWrap(wrap == true)
  text:SetJustifyH(justify or "LEFT")
  text:SetJustifyV("TOP")
  -- Text without an anchor may have no height to measure yet.
  Theme.place(text, parent, 0, 0)
  return text
end

local function paint(button)
  local style = STYLES[button.style]
  local enabled = button:IsEnabled()
  button.bg:SetShown(style ~= nil)
  button.edge:SetShown(style ~= nil)
  button.under:SetShown(button.style == "selected")
  if not style then return end
  button.bg:SetColorTexture(Theme.rgb(enabled and style[1] or "card"))
  button.edge:SetColorTexture(Theme.rgb(enabled and style[2] or "line"))
  Theme.color(button.label, enabled and style[3] or "secondary")
end

local function setStyle(button, style)
  button.style = style
  paint(button)
end

local function setActive(button, active)
  button:SetEnabled(active and true or false)
  paint(button)
end

local function setLabel(button, label)
  button.label:SetText(label)
end

function Theme.button(parent, width, height, style, label, onClick)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(width, height)
  Theme.surface(button, "control", "edge")
  button.under = button:CreateTexture(nil, "ARTWORK")
  button.under:SetColorTexture(Theme.rgb("accent"))
  button.under:SetSize(width, 3)
  button.under:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
  button.label = Theme.text(button, 16, "text", width - 8, false, "CENTER")
  button.label:ClearAllPoints()
  button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
  button.style = style
  button.SetStyle, button.SetActive, button.SetLabel = setStyle, setActive, setLabel
  button:SetLabel(label or "")
  paint(button)
  if onClick then button:SetScript("OnClick", onClick) end
  return button
end

-- A row of tabs; select() marks one of them.
function Theme.tabs(parent, labels, width, height, onClick)
  local tabs = {}
  for i, label in ipairs(labels) do
    tabs[i] = Theme.button(parent, width, height, "tab", label, function() onClick(i) end)
  end
  function tabs.select(index)
    for i, tab in ipairs(tabs) do tab:SetStyle(i == index and "selected" or "tab") end
  end
  return tabs
end

local COPPER = { g = 10000, s = 100, c = 1 }

-- Amounts such as "12g 50s" become coin icons, or letters again in the client's colour blind mode.
function Theme.coins(text)
  return (text:gsub("%f[%w](%d+)([gsc])%f[%W]", function(n, unit)
    return GetMoneyString(tonumber(n) * COPPER[unit], true)
  end))
end

function Theme.money(copper)
  return Theme.coins(ns.Format.money(copper))
end

-- Whole gold from 100g on, for places with little room.
function Theme.shortMoney(copper)
  if copper >= 1000000 then copper = math.floor(copper / 10000) * 10000 end
  return Theme.money(copper)
end

-- Why nothing new can be bought, or nil.
function Theme.limit(P)
  local nothing = ns.Keep.nothing(P.money, P.kept)
  if nothing then return Theme.coins(nothing) end
  return P:full() and ns.Deals.HALF or nil
end

function Theme.setGain(text, copper)
  text:SetText((copper > 0 and "+" or "") .. Theme.shortMoney(copper))
  Theme.color(text, copper < 0 and "warn" or "profit")
end

local function track(itemID)
  local known = ns.Items.get(itemID)
  local icon, quality = ns.Items.look(itemID)
  waiting[itemID] = not (known and quality) or nil
  return icon, quality
end

function Theme.name(P, itemID)
  track(itemID)
  return P:name(itemID)
end

function Theme.nameColor(text, itemID)
  local _, quality = track(itemID)
  if not quality then return Theme.color(text, "text") end
  local r, g, b = C_Item.GetItemQualityColor(quality)
  text:SetTextColor(r, g, b)
end

local function hideTooltip(owner)
  if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

-- Coinwise's prices for one unit, with the total for `qty` where it stays short.
local function addPrices(itemID, qty)
  local P = ns.App.pricing()
  GameTooltip:AddLine(" ")
  -- A refused item has a vendor price of 0.
  local vendor = P:vendor(itemID)
  if vendor == 0 then
    GameTooltip:AddLine("Vendors do not buy this", Theme.rgb("warn"))
  elseif vendor and not P:vendorProven(itemID) then
    GameTooltip:AddLine("Vendor price " .. Theme.money(vendor) .. ", not confirmed", Theme.rgb("warn"))
  elseif vendor then
    local price = Theme.money(vendor)
    if qty > 1 then price = price .. ", " .. Theme.money(vendor * qty) .. " for " .. qty end
    GameTooltip:AddDoubleLine("Vendor pays", price)
  end

  local low, scanned = P:low(itemID), P.market.lastScan
  local gear = not P:commodity(itemID)
  if low then
    local price = Theme.money(low)
    if qty > 1 and not gear then
      local cost, filled = ns.Ladder.take(P.market.latest[itemID].tiers, qty)
      if filled == qty then price = price .. ", " .. Theme.money(cost) .. " to buy " .. qty end
    end
    GameTooltip:AddDoubleLine("Auction house now", price)
    if gear then GameTooltip:AddLine("The auction price is the cheapest of any variant.") end
  elseif scanned then
    GameTooltip:AddLine("Not listed at the last scan")
  else
    GameTooltip:AddLine("No scan yet")
  end
  local usual = P:usual(itemID)
  if usual then
    local days = usual.n .. (usual.n == 1 and " day" or " days")
    GameTooltip:AddDoubleLine("Usual price", Theme.money(usual.mid) .. " over " .. days)
  end
  if scanned then
    local age, color = Theme.age()
    GameTooltip:AddLine(age, Theme.rgb(color))
  end
end

-- The game's item tooltip with Coinwise's prices under it. The owner is an icon or a row that has one.
local function showTooltip(owner)
  local icon = owner.icon or owner
  if not icon.itemID then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  -- The last argument leaves out the game's sell price, which can be wrong; the vendor line replaces it.
  GameTooltip:SetHyperlink("item:" .. icon.itemID, nil, nil, true)
  addPrices(icon.itemID, icon.qty or 1)
  GameTooltip:Show()
end

local function hover(region)
  -- The client calls this while the tooltip is up, which also brings in data that arrives late.
  region.UpdateTooltip = showTooltip
  region:SetScript("OnEnter", showTooltip)
  region:SetScript("OnLeave", hideTooltip)
  region:SetScript("OnHide", hideTooltip)
end

local function setItem(icon, itemID, qty)
  if icon.itemID ~= itemID then hideTooltip(icon) end
  icon.itemID, icon.qty = itemID, qty
  local file, quality
  if itemID then file, quality = track(itemID) end
  icon.art:SetTexture(file or QUESTION)
  if quality then
    local r, g, b = C_Item.GetItemQualityColor(quality)
    icon.edge:SetColorTexture(r, g, b)
  else
    icon.edge:SetColorTexture(Theme.rgb("edge"))
  end
  icon.count:SetText(qty or "")
end

-- A pile of coins, for what is not about one item.
local function setCoin(icon)
  icon:SetItem(nil)
  icon.art:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
end

-- A picture of its own, such as a profession's.
local function setFile(icon, file)
  icon:SetItem(nil)
  icon.art:SetTexture(file or QUESTION)
end

local function setDungeon(icon)
  icon:SetItem(nil)
  icon.art:SetTexture("Interface\\Icons\\INV_Misc_Bone_HumanSkull_01")
end

-- An item's picture in a border of its quality, with a quantity in the corner.
function Theme.icon(parent, size)
  local icon = CreateFrame("Frame", nil, parent)
  icon:SetSize(size, size)
  Theme.surface(icon, "card", "edge")
  icon.art = icon:CreateTexture(nil, "ARTWORK")
  icon.art:SetPoint("TOPLEFT", icon, "TOPLEFT", 2, -2)
  icon.art:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -2, 2)
  -- Cuts off the frame painted into the icon files.
  icon.art:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  icon.count = Theme.text(icon, 15, "text", size - 6, false, "RIGHT")
  icon.count:SetFont((GameFontNormal:GetFont()), 15, "OUTLINE")
  icon.count:ClearAllPoints()
  icon.count:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -3, 3)
  icon.SetItem, icon.SetCoin, icon.SetDungeon, icon.SetFile = setItem, setCoin, setDungeon, setFile
  hover(icon)
  -- Hover only: clicks and drags go on to what is under the icon.
  icon:SetMouseClickEnabled(false)
  icon:SetMouseMotionEnabled(true)
  return icon
end

Theme.figures = ns.Pin.figures

local function vendorSale(play)
  return play.confidence == "vendor" or play.confidence == "listing"
end

-- True for a sale to a vendor who has never been seen to pay for this item.
function Theme.unconfirmed(P, play)
  return vendorSale(play) and not P:vendorProven(play.itemID)
end

-- What an auction sale loses on the way, or what a vendor sale still has to show.
local function saleNote(play)
  if Theme.unconfirmed(ns.App.pricing(), play) then return "The vendor price is not confirmed." end
  if vendorSale(play) then return nil end
  local gross, cut = play.sum[1].copper, play.sum[2].copper
  local back = play.cash + (play.ownedCost or 0) + play.gain
  local after = "After the " .. math.floor(play.cut * 100 + 0.5) .. "% cut"
  if back == gross + cut then return after .. "." end
  return after .. " and an allowance for not selling."
end

-- The gold a play takes out of the bags, for places without the three figures.
function Theme.outlay(play)
  return play.cash > 0 and ("spend " .. Theme.money(play.cash)) or "uses only what you have"
end

local function materialsNote(play)
  local owned, vendor = play.ownedCost or 0, play.vendorCost or 0
  if owned > 0 then
    local text = "Counts " .. Theme.money(owned) .. " of materials you have. You pay " ..
      (play.cash > 0 and Theme.money(play.cash) or "nothing")
    if vendor > 0 then text = text .. ", " .. Theme.money(vendor) .. " of it to a vendor" end
    return text .. "."
  end
  return vendor > 0 and (Theme.money(vendor) .. " of the spending goes to a vendor.") or nil
end

-- What the three figures include; "" when they need no explaining.
function Theme.figuresNote(play)
  local sale, materials = saleNote(play), materialsNote(play)
  return (sale or "") .. (sale and materials and " " or "") .. (materials or "")
end

local FIGURE_SIZES = { 20, 18, 16, 14 }

-- amounts are copper or words; the one numbered `gain` is coloured by its sign.
local function setAmounts(card, amounts, gain)
  for i, value in ipairs(card.values) do
    local amount = amounts[i]
    local copper = type(amount) == "number"
    value:SetText(copper and Theme.money(amount) or amount)
    Theme.color(value, i == gain and copper and (amount < 0 and "warn" or "profit") or "text")
  end
  -- Large sums get smaller digits rather than being cut off.
  for _, size in ipairs(FIGURE_SIZES) do
    local fits = true
    for _, value in ipairs(card.values) do
      value:SetFont((GameFontNormal:GetFont()), size, "")
      fits = fits and value:GetUnboundedStringWidth() <= value:GetWidth()
    end
    if fits then return end
  end
end

local function setFigures(card, play)
  card:SetAmounts({ Theme.figures(play) }, 3)
end

Theme.FIGURES_HEIGHT = 62

-- Three figures side by side: "You spend, You get back, Profit" unless other titles are given.
function Theme.figuresCard(parent, width, titles)
  local card = Theme.card(parent, width, Theme.FIGURES_HEIGHT)
  local column = math.floor((width - 16) / 3)
  card.values = {}
  for i, title in ipairs(titles or { "You spend", "You get back", "Profit" }) do
    local label = Theme.text(card, 15, "secondary", column - 6)
    label:SetText(title)
    Theme.place(label, card, 12 + (i - 1) * column, 10)
    card.values[i] = Theme.text(card, 20, "text", column - 6)
    Theme.place(card.values[i], card, 12 + (i - 1) * column, 32)
  end
  card.SetPlay, card.SetAmounts = setFigures, setAmounts
  return card
end

-- Places regions below each other.
function Theme.flow(parent, x)
  local flow = { y = 0 }
  function flow.put(region, height, gap, shift)
    Theme.place(region, parent, x + (shift or 0), flow.y)
    region:Show()
    flow.y = flow.y + height + (gap or 0)
  end
  -- Shows the text when there is any.
  function flow.say(text, value, gap)
    text:SetText(value or "")
    text:SetShown(value ~= nil and value ~= "")
    if text:IsShown() then flow.put(text, text:GetStringHeight(), gap or 6) end
  end
  return flow
end

function Theme.age()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  if not market.lastScan then return "No scan yet", "secondary" end
  local old = time() - market.lastScan
  local ago = ns.Format.ago(old)
  if old > ns.Seller.OLD_SECONDS then return ago:gsub(" ago$", " old") .. ", scan again", "warn" end
  return "Scanned " .. ago, "secondary"
end

local function updateScan(widget)
  local button, note = widget.button, Theme.scan.message
  local ok, left = ns.Scanner.canScan()
  if Theme.scan.running then
    local fraction, waited = Theme.scan.fraction, ns.Scanner.waited()
    local label = waited and ("Asking... " .. waited .. " s") or "Asking..."
    if waited then note = "The game can take a minute or two. Keep the auction house open." end
    if fraction then label = fraction < 1 and ("Reading " .. math.floor(fraction * 100) .. "%") or "Checking..." end
    button:SetLabel(label)
    button:SetActive(false)
  elseif not ns.Scanner.isOpen() then
    button:SetLabel("Scan")
    button:SetActive(false)
    note = note or "Open the auction house to scan."
  elseif not ok and left > 0 then
    button:SetLabel("Scan in " .. ns.Format.duration(left))
    button:SetActive(false)
  else
    button:SetLabel("Scan")
    button:SetActive(true)
  end
  widget.note:SetText(note or "")
end

local function updateScans()
  for _, widget in ipairs(scanWidgets) do
    local before = widget.note:GetText()
    updateScan(widget)
    -- A note that takes up room only when there is one needs a new layout.
    if widget.changed and widget.note:GetText() ~= before then widget.changed() end
  end
end

function Theme.startScan()
  local ok, text = ns.Scanner.scan()
  Theme.scan.running, Theme.scan.fraction, Theme.scan.message = ok == true, nil, text
  updateScans()
  return ok, text
end

-- A scan button with the line under or beside it that says why it cannot run or why it failed.
function Theme.scanWidget(parent, noteWidth)
  local widget = { button = Theme.button(parent, 124, 36, "control", "Scan", Theme.startScan),
    note = Theme.text(parent, 15, "secondary", noteWidth, true), update = updateScan }
  scanWidgets[#scanWidgets + 1] = widget
  return widget
end

ns.Events.on("AUCTION_HOUSE_SHOW", function() Theme.scan.message = nil end)
ns.Events.listen("SCAN_WAITING", function()
  Theme.scan.running = true
  updateScans()
end)
ns.Events.listen("SCAN_PROGRESS", function(fraction)
  Theme.scan.running, Theme.scan.fraction = true, fraction
  updateScans()
end)
ns.Events.listen("SCAN_DONE", function()
  Theme.scan.running, Theme.scan.message = false, nil
  updateScans()
end)
ns.Events.listen("SCAN_FAILED", function(text)
  Theme.scan.running, Theme.scan.message = false, text
  updateScans()
end)

-- Redraws at most once per frame, only while shown, and every `seconds` for ages and countdowns.
function Theme.watch(window, draw, seconds)
  local queued, ticking = false, false
  local function request()
    if queued or not window:IsShown() then return end
    queued = true
    C_Timer.After(0, function()
      queued = false
      if window:IsShown() then draw() end
    end)
  end
  local function tick()
    if not window:IsShown() then
      ticking = false
      return
    end
    draw()
    C_Timer.After(seconds, tick)
  end
  window:SetScript("OnShow", function()
    draw()
    if ticking then return end
    ticking = true
    C_Timer.After(seconds, tick)
  end)
  for _, message in ipairs({ "DATA_CHANGED", "LIVE_PRICE", "SCAN_DONE", "SCAN_FAILED" }) do
    ns.Events.listen(message, request)
  end
  ns.Events.on("AUCTION_HOUSE_SHOW", request)
  ns.Events.on("AUCTION_HOUSE_CLOSED", request)
  -- Names and qualities arrive late and in bursts: one redraw a second at most, and none for items not on screen.
  local namedAt, nameQueued = 0, false
  ns.Events.on("ITEM_DATA_LOAD_RESULT", function(itemID, success)
    if not success or not waiting[itemID] or nameQueued or Theme.scan.running or not window:IsShown() then return end
    nameQueued = true
    C_Timer.After(math.max(0, namedAt + NAME_SECONDS - GetTime()), function()
      nameQueued, namedAt = false, GetTime()
      request()
    end)
  end)
  return request
end

local function positions()
  local settings = ns.App.db.settings
  settings.positions = settings.positions or {}
  return settings.positions
end

-- A flat movable window. With a key it remembers where it was left.
function Theme.window(name, width, height, key, point)
  local window = CreateFrame("Frame", name, UIParent)
  window:Hide()
  window:SetSize(width, height)
  window:SetFrameStrata("HIGH")
  window:SetToplevel(true)
  window:EnableMouse(true)
  window:SetMovable(true)
  window:SetClampedToScreen(true)
  window:SetDontSavePosition(true)
  window:RegisterForDrag("LeftButton")
  Theme.surface(window, "window", "edge")
  window:SetScript("OnDragStart", window.StartMoving)
  window:SetScript("OnDragStop", function()
    window:StopMovingOrSizing()
    if not key then return end
    local anchor, _, relative, x, y = window:GetPoint()
    positions()[key] = { anchor, relative, x, y }
  end)
  local saved = key and positions()[key]
  if saved then
    window:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
  elseif point then
    window:SetPoint(point[1], UIParent, point[1], point[2], point[3])
  end
  return window
end

-- The list on the left and the detail beside it: list width, detail position and detail width.
function Theme.split(width, pad)
  local left = math.floor((width - 2 * pad) * 0.41)
  return left, pad + left + 20, width - 2 * pad - left - 20
end

-- A column of reused rows, scrolled with the mouse wheel.
function Theme.list(parent, width, rowHeight, count, build, fill)
  local list = { rows = {}, items = {}, offset = 0 }
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(width, count * (rowHeight + 6) + 20)
  list.frame = frame
  list.more = Theme.text(frame, 15, "secondary", width)
  Theme.place(list.more, frame, 0, count * (rowHeight + 6))
  for i = 1, count do
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(width, rowHeight)
    Theme.place(row, frame, 0, (i - 1) * (rowHeight + 6))
    Theme.surface(row, "card", "line")
    build(row, width)
    -- The whole row shows its item's tooltip, the icon included.
    hover(row)
    row.icon:SetMouseMotionEnabled(false)
    list.rows[i] = row
  end

  function list.draw()
    list.offset = math.max(0, math.min(list.offset, #list.items - count))
    for i, row in ipairs(list.rows) do
      local item = list.items[list.offset + i]
      row:SetShown(item ~= nil)
      if item then
        row.item = item
        local selected = item.key == list.selected
        Theme.highlight(row, selected and "accent" or "line", selected and 2 or 1)
        local before = row.icon.itemID
        fill(row, item)
        if row.icon.itemID ~= before then hideTooltip(row) end
      end
    end
    local hidden = #list.items - count
    list.more:SetText(hidden > 0 and (hidden .. " more. Scroll to see them.") or "")
  end

  -- Keeps the selection while it exists, else takes the first item.
  function list.set(items)
    list.items = items
    local found = nil
    for _, item in ipairs(items) do
      if item.key == list.selected then found = item end
    end
    found = found or items[1]
    list.selected = found and found.key
    list.draw()
    return found
  end

  frame:EnableMouseWheel(true)
  frame:SetScript("OnMouseWheel", function(_, delta)
    list.offset = list.offset - delta
    list.draw()
  end)
  return list
end
