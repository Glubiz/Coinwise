local _, ns = ...

local Theme = ns.Theme

local PAD, ROW_HEIGHT, LIST_TOP, TIED_HEIGHT = 18, 68, 38, 122
local FACT_HEIGHT, FACTS = 28, 5
local LABEL = { list = "List it", lower = "Lower price", vendor = "Sell to vendor", test = "Try a vendor", wait = "Wait", none = "No advice" }
local COLOR = { list = "profit", lower = "warn", vendor = "profit", test = "accent", wait = "accent", none = "secondary" }

local w = { facts = {} }
local list, redraw, cache, current, message

-- Listing at a price that may be out of date is no advice.
local function stale(P, item)
  return item.price ~= nil and ns.Seller.old(P, item.itemID)
end

local function show()
  if not current then return end
  if stale(ns.App.pricing(), current) then
    Theme.startScan()
    return redraw()
  end
  local ok, text = ns.Buyer.openNative(current.itemID)
  message = ok and "Shown in the auction house." or text
  redraw()
end

local function buildRow(row, width)
  row.icon = Theme.icon(row, 46)
  Theme.place(row.icon, row, 10, 11)
  row.name = Theme.text(row, 16, "text", width - 78, true)
  row.name:SetMaxLines(2)
  row.place = Theme.text(row, 15, "secondary", 90)
  row.verdict = Theme.text(row, 16, "text", width - 78 - 92, false, "RIGHT")
  row:SetScript("OnClick", function(self)
    list.selected, message = self.item.key, nil
    ns.Scanner.live(self.item.itemID)
    redraw()
  end)
end

local function fillRow(row, item)
  row.icon:SetItem(item.itemID, item.qty)
  row.name:SetText(Theme.name(ns.App.pricing(), item.itemID))
  Theme.nameColor(row.name, item.itemID)
  local old = stale(ns.App.pricing(), item)
  row.place:SetText(old and "Old price" or item.place)
  Theme.color(row.place, old and "warn" or "secondary")
  row.verdict:SetText(old and "Scan first" or LABEL[item.verdict])
  Theme.color(row.verdict, old and "warn" or COLOR[item.verdict])
  local tall = row.name:GetStringHeight()
  local top = math.floor((ROW_HEIGHT - tall - 21) / 2)
  Theme.place(row.name, row, 68, top)
  Theme.place(row.place, row, 68, top + tall + 2)
  Theme.place(row.verdict, row, 160, top + tall + 1)
end

local function buildTied(page, width, height)
  w.tied = Theme.card(page, width, TIED_HEIGHT)
  Theme.place(w.tied, page, PAD, height - PAD - TIED_HEIGHT)
  local title = Theme.text(w.tied, 16, "text", width - 24)
  title:SetText("Gold tied up in goods")
  Theme.place(title, w.tied, 12, 8)
  w.tiedText = Theme.text(w.tied, 15, "text", width - 24)
  Theme.place(w.tiedText, w.tied, 12, 30)
  w.barWidth = width - 24
  local bar = w.tied:CreateTexture(nil, "ARTWORK")
  bar:SetColorTexture(Theme.rgb("line"))
  bar:SetSize(w.barWidth, 12)
  Theme.place(bar, w.tied, 12, 54)
  w.bar = w.tied:CreateTexture(nil, "OVERLAY")
  w.bar:SetColorTexture(Theme.rgb("accent"))
  Theme.place(w.bar, w.tied, 12, 54)
  local note = Theme.text(w.tied, 15, "secondary", width - 24, true)
  note:SetText("At the limit, Coinwise suggests no more goods to resell.")
  Theme.place(note, w.tied, 12, 74)
end

local function build(page, width, height, request)
  redraw = request
  local left, x, detail = Theme.split(width, PAD)
  w.title = Theme.text(page, 20, "text", left)
  w.title:SetText("What you hold")
  Theme.place(w.title, page, PAD, 4)
  local rows = math.max(3, math.floor((height - LIST_TOP - 20 - PAD - TIED_HEIGHT - 8) / (ROW_HEIGHT + 6)))
  list = Theme.list(page, left, ROW_HEIGHT, rows, buildRow, fillRow)
  Theme.place(list.frame, page, PAD, LIST_TOP)
  buildTied(page, left, height)

  local panel = CreateFrame("Frame", nil, page)
  panel:SetSize(detail, height)
  Theme.place(panel, page, x, 0)
  w.detail, w.flow = panel, Theme.flow(panel, 0)
  w.icon = Theme.icon(panel, 60)
  Theme.place(w.icon, panel, 0, 0)
  w.name = Theme.text(panel, 20, "text", detail - 74, true)
  w.name:SetMaxLines(2)
  w.old = Theme.text(panel, 16, "warn", detail, true)
  w.headline = Theme.text(panel, 18, "profit", detail, true)
  w.reason = Theme.text(panel, 16, "text", detail, true)
  w.figures = Theme.figuresCard(panel, detail, { "You paid", "You get back", "Profit" })
  w.note = Theme.text(panel, 15, "secondary", detail, true)
  w.card = Theme.card(panel, detail, FACTS * FACT_HEIGHT + 8)
  for i = 1, FACTS do
    local fact = { label = Theme.text(w.card, 15, "secondary", detail - 24 - 134),
      value = Theme.text(w.card, 16, "text", 130, false, "RIGHT") }
    Theme.place(fact.label, w.card, 12, 9 + (i - 1) * FACT_HEIGHT)
    Theme.place(fact.value, w.card, detail - 142, 8 + (i - 1) * FACT_HEIGHT)
    w.facts[i] = fact
  end
  w.hint = Theme.text(panel, 15, "secondary", detail, true)
  w.how = Theme.text(panel, 16, "text", detail, true)
  w.status = Theme.text(panel, 15, "warn", detail, true)
  w.status:SetMaxLines(2)
  w.show = Theme.button(panel, detail, 48, "accent", "", show)
  w.show:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 18)
  w.none = Theme.text(page, 17, "secondary", detail, true)
  Theme.place(w.none, page, x, 6)
end

local function drawTied(P)
  local share = math.min(1, P.invested / math.max(1, P.invested + P:room()))
  if P:room() <= 0 then share = P.invested > 0 and 1 or 0 end
  w.tiedText:SetText(Theme.shortMoney(math.floor(P.invested + 0.5)) .. " of a " ..
    Theme.shortMoney(math.max(0, math.floor(P.invested + P:room()))) .. " limit")
  w.bar:SetShown(share > 0)
  w.bar:SetSize(math.max(1, w.barWidth * share), 12)
end

-- What the three figures are about, and what is missing from them.
local function note(P, item)
  local parts = {}
  if item.verdict == "vendor" then
    parts[1] = "For the " .. item.count .. " you can sell now."
  elseif item.back then
    parts[1] = "For " .. item.count .. " at today's lowest price, after the " .. math.floor(P.cut * 100 + 0.5) ..
      "% cut" .. (item.lostDeposit and " and the lost deposit" or "") .. ", if they all sell."
  end
  if not item.unit then
    parts[#parts + 1] = "No cost recorded, so the profit is not known."
  elseif item.paid < item.qty then
    parts[#parts + 1] = "No cost recorded for " .. item.qty - item.paid .. " of them, so the profit is not known."
  end
  return table.concat(parts, " ")
end

local function drawFacts(item, old)
  local usual = item.usual
  local facts = {
    { "Lowest price that makes a profit", item.breakEven and Theme.money(item.breakEven) or "No cost recorded" },
    { old and "Price when last scanned" or "Cheapest from others", item.low and Theme.money(item.low) or "None listed" },
    { "Usual price", item.moved and "Price moved" or usual and Theme.money(usual.mid) or "Not known" },
    { "You sold in two weeks", tostring(item.sold) },
  }
  if item.ask then facts[5] = { "You ask", Theme.money(item.ask) } end
  for i, line in ipairs(w.facts) do
    local fact = facts[i]
    line.label:SetText(fact and fact[1] or "")
    line.value:SetText(fact and fact[2] or "")
  end
  w.card:SetHeight(#facts * FACT_HEIGHT + 8)
end

local function drawDetail(P, item)
  local flow = w.flow
  w.icon:SetItem(item.itemID, item.qty)
  w.name:SetText(Theme.name(P, item.itemID))
  Theme.nameColor(w.name, item.itemID)
  local name = w.name:GetStringHeight()
  Theme.place(w.name, w.detail, 74, math.max(0, math.floor((60 - name) / 2)))
  flow.y = math.max(60, name) + 10
  local old = stale(P, item)
  flow.say(w.old, item.verdict == "wait" and ns.Seller.old(P, item.itemID) and
    "This price may be out of date. Scan again before you list." or nil, 6)
  Theme.color(w.headline, old and "text" or COLOR[item.verdict])
  flow.say(w.headline, old and "Scan before you list" or Theme.coins(item.headline), 6)
  flow.say(w.reason, old and "This price may be out of date." or Theme.coins(item.reason), 10)
  local figures = item.back ~= nil and not old
  w.figures:SetShown(figures)
  if figures then
    local unknown = "Not known"
    w.figures:SetAmounts({ item.spent or unknown, item.back, item.gain or unknown }, 3)
    flow.put(w.figures, Theme.FIGURES_HEIGHT, 6)
  end
  flow.say(w.note, not old and note(P, item) or nil, 10)
  drawFacts(item, old)
  flow.put(w.card, w.card:GetHeight(), 10)
  flow.say(w.hint, item.hint and Theme.coins(item.hint), 8)
  flow.say(w.how, item.how and not old and Theme.coins(item.how), 8)
  flow.say(w.status, message, 8)
  -- The button stands at the bottom; a long text makes the window taller.
  local extra = math.max(0, math.ceil(flow.y + 66 - w.height))
  ns.AuctionView.stretch(extra)
  w.detail:SetHeight(w.height + extra)
  local open = ns.Scanner.isOpen()
  local scanning = old and Theme.scan.running
  local label = scanning and "Scanning..." or old and "Scan now" or "Show in auction house"
  w.show:SetLabel(open and label or "Auction house is closed")
  w.show:SetActive(open and not scanning)
end

local function draw()
  local P = ns.App.pricing()
  if not cache then cache = ns.App.goods() end
  current = list.set(cache)
  w.height = w.height or w.detail:GetHeight()
  drawTied(P)
  w.detail:SetShown(current ~= nil)
  w.none:SetShown(current == nil)
  if current then return drawDetail(P, current) end
  if not P.market.lastScan then return w.none:SetText("Scan at the auction house first.") end
  w.none:SetText("Nothing to sell right now. Goods show up here once you carry or list something that has an auction price.")
end

local function forget() cache = nil end

for _, name in ipairs({ "DATA_CHANGED", "LIVE_PRICE" }) do ns.Events.listen(name, forget) end

ns.AuctionView.addTab({
  title = "Sell",
  build = build,
  draw = draw,
  leave = function() message = nil end,
  -- The age of prices and auctions counts too, so each visit looks again.
  opened = forget,
})
