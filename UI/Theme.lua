local _, ns = ...

local Theme = {}
ns.Theme = Theme

local COLORS = {
  panel = "171c24", raised = "232b36", control = "2a323e", line = "343d4a", accent = "7cc4ff", ink = "10151c",
  text = "ffffff", secondary = "b3bcc8", chart = "3d8fd6", above = "d9752e", band = "303a48", rest = "465262",
}
local STALE_SECONDS = 3600
local NAME_SECONDS = 1
local scanWidgets = {}
-- Items drawn without a name, so that only their arrival redraws.
local unnamed = {}
Theme.scan = { running = false }

function Theme.rgb(name)
  local hex = COLORS[name]
  return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

function Theme.place(region, parent, x, y)
  region:ClearAllPoints()
  region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

function Theme.fill(frame, color, layer)
  local texture = frame:CreateTexture(nil, layer or "BACKGROUND")
  texture:SetColorTexture(Theme.rgb(color))
  texture:SetAllPoints(frame)
  return texture
end

function Theme.color(text, color)
  text:SetTextColor(Theme.rgb(color))
end

-- Every string has a width: one line is cut off by the client, wrapped text grows downwards.
function Theme.text(parent, size, color, width, wrap, justify)
  local text = parent:CreateFontString(nil, "OVERLAY")
  -- The number font is Arial Narrow on Latin clients and a readable file elsewhere.
  text:SetFont((NumberFontNormal:GetFont()), size, "")
  Theme.color(text, color)
  text:SetWidth(width)
  text:SetWordWrap(wrap == true)
  text:SetJustifyH(justify or "LEFT")
  text:SetJustifyV("TOP")
  return text
end

local function paint(button)
  local style, enabled = button.style, button:IsEnabled()
  button.bg:SetColorTexture(Theme.rgb(enabled and style or "control"))
  button.bg:SetShown(style ~= "panel")
  local ink = style == "accent" and "ink" or "text"
  Theme.color(button.label, enabled and ink or "secondary")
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
  button.bg = Theme.fill(button, "control")
  button.label = Theme.text(button, 16, "text", width - 8, false, "CENTER")
  button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
  button.style = style
  button.SetStyle, button.SetActive, button.SetLabel = setStyle, setActive, setLabel
  button:SetLabel(label or "")
  paint(button)
  if onClick then button:SetScript("OnClick", onClick) end
  return button
end

function Theme.gain(copper)
  if copper < 0 then return ns.Format.money(copper) end
  return "+" .. ns.Format.money(copper)
end

function Theme.name(P, itemID)
  unnamed[itemID] = not ns.Items.get(itemID) or nil
  return P:name(itemID)
end

function Theme.age()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  if not market.lastScan then return "No scan yet", "secondary" end
  local old = time() - market.lastScan
  local text = old < 60 and "Prices just scanned" or ("Prices " .. ns.Format.duration(old) .. " old")
  if old > STALE_SECONDS then return text .. ", scan again", "above" end
  return text, "secondary"
end

local function updateScan(widget)
  local button, note = widget.button, Theme.scan.message
  local ok, left = ns.Scanner.canScan()
  if Theme.scan.running then
    local fraction = Theme.scan.fraction
    button:SetLabel(fraction and ("Reading " .. math.floor(fraction * 100) .. "%") or "Asking...")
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
  for _, widget in ipairs(scanWidgets) do updateScan(widget) end
end

function Theme.startScan()
  local ok, text = ns.Scanner.scan()
  Theme.scan.running, Theme.scan.fraction, Theme.scan.message = ok == true, nil, text
  updateScans()
  return ok, text
end

-- A scan button with the line under or beside it that says why it cannot run or why it failed.
function Theme.scanWidget(parent, noteWidth)
  local widget = { button = Theme.button(parent, 120, 36, "control", "Scan", Theme.startScan),
    note = Theme.text(parent, 14, "secondary", noteWidth, true), update = updateScan }
  scanWidgets[#scanWidgets + 1] = widget
  return widget
end

ns.Events.on("AUCTION_HOUSE_SHOW", function() Theme.scan.message = nil end)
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
  -- Names arrive late and in bursts: one redraw a second at most, and none for items not on screen.
  local namedAt, nameQueued = 0, false
  ns.Events.on("ITEM_DATA_LOAD_RESULT", function(itemID, success)
    if not success or not unnamed[itemID] or nameQueued or Theme.scan.running or not window:IsShown() then return end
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
  Theme.fill(window, "panel")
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

-- A column of reused rows, scrolled with the mouse wheel.
function Theme.list(parent, width, rowHeight, count, build, fill)
  local list = { rows = {}, items = {}, offset = 0 }
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(width, count * (rowHeight + 6) + 20)
  list.frame = frame
  list.more = Theme.text(frame, 14, "secondary", width)
  Theme.place(list.more, frame, 0, count * (rowHeight + 6))
  for i = 1, count do
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(width, rowHeight)
    Theme.place(row, frame, 0, (i - 1) * (rowHeight + 6))
    row.border = Theme.fill(row, "raised")
    local inner = row:CreateTexture(nil, "BORDER")
    inner:SetColorTexture(Theme.rgb("raised"))
    inner:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -2)
    inner:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -2, 2)
    build(row, width)
    list.rows[i] = row
  end

  function list.draw()
    list.offset = math.max(0, math.min(list.offset, #list.items - count))
    for i, row in ipairs(list.rows) do
      local item = list.items[list.offset + i]
      row:SetShown(item ~= nil)
      if item then
        row.item = item
        row.border:SetColorTexture(Theme.rgb(item.key == list.selected and "accent" or "raised"))
        fill(row, item)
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
