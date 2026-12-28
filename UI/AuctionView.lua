local _, ns = ...

local Theme = ns.Theme
local View = {}
ns.AuctionView = View

local PAD, HEADER, TABS, HEIGHT = 20, 56, 52, 740

local window, toggle, request
local w = { tabs = {}, pages = {} }

-- A tab is {title, build(page, width, height, request), draw(), leave, opened, want}. The first one is "What to buy".
View.tabs = {}

function View.addTab(tab)
  View.tabs[#View.tabs + 1] = tab
end

local function leave()
  local tab = View.tabs[w.tab]
  if tab and tab.leave then tab.leave() end
end

local function showTab(index)
  if w.tab ~= index then leave() end
  w.tab = index
  request()
end

local function size()
  local frame = AuctionHouseFrame
  local right = frame and frame:GetRight()
  local space = right and UIParent:GetWidth() - right - 10 or 1100
  return math.max(math.min(1100, UIParent:GetWidth() - 20, space), 760)
end

local function build()
  local width, height = size(), HEIGHT
  window = Theme.window("CoinwiseAuction", width, height)
  -- Smaller screens get the same layout, scaled down.
  window:SetScale(math.min(1, (UIParent:GetWidth() - 20) / width, (UIParent:GetHeight() - 20) / height))

  w.title = Theme.text(window, 20, "text", 90)
  w.title:SetText("Coinwise")
  Theme.place(w.title, window, PAD, 18)
  w.scan = Theme.scanWidget(window, width - 500)
  Theme.place(w.scan.button, window, 120, 10)
  Theme.place(w.scan.note, window, 250, 12)
  w.age = Theme.text(window, 14, "secondary", 190, false, "RIGHT")
  Theme.place(w.age, window, width - 244, 20)
  w.close = Theme.button(window, 32, 32, "panel", "X", function()
    ns.App.db.settings.auctionClosed = true
    window:Hide()
  end)
  Theme.place(w.close, window, width - 44, 12)

  for i, tab in ipairs(View.tabs) do
    w.tabs[i] = Theme.button(window, 140, 40, "panel", tab.title, function() showTab(i) end)
    Theme.place(w.tabs[i], window, PAD + (i - 1) * 146, HEADER + 6)
    local page = CreateFrame("Frame", nil, window)
    page:SetSize(width, height - HEADER - TABS)
    Theme.place(page, window, 0, HEADER + TABS)
    tab.build(page, width, height - HEADER - TABS, function() request() end)
    w.pages[i] = page
  end

  request = Theme.watch(window, View.draw, 30)
  window:SetScript("OnHide", leave)
end

function View.draw()
  w.tab = w.tab or 1
  local age, color = Theme.age()
  w.age:SetText(age)
  Theme.color(w.age, color)
  w.scan:update()
  for i, page in ipairs(w.pages) do
    w.tabs[i]:SetStyle(i == w.tab and "control" or "panel")
    page:SetShown(i == w.tab)
  end
  View.tabs[w.tab].draw()
end

local function dock()
  window:ClearAllPoints()
  if AuctionHouseFrame then
    window:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 8, 0)
  else
    window:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
end

function View.open()
  if not window then build() end
  ns.App.db.settings.auctionClosed = nil
  if window:IsShown() then return request() end
  dock()
  window:Show()
  local tab = View.tabs[w.tab]
  if tab.opened then tab.opened() end
end

function View.show(itemID, playID)
  View.tabs[1].want(itemID, playID)
  View.open()
  showTab(1)
end

function View.toggle()
  if window and window:IsShown() then
    ns.App.db.settings.auctionClosed = true
    return window:Hide()
  end
  View.open()
end

-- The auction house window appears after this event, so dock on the next frame.
ns.Events.on("AUCTION_HOUSE_SHOW", function()
  C_Timer.After(0, function()
    if not ns.Scanner.isOpen() then return end
    if not toggle then
      toggle = Theme.button(UIParent, 110, 30, "accent", "Coinwise", View.toggle)
      toggle:SetFrameStrata("HIGH")
    end
    toggle:ClearAllPoints()
    if AuctionHouseFrame then
      toggle:SetPoint("TOPRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", 0, -2)
    else
      toggle:SetPoint("TOP", UIParent, "TOP", 0, -20)
    end
    toggle:Show()
    if not ns.App.db.settings.auctionClosed then View.open() end
  end)
end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  if toggle then toggle:Hide() end
  if window then window:Hide() end
end)
