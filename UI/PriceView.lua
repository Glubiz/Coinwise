local _, ns = ...

local Theme = ns.Theme

local PAD, DAYS, CHART_DAYS, MARKETS = 18, 35, 28, 200
local PLOT_HEIGHT, AXIS, PLOT_TOP = 104, 88, 34
local CHART_HEIGHT, WEEK_HEIGHT = 184, 138
local NEEDED = 5
-- The middle line of the weekday bars and the longest bar on either side of it.
local ZERO, LONGEST = 50, 31
local DAY_NAMES = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local ORDER = { ["Buy now"] = 1, ["Sell yours"] = 2, ["Hold yours"] = 3, ["Kept"] = 2, Wait = 4, ["No edge"] = 5, Learning = 6 }
local LABEL = { drop = "Sudden drop", spike = "Short spike", weekly = "Weekly swing", climb = "Climbing",
  fall = "Falling", steady = "No clear pattern", learning = "Still learning" }

local w = { days = {}, lines = {}, dots = {}, week = {} }
local list, redraw, cache, cacheDay, current, plot

-- The player's own items plus the largest markets: analysing every listing would stall the game.
local function candidates(P)
  local set = {}
  for _, recipe in pairs(ns.App.char().recipes) do
    set[recipe.itemID] = true
    for _, reagent in ipairs(recipe.reagents) do set[reagent[1]] = true end
  end
  for itemID in pairs(ns.App.db.reminders) do set[itemID] = true end
  for itemID in pairs(P.market.sales) do set[itemID] = true end

  local markets = {}
  for itemID, latest in pairs(P.market.latest) do
    if latest.tiers[1] and P:proven(itemID) then
      markets[#markets + 1] = { itemID, latest.qty * latest.tiers[1][1] }
    end
  end
  table.sort(markets, function(a, b)
    if a[2] ~= b[2] then return a[2] > b[2] end
    return a[1] < b[1]
  end)
  for i = 1, math.min(MARKETS, #markets) do set[markets[i][1]] = true end
  return set
end

local function analyse(P)
  local items = {}
  for itemID in pairs(candidates(P)) do
    if P.market.history[itemID] then
      local series = ns.History.series(P.market.history, itemID, P.day, DAYS)
      local usual = ns.History.usual(series)
      if usual then
        items[#items + 1] = { key = itemID, series = series, usual = usual,
          pattern = ns.Patterns.analyse(series, P.day, P:proven(itemID), P:moved(itemID)) }
        -- Nothing of it is free to sell while all you have is kept.
        local pattern = items[#items].pattern
        if pattern.verdict == "Sell yours" and ns.Keep.units(P.keep, itemID) > 0 and P:owned(itemID) == 0 then
          pattern.verdict = "Kept"
        end
      end
    end
  end
  table.sort(items, function(a, b)
    local first, second = ORDER[a.pattern.verdict], ORDER[b.pattern.verdict]
    if first ~= second then return first < second end
    if a.pattern.strength ~= b.pattern.strength then return a.pattern.strength > b.pattern.strength end
    return a.key < b.key
  end)
  return items
end

local function daysNeeded(n)
  local left = math.max(1, NEEDED - n)
  return left .. " more " .. (left == 1 and "day" or "days") .. " of scans"
end

local function percent(part)
  return math.floor(part * 100 + 0.5) .. "%"
end

-- What the history shows: a short finding and what it means.
local function story(item)
  local p, usual = item.pattern, item.usual
  local money = Theme.money(usual.mid)
  if p.reason then return "No verdict.", p.reason end
  if p.kind == "drop" then
    return "Dropped " .. percent(p.strength) .. ".", "Today's lowest price is well under the usual " .. money .. "."
  end
  if p.kind == "spike" then
    return percent(p.strength) .. " above usual.", "Today's lowest price is well over the usual " .. money .. "."
  end
  if p.kind == "weekly" then
    return "Usually cheapest on " .. DAY_NAMES[p.buyDay] .. ".", "Tends to be dearest on " .. DAY_NAMES[p.sellDay] .. "."
  end
  if p.kind == "climb" then return "Has been climbing.", "It may keep rising or fall back; the history cannot tell." end
  if p.kind == "fall" then return "Has been falling.", "It may keep falling or recover; the history cannot tell." end
  if p.kind == "steady" then return "No clear pattern.", "Nothing here suggests waiting or hurrying." end
  return "Still learning.", "Needs " .. daysNeeded(usual.n) .. " before a pattern is named."
end

local function proof(p)
  if p.kind == "steady" or p.kind == "learning" then return "" end
  if p.of == 0 then return "No earlier case to compare with." end
  if p.kind == "weekly" then return "Seen in " .. p.seen .. " of " .. p.of .. " weeks." end
  if p.of == 1 then
    return (p.seen == 1 and "The one earlier case came back within a week." or
      "The one earlier case did not come back within a week.") .. " That is only one example."
  end
  return p.seen .. " of " .. p.of .. " earlier cases came back within a week."
end

-- What to do, and the reminder that goes with it.
local function advice(item)
  local p, usual = item.pattern, item.usual
  local money = Theme.money
  if p.verdict == "Kept" then return "You keep yours back, so there is nothing to sell." end
  if p.reason then return "Do not act on this price." end
  if p.kind == "drop" then
    return "Buy near " .. money(p.buyAt) .. ". The usual price is " .. money(p.sellAt) .. ".", { above = p.sellAt }
  end
  if p.kind == "spike" then
    return "Sell near " .. money(p.sellAt) .. ". Buy again near " .. money(p.buyAt) .. ".", { below = p.buyAt }
  end
  if p.kind == "weekly" then
    local text = "Buy near " .. money(p.buyAt) .. " on " .. DAY_NAMES[p.buyDay] .. ", sell near " ..
      money(p.sellAt) .. " on " .. DAY_NAMES[p.sellDay] .. "."
    local sellNext = p.verdict == "Buy now" or p.verdict == "Hold yours"
    return text, { weekday = sellNext and p.sellDay or p.buyDay }
  end
  if p.kind == "climb" then return "Do not chase it. Buy only what you will use.", { below = usual.mid } end
  if p.kind == "fall" then return "Wait before buying.", { below = usual.low } end
  if p.kind == "steady" then return "Buy and sell when it suits you.", { below = usual.low } end
  return "Keep scanning once a day."
end

local function reminderLabel(itemID, reminder)
  if ns.App.db.reminders[itemID] then return "Remove reminder" end
  if not reminder then return "No reminder yet" end
  if reminder.weekday then return "Remind me on " .. DAY_NAMES[reminder.weekday] end
  if reminder.below then return "Alert me at " .. Theme.shortMoney(reminder.below) .. " or less" end
  return "Alert me at " .. Theme.shortMoney(reminder.above) .. " or more"
end

local function hover(index)
  if not index or not current then return w.read:SetText("Point at a day to see its price") end
  local day = cacheDay - CHART_DAYS + index
  local value = current.series[#current.series - CHART_DAYS + index]
  local ago = CHART_DAYS - index
  local when = ago == 0 and "today" or (ago .. (ago == 1 and " day ago" or " days ago"))
  w.read:SetText(DAY_NAMES[ns.History.weekday(day)] .. ", " .. when .. ": " ..
    (value and Theme.money(value) or "no scan"))
end

local function buildChart(panel, width)
  local plotWidth = width - 2 * AXIS
  w.read = Theme.text(panel, 15, "text", width - 24)
  Theme.place(w.read, panel, 12, 8)
  plot = CreateFrame("Frame", nil, panel)
  plot:SetSize(plotWidth, PLOT_HEIGHT)
  Theme.place(plot, panel, AXIS, PLOT_TOP)
  w.step = plotWidth / CHART_DAYS
  w.band = plot:CreateTexture(nil, "BACKGROUND")
  w.band:SetColorTexture(Theme.rgb("line"))
  for i = 1, CHART_DAYS do
    local day = CreateFrame("Frame", nil, plot)
    day:SetSize(w.step, PLOT_HEIGHT)
    Theme.place(day, plot, (i - 1) * w.step, 0)
    day:EnableMouse(true)
    day:SetScript("OnEnter", function() hover(i) end)
    day:SetScript("OnLeave", function() hover() end)
    w.days[i] = day
    w.dots[i] = plot:CreateTexture(nil, "OVERLAY")
    w.dots[i]:SetSize(4, 4)
  end
  for i = 1, CHART_DAYS - 1 do
    w.lines[i] = plot:CreateLine(nil, "ARTWORK")
    w.lines[i]:SetThickness(2)
    w.lines[i]:SetColorTexture(Theme.rgb("chart"))
  end
  w.high = Theme.text(panel, 14, "secondary", AXIS - 10, false, "RIGHT")
  Theme.place(w.high, panel, 4, PLOT_TOP)
  w.low = Theme.text(panel, 14, "secondary", AXIS - 10, false, "RIGHT")
  Theme.place(w.low, panel, 4, PLOT_TOP + PLOT_HEIGHT - 16)
  w.now = Theme.text(panel, 14, "text", AXIS - 10)
  Theme.place(w.now, panel, width - AXIS + 6, PLOT_TOP + PLOT_HEIGHT / 2 - 8)
  local third = math.floor((width - 24) / 3)
  for i, label in ipairs({ { "4 weeks ago", "LEFT" }, { "2 weeks ago", "CENTER" }, { "Today", "RIGHT" } }) do
    local text = Theme.text(panel, 14, "secondary", third, false, label[2])
    text:SetText(label[1])
    Theme.place(text, panel, 12 + (i - 1) * third, PLOT_TOP + PLOT_HEIGHT + 4)
  end
  w.legend = Theme.text(panel, 14, "secondary", width - 24)
  w.legend:SetText("Lowest price each scan. Shaded: usual range.")
  Theme.place(w.legend, panel, 12, PLOT_TOP + PLOT_HEIGHT + 24)
end

local function buildWeek(panel, width)
  w.weekTitle = Theme.text(panel, 15, "text", width - 24)
  Theme.place(w.weekTitle, panel, 12, 8)
  local column = math.floor((width - 24) / 7)
  for i = 1, 7 do
    local bar = CreateFrame("Frame", nil, panel)
    bar:SetSize(column - 4, 104)
    Theme.place(bar, panel, 12 + (i - 1) * column, 30)
    bar.value = Theme.text(bar, 14, "text", column - 4, false, "CENTER")
    Theme.place(bar.value, bar, 0, 0)
    bar.up = bar:CreateTexture(nil, "ARTWORK")
    bar.up:SetColorTexture(Theme.rgb("above"))
    bar.down = bar:CreateTexture(nil, "ARTWORK")
    bar.down:SetColorTexture(Theme.rgb("chart"))
    bar.zero = bar:CreateTexture(nil, "OVERLAY")
    bar.zero:SetColorTexture(Theme.rgb("secondary"))
    bar.zero:SetSize(column - 4, 1)
    Theme.place(bar.zero, bar, 0, ZERO)
    bar.day = Theme.text(bar, 14, "secondary", column - 4, false, "CENTER")
    bar.day:SetText(DAY_NAMES[i])
    Theme.place(bar.day, bar, 0, 86)
    w.week[i] = bar
  end
end

local function toggleReminder()
  if not current then return end
  local reminders = ns.App.db.reminders
  local _, reminder = advice(current)
  if reminders[current.key] then
    reminders[current.key] = nil
  else
    reminders[current.key] = reminder
  end
  redraw()
end

local function build(page, width, height, request)
  redraw = request
  local left, x, detail = Theme.split(width, PAD)
  w.title = Theme.text(page, 20, "text", left)
  w.title:SetText("Buy or sell now?")
  Theme.place(w.title, page, PAD, 4)
  w.sub = Theme.text(page, 15, "secondary", left, true)
  Theme.place(w.sub, page, PAD, 32)
  local rows = math.max(3, math.floor((height - 74 - 86) / 74))
  list = Theme.list(page, left, 68, rows, function(row, rowWidth)
    row.icon = Theme.icon(row, 42)
    Theme.place(row.icon, row, 10, 13)
    row.name = Theme.text(row, 16, "text", rowWidth - 74, true)
    row.name:SetMaxLines(2)
    row.pattern = Theme.text(row, 15, "secondary", rowWidth - 164)
    row.verdict = Theme.text(row, 15, "text", 86, false, "RIGHT")
    row:SetScript("OnClick", function(self)
      list.selected = self.item.key
      redraw()
    end)
  end, function(row, item)
    row.icon:SetItem(item.key)
    row.name:SetText(Theme.name(ns.App.pricing(), item.key))
    Theme.nameColor(row.name, item.key)
    row.pattern:SetText(item.pattern.moved and "Price moved" or item.pattern.reason and "Thin market" or LABEL[item.pattern.kind])
    row.verdict:SetText(item.pattern.verdict)
    local tall = row.name:GetStringHeight()
    local top = math.floor((68 - tall - 20) / 2)
    Theme.place(row.name, row, 64, top)
    Theme.place(row.pattern, row, 64, top + tall + 2)
    Theme.place(row.verdict, row, row:GetWidth() - 96, top + tall + 2)
  end)
  Theme.place(list.frame, page, PAD, 74)
  w.gaps = Theme.text(page, 14, "secondary", left, true)
  w.gaps:SetText("Prices are only seen when you scan. A gap in the line means no scan that day.")
  Theme.place(w.gaps, page, PAD, height - 66)

  local panel = CreateFrame("Frame", nil, page)
  panel:SetSize(detail, height)
  Theme.place(panel, page, x, 0)
  w.detail, w.flow = panel, Theme.flow(panel, 0)
  w.icon = Theme.icon(panel, 60)
  Theme.place(w.icon, panel, 0, 0)
  w.head = Theme.text(panel, 21, "text", detail - 74, true)
  w.head:SetMaxLines(2)
  Theme.place(w.head, panel, 74, 0)
  w.verdict = Theme.text(panel, 17, "accent", detail - 74)
  w.plan = Theme.text(panel, 16, "text", detail, true)
  w.why = Theme.text(panel, 15, "secondary", detail, true)
  w.chart = Theme.card(panel, detail, CHART_HEIGHT)
  buildChart(w.chart, detail)
  w.weekdays = Theme.card(panel, detail, WEEK_HEIGHT)
  buildWeek(w.weekdays, detail)
  w.remind = Theme.button(panel, 256, 44, "accent", "", toggleReminder)
  Theme.place(w.remind, panel, 0, height - 62)
  w.printed = Theme.text(panel, 14, "secondary", detail - 268, true)
  w.printed:SetText("Shown in chat when you log in or scan.")
  Theme.place(w.printed, panel, 268, height - 58)
  w.none = Theme.text(page, 17, "secondary", detail, true)
  w.none:SetText("Scan at the auction house first.")
  Theme.place(w.none, page, x, 6)
end

local function drawChart(item)
  local series, usual = item.series, item.usual
  local offset = #series - CHART_DAYS
  local low, high = usual.low, usual.high
  for i = 1, CHART_DAYS do
    local value = series[offset + i]
    if value then low, high = math.min(low, value), math.max(high, value) end
  end
  local pad = math.max(1, (high - low) * 0.1)
  local function height(value)
    return (value - low + pad) / (high - low + 2 * pad) * PLOT_HEIGHT
  end
  w.band:ClearAllPoints()
  w.band:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, height(usual.low))
  w.band:SetSize(plot:GetWidth(), math.max(1, height(usual.high) - height(usual.low)))
  local now = nil
  for i = 1, CHART_DAYS do
    local value, dot = series[offset + i], w.dots[i]
    dot:SetShown(value ~= false)
    if value then
      now = value
      dot:SetColorTexture(Theme.rgb(i == CHART_DAYS and "accent" or "chart"))
      dot:ClearAllPoints()
      dot:SetPoint("CENTER", plot, "BOTTOMLEFT", (i - 0.5) * w.step, height(value))
    end
  end
  for i, line in ipairs(w.lines) do
    local from, to = series[offset + i], series[offset + i + 1]
    line:SetShown(from ~= false and to ~= false)
    if from and to then
      line:SetStartPoint("BOTTOMLEFT", plot, (i - 0.5) * w.step, height(from))
      line:SetEndPoint("BOTTOMLEFT", plot, (i + 0.5) * w.step, height(to))
    end
  end
  w.high:SetText(Theme.shortMoney(high))
  w.low:SetText(Theme.shortMoney(low))
  w.now:SetText(now and Theme.shortMoney(now) or "")
  hover()
end

local function drawWeek(item)
  local n = item.usual.n
  local deviations = n >= NEEDED and ns.History.weekdays(item.series, cacheDay) or {}
  if n < NEEDED then
    w.weekTitle:SetText("Weekdays need " .. daysNeeded(n) .. ".")
  elseif item.pattern.kind == "weekly" then
    w.weekTitle:SetText("By day, against its usual price")
  else
    w.weekTitle:SetText("By day. No clear weekly pattern.")
  end
  for i, bar in ipairs(w.week) do
    local d = deviations[i]
    bar:SetShown(n >= NEEDED)
    local size = d and math.min(LONGEST, math.abs(d) * 150) or 0
    bar.value:SetText(d and ((d > 0 and "+" or "") .. percent(d)) or "-")
    bar.up:SetShown(d and d > 0 or false)
    bar.down:SetShown(d and d < 0 or false)
    local column = bar:GetWidth()
    bar.up:SetSize(column, math.max(1, size))
    bar.up:ClearAllPoints()
    bar.up:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, -(ZERO - size))
    bar.down:SetSize(column, math.max(1, size))
    bar.down:ClearAllPoints()
    bar.down:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, -(ZERO + 1))
  end
end

local function draw()
  local P = ns.App.pricing()
  if not cache or cacheDay ~= P.day then cache, cacheDay = analyse(P), P.day end
  current = list.set(cache)
  w.detail:SetShown(current ~= nil)
  w.none:SetShown(current == nil)

  local most = 0
  for _, item in ipairs(cache) do most = math.max(most, item.usual.n) end
  if not current then
    w.sub:SetText("")
  elseif most < NEEDED then
    w.sub:SetText("Still learning: " .. daysNeeded(most) .. " needed.")
  else
    w.sub:SetText("Patterns in your own scans")
  end
  if not current then return end

  w.icon:SetItem(current.key)
  w.head:SetText(Theme.name(P, current.key))
  Theme.nameColor(w.head, current.key)
  local name, flow = w.head:GetStringHeight(), w.flow
  local top = math.max(0, math.floor((38 - name) / 2))
  Theme.place(w.head, w.detail, 74, top)
  w.verdict:SetText(current.pattern.verdict)
  Theme.place(w.verdict, w.detail, 74, top + name + 2)
  local plan, reminder = advice(current)
  local finding, meaning = story(current)
  flow.y = math.max(60, top + name + 22) + 12
  flow.say(w.plan, finding .. " " .. plan)
  flow.say(w.why, meaning .. " " .. proof(current.pattern), 10)
  flow.put(w.chart, CHART_HEIGHT, 8)
  flow.put(w.weekdays, WEEK_HEIGHT)
  drawChart(current)
  drawWeek(current)
  w.remind:SetLabel(reminderLabel(current.key, reminder))
  w.remind:SetActive(reminder ~= nil or ns.App.db.reminders[current.key] ~= nil)
end

ns.Events.listen("DATA_CHANGED", function() cache = nil end)

ns.AuctionView.addTab({ title = "Price timing", build = build, draw = draw })
