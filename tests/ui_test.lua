-- Drives the windows against a small frame mock. It proves wiring and width arithmetic, not looks.
local h = dofile("tests/helper.lua")
local eq, near, test = h.eq, h.near, h.test
local Mock = dofile("tests/wowmock.lua")

local saved = { print = print, time = time, CreateFrame = CreateFrame }

local UI = { "Theme", "Panel", "PinView", "AuctionView", "BuyView", "PriceView", "DiscoveryView", "SellView",
  "ProfitView", "KeepView", "TrackerBar", "DungeonBar", "DungeonView", "ProfessionsView", "MinimapButton" }

-- Glyph widths in em, estimated for Friz Quadrata: the font itself is not available here, so they are on the wide
-- side (0.52 em on average for English text; Arial Narrow is about 0.41).
local GLYPHS = { [" '.,:;!|()"] = 0.29, ["iljI"] = 0.31, ["tfr-/"] = 0.4, ["scz"] = 0.49, ["mwMW"] = 0.92,
  ["0123456789+%"] = 0.6 }
local EM = {}
for glyphs, width in pairs(GLYPHS) do
  for glyph in glyphs:gmatch(".") do EM[glyph] = width end
end

-- Width of one line. A picture in the text is as wide as its markup says, or as the font is high when that is 0.
local function measure(text, size)
  local width = 0
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  text = text:gsub("|T[^:|]+:(%d+):?(%d*)[^|]*|t", function(high, wide)
    local own = tonumber(wide) or tonumber(high)
    width = width + (own > 0 and own or size) + 2
    return ""
  end)
  for glyph in text:gmatch("[^\128-\191]") do
    width = width + size * (EM[glyph] or glyph:find("%u") and 0.7 or 0.58)
  end
  return width
end

-- The lines the client would break the text into: at spaces, and inside a word only when it is wider than a line.
local function wrapped(text, size, width)
  local lines, line = {}, nil
  for word in text:gmatch("%S+") do
    local longer = line and line .. " " .. word or word
    if line and measure(longer, size) > width then
      lines[#lines + 1], line = line, word
    else
      line = longer
    end
    while measure(line, size) > width do
      local n = #line
      while n > 1 and measure(line:sub(1, n), size) > width do n = n - 1 end
      lines[#lines + 1], line = line:sub(1, n), line:sub(n + 1)
    end
  end
  lines[#lines + 1] = line or ""
  return lines
end

-- Text as the player reads it: coin pictures as letters, colours left out.
local function plain(text)
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  text = text:gsub("([%d,]+)|TInterface\\MoneyFrame\\UI%-(%a)%a+Icon[^|]*|t", function(n, coin)
    return n:gsub(",", "") .. coin:lower()
  end)
  return text
end

local ANCHOR = {
  TOPLEFT = { 0, 0 }, TOP = { 0.5, 0 }, TOPRIGHT = { 1, 0 }, LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 },
  RIGHT = { 1, 0.5 }, BOTTOMLEFT = { 0, 1 }, BOTTOM = { 0.5, 1 }, BOTTOMRIGHT = { 1, 1 },
}

local regions, frameCount, timers, rect

local Region = {}
Region.__index = Region

local function region(kind, parent)
  local r = setmetatable({ kind = kind, parent = parent, shown = true, scripts = {}, points = {}, w = 0, h = 0,
    text = "", size = 12, enabled = true }, Region)
  regions[#regions + 1] = r
  return r
end

function Region:Show()
  if self.shown then return end
  self.shown = true
  if self.scripts.OnShow then self.scripts.OnShow(self) end
end
-- As in the client, hiding a frame also tells the frames that were visible inside it.
local function hidden(r)
  if r.scripts.OnHide then r.scripts.OnHide(r) end
  for _, child in ipairs(regions) do
    if child.parent == r and child.shown then hidden(child) end
  end
end
function Region:Hide()
  if not self.shown then return end
  self.shown = false
  hidden(self)
end
function Region:SetShown(shown) if shown then self:Show() else self:Hide() end end
function Region:IsShown() return self.shown end
function Region:SetSize(w, height) self.w, self.h = w, height end
function Region:SetWidth(w) self.w = w end
function Region:SetHeight(height) self.h = height end
function Region:GetWidth() return self.w end
function Region:GetHeight() return self.h end
function Region:SetPoint(point, to, relative, x, y) self.points[#self.points + 1] = { point, to, relative, x, y } end
function Region:ClearAllPoints() self.points = {} end
function Region:SetAllPoints(to) self.all = to end
function Region:GetPoint() local p = self.points[1] return p[1], p[2], p[3], p[4], p[5] end
function Region:GetRight() return self.right end
function Region:GetRect()
  local left, top, w, height = rect(self, UIParent)
  return left, UIParent.h - top - height, w, height
end
function Region:SetScript(name, fn) self.scripts[name] = fn end
function Region:SetEnabled(enabled) self.enabled = enabled end
function Region:IsEnabled() return self.enabled end
function Region:SetText(text) self.text = tostring(text) end
function Region:SetFont(file, size, flags) self.font, self.size, self.flags = file, size, flags end
function Region:GetText() return self.text ~= "" and self.text or nil end
function Region:GetUnboundedStringWidth() return measure(self.text, self.size) end
function Region:SetTextColor(r, g, b) self.color = { r, g, b } end
function Region:SetColorTexture(r, g, b) self.fill, self.texture = { r, g, b }, nil end
function Region:SetWordWrap(wrap) self.wrap = wrap end
function Region:SetMaxLines(lines) self.maxLines = lines end
function Region:SetMouseClickEnabled(enabled) self.mouseClick = enabled end
function Region:SetMouseMotionEnabled(enabled) self.mouseMotion = enabled end
function Region:GetStringHeight()
  local lines = self.wrap and 0 or 1
  if self.wrap then
    for part in (self.text .. "\n"):gmatch("(.-)\n") do lines = lines + #wrapped(part, self.size, self.w) end
  end
  return math.min(lines, self.maxLines or lines) * math.ceil(self.size * 1.15)
end
function Region:SetJustifyH(justify) self.justify = justify end
function Region:SetStartPoint(_, _, x, y) self.from = { x, y } end
function Region:SetEndPoint(_, _, x, y) self.to = { x, y } end
function Region:CreateTexture(_, layer)
  local r = region("Texture", self)
  r.layer = layer
  return r
end
function Region:CreateFontString() return region("FontString", self) end
function Region:CreateLine() return region("Line", self) end
function Region:SetScale(scale) self.scale = scale end
function Region:RegisterForDrag(button) self.drag = button end
function Region:GetCenter() return self.cx, self.cy end
function Region:GetEffectiveScale() return self.effectiveScale or 1 end
function Region:SetTexture(texture) self.texture = texture end
for _, name in ipairs({ "SetFrameStrata", "SetToplevel", "EnableMouse", "SetMovable", "SetClampedToScreen",
  "SetDontSavePosition", "StartMoving", "StopMovingOrSizing", "EnableMouseWheel",
  "SetFrameLevel", "SetHighlightTexture", "SetTexCoord", "SetJustifyV", "SetThickness" }) do
  Region[name] = function() end
end

-- Edit boxes: typing is SetText followed by OnTextChanged with userInput set.
for _, name in ipairs({ "SetAutoFocus", "SetTextInsets", "SetMaxLetters", "HighlightText" }) do
  Region[name] = function() end
end
function Region:HasFocus() return self.focused == true end
function Region:SetFocus()
  self.focused = true
  if self.scripts.OnEditFocusGained then self.scripts.OnEditFocusGained(self) end
end
function Region:ClearFocus()
  if not self.focused then return end
  self.focused = false
  if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
end

local function visible(r)
  while r do
    if not r.shown then return false end
    r = r.parent
  end
  return true
end

local function within(r, ancestor)
  while r do
    if r == ancestor then return true end
    r = r.parent
  end
  return false
end

-- left, top, width, height inside the window, y growing downwards.
rect = function(r, window)
  if r == window then return 0, 0, r.w, r.h end
  local height = r.kind == "FontString" and r:GetStringHeight() or r.h
  local p = r.points[1]
  assert(p, "region without a point: " .. r.kind .. " " .. r.text)
  local to = p[2] or r.parent
  local left, top, w, tall = rect(to, window)
  local at, from = ANCHOR[p[3] or p[1]], ANCHOR[p[1]]
  local x = left + at[1] * w + (p[4] or 0)
  local y = top + at[2] * tall - (p[5] or 0)
  return x - from[1] * r.w, y - from[2] * height, r.w, height
end

local function strings(window)
  local found = {}
  for _, r in ipairs(regions) do
    if r.kind == "FontString" and r.text ~= "" and within(r, window) and visible(r) then found[#found + 1] = r end
  end
  return found
end

local function allText(window)
  local parts = {}
  for _, r in ipairs(strings(window)) do parts[#parts + 1] = plain(r.text) end
  return table.concat(parts, "\n")
end

local function has(window, needle)
  if allText(window):find(needle, 1, true) then return end
  error("missing " .. needle .. " in:\n" .. allText(window), 2)
end

-- Everything the panel can tell: what it shows, what pointing at it shows and, given `m`, the folded away options.
local function told(window, m)
  local parts = {}
  local function read()
    parts[#parts + 1] = allText(window)
    for _, r in ipairs(regions) do
      if r.lines and within(r, window) and visible(r) then
        for _, line in ipairs(r.lines) do parts[#parts + 1] = plain(line) end
      end
    end
  end
  read()
  local function press(label)
    for _, r in ipairs(regions) do
      if r.kind == "Button" and r.label and within(r, window) and visible(r) and r.label.text:find(label) then
        r.scripts.OnClick(r)
        m.wait()
        return true
      end
    end
  end
  if m and press("%d+ more option") then
    read()
    press("Back to the plan")
  end
  return table.concat(parts, "\n")
end

local function tells(window, needle, m)
  local text = told(window, m)
  if text:find(needle, 1, true) then return end
  error("missing " .. needle .. " in:\n" .. text, 2)
end

local function overlap(a, b, window)
  local ax, ay, aw, ah = rect(a, window)
  local bx, by, bw, bh = rect(b, window)
  return ax < bx + bw - 0.5 and bx < ax + aw - 0.5 and ay < by + bh - 0.5 and by < ay + ah - 0.5
end

-- No two texts, no text and foreign button or icon share space; nothing leaves the window or the frame it is in;
-- no line is cut off; nothing is smaller than 14; no amount is written with letters.
local function layout(window, label)
  local texts = strings(window)
  for i, a in ipairs(texts) do
    local x, y, w, tall = rect(a, window)
    local where = label .. ": " .. plain(a.text)
    assert(x >= -0.5 and y >= -0.5 and x + w <= window.w + 0.5 and y + tall <= window.h + 0.5, "outside " .. where)
    local px, py, pw, ph = rect(a.parent, window)
    assert(x >= px - 0.5 and y >= py - 0.5 and x + w <= px + pw + 0.5 and y + tall <= py + ph + 0.5,
      "outside its frame " .. where)
    assert(a.size >= 14, "too small " .. where)
    assert(a.wrap or measure(a.text, a.size) <= a.w, "cut off " .. where)
    assert(not a.text:find("%f[%w]%d+[gsc]%f[%W]"), "amount in letters " .. where)
    for j = i + 1, #texts do
      assert(not overlap(a, texts[j], window), "overlap " .. where .. " / " .. plain(texts[j].text))
    end
    for _, b in ipairs(regions) do
      if (b.kind == "Button" or b.SetItem) and within(b, window) and visible(b) and not within(a, b) then
        assert(not overlap(a, b, window), "text over a button or icon " .. where)
      end
    end
  end
end

local function named(name)
  for _, r in ipairs(regions) do
    if r.name == name then return r end
  end
end

local function button(window, label)
  for _, r in ipairs(regions) do
    if r.kind == "Button" and (not window or within(r, window)) and visible(r) then
      for _, s in ipairs(regions) do
        if s.kind == "FontString" and s.parent == r and plain(s.text):find("^" .. label) then return r end
      end
    end
  end
end

local function click(window, label)
  local b = assert(button(window, label), "no button " .. label)
  assert(b.enabled, "disabled button " .. label)
  b.scripts.OnClick(b)
end

local function boot(db)
  regions, frameCount, timers = {}, 0, {}
  local ns, m = Mock.boot({ saved = db })
  assert(loadfile("Data/Farms.lua"))("Coinwise", ns)
  _G.CreateFrame = function(kind, name, parent)
    frameCount = frameCount + 1
    local r = region(kind, parent)
    r.name = name
    return r
  end
  _G.UIParent = region("Frame")
  UIParent.w, UIParent.h = 1366, 768
  _G.GameFontNormal = { GetFont = function() return "Fonts\\FRIZQT__.TTF" end }
  _G.C_Timer = { After = function(seconds, fn) timers[#timers + 1] = { m.clock + seconds, fn } end }
  _G.UISpecialFrames, _G.SlashCmdList, _G.tinsert = {}, {}, table.insert
  _G.Minimap = region("Frame", UIParent)
  Minimap.w, Minimap.h, Minimap.cx, Minimap.cy, Minimap.effectiveScale = 198, 198, 1000, 600, 0.5
  _G.GetCursorPosition = function() return m.cursorX, m.cursorY end
  local tip = { lines = {} }
  function tip:SetOwner(owner) self.owner, self.lines = owner, {} end
  function tip:SetText(text) self.lines = { text } end
  function tip:AddLine(text) self.lines[#self.lines + 1] = text end
  function tip:AddDoubleLine(left, right) self.lines[#self.lines + 1] = left .. " | " .. right end
  function tip:SetHyperlink(link, _, _, hideVendorPrice) self.lines, self.hideVendorPrice = { link }, hideVendorPrice end
  function tip:IsOwned(owner) return self.owner == owner end
  function tip:Show() self.shown = true end
  function tip:Hide() self.shown, self.owner = false, nil end
  _G.GameTooltip = tip
  for _, file in ipairs(UI) do assert(loadfile("UI/" .. file .. ".lua"))("Coinwise", ns) end
  -- The UI files register for login after the mock already fired it.
  m.fire("PLAYER_LOGIN")

  -- Runs what is due after `seconds`.
  function m.wait(seconds)
    m.advance(seconds or 0.05)
    local due = timers
    timers = {}
    for _, timer in ipairs(due) do
      if timer[1] <= m.clock then timer[2]() else timers[#timers + 1] = timer end
    end
  end

  function m.openAH()
    m.fire("AUCTION_HOUSE_SHOW")
    m.wait()
    m.wait()
  end

  return ns, m
end

local LONG = "Formula: Enchant Two-Handed Weapon - Superior Impact of the Very Long Name"

local function fill(ns, m)
  local db = ns.App.db
  local market = ns.DB.market(db, ns.App.marketKey())
  local today = ns.App.day()
  local function put(id, name, tiers, past, vendor)
    db.items[id] = { name = name, vendor = vendor or 100, stack = 20, bind = 0, commodity = true }
    db.vendorSeen[id] = vendor or 100
    db.vendorSold[id] = { t = m.now, claim = db.items[id].vendor }
    local qty = 0
    for _, tier in ipairs(tiers) do qty = qty + tier[2] end
    market.latest[id] = { t = m.now, checked = m.now, qty = qty, tiers = tiers }
    for i, low in pairs(past) do ns.History.record(market.history, id, today - i + 1, low, qty) end
  end
  local function flat(price, days, now)
    local past = {}
    for i = 1, days do past[i] = price end
    past[1] = now or price
    return past
  end
  put(1, LONG, { { 40000000, 50 } }, flat(40000000, 12))
  put(2, LONG .. " reagent", { { 1000000, 60 }, { 1200000, 50 }, { 1500000, 240 }, { 90000000, 3 } },
    flat(2000000, 12, 1000000))
  put(3, "Cheap Thing", { { 10000000, 20 }, { 31000000, 400 } }, flat(30000000, 28, 10000000))
  local weekly = {}
  for i = 1, 30 do
    local weekday = ns.History.weekday(today - i + 1)
    if i ~= 9 then weekly[i] = weekday >= 6 and 1000 or 2000 end
  end
  put(4, "Weekend Herb", { { weekly[1], 100 } }, weekly)
  put(5, "New Thing", { { 500, 40 } }, flat(500, 2))
  put(6, "Vendor Sold Thing", { { 5000000, 100 } }, flat(5000000, 10))
  put(7, "Under Vendor Thing", { { 50, 40 } }, flat(400, 8, 50), 200)
  -- Rich enough that the limit on unsold goods leaves these plans whole.
  m.money = 9000000000
  db.merchants[77] = { name = "Merchant With A Long Name", zone = "Stranglethorn Vale", x = 10, y = 20,
    items = { [6] = { price = 100000 } } }
  m.level = 40
  local char = ns.App.char()
  char.recipes[100] = { id = 100, name = "Potion", profession = "Alchemy", itemID = 1, min = 1, max = 1,
    reagents = { { 2, 2 } } }
  char.recipes[101] = { id = 101, name = "Transmute", profession = "Alchemy", itemID = 3, min = 1, max = 1,
    reagents = { { 2, 1 } }, cooldown = true }
  db.items[2589] = { name = "Linen Cloth", vendor = 13, stack = 20, bind = 0, commodity = true }
  db.items[4306] = { name = "Silk Cloth", vendor = 150, stack = 20, bind = 0, commodity = true }
  market.lastScan = m.now - 720
  db.farms["mob:stranglethorn:bloodscalp"] = { runs = 3, seconds = 3600, kills = 200, money = 30000000,
    loot = { [4306] = 100 } }
end

local function panel()
  return named("CoinwisePanel")
end

local function auction()
  return named("CoinwiseAuction")
end

local function open(ns, m)
  ns.Panel.toggle()
  m.openAH()
end

local function everyView(m, label)
  for _, mode in ipairs({ "In town", "Farming" }) do
    click(panel(), mode)
    m.wait()
    layout(panel(), label .. " panel " .. mode)
  end
  click(panel(), "In town")
  m.wait()
  for _, tab in ipairs({ "What to buy", "Price timing", "Discoveries", "Sell", "Profit" }) do
    click(auction(), tab)
    m.wait()
    layout(auction(), label .. " " .. tab)
  end
  click(auction(), "What to buy")
  m.wait()
end

-- Starts the selected purchase and answers it with `factor` times the limit. Returns the order and total.
local function quote(ns, m, factor)
  click(auction(), "Buy %d+ for")
  local call = m.calls[#m.calls]
  eq(call[1], "StartCommoditiesPurchase")
  local buy
  for _, entry in ipairs(ns.Ranker.buys(ns.App.plays("town"))) do
    if entry.itemID == call[2] and entry.qty == call[3] then buy = entry end
  end
  local total = math.floor(buy.maxUnit * buy.qty * factor)
  m.fire("COMMODITY_PRICE_UPDATED", math.floor(total / buy.qty), total)
  m.wait()
  return buy, total
end

local function price(ns, m, buy, factor)
  local total = math.floor(buy.maxUnit * buy.qty * factor)
  m.fire("COMMODITY_PRICE_UPDATED", math.floor(total / buy.qty), total)
  return "Confirm " .. ns.Format.money(total), total
end

local function rows(window)
  local found = {}
  for _, r in ipairs(regions) do
    if r.kind == "Button" and r.item and within(r, window) and visible(r) then found[#found + 1] = r end
  end
  return found
end

-- True when the client would show the whole string.
local function whole(s)
  local lines = s.wrap and #wrapped(s.text, s.size, s.w) or math.ceil(measure(s.text, s.size) / s.w)
  return lines <= (s.wrap and (s.maxLines or lines) or 1)
end

test("page totals only add up what the carried gold pays for together", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  for id = 1, 2 do
    ns.App.db.items[id] = { name = "Thing " .. id, vendor = 200, stack = 20, bind = 0, commodity = true }
    ns.App.db.vendorSeen[id] = 200
    ns.App.db.vendorSold[id] = { t = m.now, claim = ns.App.db.items[id].vendor }
    market.latest[id] = { t = m.now, checked = m.now, qty = 10, tiers = { { 100, 10 } } }
  end
  market.lastScan = m.now
  m.money = 1500
  open(ns, m)
  eq(#rows(auction()), 2)
  has(auction(), "Spend about 10s to make about 10s,")
  m.money = 2000
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "Spend about 20s to make about 20s,")
end)

-- One item a vendor has paid 200 for, 50 of them listed at 100.
local function vendorDeal(ns, m, money)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[1] = { name = "Thing", vendor = 200, stack = 20, bind = 0, commodity = true }
  ns.App.db.vendorSeen[1] = 200
  ns.App.db.vendorSold[1] = { t = m.now, claim = ns.App.db.items[1].vendor }
  market.latest[1] = { t = m.now, checked = m.now, qty = 50, tiers = { { 100, 50 } } }
  market.lastScan = m.now
  m.money = money
  open(ns, m)
  return market
end

local function setMoney(ns, m, money)
  m.money = money
  ns.Events.fire("DATA_CHANGED")
  m.wait()
end

test("a quote survives a gold change that still covers it, and pays what it showed", function()
  local ns, m = boot()
  vendorDeal(ns, m, 1000)
  click(auction(), "Buy 10 for")
  setMoney(ns, m, 1100)
  assert(button(auction(), "Asking for a price"), "still waiting")
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  for _, money in ipairs({ 1200, 1000, 1000000 }) do
    setMoney(ns, m, money)
    assert(button(auction(), "Confirm 10s$"), "quote kept at " .. money)
    eq(m.count("CancelCommoditiesPurchase"), 0)
  end
  layout(auction(), "kept quote")
  click(auction(), "Confirm ")
  eq(m.calls[#m.calls], { "ConfirmCommoditiesPurchase", 1, 10 })
end)

test("a quote is cancelled when the gold no longer covers it", function()
  local ns, m = boot()
  vendorDeal(ns, m, 1000)
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  setMoney(ns, m, 900)
  has(auction(), "Your gold no longer covers the total")
  eq(m.count("CancelCommoditiesPurchase"), 1)
  eq(button(auction(), "Confirm "), nil)
end)

test("a changed listing cancels the purchase, also when the gold changed with it", function()
  for _, money in ipairs({ 1000, 1500 }) do
    local ns, m = boot()
    local market = vendorDeal(ns, m, 1000)
    click(auction(), "Buy 10 for")
    market.latest[1].tiers = { { 150, 50 } }
    setMoney(ns, m, money)
    has(auction(), "Prices changed, so the purchase was cancelled.")
    eq(m.count("CancelCommoditiesPurchase"), 1)
  end
end)

test("a quote above the carried gold cannot be confirmed", function()
  local ns, m = boot()
  vendorDeal(ns, m, 1000)
  click(auction(), "Buy 10 for")
  m.money = 999
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  has(auction(), "Your gold does not cover the total.")
  eq(button(auction(), "Confirm "), nil)

  -- The gold drops after the quote and before the next redraw.
  setMoney(ns, m, 1000)
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  m.money = 999
  click(auction(), "Confirm ")
  m.wait()
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
  has(auction(), "Your gold does not cover the total.")
end)

test("gold that rises just before the buy click does not cancel the purchase", function()
  local ns, m = boot()
  vendorDeal(ns, m, 1000)
  m.money = 1500
  click(auction(), "Buy 10 for")
  m.wait()
  eq(m.count("CancelCommoditiesPurchase"), 0)
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  assert(button(auction(), "Confirm 10s$"), "quote shown")
end)

-- Two crafts that both want ten of item 1, of which `held` are owned.
local function sharedStock(ns, m, held)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local char = ns.App.char()
  for id = 1, 5 do
    ns.App.db.items[id] = { name = "Thing " .. id, vendor = id > 3 and 20000 or 1, stack = 20, bind = 0, commodity = true }
    ns.App.db.vendorSeen[id] = id > 3 and 20000 or nil
    ns.App.db.vendorSold[id] = id > 3 and { t = m.now, claim = 20000 } or nil
  end
  for id = 2, 3 do market.latest[id] = { t = m.now, checked = m.now, qty = 10, tiers = { { 500, 10 } } } end
  for id = 4, 5 do
    char.recipes[id] = { id = id, name = "R", profession = "Alchemy", itemID = id, min = 1, max = 1,
      reagents = { { 1, 10 }, { id - 2, 10 } } }
  end
  market.lastScan = m.now
  m.bags[1] = held
end

test("page totals count own materials for one play only", function()
  local ns, m = boot()
  sharedStock(ns, m, 10)
  open(ns, m)
  eq(#ns.App.plays().ranked, 2)
  local first = ns.App.plays().ranked[1]
  has(auction(), "Spend about 50s to make about " .. ns.Format.money(first.gain) .. ",")
end)

test("options and cooldowns name the gold you pay, not the value of what you have", function()
  local ns, m = boot()
  sharedStock(ns, m, 10)
  local recipes = ns.App.char().recipes
  recipes[4].cooldown = true
  for id = 6, 7 do
    recipes[id] = { id = id, name = "R", profession = "Alchemy", itemID = 4, min = 1, max = 1, reagents = { { 1, 10 } } }
  end
  -- Dear stock, so that counting it as spent would show.
  ns.App.db.items[1].vendor = 900
  open(ns, m)
  tells(panel(), ", spend 50s", m)
  tells(panel(), ", uses only what you have", m)
  tells(panel(), "of materials you have. You pay nothing.", m)
  local text = told(panel(), m)
  assert(not text:find("spend 1g") and not text:find("spend 90s"), text)
  layout(panel(), "outlay")
end)

test("the figures say what an auction sale loses, and claim no cut for a vendor sale", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  local cut, vendor = "After the 5% cut and an allowance for not selling.", 0
  for _, row in ipairs(rows(auction())) do
    row.scripts.OnClick(row)
    m.wait()
    if row.item.play.kind == "vendorflip" then
      vendor = vendor + 1
      eq(allText(auction()):find("5% cut", 1, true), nil)
    else
      has(auction(), cut)
    end
  end
  assert(vendor > 0, "a vendor sale was shown")
  tells(panel(), cut)

  ns, m = boot()
  vendorDeal(ns, m, 1000)
  eq(told(panel(), m):find("5% cut", 1, true), nil)
end)

test("shopping instructions and used price steps are never cut off", function()
  local ns, m = boot()
  fill(ns, m)
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  for _, id in ipairs({ 3857, 2320, 2321 }) do db.items[id] = { name = LONG .. " " .. id, vendor = 1, stack = 20 } end
  local tiers = {}
  for i = 1, 9 do tiers[i] = { 1000000 + i, 1 } end
  market.latest[2] = { t = m.now, checked = m.now, qty = 9, tiers = tiers }
  m.bags[2] = 1
  ns.App.char().recipes = { [100] = { id = 100, name = "P", profession = "Alchemy", itemID = 1, min = 1, max = 1,
    reagents = { { 2, 9 }, { 3857, 4 }, { 2320, 3 }, { 2321, 2 } } } }
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  open(ns, m)
  for _, row in ipairs(rows(auction())) do
    if row.item.play.kind == "craft" then row.scripts.OnClick(row) end
  end
  m.wait()
  local found = false
  for _, s in ipairs(strings(auction())) do
    if s.text:find("from a vendor", 1, true) then
      found = true
      assert(whole(s), "cut: " .. s.text)
    end
  end
  eq(found, true)
  layout(auction(), "long shopping")
  local steps = select(2, allText(auction()):gsub("buy 1\n", ""))
  local more = tonumber(allText(auction()):match("And (%d+) more price steps")) or 0
  eq(steps + more, 8, "steps accounted for")
  local height, scale = auction().h, auction().scale
  assert(height > 740, "the window grew")
  near(scale, (UIParent.h - 20) / height)
  click(auction(), "Price timing")
  m.wait()
  eq(auction().h, 740, "other tabs keep their size")
  layout(auction(), "after")
end)

test("the limit on unsold goods is named where you buy, and the cut of the market in the figures", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[1] = { name = "Thing", vendor = 1, stack = 20, bind = 0, commodity = true }
  market.latest[1] = { t = m.now, checked = m.now, qty = 3000, tiers = { { 10000, 10 }, { 20000, 10 }, { 200000, 2980 } } }
  for ago = 0, 5 do ns.History.record(market.history, 1, ns.App.day() - ago, 200000, 3000) end
  market.lastScan = m.now
  m.money = 1000000
  open(ns, m)
  has(auction(), "Limited to 10% of your gold until you have sold this yourself.")
  has(panel(), "Limited to 10% of your gold")
  local play = ns.App.plays().ranked[1]
  assert(ns.Theme.figuresNote(play):find("5% cut", 1, true))
  play.cut = 0.15
  assert(ns.Theme.figuresNote(play):find("15% cut", 1, true), ns.Theme.figuresNote(play))
end)

test("a test is in neither page total, and a held one is to be sold first", function()
  local ns, m = boot()
  local market = vendorDeal(ns, m, 1000000)
  has(auction(), "Spend about")
  ns.App.db.vendorSeen[1] = nil
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "For a vendor, price not confirmed")
  has(auction(), "Spend about 0c to make about 0c")
  m.bags[1] = 1
  m.fire("BAG_UPDATE_DELAYED")
  market.lastScan = m.now
  m.wait()
  has(auction(), "You have one. Sell it to a vendor before getting more.")
end)

test("gold as the limit is named beside the gold carried", function()
  local ns, m = boot()
  vendorDeal(ns, m, 1000)
  has(auction(), "You have 10s")
  has(auction(), ns.Deals.NO_GOLD)
  setMoney(ns, m, 1000000)
  eq(allText(auction()):find(ns.Deals.NO_GOLD, 1, true), nil)
end)

-- The amount a text shows, in copper.
local function shown(s)
  local total = 0
  for n, unit in plain(s.text):gmatch("(%d+)([gsc])") do total = total + n * ({ g = 10000, s = 100, c = 1 })[unit] end
  return total
end

-- The three figures under "You spend", "You get back" and "Profit" in the window.
local function figures(window)
  local found = {}
  for _, r in ipairs(regions) do
    if r.values and within(r, window) and visible(r) then
      for i, value in ipairs(r.values) do found[i] = shown(value) end
    end
  end
  eq(#found, 3, "one card with three figures")
  return found[1], found[2], found[3]
end

test("spend and profit add up to what comes back, for every kind of play", function()
  local seen = {}
  local function check(ns, play, window)
    local spend, back, profit = figures(window)
    eq(spend + profit, back, play.id .. " adds up")
    -- What comes back is the sale, less the cut and the allowance: every row that is not a cost of materials.
    local sale = 0
    for _, entry in ipairs(play.sum) do
      if not entry.label:find("^Materials") and entry.label ~= "Purchase" then sale = sale + entry.copper end
    end
    near(back, sale, 100, play.id .. " back")
    near(profit, play.gain, 50, play.id .. " profit")
    near(spend, play.cash + (play.ownedCost or 0), 50, play.id .. " spend")
    seen[play.kind] = true
    if (play.ownedCost or 0) > 0 then
      seen.owned = true
      tells(window, "of materials you have. You pay " .. ns.Format.money(play.cash))
    end
    if (play.vendorCost or 0) > 0 then
      seen.vendor = true
      tells(window, "to a vendor.")
    end
  end
  local function everyPlay(prepare)
    local ns, m = boot()
    prepare(ns, m)
    open(ns, m)
    for _, row in ipairs(rows(auction())) do
      row.scripts.OnClick(row)
      m.wait()
      check(ns, row.item.play, auction())
      layout(auction(), row.item.play.id)
    end
    check(ns, ns.App.plays().ranked[1], panel())
    layout(panel(), "figures")
  end
  everyPlay(fill)
  everyPlay(function(ns, m)
    fill(ns, m)
    m.bags[2] = 3
    ns.App.char().recipes[100].reagents[2] = { 3857, 4 }
  end)
  everyPlay(function(ns, m) sharedStock(ns, m, 10) end)
  for _, kind in ipairs({ "craft", "craftvendor", "cooldown", "flip", "vendorflip", "owned", "vendor" }) do
    assert(seen[kind], "not covered: " .. kind)
  end
end)

local function iconOf(window, itemName)
  for _, r in ipairs(regions) do
    if r.kind == "Button" and r.item and within(r, window) and visible(r) and r.item.name == itemName then
      return r.icon, r.name
    end
  end
end

test("icons and qualities that arrive late replace the question mark in one redraw", function()
  local ns, m = boot()
  vendorDeal(ns, m, 1000)
  local icon, name = iconOf(auction(), "Thing")
  eq(icon.art.texture, "Interface\\Icons\\INV_Misc_QuestionMark")
  eq(name.color, { 1, 1, 1 })
  eq(icon.count.text, "10")
  -- The name was saved in an earlier session, so only the quality makes the client load the item, once.
  eq(m.count("RequestLoadItemDataByID"), 1)
  local frames = frameCount
  m.icons[1], m.quality[1] = 134000, 2
  m.fire("ITEM_DATA_LOAD_RESULT", 1, true)
  m.wait()
  m.wait()
  eq(icon.art.texture, 134000)
  eq(icon.edge.fill, { 0.12, 1, 0 })
  eq(name.color, { 0.12, 1, 0 })
  eq(frameCount, frames, "no new frames")
  timers = {}
  m.fire("ITEM_DATA_LOAD_RESULT", 1, true)
  eq(#timers, 0, "a complete item asks for no redraw")
end)

test("long German names and large sums fit at the smallest docked size", function()
  local ns, m = boot()
  fill(ns, m)
  local names = { "Hervorragender Heiltrank der unermesslichen Erneuerung", "Traumblattblüten des Smaragdgrünen Traums",
    "Donaudampfschifffahrtsgesellschaftskapitänsmütze", "Großer Machtstein der Wiederherstellung" }
  for id = 1, 7 do ns.App.db.items[id].name = names[(id - 1) % #names + 1] end
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.latest[2].tiers = { { 123456789, 1 }, { 123456790, 1 }, { 123456791, 1 }, { 123456792, 2 }, { 123456793, 9 },
    { 123456794, 50 } }
  for i = 0, 11 do
    market.history[1][ns.App.day() - i].low = 1234567890
  end
  market.latest[1].tiers = { { 1234567890, 50 } }
  ns.App.char().recipes[100].reagents[2] = { 3857, 4 }
  m.bags[2] = 1
  m.money = 1234567890
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  open(ns, m)
  eq(auction().w, 760)
  has(auction(), "You have 123456g")
  for _, tab in ipairs({ "What to buy", "Price timing", "Discoveries" }) do
    click(auction(), tab)
    m.wait()
    for _, row in ipairs(rows(auction())) do
      row.scripts.OnClick(row)
      m.wait()
      layout(auction(), tab .. " " .. tostring(row.item.key))
    end
  end
  layout(panel(), "German panel")
  click(panel(), "Farming")
  m.wait()
  layout(panel(), "German farms")
  click(panel(), "Start")
  ns.LootTracker.farm.name = names[1]
  ns.LootTracker.session:money(123456789)
  m.wait(4000)
  layout(named("CoinwiseTracker"), "German tracker")
end)

test("the colour blind setting keeps the letters", function()
  local ns, m = boot()
  m.colorblind = true
  vendorDeal(ns, m, 1000)
  local found = false
  for _, s in ipairs(strings(auction())) do
    assert(not s.text:find("|T", 1, true), s.text)
    found = found or s.text == "You have 10s"
  end
  eq(found, true)
end)

test("a reason to not scan appears on the panel at once", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  m.throttleReady = false
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = nil
  SlashCmdList.COINWISE("scan")
  m.wait()
  has(panel(), "The auction house is busy.")
  layout(panel(), "scan refused")
end)

test("empty views say what to do", function()
  local ns, m = boot()
  open(ns, m)
  everyView(m, "empty")
  has(panel(), "Scan at the auction house first.")
  has(auction(), "Scan at the auction house first.")
  click(auction(), "Price timing")
  m.wait()
  has(auction(), "Scan at the auction house first.")
  click(auction(), "Discoveries")
  m.wait()
  has(auction(), "Nothing found yet.")
end)

test("filled views fit their windows with long names and large values", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  everyView(m, "filled")
  has(auction(), "Listed now")
  has(auction(), ns.App.plays().first[1].sure)
  has(panel(), "Cooldown ready")
  click(auction(), "Price timing")
  m.wait()
  has(auction(), "Buy now")
  has(auction(), "By day.")
  click(auction(), "Discoveries")
  m.wait()
  has(auction(), "Evidence: ")
end)

test("every price item and discovery fits when selected", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  for _, tab in ipairs({ "Price timing", "Discoveries" }) do
    click(auction(), tab)
    m.wait()
    local cards = rows(auction())
    assert(#cards > 0, tab .. " has no rows")
    for _, row in ipairs(cards) do
      row.scripts.OnClick(row)
      m.wait()
      layout(auction(), tab .. " row")
    end
  end
end)

test("a smaller screen still fits", function()
  local ns, m = boot()
  fill(ns, m)
  UIParent.w, UIParent.h = 1024, 640
  open(ns, m)
  eq(auction().scale, (640 - 20) / 740)
  everyView(m, "small")
end)

test("beside a wide auction frame the view narrows and still fits", function()
  local ns, m = boot()
  fill(ns, m)
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  open(ns, m)
  eq(auction().w, 760)
  eq(auction().points[1][2], AuctionHouseFrame)
  everyView(m, "narrow")
end)

test("Show selects the item of the play it was pressed on, also when plays share it", function()
  local ns, m = boot()
  fill(ns, m)
  -- A second recipe on the same reagent, ranked below the first.
  ns.App.char().recipes[102] = { id = 102, name = "Other", profession = "Alchemy", itemID = 6, min = 1, max = 1,
    reagents = { { 2, 1 } } }
  open(ns, m)
  local result = ns.App.plays("town")
  local shared = {}
  for _, buy in ipairs(ns.Ranker.buys(result)) do
    if buy.itemID == 2 and buy.play.kind ~= "cooldown" then shared[#shared + 1] = buy end
  end
  assert(#shared > 1, "two plays share the reagent")
  local target = shared[#shared]
  click(auction(), "Price timing")
  click(auction(), "X")
  m.advance(5)
  ns.AuctionView.show(target.itemID, target.play.id)
  m.wait()
  eq(auction():IsShown(), true)
  has(auction(), target.play.reason)
  assert(button(auction(), "Buy " .. target.qty .. " for"), "quantity of that play")

  local top = ns.App.plays().ranked[1]
  click(panel(), "Show")
  m.wait()
  has(auction(), top.buys[1].qty .. "\n" .. ns.App.db.items[top.buys[1].itemID].name)
  has(auction(), top.reason)
end)

test("a confirmed purchase is still reported after the view is closed", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  quote(ns, m, 0.9)
  click(auction(), "Confirm ")
  click(auction(), "X")
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  click(nil, "Coinwise")
  m.wait()
  has(auction(), "arrives by mail")
end)

test("no pattern is claimed while learning", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[5] = { name = "New Thing", vendor = 1, stack = 20, commodity = true }
  market.latest[5] = { t = m.now, checked = m.now, qty = 40, tiers = { { 500, 40 } } }
  for i = 0, 1 do ns.History.record(market.history, 5, ns.App.day() - i, 500, 40) end
  market.lastScan = m.now
  open(ns, m)
  click(auction(), "Price timing")
  m.wait()
  has(auction(), "3 more days of scans")
end)

test("scanning, failure, old prices and a closed auction house are explained", function()
  local ns, m = boot()
  fill(ns, m)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.lastScan = m.now - 7200
  for _, latest in pairs(market.latest) do latest.checked = nil end
  open(ns, m)
  has(panel(), "scan again")
  has(auction(), "These prices are old.")
  m.advance(2)
  click(panel(), "Scan")
  has(panel(), "Asking...")
  has(auction(), "Asking...")
  ns.Events.fire("SCAN_PROGRESS", 0.42)
  has(panel(), "Reading 42%")
  layout(panel(), "scanning")
  m.fire("AUCTION_HOUSE_CLOSED")
  m.wait()
  has(panel(), "the auction house closed")
  layout(panel(), "failed")
  eq(auction():IsShown(), false, "view closes with the auction house")
  eq(button(nil, "Coinwise"), nil, "toggle hidden")
  has(panel(), "Open the auction house to buy.")
end)

test("the wait for the list shows the seconds, through a resend too", function()
  local ns, m = boot()
  fill(ns, m)
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = m.now - 7200
  open(ns, m)
  m.advance(2)
  click(panel(), "Scan")
  m.wait()
  for _ = 1, 23 do m.update(1) end
  m.wait()
  has(panel(), "Asking... 23 s")
  has(auction(), "Asking... 23 s")
  has(auction(), "a minute or two")
  layout(panel(), "asking")
  layout(auction(), "asking")
  for _ = 1, 100 do m.update(1) end
  m.wait()
  eq(m.count("ReplicateItems"), 2)
  has(panel(), "Asking... 123 s")
  layout(panel(), "asking long")
  layout(auction(), "asking long")
  m.fire("AUCTION_HOUSE_CLOSED")
end)

test("after the last row the button says it is checking", function()
  local ns, m = boot()
  fill(ns, m)
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = m.now - 7200
  open(ns, m)
  m.advance(2)
  click(panel(), "Scan")
  m.rows = { { 10, 1, 90 } }
  m.fire("REPLICATE_ITEM_LIST_UPDATE")
  m.update(1)
  m.wait()
  has(panel(), "Checking...")
  layout(panel(), "checking")
  layout(auction(), "checking")
  m.fire("AUCTION_HOUSE_CLOSED")
end)

test("the wait before the next scan is shown", function()
  local ns, m = boot()
  fill(ns, m)
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = m.now - 60
  open(ns, m)
  has(panel(), "Scan in 14 min")
end)

test("crafting with the profession window closed says so", function()
  local ns, m = boot()
  fill(ns, m)
  ns.Panel.toggle()
  click(panel(), "Craft")
  m.wait()
  has(panel(), "Open Alchemy first")
  eq(m.count("CraftRecipe"), 0)
end)

test("buying takes two clicks", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  local _, total = quote(ns, m, 0.9)
  eq(m.count("ConfirmCommoditiesPurchase"), 0, "one click buys nothing")
  assert(button(auction(), "Confirm " .. ns.Format.money(total) .. "$"), "button shows the quoted total")
  layout(auction(), "quoted")
  click(auction(), "Confirm ")
  eq(m.count("ConfirmCommoditiesPurchase"), 1)
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  m.wait()
  has(auction(), "arrives by mail")
end)

test("a new price while quoted is shown before it can be confirmed", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  local buy = quote(ns, m, 0.8)
  local label = price(ns, m, buy, 0.99)
  -- Clicked before the redraw: the button still shows the old total.
  click(auction(), "Confirm ")
  eq(m.count("ConfirmCommoditiesPurchase"), 0, "old label buys nothing")
  m.wait()
  has(auction(), "The price changed.")
  assert(button(auction(), label .. "$"), "new total on the button")
  click(auction(), "Confirm ")
  eq(m.count("ConfirmCommoditiesPurchase"), 1)
end)

test("a new price above the limit while quoted refuses", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  local buy = quote(ns, m, 0.8)
  price(ns, m, buy, 2)
  m.wait()
  has(auction(), "Refused.")
  eq(button(auction(), "Confirm "), nil)
end)

local function closedWhileBuying(ns, m)
  fill(ns, m)
  open(ns, m)
  local buy = quote(ns, m, 0.9)
  click(auction(), "Confirm ")
  m.fire("AUCTION_HOUSE_CLOSED")
  -- Counted as bought until failure is known; with that known, the plan offers it again.
  ns.Events.fire("BUY_REVERSED", buy.itemID, buy.qty)
  m.wait()
  m.openAH()
  return buy
end

test("check your mail stays after the auction house closed during a purchase", function()
  local ns, m = boot()
  closedWhileBuying(ns, m)
  has(auction(), "Check your mail")
  layout(auction(), "unknown purchase")
  click(auction(), "I checked my mail")
  m.wait()
  eq(m.count("StartCommoditiesPurchase"), 1, "the first click only acknowledges")
  has(auction(), "Check your mail")
  click(auction(), "Buy %d+ for")
  eq(m.count("StartCommoditiesPurchase"), 2)
end)

test("the mail notice ends when dismissed, not when another item is bought", function()
  local ns, m = boot()
  closedWhileBuying(ns, m)
  click(auction(), "Dismiss")
  m.wait()
  eq(allText(auction()):find("Check your mail", 1, true), nil)
  assert(button(auction(), "Buy %d+ for"))

  ns, m = boot()
  local first = closedWhileBuying(ns, m)
  for _, row in ipairs(rows(auction())) do
    if row.item.buy.itemID ~= first.itemID then
      row.scripts.OnClick(row)
      break
    end
  end
  m.wait()
  has(auction(), "Check your mail")
  click(auction(), "Buy %d+ for")
  m.wait()
  has(auction(), "Check your mail")
end)

local function select(itemID)
  for _, row in ipairs(rows(auction())) do
    if row.item.buy.itemID == itemID then return row.scripts.OnClick(row) end
  end
  error("no row for item " .. itemID)
end

local function otherThan(itemID, another)
  for _, row in ipairs(rows(auction())) do
    local found = row.item.buy.itemID
    if found ~= itemID and found ~= another then return found end
  end
end

-- A second purchase, of another item, whose outcome is unknown too.
local function secondUnknown(ns, m, first)
  local second = otherThan(first.itemID)
  select(second)
  m.wait()
  quote(ns, m, 0.9)
  click(auction(), "Confirm ")
  m.fire("AUCTION_HOUSE_CLOSED")
  m.wait()
  m.openAH()
  return second
end

local function warns(ns, itemID)
  return allText(auction()):find(ns.App.db.items[itemID].name .. ": The auction house closed.", 1, true) ~= nil
end

test("the mail notice survives buying another item and ends only when acknowledged", function()
  local ns, m = boot()
  local first = closedWhileBuying(ns, m)
  eq(warns(ns, first.itemID), true, "names the item")
  local second = otherThan(first.itemID)
  select(second)
  m.wait()
  quote(ns, m, 0.9)
  click(auction(), "Confirm ")
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  m.wait()
  has(auction(), "arrives by mail")
  eq(warns(ns, first.itemID), true, "kept through a purchase")
  select(first.itemID)
  m.wait()
  local starts = m.count("StartCommoditiesPurchase")
  click(auction(), "I checked my mail")
  m.wait()
  eq(m.count("StartCommoditiesPurchase"), starts, "acknowledging buys nothing")
  click(auction(), "Buy %d+ for")
  m.wait()
  eq(warns(ns, first.itemID), false, "gone once acknowledged")
end)

test("two unknown purchases are both kept", function()
  local ns, m = boot()
  local first = closedWhileBuying(ns, m)
  local second = secondUnknown(ns, m, first)
  eq(warns(ns, first.itemID), true)
  eq(warns(ns, second), true)
  layout(auction(), "two unknown")
  -- Each item still has to be acknowledged on its own.
  select(first.itemID)
  m.wait()
  click(auction(), "I checked my mail")
  select(second)
  m.wait()
  assert(button(auction(), "I checked my mail"), "second item still asks")
  click(auction(), "Dismiss")
  m.wait()
  eq(allText(auction()):find("Check your mail", 1, true), nil)
end)

test("a purchase message and the mail notice are both readable in the smallest window", function()
  local ns, m = boot()
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  local first = closedWhileBuying(ns, m)
  eq(auction().w, 760)
  local second = secondUnknown(ns, m, first)
  select(otherThan(first.itemID, second))
  m.wait()
  quote(ns, m, 2)
  has(auction(), "Refused.")
  eq(warns(ns, first.itemID), true)
  eq(warns(ns, second), true)
  layout(auction(), "message and notice")
  for _, s in ipairs(strings(auction())) do
    if s.text:find("Refused.", 1, true) or s.text:find("Check your mail", 1, true) then
      assert(whole(s), "cut: " .. s.text)
    end
  end
end)

test("an expired quote or a failed purchase goes back to the buy button", function()
  local function expired(_, m)
    m.quoteSeconds = 0
    click(auction(), "Confirm ")
  end
  local function failed(_, m)
    click(auction(), "Confirm ")
    m.fire("COMMODITY_PURCHASE_FAILED")
  end
  for text, finish in pairs({ ["quote ran out"] = expired, ["did not go through"] = failed }) do
    local ns, m = boot()
    fill(ns, m)
    open(ns, m)
    quote(ns, m, 0.9)
    finish(ns, m)
    m.wait()
    has(auction(), text)
    eq(button(auction(), "I checked my mail"), nil, text)
    eq(button(auction(), "Dismiss"), nil, text)
    assert(button(auction(), "Buy %d+ for"), text)
  end
end)

test("a refused quote cannot be confirmed", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  quote(ns, m, 2)
  has(auction(), "Refused.")
  has(auction(), "Nothing was bought.")
  eq(button(auction(), "Confirm "), nil)
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
  layout(auction(), "refused")
end)

test("selecting another item cancels a waiting quote and asks for the live price", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  local buy = quote(ns, m, 0.9)
  local before = m.count("SendSearchQuery")
  m.advance(5)
  local other
  for _, row in ipairs(rows(auction())) do
    if row.item.buy.itemID ~= buy.itemID then other = row break end
  end
  local itemID = other.item.buy.itemID
  other.scripts.OnClick(other)
  m.wait()
  eq(m.count("CancelCommoditiesPurchase"), 1)
  eq(m.count("SendSearchQuery"), before + 1)
  eq(m.calls[#m.calls], { "SendSearchQuery", itemID })
  eq(button(auction(), "Confirm "), nil)
  assert(button(auction(), "Buy " .. other.item.buy.qty .. " for"))
end)

test("an item sold one auction at a time is shown in the auction house", function()
  local ns, m = boot()
  fill(ns, m)
  ns.App.db.items[2].commodity = false
  ns.App.db.items[7].commodity = false
  ns.App.db.items[3].commodity = false
  open(ns, m)
  assert(button(auction(), "Show in auction house"))
end)

test("mode and minutes persist", function()
  local ns = boot()
  ns.Panel.toggle()
  click(panel(), "Farming")
  click(panel(), "2 hours")
  local db = ns.App.db
  eq(db.settings.mode, "farm")
  eq(db.settings.minutes, 120)
  local m
  ns, m = boot(db)
  eq(ns.App.db.settings.mode, "farm")
  eq(ns.App.db.settings.minutes, 120)
  ns.Panel.toggle()
  m.wait()
  has(panel(), "Worth trying")
end)

test("unmeasured farms never show a gold figure", function()
  local ns, m = boot()
  fill(ns, m)
  ns.App.db.farms = {}
  -- The Linen farms fit this level; higher ones come first for anyone above it.
  m.level = 16
  ns.App.db.settings.mode = "farm"
  ns.Panel.toggle()
  has(panel(), "Worth trying")
  has(panel(), "Linen Cloth")
  for _, s in ipairs(strings(panel())) do
    assert(not s.text:find("%d+[gsc]%f[%W]"), "gold figure: " .. s.text)
  end
  layout(panel(), "untried farms")
end)

test("opening and closing 50 times creates no frames", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  everyView(m, "warm up")
  local frames, total = frameCount, #regions
  for _ = 1, 50 do
    ns.Panel.toggle()
    ns.Panel.toggle()
    m.fire("AUCTION_HOUSE_CLOSED")
    m.openAH()
    m.wait(40)
  end
  eq(frameCount, frames)
  eq(#regions, total)
  eq(#timers <= 2, true, "one timer chain per window")
end)

test("data changes redraw once per frame and only while shown", function()
  local ns = boot()
  ns.Panel.toggle()
  timers = {}
  ns.Events.fire("DATA_CHANGED")
  ns.Events.fire("DATA_CHANGED")
  eq(#timers, 1)
  ns.Panel.toggle()
  timers = {}
  ns.Events.fire("DATA_CHANGED")
  eq(#timers, 0)
end)

test("the tracker shows an early figure, then pauses and stops", function()
  local ns, m = boot()
  fill(ns, m)
  ns.Panel.toggle()
  click(panel(), "Farming")
  m.wait()
  click(panel(), "Start")
  local bar = named("CoinwiseTracker")
  eq(bar:IsShown(), true)
  ns.LootTracker.session:money(30000000)
  m.wait(60)
  has(bar, "Early figure")
  has(bar, "g/h")
  layout(bar, "early")
  m.wait(600)
  eq(allText(bar):find("Early figure", 1, true), nil)
  layout(bar, "measured")
  click(bar, "Pause")
  has(bar, "Paused")
  click(bar, "Resume")
  click(bar, "Stop")
  eq(bar:IsShown(), false)
end)

test("slash commands toggle the panel and scan", function()
  local ns, m = boot()
  SlashCmdList.COINWISE("")
  eq(panel():IsShown(), true)
  SlashCmdList.COINWISE("")
  eq(panel():IsShown(), false)
  SlashCmdList.COINWISE("scan")
  eq(m.printed[#m.printed], "Coinwise: Open the auction house first.")
  eq(ns.Scanner.isOpen(), false)
end)

test("a weekly pattern shows its days and a reminder", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  click(auction(), "Price timing")
  m.wait()
  for _, r in ipairs(regions) do
    if r.kind == "Button" and r.item and r.item.key == 4 and visible(r) then r.scripts.OnClick(r) end
  end
  m.wait()
  has(auction(), "By day, against its usual price")
  has(auction(), "weeks.")
  click(auction(), "Remind me on")
  m.wait()
  assert(ns.App.db.reminders[4].weekday)
  click(auction(), "Remove reminder")
  eq(ns.App.db.reminders[4], nil)
  layout(auction(), "weekly")
end)

test("every file is listed once in the TOC and loads in that order", function()
  Mock.boot()
  _G.SlashCmdList = {}
  local ns, listed = {}, {}
  for line in io.lines("Coinwise.toc") do
    local path = line:match("^(%S+%.lua)%s*$")
    if path then
      path = path:gsub("\\", "/")
      assert(not listed[path], "listed twice: " .. path)
      listed[path] = true
      assert(loadfile(path))("Coinwise", ns)
    end
  end
  local files = assert(io.popen("ls Core/*.lua Data/*.lua Services/*.lua UI/*.lua"))
  for path in files:lines() do assert(listed[path], "not in the TOC: " .. path) end
  files:close()
end)

test("one change plans once for both windows, and hidden windows plan nothing", function()
  local ns, m = boot()
  fill(ns, m)
  local plays, discoveries, plans, finds = ns.Ranker.plays, ns.Scout.find, 0, 0
  ns.Ranker.plays = function(args) plans = plans + 1 return plays(args) end
  ns.Scout.find = function(args) finds = finds + 1 return discoveries(args) end
  open(ns, m)
  for _, mode in ipairs({ "In town", "Farming" }) do
    click(panel(), mode)
    m.wait()
    plans = 0
    ns.Events.fire("DATA_CHANGED")
    m.wait()
    eq(plans, 1, mode)
  end
  click(auction(), "Discoveries")
  m.wait()
  finds = 0
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  eq(finds, 1)
  ns.Panel.toggle()
  m.fire("AUCTION_HOUSE_CLOSED")
  plans, finds = 0, 0
  ns.Events.fire("DATA_CHANGED")
  m.wait(60)
  eq({ plans, finds }, { 0, 0 })
end)

test("late item names redraw at most once a second, and only for names on screen", function()
  local ns, m = boot()
  fill(ns, m)
  ns.App.char().recipes[100].reagents = { { 999, 1 }, { 2, 1 } }
  ns.DB.market(ns.App.db, ns.App.marketKey()).latest[999] = { t = m.now, checked = m.now, qty = 100, tiers = { { 100, 100 } } }
  open(ns, m)
  local draws = 0
  ns.App.plays = (function(plays)
    return function(...)
      draws = draws + 1
      return plays(...)
    end
  end)(ns.App.plays)
  local function frames(n)
    for _ = 1, n do
      m.fire("ITEM_DATA_LOAD_RESULT", 999, true)
      m.wait()
    end
  end
  ns.AuctionView.toggle()
  draws = 0
  frames(10)
  eq(draws, 1, "one redraw in half a second")
  frames(30)
  eq(draws <= 3, true, "one a second")
  draws = 0
  m.wait(2)
  m.wait()
  draws = 0
  for _ = 1, 10 do
    m.fire("ITEM_DATA_LOAD_RESULT", 424242, true)
    m.wait()
  end
  eq(draws, 0, "nothing on screen waits for that item")
end)

test("price days move with midnight", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  click(auction(), "Price timing")
  m.wait()
  for _, row in ipairs(rows(auction())) do
    if row.item.key == 3 then row.scripts.OnClick(row) end
  end
  m.wait()
  local function hoverToday()
    local last
    for _, r in ipairs(regions) do
      if r.scripts.OnEnter and visible(r) then last = r end
    end
    last.scripts.OnEnter(last)
    return allText(auction()):match("(%a+, today: [^\n]*)")
  end
  local before = hoverToday()
  assert(before and not before:find("no scan"), tostring(before))
  m.wait(86400)
  m.wait()
  local after = hoverToday()
  assert(after:find("no scan"), after)
  assert(after:sub(1, 3) ~= before:sub(1, 3), "weekday moved")
end)

test("long farm names, play titles and reasons are shown whole", function()
  local ns, m = boot()
  fill(ns, m)
  local longest = ""
  for _, farm in ipairs(ns.FarmData) do
    if #farm.name > #longest then longest = farm.name end
  end
  ns.App.db.items[1].name = longest
  ns.App.db.farms = {}
  local farm
  for _, candidate in ipairs(ns.FarmData) do
    if candidate.name == longest then farm = candidate end
  end
  m.level = farm.max
  ns.App.db.farms[farm.key] = { runs = 3, seconds = 3600, kills = 200, money = 30000000, loot = {} }
  local reason = "Cheap, but relisting would not earn anything after the cut and the next listing."
  ns.Ranker.skips = function() return { { itemID = 1, reason = reason }, { itemID = 3, reason = reason } } end
  open(ns, m)
  local found = 0
  local function check(window, needle)
    for _, s in ipairs(strings(window)) do
      if s.text:find(needle, 1, true) then
        found = found + 1
        assert(whole(s), "cut: " .. s.text)
      end
    end
  end
  layout(auction(), "long skips")
  check(auction(), reason)
  eq(found, 2, "both reasons shown")
  check(auction(), longest)
  click(panel(), "Farming")
  m.wait()
  found = 0
  check(panel(), longest)
  assert(found > 0, "farm name shown")
  layout(panel(), "long farm")
  click(panel(), "In town")
  m.wait()
  check(panel(), longest)
  layout(panel(), "long titles")
end)

test("a thin market gets no verdict and says why", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[9] = { name = "Lonely Gem", vendor = 1, stack = 20, commodity = true }
  market.latest[9] = { t = m.now, checked = m.now, qty = 1, tiers = { { 500, 1 } } }
  for i = 0, 9 do ns.History.record(market.history, 9, ns.App.day() - i, i == 0 and 500 or 1000, 1) end
  ns.App.db.reminders[9] = { below = 1 }
  market.lastScan = m.now
  open(ns, m)
  click(auction(), "Price timing")
  m.wait()
  has(auction(), "Too few are listed to trust the price.")
  eq(allText(auction()):find("Buy now", 1, true), nil)
  eq(allText(auction()):find("Sell yours", 1, true), nil)
  layout(auction(), "thin")
end)

local function minimapButton()
  return assert(named("CoinwiseMinimapButton"), "no minimap button")
end

local function offset(b)
  local point, to, relative, x, y = b:GetPoint()
  eq({ point, relative }, { "CENTER", "CENTER" })
  eq(to == Minimap, true, "anchored to the minimap")
  return x, y
end

test("the minimap button opens and closes the panel", function()
  local _, m = boot()
  local b = minimapButton()
  eq(b.parent == Minimap, true)
  b.scripts.OnClick(b)
  m.wait()
  eq(panel():IsShown(), true)
  b.scripts.OnClick(b)
  eq(panel():IsShown(), false)
end)

test("the addon compartment entry named in the TOC toggles the panel", function()
  boot()
  local toc = assert(io.open("Coinwise.toc")):read("*a")
  local name = assert(toc:match("## AddonCompartmentFunc: ([%w_]+)"), "no TOC entry")
  _G[name]("Coinwise", "LeftButton")
  eq(panel():IsShown(), true)
  _G[name]("Coinwise", "LeftButton")
  eq(panel():IsShown(), false)
end)

test("hovering the minimap button explains it", function()
  boot()
  local b = minimapButton()
  b.scripts.OnEnter(b)
  eq(GameTooltip.owner == b, true)
  eq(GameTooltip.lines, { "Coinwise", "Click to open or close the panel.", "Drag to move this button." })
  eq(GameTooltip.shown, true)
  b.scripts.OnLeave(b)
  eq(GameTooltip.shown, false)
end)

test("dragging moves the button round the minimap edge and survives a reload", function()
  local ns, m = boot()
  local b = minimapButton()
  -- Straight above the centre, in screen pixels at the minimap's scale of 0.5.
  m.cursorX, m.cursorY = 500, 400
  eq(b.drag, "LeftButton")
  b.scripts.OnDragStart(b)
  b.scripts.OnUpdate(b)
  b.scripts.OnDragStop(b)
  eq(b.scripts.OnUpdate, nil, "stops following the cursor")
  near(ns.App.db.settings.minimapAngle, 90)
  local x, y = offset(b)
  near(x, 0, 1e-9)
  near(y, 104, 1e-9)

  boot(CoinwiseDB)
  x, y = offset(minimapButton())
  near(x, 0, 1e-9)
  near(y, 104, 1e-9)
end)

test("saved data from before the minimap button still gets one", function()
  local ns = boot({ settings = { mode = "farm", minutes = 30 } })
  eq(ns.App.db.settings.minimapAngle, 225)
  local x, y = offset(minimapButton())
  near(x, 104 * math.cos(math.rad(225)), 1e-9)
  near(y, 104 * math.sin(math.rad(225)), 1e-9)
end)

local function hover(r)
  assert(r.scripts.OnEnter, "nothing happens on hover")
  r.scripts.OnEnter(r)
end

local function tip()
  return plain(table.concat(GameTooltip.lines, "\n"))
end

-- The tooltip of an icon showing `qty` of an item with this data, listed at `tiers`.
local function itemTip(ns, m, item, tiers, qty)
  ns.App.db.items[50] = item
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.latest[50] = tiers and { t = m.now, qty = 100, tiers = tiers } or nil
  local icon = ns.Theme.icon(UIParent, 40)
  icon:SetItem(50, qty)
  hover(icon)
  eq(GameTooltip.shown, true)
  return icon, market
end

-- Which vendor prices this account has really been paid.
local function confirmed(ns, value)
  ns.Pricing.vendorProven = function() return value end
end

local function thing(vendor, commodity)
  return { name = "Thing", vendor = vendor, stack = 20, bind = 0, commodity = commodity ~= false }
end

test("an item tooltip says what a vendor pays and that nothing was scanned", function()
  local ns, m = boot()
  confirmed(ns, true)
  itemTip(ns, m, thing(150))
  eq(tip(), "item:50\n \nVendor pays | 1s 50c\nNo scan yet")
  eq(GameTooltip.hideVendorPrice, true, "the game's sell price is left out")
end)

test("an item tooltip gives auction, usual and vendor prices with totals", function()
  local ns, m = boot()
  confirmed(ns, true)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.lastScan = m.now - 720
  for i = 0, 2 do ns.History.record(market.history, 50, ns.App.day() - i, 300, 100) end
  itemTip(ns, m, thing(150), { { 100, 2 }, { 200, 50 } }, 5)
  eq(tip(), "item:50\n \nVendor pays | 1s 50c, 7s 50c for 5\nAuction house now | 1s, 8s to buy 5\n" ..
    "Usual price | 3s over 3 days\nScanned 12 min ago")
  -- Too few listed to buy that many, so no total is made up.
  itemTip(ns, m, thing(150), { { 100, 2 } }, 5)
  assert(tip():find("Auction house now | 1s\n", 1, true), tip())
end)

test("an item tooltip says not listed, not bought by vendors, and omits an unknown vendor price", function()
  local ns, m = boot()
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = m.now
  itemTip(ns, m, thing(0))
  eq(tip(), "item:50\n \nVendors do not buy this\nNot listed at the last scan\nScanned just now")
  itemTip(ns, m, thing(nil))
  eq(tip(), "item:50\n \nNot listed at the last scan\nScanned just now")
end)

test("a gear tooltip says the price covers every variant and adds no auction total", function()
  local ns, m = boot()
  confirmed(ns, true)
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = m.now
  itemTip(ns, m, thing(100, false), { { 500, 10 } }, 3)
  eq(tip(), "item:50\n \nVendor pays | 1s, 3s for 3\nAuction house now | 5s\n" ..
    "The auction price is the cheapest of any variant.\nScanned just now")
end)

test("a vendor price nobody has been paid is called unconfirmed, without a total", function()
  local ns, m = boot()
  confirmed(ns, false)
  itemTip(ns, m, thing(150), nil, 5)
  eq(tip(), "item:50\n \nVendor price 1s 50c, not confirmed\nNo scan yet")
  itemTip(ns, m, thing(0), nil, 5)
  eq(tip(), "item:50\n \nVendors do not buy this\nNo scan yet")
end)

test("a plan on an unconfirmed vendor price is never worded as a sure sale", function()
  local ns, m = boot()
  confirmed(ns, false)
  vendorDeal(ns, m, 10000)
  local play = ns.App.plays().ranked[1]
  eq(play.kind, "vendorflip")
  local name = "Formula: Enchant Two-Handed Weapon - Superior Impact of the Very Long Name"
  play.title = "Test first: buy 1 x " .. name .. " and sell it to a vendor"
  ns.App.plays = function() return { first = {}, ranked = { play, play }, worthTrying = {} } end
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "Test first: buy 1 x")
  has(panel(), "Buy it")
  has(panel(), "Vendor price 2s each, not confirmed")
  tells(panel(), "The vendor price is not confirmed.")
  tells(panel(), ", vendor price not confirmed", m)
  eq(allText(panel()):find("Vendor pays", 1, true), nil)
  has(auction(), "For a vendor, price not confirmed")
  has(auction(), "Buy 1 to try at a vendor.")
  has(auction(), "The vendor price is not confirmed.")
  layout(panel(), "test plan")
  layout(auction(), "test plan")
  for _, s in ipairs(strings(panel())) do
    if s.text:find("Test first", 1, true) then assert(whole(s), "cut: " .. s.text) end
  end
  confirmed(ns, true)
  -- The stubbed plan is not replanned, so its row gets the wording a proven one has.
  play.sum[1].label = "Vendor pays 2s each"
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "Vendor pays 2s each")
  eq(allText(panel()):find("not confirmed", 1, true), nil)
  eq(allText(auction()):find("not confirmed", 1, true), nil)
end)

test("icons take the mouse for hovering only, and coins have no tooltip", function()
  local ns, m = boot()
  local icon = itemTip(ns, m, thing(100))
  eq({ icon.mouseClick, icon.mouseMotion }, { false, true })
  icon.scripts.OnLeave(icon)
  eq(GameTooltip.shown, false)
  hover(icon)
  icon:SetCoin()
  eq(GameTooltip.shown, false, "hidden when the icon turns into coins")
  hover(icon)
  eq(GameTooltip.shown, false)
  -- Somebody else's tooltip is left alone.
  local minimap = minimapButton()
  hover(minimap)
  icon.scripts.OnLeave(icon)
  eq(GameTooltip.shown, true)
end)

test("rows show their item's tooltip and still select on a click", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  for _, tab in ipairs({ "What to buy", "Price timing", "Discoveries" }) do
    click(auction(), tab)
    m.wait()
    local cards = rows(auction())
    local row = cards[#cards]
    hover(row)
    eq(GameTooltip.owner == row, true, tab)
    eq(GameTooltip.lines[1], "item:" .. row.icon.itemID, tab)
    eq(row.icon.mouseMotion, false, "the row's icon leaves the mouse to the row")
    row.scripts.OnClick(row)
    m.wait()
    eq(ns.Theme.rgb("accent"), row.edge.fill[1], tab .. " selected")
    eq(GameTooltip.shown, true, tab .. " kept through the redraw of the same item")
    row.scripts.OnLeave(row)
    eq(GameTooltip.shown, false, tab .. " left")
    hover(row)
    click(auction(), tab == "Discoveries" and "What to buy" or "Discoveries")
    m.wait()
    eq(GameTooltip.shown, false, tab .. " page hidden")
  end
  click(auction(), "What to buy")
  m.wait()
  hover(rows(auction())[1])
  click(auction(), "X")
  eq(GameTooltip.shown, false, "window hidden")
end)

test("a tooltip goes away when its row scrolls to another item or empties", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  click(auction(), "Price timing")
  m.wait()
  local row = rows(auction())[1]
  local before = row.icon.itemID
  hover(row)
  local list = row.parent
  list.scripts.OnMouseWheel(list, -1)
  assert(row.icon.itemID ~= before, "the list scrolled")
  eq(GameTooltip.shown, false)
  hover(row)
  row.UpdateTooltip(row)
  eq(GameTooltip.lines[1], "item:" .. row.icon.itemID, "the refresh follows the row")
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.history, market.latest = {}, {}
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  eq(GameTooltip.shown, false, "row emptied")
end)

for _, name in ipairs({ "print", "time", "CreateFrame" }) do _G[name] = saved[name] end

-- A flip costing 10g on an item your own sales vouch for, in the smallest window.
local function bigDeal(ns, m, money, tiers)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  ns.App.db.items[1] = { name = LONG, vendor = 100, stack = 20, bind = 0, commodity = true }
  market.latest[1] = { t = m.now, checked = m.now, qty = 3010, tiers = tiers or { { 10000, 10 }, { 200000, 3000 } } }
  for ago = 0, 6 do ns.History.record(market.history, 1, ns.App.day() - ago, 200000, 3010) end
  market.sales[1] = { { t = m.now, count = 400, gross = 0 } }
  market.lastScan = m.now
  m.money = money
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  open(ns, m)
  eq(auction().w, 760)
end

local LOSS = "If nothing sells, you lose up to"

test("a plan taking over 25% of your gold says what can be lost, also while it waits for Confirm", function()
  local ns, m = boot()
  bigDeal(ns, m, 250000)
  has(auction(), LOSS .. " 10g (40% of your gold).")
  layout(auction(), "big purchase")
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  m.wait()
  assert(button(auction(), "Confirm 10s$") or button(auction(), "Confirm "), "quote shown")
  has(auction(), LOSS)
  layout(auction(), "big purchase quoted")
  eq(m.count("StartCommoditiesPurchase"), 1)
end)

test("a smaller purchase and a proven vendor sale warn of nothing", function()
  local ns, m = boot()
  bigDeal(ns, m, 400000)
  has(auction(), "Buy 10 for")
  eq(allText(auction()):find(LOSS, 1, true), nil)
  ns, m = boot()
  vendorDeal(ns, m, 1000)
  has(auction(), "Buy 10 for")
  eq(allText(auction()):find(LOSS, 1, true), nil)
end)

test("half your gold in unsold goods is said on the panel and in What to buy", function()
  local ns, m = boot()
  ns.App.char().holdings[ns.App.marketKey()] = { [50] = { qty = 10, unit = 100000 } }
  m.bags[50] = 10
  bigDeal(ns, m, 250000)
  local said = "Half your gold is in unsold goods. Sell some before buying more."
  has(panel(), said)
  has(auction(), said)
  layout(panel(), "half panel")
  layout(auction(), "half auction")
end)

test("a quote within 5% restates the loss at its total, and a dearer one is refused", function()
  local ns, m = boot()
  bigDeal(ns, m, 250000, { { 8000, 5 }, { 10000, 5 }, { 200000, 3000 } })
  has(auction(), LOSS .. " 9g (36% of your gold).")
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 9400, 94000)
  m.wait()
  has(auction(), LOSS .. " 9g 40s (38% of your gold).")
  click(auction(), "Cancel")
  m.wait()
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 9500, 95000)
  m.wait()
  has(auction(), "Refused. The price is now 9g 50s, more than 5% above the plan. Nothing was bought. Scan again")
  eq(button(auction(), "Confirm "), nil)
end)

-- Goods in every state, with a sale and a returned auction behind them.
local function trade(ns, m)
  fill(ns, m)
  C_AuctionHouse.CalculateCommodityDeposit = function(id, _, qty) return (id == 5 and 60 or 700000) * qty end
  local function mail(entry)
    m.inbox = { entry }
    m.fire("MAIL_INBOX_UPDATE")
    m.advance(60)
  end
  local function bag(id, n)
    m.bags[id] = n
    m.fire("BAG_UPDATE_DELAYED")
    m.wait(4)
  end
  local function buy(id, qty, total, gain, unit)
    ns.Events.fire("BUY_DONE", id, qty, total)
    ns.Events.fire("PLAN_STARTED", { kind = "flip", itemID = id, qty = qty, gain = gain, confidence = "some",
      sum = { { copper = unit * qty } } }, id)
    bag(id, (m.bags[id] or 0) + qty)
  end
  m.bags[4306] = 0
  buy(1, 12, 300000000, 90000000, 40000000)
  C_AuctionHouse.PostCommodity({ itemID = 1 }, 2, 8, 45000000)
  m.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
  bag(1, 4)
  buy(3, 10, 200000000, 60000000, 30000000)
  mail({ name = "Cheap Thing", bid = 90000000, count = 5, daysLeft = 29.9 })
  bag(3, 5)
  for _, how in ipairs({ "expired", "canceled" }) do
    mail({ subject = "Auction " .. how .. ": x", daysLeft = 29.9, items = { { 3, 5 } } })
    bag(3, 5)
  end
  bag(5, 20)
  -- Usually cheaper than what a vendor has paid.
  ns.DB.market(ns.App.db, ns.App.marketKey()).history[7] = nil
  bag(7, 20)
end

test("Sell gives one verdict a row and the details of the selected one", function()
  local ns, m = boot()
  trade(ns, m)
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  open(ns, m)
  click(auction(), "Sell")
  m.wait()
  has(auction(), "What you hold")
  has(auction(), "Gold tied up in goods")
  local seen = {}
  for _, row in ipairs(rows(auction())) do
    row.scripts.OnClick(row)
    m.wait()
    layout(auction(), "Sell " .. row.item.itemID)
    has(auction(), plain(ns.Theme.coins(row.item.headline)))
    seen[row.item.verdict] = true
    if row.item.itemID == 5 then has(auction(), "No cost recorded, so the profit is not known.") end
  end
  eq({ seen.list, seen.lower, seen.vendor, seen.wait }, { true, true, true, true })
  m.fire("AUCTION_HOUSE_CLOSED")
  eq(auction().shown, false)
end)

test("Profit shows the plan against what happened, what was learned and what is tied up", function()
  local ns, m = boot()
  trade(ns, m)
  _G.AuctionHouseFrame = region("Frame")
  AuctionHouseFrame.w, AuctionHouseFrame.h, AuctionHouseFrame.right = 800, 538, 600
  open(ns, m)
  click(auction(), "Profit")
  m.wait()
  layout(auction(), "Profit")
  for _, text in ipairs({ "Counting since ", "Coinwise expected", "You really made", "Difference", "5 sold, 10 came back in two tries",
    "What Coinwise learned", "Cheap Thing: 5 came back unsold", "is still tied up in unsold goods." }) do
    has(auction(), text)
  end
  eq(allText(auction()):lower():find("per hour", 1, true), nil, "trading is not timed")
  ns.Events.fire("AUCTION_RETURNED", 1, 2, "expired")
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "None sold yet, 2 came back")
  has(auction(), "Not sold")
  layout(auction(), "Profit with an unsold item")
  m.advance(10 * 86400)
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "Nothing sold yet.")
  click(auction(), "30 days")
  m.wait()
  has(auction(), "5 sold")
end)

test("empty Sell and Profit tabs say what to do", function()
  local ns, m = boot()
  open(ns, m)
  click(auction(), "Sell")
  m.wait()
  has(auction(), "Scan at the auction house first.")
  ns.DB.market(ns.App.db, ns.App.marketKey()).lastScan = m.now
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "Goods show up here once you carry or list something")
  click(auction(), "Profit")
  m.wait()
  has(auction(), "Buy from What to buy, sell the goods, then open your mail.")
end)

test("a purchase and a craft started in the windows are logged as plans", function()
  local ns, m = boot()
  fill(ns, m)
  open(ns, m)
  local _, total = quote(ns, m, 1)
  click(auction(), "Confirm ")
  eq(#ns.App.char().profit.plans, 0, "not before it is bought")
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  assert(total > 0)
  eq(#ns.App.char().profit.plans, 1)
end)

test("a craft started on the panel is logged as a plan, also when its materials cost nothing now", function()
  local ns, m = boot()
  sharedStock(ns, m, 10)
  ns.Professions.craft = function() return true end
  open(ns, m)
  click(panel(), "Craft")
  local plans = ns.App.char().profit.plans
  eq({ #plans, plans[1].parts.craft }, { 1, true })
end)

-- A flip-free vendor deal whose price has not been checked on its own.
local function unchecked(ns, m)
  local market = vendorDeal(ns, m, 1000)
  market.latest[1].checked = nil
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  return market
end

-- The answer to the search the check sends, at `unit` copper each.
local function answer(m, unit)
  m.update(1.1)
  eq(m.calls[#m.calls], { "SendSearchQuery", 1 })
  m.search = { { unitPrice = unit, quantity = 50, numOwnerItems = 0 } }
  m.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  m.wait()
end

test("buying takes one click to check, then the usual two", function()
  local ns, m = boot()
  unchecked(ns, m)
  eq(button(auction(), "Buy %d+ for"), nil)
  click(auction(), "Check prices")
  m.wait()
  has(auction(), "Checking 1 of 1")
  eq(m.count("StartCommoditiesPurchase"), 0)
  answer(m, 100)
  eq(m.count("StartCommoditiesPurchase"), 0)
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  click(auction(), "Confirm ")
  eq(m.calls[#m.calls], { "ConfirmCommoditiesPurchase", 1, 10 })
end)

test("prices older than 10 minutes are checked again, also when the button still says Buy", function()
  local ns, m = boot()
  local market = vendorDeal(ns, m, 1000)
  market.latest[1].checked = m.now - 600
  click(auction(), "Buy 10 for")
  eq(m.count("StartCommoditiesPurchase"), 1)
  m.wait()
  click(auction(), "Cancel")
  m.wait()
  m.advance(1)
  click(auction(), "Buy 10 for")
  eq(m.count("StartCommoditiesPurchase"), 1)
  m.wait()
  has(auction(), "Checking 1 of 1")
end)

test("a plan that no longer pays at the checked price says why", function()
  local ns, m = boot()
  unchecked(ns, m)
  click(auction(), "Check prices")
  answer(m, 500)
  has(auction(), "Thing: At the new prices this no longer pays within your limits. Nothing was bought.")
  eq(button(auction(), "Buy %d+ for"), nil)
  eq(m.count("StartCommoditiesPurchase"), 0)
end)

test("a check that fails or is cancelled allows no purchase", function()
  local ns, m = boot()
  unchecked(ns, m)
  click(auction(), "Check prices")
  m.update(1.1)
  m.update(16)
  m.wait()
  has(auction(), "did not send all the prices")
  click(auction(), "Check prices")
  m.wait()
  click(auction(), "Cancel")
  m.wait()
  has(auction(), "Cancelled. Nothing was bought.")
  assert(button(auction(), "Check prices"))
  eq(m.count("StartCommoditiesPurchase"), 0)
end)

test("closing the auction house during a check starts again from Check prices", function()
  local ns, m = boot()
  unchecked(ns, m)
  click(auction(), "Check prices")
  m.fire("AUCTION_HOUSE_CLOSED")
  m.openAH()
  assert(button(auction(), "Check prices"))
  eq(m.count("StartCommoditiesPurchase"), 0)
end)

test("the tracker splits coins from loot on one line and counts what has no price", function()
  local ns, m = boot()
  fill(ns, m)
  ns.Panel.toggle()
  click(panel(), "Farming")
  m.wait()
  tells(panel(), "loot about")
  click(panel(), "Start")
  local bar = named("CoinwiseTracker")
  ns.LootTracker.session:money(40000)
  ns.LootTracker.session:loot(4040, 2)
  m.wait(60)
  has(bar, "Coins 4g, loot about 0c")
  has(bar, "1 item without a price")
  eq(bar.h, 80)
  layout(bar, "split")
end)

test("an old full scan is no warning for a plan whose prices were just checked", function()
  local ns, m = boot()
  local market = unchecked(ns, m)
  market.lastScan = m.now - 7200
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "These prices are old. Scan again before you buy.")
  click(auction(), "Check prices")
  answer(m, 100)
  assert(button(auction(), "Buy 10 for"))
  eq(allText(auction()):find("These prices are old", 1, true), nil)
end)

test("Sell says an old price may be out of date before it says to list, until the item is looked up", function()
  local ns, m = boot()
  trade(ns, m)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.lastScan = m.now - 7200
  for _, latest in pairs(market.latest) do latest.t = m.now - 7200 end
  open(ns, m)
  click(auction(), "Sell")
  m.wait()
  local listing = 0
  for _, row in ipairs(rows(auction())) do
    row.scripts.OnClick(row)
    m.wait()
    layout(auction(), "old " .. row.item.itemID)
    if row.item.verdict == "list" or row.item.verdict == "lower" then
      listing = listing + 1
      local text = allText(auction())
      for _, wanted in ipairs({ "Scan before you list", "This price may be out of date.", "Price when last scanned" }) do
        has(auction(), wanted)
      end
      for _, advice in ipairs({ row.item.headline, row.item.reason, row.item.how }) do
        eq(text:find(plain(ns.Theme.coins(advice)), 1, true), nil, "no advice at an old price")
      end
      eq(text:find("You get back", 1, true), nil)
      assert(text:find("Old price", 1, true))
      eq(row.verdict.text, "Scan first")
      market.latest[row.item.itemID].t = time()
      ns.Events.fire("LIVE_PRICE", row.item.itemID)
      m.wait()
      text = allText(auction())
      eq({ text:find("Scan before you list", 1, true), text:find("Price when last scanned", 1, true) }, {})
      has(auction(), plain(ns.Theme.coins(row.item.headline)))
      has(auction(), "Show in auction house")
      eq(row.verdict.text, row.item.verdict == "list" and "List it" or "Lower price")
    end
  end
  assert(listing >= 2, "both kinds of listing were shown")
end)

test("the main button in Sell scans when the price is old", function()
  local ns, m = boot()
  trade(ns, m)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.lastScan = m.now - 7200
  for _, latest in pairs(market.latest) do latest.t = m.now - 7200 end
  open(ns, m)
  click(auction(), "Sell")
  m.wait()
  for _, row in ipairs(rows(auction())) do
    if row.item.verdict == "list" then row.scripts.OnClick(row) end
  end
  m.wait()
  -- Selecting a row asks for its price, and the auction house answers one question a second.
  click(auction(), "Scan now")
  m.wait()
  has(auction(), "The auction house is busy.")
  m.wait(2)
  click(auction(), "Scan now")
  m.wait()
  eq(ns.Theme.scan.running, true)
  has(auction(), "Scanning...")
  eq(button(auction(), "Scanning...").enabled, false)
  layout(auction(), "Sell while scanning")
  m.fire("AUCTION_HOUSE_CLOSED")
  ns.Theme.scan.running = false
end)

test("Sell asks for one sale when the proof of a vendor price has run out", function()
  local ns, m = boot()
  trade(ns, m)
  ns.App.db.vendorSold[7].t = m.now - 9 * 86400
  open(ns, m)
  click(auction(), "Sell")
  m.wait()
  for _, row in ipairs(rows(auction())) do
    if row.item.itemID == 7 then row.scripts.OnClick(row) end
  end
  m.wait()
  has(auction(), "Sell 1 to a vendor first")
  has(auction(), "You last sold this to a vendor 9 days ago. Sell one again first.")
  layout(auction(), "expired proof")
end)

local function keepWindow()
  return named("CoinwiseKeep")
end

local function boxes()
  local found = {}
  for _, r in ipairs(regions) do
    if r.kind == "EditBox" and visible(r) then found[#found + 1] = r end
  end
  return found
end

local function typeIn(m, box, text)
  box:SetFocus()
  box.text = text
  box.scripts.OnTextChanged(box, true)
  m.wait()
end

local function openKeep(m)
  click(panel(), "Keep back")
  m.wait()
  return keepWindow()
end

test("the panel opens Keep back, gold applies at once and invalid input changes nothing", function()
  local ns, m = boot()
  m.money = 2600000
  ns.Panel.toggle()
  m.wait()
  local window = openKeep(m)
  assert(window.shown, "open")
  eq(UISpecialFrames[#UISpecialFrames], "CoinwiseKeep")
  has(window, "Coinwise never spends or uses these.")
  has(window, "Drag an item here to add it")
  local gold = boxes()[1]
  typeIn(m, gold, "100")
  eq(ns.App.char().keep.gold, 1000000)
  gold:ClearFocus()
  m.wait()
  has(window, "You carry 260g, so plans can use up to 160g.")
  typeIn(m, gold, "1x")
  eq(ns.App.char().keep.gold, 1000000)
  gold:ClearFocus()
  m.wait()
  eq(gold.text, "100")
  typeIn(m, gold, "")
  gold:ClearFocus()
  m.wait()
  eq({ ns.App.char().keep.gold, gold.text }, { 1000000, "100" })
  typeIn(m, gold, "300")
  gold:ClearFocus()
  m.wait()
  has(window, "You carry 260g and keep 300g, so there is nothing to spend.")
  has(panel(), "You carry 260g and keep 300g, so there is nothing to spend.")
  layout(window, "keep")
  layout(panel(), "panel with nothing to spend")
  click(window, "Done")
  eq(window.shown, false)
  openKeep(m)
  boxes()[1].scripts.OnEscapePressed(boxes()[1])
  eq(window.shown, false)
end)

test("items are added from the cursor, edited and removed", function()
  local ns, m = boot()
  ns.App.db.items[10] = { name = LONG, stack = 20 }
  ns.Panel.toggle()
  m.wait()
  local window = openKeep(m)
  local drop = assert(button(window, "Drag an item here"))
  drop.scripts.OnClick(drop)
  eq(#boxes(), 1)
  m.cursor = 10
  drop.scripts.OnReceiveDrag(drop)
  m.wait()
  eq({ ns.App.char().keep.items[10], m.cursor }, { "all" })
  eq(boxes()[2].text, "All")
  typeIn(m, boxes()[2], "20")
  eq(ns.App.char().keep.items[10], "all")
  boxes()[2]:ClearFocus()
  eq(ns.App.char().keep.items[10], 20)
  typeIn(m, boxes()[2], "")
  eq(ns.App.char().keep.items[10], 20)
  boxes()[2]:ClearFocus()
  m.wait()
  eq(boxes()[2].text, "20")
  for id = 11, 19 do
    m.cursor = id
    drop.scripts.OnClick(drop)
    m.wait()
  end
  has(window, "Scroll to see them.")
  layout(window, "keep with many items")
  click(window, "Done")
  openKeep(m)
  local before = #boxes()
  for id = 11, 19 do ns.App.char().keep.items[id] = nil end
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  eq({ before > 2, #boxes() }, { true, 2 })
  click(window, "X")
  openKeep(m)
  local remove = {}
  for _, r in ipairs(regions) do
    if r.kind == "Button" and r.removes and visible(r) then remove[#remove + 1] = r end
  end
  remove[1].scripts.OnClick(remove[1])
  m.wait()
  eq({ ns.App.char().keep.items[10], #boxes() }, { nil, 1 })
end)

test("changing what is kept cancels a quote, and a gold change still keeps one with gold kept", function()
  local ns, m = boot()
  ns.App.char().keep = { gold = 500, items = {} }
  vendorDeal(ns, m, 1500)
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  setMoney(ns, m, 1600)
  assert(button(auction(), "Confirm 10s$"), "quote kept")
  ns.KeepView.toggle()
  m.wait()
  typeIn(m, boxes()[1], "0")
  eq(m.count("CancelCommoditiesPurchase"), 0)
  boxes()[1]:ClearFocus()
  m.wait()
  eq(m.count("CancelCommoditiesPurchase"), 1)
  has(auction(), "What you keep changed, so the purchase was cancelled.")
end)

test("the Buy tab says when keeping leaves nothing to spend", function()
  local ns, m = boot()
  ns.App.char().keep = { gold = 2000, items = {} }
  vendorDeal(ns, m, 1000)
  has(auction(), "You carry 10s and keep 20s, so there is nothing to spend.")
  layout(auction(), "nothing to spend")
end)

test("Ready now lists three ready cooldowns, says how many more, and to log in", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local function put(id, name, each)
    ns.App.db.items[id] = { name = name, stack = 20, bind = 0, commodity = true }
    market.latest[id] = { t = m.now, qty = 100, tiers = { { each, 100 } } }
  end
  put(1, "Felcloth", 100)
  put(14342, "Mooncloth", 100000)
  market.lastScan = m.now
  local function cloth()
    return { [18560] = { id = 18560, itemID = 14342, min = 1, reagents = { { 1, 2 } }, cooldown = true,
      profession = "Tailoring" } }
  end
  for i = 1, 5 do
    ns.App.db.chars["Realm-Altname" .. i] = { realm = "Realm", faction = "Horde", professions = {}, cooldowns = {},
      recipes = cloth() }
  end
  m.bags[15846] = 1
  m.fire("BAG_UPDATE_DELAYED")
  ns.Panel.toggle()
  m.wait()
  for _, text in ipairs({ "Altname1: Mooncloth", "Ready now. Log in to Altname1.", "5 more", "Keep back" }) do
    has(panel(), text)
  end
  assert(not allText(panel()):find("Altname2", 1, true), "one row")
  layout(panel(), "ready now")
  click(panel(), "5 more")
  m.wait()
  for _, text in ipairs({ "Altname5: Mooncloth", "Use your Salt Shaker.", "Show less" }) do
    has(panel(), text)
  end
  layout(panel(), "ready now opened")
  click(panel(), "Show less")
  m.wait()
  assert(not allText(panel()):find("Altname2", 1, true), "closed again")
  market.latest[1] = nil
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "No price yet")
  layout(panel(), "ready now without prices")
  click(panel(), "Farming")
  m.wait()
  assert(not allText(panel()):find("Ready now", 1, true), "town only")
end)

local function enter(m, name, id)
  m.place, m.instance = { name = name, kind = id and "party" or "none", id = id or 0 }, id ~= nil
  m.fire("PLAYER_ENTERING_WORLD", false, false)
  m.wait()
end

local function bar()
  return named("CoinwiseDungeonBar")
end

local function dungeons()
  return named("CoinwiseDungeons")
end

local function lootLine(m, id, name)
  m.fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:" .. id .. "::::|h[" .. name .. "]|h|r.")
end

local function dungeonRun(ns, m, name, id, coin, how)
  enter(m, name, id)
  m.advance(4800)
  m.money = m.money + coin
  m.fire("PLAYER_MONEY")
  for item = 900, 903 do lootLine(m, item, "Gear " .. item) end
  ns.DungeonRuns[how or "complete"]()
  enter(m, "Azeroth")
end

local function gear(m)
  for i = 0, 3 do
    -- The epic has neither a vendor nor an auction price.
    m.itemInfo[900 + i] = { name = "Gear " .. 900 + i, stack = 1, vendor = i < 3 and 1234567 or 0, bind = 2 }
    m.quality[900 + i] = 1 + i
  end
end

test("the dungeon bar comes by itself, with buttons for each state", function()
  local ns, m = boot()
  gear(m)
  eq(bar(), nil)
  enter(m, "The Temple of Atal'Hakkar", 109)
  has(bar(), "The Temple of Atal'Hakkar, run 1")
  m.money = m.money + 98765432
  m.fire("PLAYER_MONEY")
  lootLine(m, 900, "Gear 900")
  lootLine(m, 903, "Gear 903")
  m.advance(5000)
  m.wait(1)
  has(bar(), "About 9999g")
  has(bar(), "1 item without a price")
  layout(bar(), "bar")
  click(bar(), "Complete")
  m.wait()
  has(bar(), "Done, 1 h 23 min")
  layout(bar(), "bar done")
  eq({ button(bar(), "Complete"), button(bar(), "Left early") }, {})
  click(bar(), "Not finished yet")
  m.wait()
  click(bar(), "Left early")
  m.wait()
  has(bar(), "Left, 1 h 23 min")
  m.advance(601)
  m.wait(1)
  has(bar(), "No run going")
  layout(bar(), "bar start")
  click(bar(), "Start")
  m.wait()
  has(bar(), "run 2")
  enter(m, "Azeroth")
  eq(bar():IsShown(), true, "a corpse run")
  layout(bar(), "bar outside")
  m.wait(601)
  eq(bar():IsShown(), false)
  enter(m, "Stratholme", 329)
  m.advance(300)
  assert(not button(bar(), "X"), "no X inside")
  enter(m, "Azeroth")
  click(bar(), "X")
  m.wait()
  eq({ bar():IsShown(), ns.DungeonRuns.current() }, { false })
end)

test("both trackers can be up without covering each other", function()
  local ns, m = boot()
  ns.LootTracker.start({ key = "mob:x", kind = "mob", name = "X", zone = "Durotar", drops = {} })
  m.wait()
  enter(m, "Stratholme", 329)
  eq({ named("CoinwiseTracker"):IsShown(), bar():IsShown() }, { true, true })
  has(named("CoinwiseTracker"), "In a dungeon")
  layout(named("CoinwiseTracker"), "farm bar in a dungeon")
  local top, below = named("CoinwiseTracker").points[1][5], bar().points[1][5]
  assert(top - 80 > below, "overlap")
end)

test("a bar dragged onto the other one is moved clear of it", function()
  for _, y in ipairs({ -210, -400, -680 }) do
    local ns, m = boot()
    ns.App.db.settings.positions = { tracker = { "TOP", "TOP", 30, y }, dungeonbar = { "TOP", "TOP", 0, y - 20 } }
    enter(m, "Stratholme", 329)
    eq(bar().points[1][5], y - 20, "alone it stays where it was put")
    ns.LootTracker.start({ key = "mob:x", kind = "mob", name = "X", zone = "Durotar", drops = {} })
    m.wait()
    local farm = named("CoinwiseTracker")
    eq({ farm:IsShown(), bar():IsShown(), overlap(farm, bar(), UIParent) }, { true, true, false })
    local _, bottom, _, height = bar():GetRect()
    assert(bottom >= 0 and bottom + height <= UIParent.h, "off the screen at " .. y)
    bar():ClearAllPoints()
    bar():SetPoint("TOP", UIParent, "TOP", 0, y)
    m.mouseDown = true
    m.wait(1)
    eq(overlap(farm, bar(), UIParent), true, "not while it is dragged")
    m.mouseDown = false
    m.wait(1)
    eq(overlap(farm, bar(), UIParent), false)
  end
end)

test("the Dungeon runs window opens from Farming, also when empty", function()
  local ns, m = boot()
  ns.Panel.toggle()
  m.wait()
  assert(not button(panel(), "Dungeons"), "farming only")
  click(panel(), "Farming")
  m.wait()
  click(panel(), "Dungeons")
  m.wait()
  has(dungeons(), "Enter a dungeon and Coinwise starts by itself.")
  eq(button(dungeons(), "Start").enabled, false)
  layout(dungeons(), "no runs")
  enter(m, "Stratholme", 329)
  has(dungeons(), "Your first run is being timed.")
end)

test("the Dungeon runs window: figures, wings, change, remove and undo", function()
  local ns, m = boot()
  gear(m)
  ns.App.db.dungeonBosses[189] = { [1] = "High Inquisitor Whitemane", [2] = "Herod" }
  for i = 1, 5 do
    m.group = i % 2 * 5
    enter(m, "Scarlet Monastery", 189)
    m.advance(4700)
    m.money = m.money + 123456789
    m.fire("PLAYER_MONEY")
    for item = 900, 903 do lootLine(m, item, "Gear " .. item) end
    m.fire("ENCOUNTER_END", 1, "High Inquisitor Whitemane", 1, 5, 1)
    enter(m, "Azeroth")
  end
  dungeonRun(ns, m, "Blackrock Depths", 230, 50000)
  dungeonRun(ns, m, "Blackrock Spire", 229, 50000, "early")
  m.repairCost = 999999
  m.fire("MERCHANT_SHOW")
  m.repairCost, m.money = 0, m.money - 999999
  m.fire("PLAYER_MONEY")
  m.fire("MERCHANT_CLOSED")
  ns.DungeonView.toggle()
  m.wait()
  for _, text in ipairs({ "Scarlet Monastery, High Inquisitor Whitemane", "5 finished runs in 30 days", "12345g",
    "Too few runs", "None finished", "No price", "Repairs, about", "Without epics", "Items without a price: 1.0 a run.",
    "Unsold loot is an estimate.", "BoE items: 3.0 a run, 246g", "5 players, epic BoE",
    "solo" }) do
    has(dungeons(), text)
  end
  layout(dungeons(), "runs")
  assert(not allText(dungeons()):find("Already sold", 1, true), "nothing sold yet")
  m.fire("MERCHANT_SHOW")
  m.buyback = { { id = 901, qty = 1, price = 1234567 } }
  m.fire("MERCHANT_UPDATE")
  m.fire("MERCHANT_CLOSED")
  m.wait()
  has(dungeons(), "Already sold: 24g")
  layout(dungeons(), "sold")
  m.group = 0
  dungeonRun(ns, m, "Scarlet Monastery", 189, 50000, "early")
  m.wait()
  has(dungeons(), "1 unfinished run is not included.")
  layout(dungeons(), "wing with a run left out")
  assert(dungeons().h <= 700, "too high: " .. dungeons().h)
  local function firstRow()
    for _, r in ipairs(regions) do if r.entry and visible(r) then return r end end
  end
  firstRow().change.scripts.OnClick()
  m.wait()
  has(dungeons(), "4 finished runs in 30 days")
  has(dungeons(), "Scarlet Monastery\n")
  layout(dungeons(), "changed")
  local gone = firstRow()
  gone.remove.scripts.OnClick()
  m.wait()
  has(dungeons(), "Run removed")
  layout(dungeons(), "removed")
  click(dungeons(), "Undo")
  m.wait()
  assert(not allText(dungeons()):find("Run removed", 1, true), "undone")
  ns.DungeonView.toggle()
  for _, char in pairs(ns.App.db.chars) do
    char.dungeons.runs = { char.dungeons.runs[#char.dungeons.runs] }
  end
  ns.DungeonView.toggle()
  m.wait()
  layout(dungeons(), "only a run left early")
  firstRow().remove.scripts.OnClick()
  m.wait()
  layout(dungeons(), "last run removed")
  click(dungeons(), "Undo")
  m.wait()
  has(dungeons(), "Left early")
end)

local function tallest(m, label)
  m.wait()
  assert(panel().h <= 700, label .. " is " .. panel().h .. " high")
  layout(panel(), label)
end

-- Longest names, two cooldowns of this character, five others, a half full limit and a message.
local function crowded()
  local ns, m = boot()
  fill(ns, m)
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  local char = ns.App.char()
  char.professions = {}
  for id = 101, 102 do
    char.recipes[id] = { id = id, name = "R", itemID = id - 100 + (id == 101 and 0 or 1), min = 1, max = 1,
      reagents = { { 5, 1 } }, cooldown = true }
  end
  for i = 1, 5 do
    db.chars["Realm-Altnamewithaverylongname" .. i] = { realm = "Realm", faction = "Horde", professions = {},
      cooldowns = {}, recipes = { [18560] = { id = 18560, itemID = 1, min = 1, reagents = { { 5, 1 } }, cooldown = true } } }
  end
  market.lastScan = m.now - 86400
  m.money = 90000000000
  return ns, m
end

test("the panel fits the screen with the longest texts, in town, farming and paused", function()
  local ns, m = crowded()
  ns.Panel.toggle()
  tallest(m, "town")
  local more = assert(button(panel(), "%d+ more"), "cooldowns folded")
  more.scripts.OnClick(more)
  tallest(m, "town, cooldowns open")
  click(panel(), "Show less")
  m.wait()
  ns.App.char().keep = { gold = m.money, items = {} }
  ns.Events.fire("DATA_CHANGED")
  tallest(m, "town, all kept")
  ns.App.char().keep = nil
  ns.Events.fire("DATA_CHANGED")
  for key = 1, 3 do
    ns.App.db.farms[ns.FarmData[key].key] = { runs = 3, seconds = 3600, kills = 200, money = 30000000,
      loot = { [1] = 100 } }
  end
  ns.App.db.settings.minutes = 120
  click(panel(), "Farming")
  tallest(m, "farming")
  click(panel(), "In town")
  m.wait()
  click(panel(), "Pin this plan")
  m.wait()
  click(panel(), "Pause")
  tallest(m, "paused")
  click(panel(), "Farming")
  tallest(m, "paused farming")
  assert(button(panel(), "Dungeons") and button(panel(), "Start here"), "farming buttons")
  click(panel(), "Start here")
  enter(m, "Stratholme", 329)
  click(panel(), "Start here")
  tallest(m, "paused farming, in a dungeon with a message")
  ns.App.char().keep = { gold = m.money, items = {} }
  ns.Events.fire("DATA_CHANGED")
  tallest(m, "paused farming, all kept")
  ns.Pins.unpin()
  tallest(m, "farming, all kept")
  click(panel(), "In town")
  m.wait()
  eq(button(panel(), "Dungeons"), nil)
end)

local function tailor(ns, m, reagents)
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  local today = ns.App.day()
  local function put(id, each, name)
    db.items[id] = { name = name, stack = 20, bind = 0, commodity = true }
    market.latest[id] = { t = m.now, checked = m.now, qty = 500, tiers = { { each, 500 } } }
    for ago = 0, 5 do ns.History.record(market.history, id, today - ago, each, 500) end
  end
  put(3, 400000, LONG)
  market.sales[3] = { { t = m.now - 60, count = 40, gross = 0 } }
  local recipe = { id = 100, name = "R", profession = "Alchemy", itemID = 3, min = 1, max = 1, reagents = {} }
  for i = 1, reagents do
    put(3 + i, 100, LONG .. " part " .. i)
    recipe.reagents[i] = { 3 + i, 2 }
  end
  ns.App.char().professions = { Alchemy = 300 }
  ns.App.char().recipes[100] = recipe
  market.lastScan = m.now
  m.money = 90000000000
end

local function step(label)
  for _, r in ipairs(regions) do
    if r.kind == "FontString" and plain(r.text):find(label, 1, true) and visible(r) and within(r, panel()) then
      return r.parent
    end
  end
  error("no step " .. label .. " in:\n" .. allText(panel()), 2)
end

test("a pinned plan replaces the panel, step by step, until Done opens Profit", function()
  local ns, m = boot()
  tailor(ns, m, 2)
  ns.Panel.toggle()
  m.wait()
  click(panel(), "Pin this plan")
  m.wait()
  local crafts = ns.App.char().pin.qty
  for _, text in ipairs({ "Your plan", "Craft " .. crafts .. " x " .. LONG, "Buy " .. 2 * crafts .. " x",
    "Collect it from the mail", "Sell them", "Prices are checked again before you buy anything.", "Unpin",
    "Pause" }) do
    has(panel(), text)
  end
  eq(button(panel(), "Scan"), nil)
  eq(button(panel(), "In town"), nil)
  tallest(m, "pinned, buy, closed")
  assert(button(panel(), "Go to the auction house"))
  m.openAH()
  tallest(m, "pinned, buy, open")
  click(panel(), "Show what to buy")
  m.wait()
  has(auction(), "Your pinned plan")
  eq(button(auction(), "Pin this plan"), nil)
  layout(auction(), "pinned buy")
  -- Nothing is bought by pinning or by following the step.
  eq(m.count("StartCommoditiesPurchase"), 0)
  click(auction(), "Buy %d+ for")
  eq(m.count("StartCommoditiesPurchase"), 1)
  local call = m.calls[#m.calls]
  m.fire("COMMODITY_PRICE_UPDATED", 100, 100 * call[3])
  m.wait()
  click(auction(), "Confirm ")
  m.fire("COMMODITY_PURCHASE_SUCCEEDED")
  m.wait()
  ns.Events.fire("BUY_DONE", 5, 2 * crafts, 200 * crafts)
  tallest(m, "pinned, mail")
  click(panel(), "Go to a mailbox")
  m.wait()
  has(panel(), "Open any mailbox and take it.")
  tallest(m, "pinned, mail message")
  m.bags[4], m.bags[5] = 2 * crafts, 2 * crafts
  m.fire("BAG_UPDATE_DELAYED")
  tallest(m, "pinned, craft")
  click(panel(), "Craft")
  m.wait()
  has(panel(), "Open Alchemy first")
  for _ = 1, crafts do m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 100) end
  m.bags[4], m.bags[5], m.bags[3] = 0, 0, crafts
  m.fire("BAG_UPDATE_DELAYED")
  tallest(m, "pinned, sell")
  -- The same price as the Sell tab: others' auctions, not your own characters', and none from an old one.
  local latest = ns.DB.market(ns.App.db, ns.App.marketKey()).latest[3]
  local seen, low = latest.t, ns.Seller.lowest(ns.App.pricing(), 3)
  latest.rival = low + 10000
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "now at " .. ns.Format.money(low + 10000) .. " each")
  has(panel(), "for 48 hours")
  local listed
  for _, item in ipairs(ns.App.goods()) do
    if item.itemID == 3 then listed = item end
  end
  eq(listed, nil)
  latest.t = m.now - 7200
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "Scan before you list")
  has(panel(), "This price may be out of date.")
  eq(allText(panel()):find(" now at ", 1, true), nil)
  latest.t, latest.rival = seen, nil
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  click(panel(), "Show in auction house")
  m.wait()
  local box
  for _, r in ipairs(regions) do
    if r.kind == "Button" and r.parent == step("Show in auction house").parent and r.w == 24 then box = r end
  end
  box.scripts.OnClick(box)
  tallest(m, "pinned, done")
  has(panel(), "Done. See how it went in Profit.")
  click(panel(), "Show Profit")
  m.wait()
  eq(ns.App.char().pin, nil)
  has(auction(), "Profit")
  has(panel(), "In town")
end)

test("a pinned sell step with nothing left to sell offers Unpin", function()
  local ns, m = boot()
  tailor(ns, m, 2)
  ns.Panel.toggle()
  m.wait()
  click(panel(), "Pin this plan")
  m.wait()
  local crafts = ns.App.char().pin.qty
  m.bags[4], m.bags[5] = 2 * crafts, 2 * crafts
  m.fire("BAG_UPDATE_DELAYED")
  for _ = 1, crafts do m.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 100) end
  m.bags[4], m.bags[5], m.bags[3] = 0, 0, crafts
  m.fire("BAG_UPDATE_DELAYED")
  ns.App.char().keep = { items = { [3] = crafts } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "The rest is kept back.")
  ns.App.char().keep = nil
  m.bags[3] = 0
  m.fire("BAG_UPDATE_DELAYED")
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "Nothing left to sell.")
  layout(panel(), "nothing left to sell")
  click(panel(), "Unpin")
  m.wait()
  eq(ns.App.char().pin, nil)
end)

test("many materials are one step, and a plan that stops paying offers Unpin", function()
  local ns, m = boot()
  tailor(ns, m, 4)
  ns.Panel.toggle()
  m.wait()
  click(panel(), "Pin this plan")
  tallest(m, "pinned, many materials")
  has(panel(), "Buy 4 materials")
  ns.DB.market(ns.App.db, ns.App.marketKey()).latest[4].tiers = { { 9000000, 500 } }
  ns.Events.fire("DATA_CHANGED")
  tallest(m, "pinned, no longer pays")
  has(panel(), "At current prices this no longer pays.")
  click(panel(), "Unpin")
  m.wait()
  eq(ns.App.char().pin, nil)
end)

test("Price timing does not say to sell what is kept", function()
  local ns, m = boot()
  fill(ns, m)
  m.bags[4] = 10
  open(ns, m)
  click(auction(), "Price timing")
  m.wait()
  local function pick()
    for _, row in ipairs(rows(auction())) do
      if row.item.key == 4 then row.scripts.OnClick(row) end
    end
    m.wait()
  end
  pick()
  has(auction(), "Sell yours")
  has(auction(), "sell near")
  ns.App.char().keep = { items = { [4] = "all" } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  pick()
  has(auction(), "Kept")
  has(auction(), "You keep yours back, so there is nothing to sell.")
  eq(allText(auction()):find("Sell yours", 1, true), nil)
  eq(allText(auction()):find("sell near", 1, true), nil)
  layout(auction(), "kept price timing")
  -- Free units beyond the kept ones may still be sold.
  ns.App.char().keep = { items = { [4] = 4 } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(auction(), "Sell yours")
end)

test("less kept waits for Enter, never a pause or an empty box, and blocks Confirm until then", function()
  local ns, m = boot()
  ns.App.char().keep = { gold = 500, items = {} }
  vendorDeal(ns, m, 1500)
  click(auction(), "Buy 10 for")
  m.fire("COMMODITY_PRICE_UPDATED", 100, 1000)
  m.wait()
  ns.KeepView.toggle()
  m.wait()
  local gold = boxes()[1]
  typeIn(m, gold, "")
  eq(ns.Keep.unapplied, false)
  typeIn(m, gold, "0")
  m.wait(10)
  eq({ ns.App.char().keep.gold, m.count("CancelCommoditiesPurchase") }, { 500, 0 })
  click(auction(), "Confirm ")
  m.wait()
  has(auction(), "Press Enter in Keep back first.")
  eq(m.count("ConfirmCommoditiesPurchase"), 0)
  gold.scripts.OnEnterPressed(gold)
  m.wait()
  eq({ ns.App.char().keep.gold, m.count("CancelCommoditiesPurchase"), ns.Keep.unapplied }, { 0, 1, false })
end)

test("typing a larger amount never passes through a smaller one, and Escape brings the old one back", function()
  local ns, m = boot()
  ns.App.char().keep = { gold = 5000000, items = { [10] = 50 } }
  ns.App.db.items[10] = { name = "Thing", stack = 20 }
  ns.Panel.toggle()
  m.wait()
  openKeep(m)
  local gold, lowest = boxes()[1], math.huge
  for _, text in ipairs({ "6", "60", "600" }) do
    typeIn(m, gold, text)
    lowest = math.min(lowest, ns.App.char().keep.gold)
  end
  eq({ lowest, ns.App.char().keep.gold }, { 5000000, 6000000 })
  gold.scripts.OnEscapePressed(gold)
  eq(ns.App.char().keep.gold, 5000000)
  openKeep(m)
  typeIn(m, boxes()[1], "7")
  boxes()[1].scripts.OnEscapePressed(boxes()[1])
  eq(ns.App.char().keep.gold, 5000000)
  -- Items follow the same rule, with All the most.
  openKeep(m)
  local item = boxes()[2]
  typeIn(m, item, "6")
  eq({ ns.App.char().keep.items[10], ns.Keep.unapplied }, { 50, true })
  typeIn(m, item, "60")
  eq({ ns.App.char().keep.items[10], ns.Keep.unapplied }, { 60, false })
  typeIn(m, item, "all")
  eq(ns.App.char().keep.items[10], "all")
  typeIn(m, item, "5")
  eq(ns.App.char().keep.items[10], "all")
  click(keepWindow(), "Done")
  eq(ns.App.char().keep.items[10], 5)
end)

test("a vendor price that is not confirmed stays on screen when the panel folds", function()
  local ns, m = crowded()
  local result = ns.App.plays()
  local top = result.ranked[1]
  top.confidence, top.sure = "listing", "Not proven. Try one before you buy more."
  ns.App.db.vendorSeen[top.itemID] = nil
  ns.App.plays = function() return result end
  ns.Panel.toggle()
  m.wait()
  has(panel(), "Why this plan?")
  has(panel(), "The vendor price is not confirmed.")
  layout(panel(), "folded with a warning")
end)

local function skinner()
  local ns, m = boot()
  m.level = 60
  local char = ns.App.char()
  char.professions = { Skinning = 300, Fishing = 300, Leatherworking = 300, Cooking = 300, ["First Aid"] = 300 }
  ns.App.db.settings.mode = "farm"
  return ns, m
end

test("an unmeasured farm shows what others report, until you have measured it", function()
  local ns, m = skinner()
  ns.Panel.toggle()
  m.wait()
  local first = ns.App.plays().worthTrying[1].farm
  eq(first.key, "skin:silithus:stonelash")
  local report = "Others report 27-50g an hour (Dec 2026). Yours may differ."
  tells(panel(), report)
  tells(panel(), "Also good for your First Aid, Leatherworking, Cooking.")
  layout(panel(), "reported farms")
  eq(#ns.App.plays().ranked, 0)
  ns.App.db.farms[first.key] = { runs = 1, seconds = 900, kills = 10, money = 100, loot = {} }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  assert(not told(panel()):find(report, 1, true), "gone once measured")
end)

-- The names of the "Worth trying" rows on screen.
local function tried(ns)
  local found, text = {}, allText(panel())
  for i, try in ipairs(ns.App.plays().worthTrying) do
    if text:find(try.farm.name, 1, true) then found[#found + 1] = i end
  end
  return found
end

test("Show 3 more goes through the farms worth trying and starts over, also after a new time or mode", function()
  local ns, m = skinner()
  local all = {}
  for i = 1, 7 do all[i] = ns.FarmData[i] end
  ns.FarmData = all
  m.level = 16
  for _, farm in ipairs(all) do farm.min, farm.max, farm.name, farm.faction = 11, 14, "Place " .. farm.key, nil end
  ns.Panel.toggle()
  m.wait()
  eq(tried(ns), { 1, 2, 3 })
  local function more()
    click(panel(), "Show 3 more")
    m.wait()
    return tried(ns)
  end
  layout(panel(), "more farms")
  eq(more(), { 4, 5, 6 })
  eq(more(), { 7 })
  eq(more(), { 1, 2, 3 })
  more()
  click(panel(), "30 min")
  m.wait()
  eq(tried(ns), { 1, 2, 3 })
  more()
  click(panel(), "In town")
  m.wait()
  click(panel(), "Farming")
  m.wait()
  eq(tried(ns), { 1, 2, 3 })
end)

test("a group farm says so, and a worked out figure says Estimated", function()
  local ns, m = skinner()
  local byKey, two = {}, {}
  for _, farm in ipairs(ns.FarmData) do byKey[farm.key] = farm end
  two[1], two[2] = byKey["skin:ungoro:devilsaurs"], byKey["fish:deadwind:salmon"]
  ns.FarmData = two
  ns.Panel.toggle()
  m.wait()
  tells(panel(), "Elite, bring a group.")
  tells(panel(), "Estimated 7-9g an hour (Dec 2026). Yours may differ.")
  assert(not button(panel(), "Show 3 more"), "nothing more to show")
  layout(panel(), "group farm")
end)

test("a measured dungeon is a farming row that opens the Dungeon runs window on it", function()
  local ns, m = skinner()
  gear(m)
  for _ = 1, 3 do dungeonRun(ns, m, "Stratholme", 329, 5000000) end
  ns.App.db.settings.minutes = 120
  ns.Panel.toggle()
  m.wait()
  has(panel(), "Your measured farms and dungeons")
  has(panel(), "Stratholme")
  tells(panel(), "3 finished runs of your own.")
  layout(panel(), "dungeon play")
  click(panel(), "Open")
  m.wait()
  assert(dungeons():IsShown(), "window opened")
  has(dungeons(), "Stratholme")
  click(panel(), "Open")
  assert(dungeons():IsShown(), "stays open")
end)

test("a ready Salt Shaker shows once, as a play without a Craft button", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local function put(id, name, each)
    ns.App.db.items[id] = { name = name, stack = 20, bind = 0, commodity = true }
    market.latest[id] = { t = m.now, checked = m.now, qty = 100, tiers = { { each, 100 } } }
  end
  put(8150, "Deeprock Salt", 1000)
  put(15409, "Refined Deeprock Salt", 100000)
  market.lastScan = m.now
  m.bags[15846] = 1
  m.fire("BAG_UPDATE_DELAYED")
  open(ns, m)
  for _, text in ipairs({ "Cooldown ready: Refined Deeprock Salt", "Use your Salt Shaker." }) do has(panel(), text) end
  local text = allText(panel())
  assert(not text:find("Ready now", 1, true) and not text:find(" more\n"), text)
  eq(button(panel(), "Craft"), nil)
  has(auction(), "Buy 1 for your Salt Shaker.")
  eq(button(auction(), "Pin this plan"), nil)
  layout(panel(), "salt shaker")
  layout(auction(), "salt shaker")
end)

test("plays name their profession, and unread windows are asked for beside them", function()
  local ns, m = boot()
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  local function put(id, name, each)
    ns.App.db.items[id] = { name = name, stack = 20, bind = 0, commodity = true }
    market.latest[id] = { t = m.now, checked = m.now, qty = 100, tiers = { { each, 100 } } }
  end
  put(1, "Herb", 100)
  put(2, "Potion", 100000)
  put(3, "Elixir", 50000)
  market.lastScan = m.now
  local recipes = ns.App.char().recipes
  for id = 2, 3 do
    recipes[id] = { id = id, profession = "Alchemy", itemID = id, min = 1, max = 1, reagents = { { 1, 1 } } }
  end
  open(ns, m)
  tells(panel(), "Open Cooking once so Coinwise can read your recipes.", m)
  tells(panel(), "In your Alchemy window", m)
  tells(panel(), ", spend 10s, Alchemy", m)
  has(auction(), " with Alchemy. ")
  layout(panel(), "profession")
  ns.App.char().recipes = {}
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "Nothing pays after costs right now. Open Alchemy and Cooking once")
end)

test("professions as the client names them: skin and fish farms, a recipe, the hint and a dungeon all fit", function()
  local ns, m = boot()
  fill(ns, m)
  gear(m)
  m.level = 60
  m.skills = { { "Alchimie", 300, 171 }, { "Kürschnerei", 300, 393 }, { "Angeln", 300, 356 }, { "Kochkunst", 300, 185 },
    { "Erste Hilfe", 300, 129 } }
  _G.GetProfessions = function() return 1, 2, nil, 3, 4, 5 end
  m.fire("SKILL_LINES_CHANGED")
  local char = ns.App.char()
  eq(char.skillLines["Kürschnerei"], 393)
  for _, recipe in pairs(char.recipes) do recipe.profession = "Alchimie" end
  for _ = 1, 3 do dungeonRun(ns, m, "Stratholme", 329, 5000000) end
  ns.App.db.settings.minutes = 120
  ns.Panel.toggle()
  m.wait()
  local town = ns.App.plays().ranked[1]
  assert(town and town.recipeID or ns.App.plays().first[1].recipeID, "a play from a recipe")
  tells(panel(), "Open Erste Hilfe and Kochkunst once", m)
  tallest(m, "town with recipes and the hint")
  click(panel(), "Farming")
  m.wait()
  local kinds = {}
  for _, try in ipairs(ns.App.plays().worthTrying) do kinds[try.farm.kind] = true end
  eq({ kinds.skin, kinds.fish }, { true, true })
  tells(panel(), "Frostsabers to Frostmaul Rock")
  tells(panel(), "3 finished runs of your own.")
  has(panel(), "Stratholme")
  has(panel(), "Show ")
  tallest(m, "farming with a dungeon")
end)

local function professions()
  return named("CoinwiseProfessions")
end

-- The filled world with the professions given, and the window open.
local function trades(skills, lines)
  local ns, m = boot()
  fill(ns, m)
  local char = ns.App.char()
  if skills then char.professions, char.skillLines = skills, lines or {} end
  ns.ProfessionsView.toggle()
  m.wait()
  return ns, m, char
end

-- Leaves the potion as the only play, so that it heads the panel.
local function onlyPotion(ns, char)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  for id = 3, 7 do market.latest[id] = nil end
  char.recipes[101] = nil
  ns.Events.fire("DATA_CHANGED")
end

local function pickTrade(m, name)
  for _, row in ipairs(rows(professions())) do
    if row.item.key == name then row.scripts.OnClick(row) end
  end
  m.wait()
end

test("the panel opens the professions window in both modes, away from the auction house, and Escape closes it", function()
  local ns, m = boot()
  fill(ns, m)
  ns.Panel.toggle()
  m.wait()
  for _, mode in ipairs({ "In town", "Farming" }) do
    click(panel(), mode)
    m.wait()
    layout(panel(), "button " .. mode)
    click(panel(), "Professions")
    m.wait()
    eq(professions():IsShown(), true)
    click(panel(), "Professions")
    eq(professions():IsShown(), false)
  end
  local escape = false
  for _, name in ipairs(UISpecialFrames) do escape = escape or name == "CoinwiseProfessions" end
  eq(escape, true)
end)

test("every profession is listed with its best play, and one not read says how to read it", function()
  local _, m = trades()
  local list = rows(professions())
  eq({ #list, list[1].item.key, list[2].item.key }, { 2, "Alchemy", "Cooking" })
  has(professions(), "Alchemy")
  has(professions(), "Best plays now")
  has(professions(), "Not read yet")
  has(professions(), "Profit is after the auction cut.")
  has(professions(), "Scanned 12 min ago")
  layout(professions(), "filled")
  pickTrade(m, "Cooking")
  has(professions(), "Open Cooking once so Coinwise can read your recipes.")
  layout(professions(), "unread")
end)

test("Show plan opens the panel for the top craft, and the auction view while the auction house is open", function()
  local ns, m, char = trades()
  onlyPotion(ns, char)
  m.wait()
  click(professions(), "Show plan")
  m.wait()
  eq({ panel():IsShown(), ns.App.db.settings.mode }, { true, "town" })
  has(panel(), "Craft")
  m.openAH()
  click(professions(), "Show plan")
  m.wait()
  has(auction(), "For " .. LONG)
  layout(professions(), "with the auction house open")
end)

test("a craft the panel has no page for is pinned, and the pin is then shown", function()
  local ns, m, char = trades()
  onlyPotion(ns, char)
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  db.items[8] = { name = "Small Potion", vendor = 1, stack = 20, bind = 0, commodity = true }
  market.latest[8] = { t = m.now, qty = 50, tiers = { { 2000000, 50 } } }
  char.recipes[102] = { id = 102, name = "Small", profession = "Alchemy", itemID = 8, min = 1, max = 1,
    reagents = { { 2, 1 } } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "Small Potion")
  click(professions(), "Pin")
  m.wait()
  eq(ns.Pins.get().itemID, 8)
  eq(panel():IsShown(), true)
  has(professions(), "Your pinned plan.")
  layout(professions(), "pinned")
end)

test("a gathering profession offers Map where the place is known, else Start", function()
  local ns, m = trades({ Skinning = 300 })
  has(professions(), "Skinning")
  has(professions(), "Not measured yet.")
  assert(button(professions(), "Map") or button(professions(), "Start"), "no farm button")
  layout(professions(), "skinning")
  ns.App.db.customFarms.a = { key = "a", kind = "skin", skill = 1, name = "Devilsaurs", zone = "Durotar", x = 10, y = 20,
    min = 40, max = 40, elite = true, group = true, drops = { 4306 }, reported = { low = 45, high = 50, when = "Dec 2026" } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "45-50g an hour")
  has(professions(), "Others report this (Dec 2026). Elite, bring a group.")
  click(professions(), "Map")
  m.wait()
  eq(m.count("SetUserWaypoint"), 1)
  has(professions(), "Pin set on your map.")
  layout(professions(), "reported farm")
  ns.App.db.farms.a = { runs = 3, seconds = 3600, kills = 9, money = 380000, loot = {} }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "an hour, yours")
  has(professions(), "Your own result, 3 runs.")
  layout(professions(), "measured farm")
end)

test("a craft that nearly pays is named with the price its material has to reach", function()
  local ns, m, char = trades()
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  db.items[8] = { name = "Wicked Leather Gauntlets of the Very Long Name", vendor = 1, stack = 20, bind = 0,
    commodity = true }
  market.latest[8] = { t = m.now, qty = 50, tiers = { { 1450000, 50 } } }
  char.recipes[102] = { id = 102, name = "Near", profession = "Alchemy", itemID = 8, min = 1, max = 1,
    reagents = { { 2, 1 } } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "Nearly pays")
  has(professions(), "Pays if you can buy " .. LONG .. " reagent at ")
  layout(professions(), "nearly")
end)

test("nothing paying, no scan and an old scan each say what to do, with the scan button", function()
  local ns, m = trades({ Alchemy = 100 })
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.lastScan = m.now - 3 * 86400 - 60
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "3 days old, scan again")
  has(professions(), "These prices are old.")
  layout(professions(), "old scan")
  market.latest = {}
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "Nothing pays today")
  has(professions(), "Scan again later.")
  has(professions(), "Open the auction house to scan.")
  assert(button(professions(), "Scan"), "no scan button")
  layout(professions(), "nothing pays")
  market.lastScan = nil
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "No scan yet")
  has(professions(), "Scan at the auction house first.")
  layout(professions(), "no scan")
end)

test("without a profession the window says so", function()
  local _ = trades({})
  has(professions(), "No professions found.")
  layout(professions(), "no professions")
end)

test("six professions with long German names and large sums fit a small screen", function()
  local names = { "Außergewöhnliche Lederverarbeitungskunst", "Kürschnerei", "Kochkunst", "Angeln", "Erste Hilfe",
    "Alchemie" }
  local skills = {}
  for _, name in ipairs(names) do skills[name] = 300 end
  local ns, m, char = trades(skills, { [names[1]] = 165, ["Kürschnerei"] = 393, ["Angeln"] = 356 })
  local db = ns.App.db
  db.items[1].name = "Hervorragender Umhang der unermesslichen Erneuerung des Smaragdgrünen Traums"
  db.items[2].name = "Traumblattblüten des Smaragdgrünen Traums der Schneidermeisterin"
  char.recipes[100].profession, char.recipes[101].profession = names[1], names[1]
  db.farms.a = { runs = 3, seconds = 3600, kills = 9, money = 900000000, loot = {} }
  db.customFarms.a = { key = "a", kind = "skin", skill = 1, zone = "Östliche Pestländer",
    name = "Teufelssaurier an den Ausläufern des Kraters", min = 40, max = 40, elite = true, group = true,
    drops = { 4306 } }
  UIParent.h = 540
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  for _, name in ipairs(names) do
    pickTrade(m, name)
    layout(professions(), "German " .. name)
    assert(professions().h * professions().scale <= UIParent.h - 20 + 0.01, "off the screen " .. name)
  end
end)

test("a hidden professions window works nothing out", function()
  local ns, m = trades()
  ns.ProfessionsView.toggle()
  local calls, list = 0, ns.Trades.list
  ns.Trades.list = function(args)
    calls = calls + 1
    return list(args)
  end
  ns.Events.fire("DATA_CHANGED")
  for _ = 1, 40 do m.wait(1) end
  eq(calls, 0)
  ns.ProfessionsView.toggle()
  eq(calls, 1)
  for _ = 1, 10 do m.wait(1) end
  eq(calls, 1)
end)

test("the panel knows the player's side", function()
  local ns = boot()
  eq(ns.App.context().faction, "Horde")
end)

test("a dungeon is suggested only to a character who has run it", function()
  local ns, m = skinner()
  gear(m)
  for _ = 1, 3 do dungeonRun(ns, m, "Stratholme", 329, 5000000) end
  local function suggested()
    m.advance(1)
    for _, play in ipairs(ns.App.plays("farm", 120).ranked) do
      if play.dungeon then return true end
    end
    return false
  end
  eq(suggested(), true)
  _G.UnitName = function() return "Alt" end
  eq(suggested(), false)
  eq(#ns.DungeonRuns.dungeons(), 1)
end)

test("an unread cooldown says to open the profession, not that nothing pays", function()
  local ns, m, char = trades({ Alchemy = 100 })
  char.recipes = { [101] = { id = 101, name = "Transmute", profession = "Alchemy", itemID = 3, min = 1, max = 1,
    reagents = { { 2, 1 } }, cooldown = true, unread = true } }
  ns.DB.market(ns.App.db, ns.App.marketKey()).latest = {}
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "Cooldown not read")
  has(professions(), "Open Alchemy once so Coinwise can read its cooldowns.")
  assert(not allText(professions()):find("Nothing pays", 1, true), "says nothing pays")
  layout(professions(), "unread cooldown")
end)

test("a craft beyond demand says how little of it sells", function()
  local ns, m, char = trades({ Alchemy = 100 })
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  onlyPotion(ns, char)
  char.recipes[100].min = 20
  market.latest[1].qty = 30
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  eq(ns.App.plays().ranked[1].under, true)
  has(professions(), "Makes 20, about 3 sell a day.")
  layout(professions(), "beyond demand")
end)

test("a dungeon play lands in no profession", function()
  local ns, m = trades()
  ns.DungeonRuns.ownDungeons = function()
    return { { key = "d", name = "Stratholme", gph = 900000000, gold = 900000000, done = 1800, finished = 3 } }
  end
  ns.App.db.settings.mode = "farm"
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  local planned = false
  for _, play in ipairs(ns.App.plays().ranked) do planned = planned or play.dungeon ~= nil end
  assert(planned, "no dungeon in the plan")
  for _, row in ipairs(rows(professions())) do
    for _, entry in ipairs(row.item.entries) do
      assert(not (entry.play and entry.play.dungeon), "dungeon in " .. row.item.key)
    end
  end
end)

test("a pinned plan still opens Professions and Keep back, running, done or broken", function()
  local ns, m = boot()
  fill(ns, m)
  ns.Panel.toggle()
  m.wait()
  click(panel(), "Pin this plan")
  m.wait()
  local function ways(label)
    layout(panel(), label)
    assert(panel().h <= 700, label .. " is " .. panel().h .. " high")
    click(panel(), "Professions")
    m.wait()
    eq(named("CoinwiseProfessions"):IsShown(), true, label)
    click(panel(), "Professions")
    click(panel(), "Keep back")
    m.wait()
    eq(named("CoinwiseKeep"):IsShown(), true, label)
    click(panel(), "Keep back")
  end
  has(panel(), "Your plan")
  ways("running pin")
  for _, part in ipairs(ns.Pins.state().steps) do ns.Pins.tick(part.key) end
  m.wait()
  has(panel(), "Show Profit")
  ways("done pin")
  ns.PinView.draw = function() error("broken") end
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(panel(), "cannot be shown")
  ways("broken pin")
end)

local function says(window, needle)
  return allText(window):find(needle, 1, true) ~= nil
end

test("a play the plan left out is named without a button, amount or profit", function()
  local ns, m, char = trades({ Alchemy = 100, Cooking = 100 })
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.latest = { [2] = market.latest[2] }
  local function potion(id, profession, n)
    return { id = id, name = "R", profession = profession, itemID = 1, min = 1, max = 1, reagents = { { 2, n } } }
  end
  market.latest[1] = { t = m.now, checked = m.now, qty = 50, tiers = { { 40000000, 50 } } }
  char.recipes = { [100] = potion(100, "Alchemy", 2), [101] = potion(101, "Cooking", 3) }
  -- Each batch fits the limit on unsold goods alone, and the two do not fit together.
  m.money = 200000000
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  eq(#ns.App.plays().dropped, 1)
  pickTrade(m, "Cooking")
  has(professions(), "Used by another plan")
  has(professions(), "Another plan already sells this item.")
  eq({ says(professions(), "Nothing pays"), says(professions(), "Craft ") }, { false, false })
  eq({ button(professions(), "Pin"), button(professions(), "Show plan") }, {})
  layout(professions(), "used by another plan")
end)

test("a changed time choice redraws the window, and a stale button pins nothing", function()
  local ns, m, char = trades({ Alchemy = 100 })
  onlyPotion(ns, char)
  local market = ns.DB.market(ns.App.db, ns.App.marketKey())
  market.sales[1] = { { t = m.now - 3600, count = 4000, gross = 0 } }
  market.latest[2].tiers, market.latest[2].qty = { { 1000000, 5000 } }, 5000
  char.recipes[100].castSeconds = 60
  ns.App.db.settings.minutes = 120
  ns.Panel.toggle()
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  local long = ns.App.plays().ranked[1].qty
  has(professions(), "Craft " .. long .. " x ")
  click(panel(), "30 min")
  m.wait()
  local short = ns.App.plays().ranked[1].qty
  assert(short < long, "the time limits the batch")
  has(professions(), "Craft " .. short .. " x ")
  ns.App.db.settings.minutes = 120
  local stale = button(professions(), "Show plan")
  ns.Panel.toggle()
  stale.scripts.OnClick(stale)
  eq(panel():IsShown(), false)
  eq(ns.Pins.get(), nil)
  m.wait()
  has(professions(), "Craft " .. long .. " x ")
end)

-- A pinned potion, and a second craft of the same reagent that the panel has no page for.
local function sharing()
  local ns, m, char = trades({ Alchemy = 100 })
  onlyPotion(ns, char)
  m.wait()
  ns.Pins.pin(ns.App.plays().ranked[1])
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  db.items[8] = { name = "Small Potion", vendor = 1, stack = 20, bind = 0, commodity = true }
  market.latest[8] = { t = m.now, checked = m.now, qty = 50, tiers = { { 2000000, 50 } } }
  char.recipes[102] = { id = 102, name = "Small", profession = "Alchemy", itemID = 8, min = 1, max = 1,
    reagents = { { 2, 1 } } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  return ns, m, char
end

test("a running pin makes the pin button say it is replaced", function()
  local ns, m, char = sharing()
  local db, market = ns.App.db, ns.DB.market(ns.App.db, ns.App.marketKey())
  db.items[9] = { name = "Weak Potion", vendor = 1, stack = 20, bind = 0, commodity = true }
  market.latest[9] = { t = m.now, checked = m.now, qty = 50, tiers = { { 1950000, 50 } } }
  char.recipes[103] = { id = 103, name = "Weak", profession = "Alchemy", itemID = 9, min = 1, max = 1,
    reagents = { { 2, 1 } } }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "Replace plan")
  eq(says(professions(), "\nPin\n"), false)
  layout(professions(), "replace")
  click(professions(), "Replace plan")
  m.wait()
  eq(ns.Pins.get().itemID, 9)
end)

test("Show plan never opens a buy view that leaves the chosen play out", function()
  local ns, m = sharing()
  m.openAH()
  click(professions(), "Replace plan")
  m.wait()
  eq(ns.Pins.get().itemID, 8)
end)

test("a finished pin is no longer a play", function()
  local ns, m, char = trades({ Alchemy = 100 })
  onlyPotion(ns, char)
  m.wait()
  ns.Pins.pin(ns.App.plays().ranked[1])
  m.wait()
  has(professions(), "Your pinned plan.")
  for _, part in ipairs(ns.Pins.state().steps) do ns.Pins.tick(part.key) end
  m.wait()
  eq({ says(professions(), "Your pinned plan."), says(professions(), "Pinned plan") }, { false, false })
end)

test("with all gold kept back the window gives the panel's reason", function()
  local ns, m, char = trades({ Alchemy = 100 })
  onlyPotion(ns, char)
  char.keep = { gold = m.money, items = {} }
  ns.Events.fire("DATA_CHANGED")
  m.wait()
  has(professions(), "so there is nothing to spend.")
  has(professions(), "Buying is on hold")
  eq({ says(professions(), "Nothing pays"), says(professions(), "Scan again") }, { false, false })
  layout(professions(), "kept gold")
end)
