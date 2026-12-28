local _, ns = ...

local Theme = ns.Theme

local PAD, ROW_HEIGHT, ROWS, LIST_TOP = 18, 64, 4, 200
local PERIODS = { 7, 30 }
local AMOUNT, LESSONS = 130, 4

local w = { lessons = {} }
local list, redraw
local period = 1

local function amount(copper)
  return Theme.money(math.floor(copper + 0.5))
end

local function signed(copper)
  return (copper > 0 and "+" or "") .. amount(copper)
end

local function expectedOf(row)
  if row.qty == 0 then return "Not sold" end
  if row.planned == 0 then return "No plan" end
  return amount(row.expected)
end

local function status(row)
  local parts = {}
  if row.qty > 0 then parts[1] = row.qty .. " sold" else parts[1] = "None sold yet" end
  if row.back > 0 then
    parts[2] = row.back .. " came back" .. (row.rounds == 2 and " in two tries" or row.rounds > 2 and
      " in " .. row.rounds .. " tries" or "")
  end
  return table.concat(parts, ", ")
end

local function buildRow(row, width)
  row.icon = Theme.icon(row, 38)
  Theme.place(row.icon, row, 8, 13)
  row.name = Theme.text(row, 16, "text", width - 56 - 2 * AMOUNT - 16, true)
  row.name:SetMaxLines(2)
  row.status = Theme.text(row, 15, "secondary", width - 56 - 2 * AMOUNT - 16)
  row.expected = Theme.text(row, 16, "text", AMOUNT, false, "RIGHT")
  Theme.place(row.expected, row, width - 2 * AMOUNT - 12, 23)
  row.real = Theme.text(row, 16, "profit", AMOUNT, false, "RIGHT")
  Theme.place(row.real, row, width - AMOUNT - 10, 23)
  row:SetScript("OnClick", function(self)
    list.selected = self.item.key
    redraw()
  end)
end

local function fillRow(row, item)
  row.icon:SetItem(item.itemID)
  row.name:SetText(Theme.name(ns.App.pricing(), item.itemID))
  Theme.nameColor(row.name, item.itemID)
  row.status:SetText(status(item))
  Theme.color(row.status, item.back > 0 and "warn" or "secondary")
  local name = row.name:GetStringHeight()
  local top = math.floor((ROW_HEIGHT - name - 20) / 2)
  Theme.place(row.name, row, 56, top)
  Theme.place(row.status, row, 56, top + name + 2)
  row.expected:SetText(expectedOf(item))
  Theme.color(row.expected, item.planned == 0 and "secondary" or "text")
  row.real:SetText(signed(item.real))
  Theme.color(row.real, item.real < 0 and "warn" or "profit")
end

local function build(page, width, height, request)
  redraw = request
  local inner = width - 2 * PAD
  w.page, w.height = page, height
  w.title = Theme.text(page, 20, "text", inner - 210)
  w.title:SetText("Did the advice pay off?")
  Theme.place(w.title, page, PAD, 4)
  w.since = Theme.text(page, 15, "secondary", inner - 210, true)
  Theme.place(w.since, page, PAD, 30)
  w.periods = Theme.tabs(page, { "7 days", "30 days" }, 96, 36, function(i)
    period = i
    redraw()
  end)
  for i, tab in ipairs(w.periods) do Theme.place(tab, page, PAD + inner - (3 - i) * 100 + 4, 4) end
  w.figures = Theme.figuresCard(page, inner, { "Coinwise expected", "You really made", "Difference" })
  Theme.place(w.figures, page, PAD, 72)
  w.note = Theme.text(page, 15, "secondary", inner, true)
  Theme.place(w.note, page, PAD, 140)
  w.heads = {}
  for i, head in ipairs({ { "Sold or came back", 14, "LEFT", inner - 2 * AMOUNT - 30 },
    { "Expected", inner - 2 * AMOUNT - 12, "RIGHT", AMOUNT }, { "Real", inner - AMOUNT - 10, "RIGHT", AMOUNT } }) do
    w.heads[i] = Theme.text(page, i == 1 and 17 or 15, i == 1 and "accent" or "secondary", head[4], false, head[3])
    w.heads[i]:SetText(head[1])
    Theme.place(w.heads[i], page, PAD + head[2], LIST_TOP - (i == 1 and 23 or 21))
  end
  list = Theme.list(page, inner, ROW_HEIGHT, ROWS, buildRow, fillRow)
  Theme.place(list.frame, page, PAD, LIST_TOP)
  w.flow = Theme.flow(page, PAD)
  w.detail = Theme.text(page, 15, "text", inner, true)
  w.learned = Theme.text(page, 17, "accent", inner)
  w.learned:SetText("What Coinwise learned")
  for i = 1, LESSONS do w.lessons[i] = Theme.text(page, 15, "text", inner, true) end
  w.more = Theme.text(page, 15, "secondary", inner)
  w.tied = Theme.text(page, 15, "secondary", inner, true)
  w.other = Theme.text(page, 15, "secondary", inner, true)
  w.none = Theme.text(page, 17, "secondary", inner, true)
end

-- The sum behind the selected row.
local function detailText(P, row)
  local text = Theme.name(P, row.itemID) .. ": "
  if row.qty > 0 then
    text = text .. "you paid " .. amount(row.cost) .. " for the " .. row.qty .. " sold and got " .. amount(row.got) ..
      " after the cut. "
  end
  if row.lost > 0 then text = text .. "Lost deposits: " .. amount(row.lost) .. ". " end
  if row.unknown > 0 then text = text .. "The deposit on " .. row.unknown .. " that came back is not known. " end
  if row.planned > 0 and row.planned < row.qty then
    text = text .. "The plan covered " .. row.planned .. " of them. "
  end
  if row.planned > 0 then text = text .. "Difference with the plan: " .. signed(row.plannedReal - row.expected) .. "." end
  return text
end

local function draw()
  local P, char = ns.App.pricing(), ns.App.char()
  local log = char.profit
  local items, sum = ns.Ledger.summary(log, ns.App.day(), PERIODS[period])
  w.periods.select(period)
  w.since:SetText("Counting since " .. date("%d %b %Y", log.since) .. ". Total since then: " ..
    amount(ns.Ledger.realTotal(log)) .. ".")
  local current = list.set(items)
  local planned = sum.planned > 0
  w.figures:SetShown(current ~= nil)
  w.figures:SetAmounts({ planned and math.floor(sum.expected + 0.5) or "No plan", math.floor(sum.real + 0.5),
    planned and math.floor(sum.plannedReal - sum.expected + 0.5) or "No plan" }, 2)
  local outside = math.floor(sum.real - sum.plannedReal + 0.5)
  w.note:SetText(current and planned and outside ~= 0 and (amount(outside) ..
    " of this came from goods without a plan. The difference leaves it out.") or "")
  for _, head in ipairs(w.heads) do head:SetShown(current ~= nil) end
  list.frame:SetShown(current ~= nil)

  local flow = w.flow
  flow.y = 66
  flow.say(w.none, not current and "Nothing sold yet. Buy from What to buy, sell the goods, then open your mail. " ..
    "The result shows up here." or nil, 16)
  if current then flow.y = LIST_TOP + math.min(#items, ROWS) * (ROW_HEIGHT + 6) + (#items > ROWS and 26 or 8) end
  flow.say(w.detail, current and detailText(P, current), 12)

  local lessons = ns.Seller.learned(P)
  w.learned:SetShown(#lessons > 0)
  if #lessons > 0 then flow.put(w.learned, 20, 4) end
  for i, line in ipairs(w.lessons) do flow.say(line, lessons[i] and Theme.coins(lessons[i]), 4) end
  flow.say(w.more, #lessons > LESSONS and ("And " .. #lessons - LESSONS .. " more items.") or nil, 4)
  flow.y = flow.y + 8

  local tied, gone = math.floor(P.invested + 0.5), ns.Ledger.gone(log, char.holdings, time())
  flow.say(w.tied, tied > 0 and (amount(tied) .. " is still tied up in unsold goods. It is not counted as profit or loss.")
    or "No gold is tied up in unsold goods.", 4)
  local other = {}
  if sum.freeGot > 0 then
    other[1] = "You also got " .. amount(sum.freeGot) .. " at auction for goods with no cost recorded."
  end
  if gone > 0 then
    other[#other + 1] = "Goods you paid " .. amount(gone) .. " for were used or went missing. That is not counted as a loss."
  end
  flow.say(w.other, table.concat(other, " "), 4)
  local extra = math.max(0, math.ceil(flow.y + PAD - w.height))
  ns.AuctionView.stretch(extra)
  w.page:SetHeight(w.height + extra)
end

ns.AuctionView.addTab({ title = "Profit", build = build, draw = draw })
