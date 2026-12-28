local _, ns = ...

local Theme = ns.Theme
local View = {}
ns.KeepView = View

local WIDTH, PAD = 420, 18
local CONTENT = WIDTH - 2 * PAD
local ROWS, ROW_HEIGHT, LIST_TOP = 6, 59, 264

local window, request
local w = { rows = {} }
local offset = 0

local function keep()
  local char = ns.App.char()
  char.keep = char.keep or {}
  char.keep.items = char.keep.items or {}
  return char.keep
end

local function changed()
  ns.Events.fire("KEEP_CHANGED")
  ns.Events.fire("DATA_CHANGED")
end

-- True when `amount` keeps more than `stored` does.
local function more(amount, stored)
  if type(stored) ~= "number" then return amount == "all" and stored == nil end
  return amount == "all" or amount > stored
end

-- Keeping more counts as it is typed. Keeping less waits for Enter, Done or leaving the box, so that half a typed
-- number never frees anything. `bind()` gives the reader and writer of the amount being edited.
local function box(parent, width, parse, bind)
  local edit = CreateFrame("EditBox", nil, parent)
  edit:SetSize(width, 44)
  Theme.surface(edit, "window", "edge")
  edit:SetFont((GameFontNormal:GetFont()), 17, "")
  Theme.color(edit, "text")
  edit:SetJustifyH("RIGHT")
  edit:SetTextInsets(8, 10, 0, 0)
  edit:SetAutoFocus(false)
  edit:SetMaxLetters(9)
  local read, store, before, discard
  -- The typed amount that is not in force yet, or nil.
  local function typed()
    local amount = parse(edit:GetText() or "")
    if amount ~= nil and amount ~= read() then return amount end
  end
  edit:SetScript("OnTextChanged", function(_, byUser)
    if not byUser then return end
    local amount = typed()
    if amount and more(amount, read()) then store(amount) end
    ns.Keep.unapplied = typed() ~= nil
  end)
  edit:SetScript("OnEditFocusGained", function(self)
    read, store = bind()
    before = read()
    self:HighlightText()
  end)
  -- Shows the stored amount again, in case what was typed did not count.
  edit:SetScript("OnEditFocusLost", function(self)
    self:HighlightText(0, 0)
    ns.Keep.unapplied = false
    local amount = not discard and read and typed()
    if amount then store(amount) end
    request()
  end)
  edit:SetScript("OnEnterPressed", edit.ClearFocus)
  edit:SetScript("OnEscapePressed", function(self)
    discard = true
    self:ClearFocus()
    discard = false
    if read and read() ~= before then store(before) end
    window:Hide()
  end)
  return edit
end

local function show(edit, text)
  if not edit:HasFocus() then edit:SetText(text) end
end

local function clearFocus()
  w.gold:ClearFocus()
  for _, row in ipairs(w.rows) do row.amount:ClearFocus() end
end

-- An item dragged here, or clicked here while on the cursor.
local function add()
  local kind, itemID = GetCursorInfo()
  if kind ~= "item" then return end
  ClearCursor()
  clearFocus()
  local items = keep().items
  items[itemID] = items[itemID] or "all"
  ns.Items.get(itemID)
  for i, id in ipairs(ns.Stats.sortedKeys(items)) do
    if id == itemID then offset = i - 1 end
  end
  changed()
end

local function buildRow(index)
  local row = CreateFrame("Frame", nil, window)
  row:SetSize(CONTENT, ROW_HEIGHT)
  Theme.place(row, window, PAD, LIST_TOP + (index - 1) * ROW_HEIGHT)
  local line = row:CreateTexture(nil, "BACKGROUND")
  line:SetColorTexture(Theme.rgb("line"))
  line:SetSize(CONTENT, 1)
  Theme.place(line, row, 0, 0)
  row.icon = Theme.icon(row, 42)
  Theme.place(row.icon, row, 0, 9)
  row.name = Theme.text(row, 16, "text", CONTENT - 54 - 124, true)
  row.name:SetMaxLines(2)
  row.amount = box(row, 72, ns.Keep.parseAmount, function()
    local itemID = row.itemID
    return function() return keep().items[itemID] end, function(amount)
      keep().items[itemID] = amount
      changed()
    end
  end)
  Theme.place(row.amount, row, CONTENT - 116, 8)
  row.remove = Theme.button(row, 32, 32, "plain", "X", function()
    clearFocus()
    keep().items[row.itemID] = nil
    changed()
  end)
  row.remove.removes = true
  Theme.place(row.remove, row, CONTENT - 32, 14)
  return row
end

local function draw()
  local P, kept = ns.App.pricing(), keep()
  local gold = ns.Keep.gold(kept)
  show(w.gold, tostring(math.floor(gold / 10000)))
  local nothing = ns.Keep.nothing(P.money, gold)
  local note = nothing or ("You carry " .. ns.Format.money(P.money) .. ", so plans can use up to " ..
    ns.Format.money(P:cash()) .. ".")
  w.note:SetText(Theme.coins(note))
  Theme.color(w.note, nothing and "warn" or "secondary")
  local noteHeight = w.note:GetStringHeight()
  w.card:SetHeight(74 + noteHeight)

  local ids = ns.Stats.sortedKeys(kept.items)
  offset = math.max(0, math.min(offset, #ids - ROWS))
  local shift = math.max(0, noteHeight - 18)
  Theme.place(w.itemsTitle, window, PAD, LIST_TOP - 28 + shift)
  local y = LIST_TOP + shift
  for i, row in ipairs(w.rows) do
    local itemID = ids[offset + i]
    row:SetShown(itemID ~= nil)
    if itemID then
      row.itemID = itemID
      Theme.place(row, window, PAD, y)
      row.icon:SetItem(itemID)
      row.name:SetText(Theme.name(P, itemID))
      Theme.nameColor(row.name, itemID)
      Theme.place(row.name, row, 54, math.floor((ROW_HEIGHT - row.name:GetStringHeight()) / 2))
      local amount = kept.items[itemID]
      show(row.amount, type(amount) == "number" and tostring(amount) or "All")
      y = y + ROW_HEIGHT
    end
  end
  local hidden = #ids - ROWS
  w.more:SetShown(hidden > 0)
  w.more:SetText(hidden > 0 and (hidden .. " more. Scroll to see them.") or "")
  if hidden > 0 then
    Theme.place(w.more, window, PAD, y + 4)
    y = y + 24
  end
  Theme.place(w.drop, window, PAD, y + 8)
  Theme.place(w.done, window, PAD, y + 90)
  local height = y + 90 + 50 + PAD
  window:SetHeight(height)
  window:SetScale(math.min(1, (UIParent:GetHeight() - 20) / height))
end

local function build()
  window = Theme.window("CoinwiseKeep", WIDTH, 500, "keep", { "CENTER", 0, 0 })
  tinsert(UISpecialFrames, "CoinwiseKeep")
  local title = Theme.text(window, 22, "accent", 200)
  title:SetText("Keep back")
  Theme.place(title, window, PAD, 18)
  local close = Theme.button(window, 32, 32, "plain", "X", function() window:Hide() end)
  Theme.place(close, window, WIDTH - 46, 14)
  local sub = Theme.text(window, 15, "secondary", CONTENT)
  sub:SetText("Coinwise never spends or uses these.")
  Theme.place(sub, window, PAD, 54)

  local goldTitle = Theme.text(window, 17, "accent", CONTENT)
  goldTitle:SetText("Gold")
  Theme.place(goldTitle, window, PAD, 92)
  w.card = Theme.card(window, CONTENT, 92)
  Theme.place(w.card, window, PAD, 118)
  local label = Theme.text(w.card, 16, "text", 180)
  label:SetText("Always keep")
  Theme.place(label, w.card, 14, 25)
  -- An empty box keeps the old amount.
  local function parse(text)
    return text:match("%d") and ns.Keep.parseGold(text) or nil
  end
  w.gold = box(w.card, 96, parse, function()
    return function() return ns.Keep.gold(keep()) end, function(copper)
      keep().gold = copper
      changed()
    end
  end)
  Theme.place(w.gold, w.card, CONTENT - 138, 12)
  local coin = w.card:CreateTexture(nil, "ARTWORK")
  coin:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
  coin:SetSize(16, 16)
  Theme.place(coin, w.card, CONTENT - 32, 26)
  w.note = Theme.text(w.card, 15, "secondary", CONTENT - 28, true)
  Theme.place(w.note, w.card, 14, 64)

  w.itemsTitle = Theme.text(window, 17, "accent", CONTENT)
  w.itemsTitle:SetText("Items")
  for i = 1, ROWS do w.rows[i] = buildRow(i) end
  w.more = Theme.text(window, 15, "secondary", CONTENT)
  w.drop = Theme.button(window, CONTENT, 68, "control", "Drag an item here to add it", add)
  w.drop:SetScript("OnReceiveDrag", add)
  w.done = Theme.button(window, CONTENT, 50, "accent", "Done", function() window:Hide() end)

  window:EnableMouseWheel(true)
  window:SetScript("OnMouseWheel", function(_, delta)
    clearFocus()
    offset = offset - delta
    request()
  end)
  window:SetScript("OnHide", clearFocus)
  request = Theme.watch(window, draw, 30)
end

function View.toggle()
  if not window then build() end
  if window:IsShown() then return window:Hide() end
  window:Show()
end
