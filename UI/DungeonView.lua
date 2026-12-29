local _, ns = ...

local Theme = ns.Theme
local View = {}
ns.DungeonView = View

local WIDTH, PAD, TOP = 818, 18, 66
local DUNGEONS, ROW_HEIGHT = 5, 66
local LINE, RUNS, RUN_HEIGHT = 26, 3, 40
local LEAST = 580
local STATE = { done = "Finished", early = "Left early", unfinished = "Unfinished" }
local ROWS = { { "Coins", "text" }, { "Materials and other", "text" }, { "Greens", 2 }, { "Blues", 3 }, { "Epics", 4 },
  { "Repairs, about", "warn" } }

local window, request, list, flow, detail
local w = { lines = {}, runs = {} }
local offset = 0

local function count(n, one, many)
  return n .. " " .. (n == 1 and one or many)
end

local function gold(copper)
  return Theme.shortMoney(copper)
end

local function buildRow(row, width)
  row.icon = Theme.icon(row, 46)
  Theme.place(row.icon, row, 10, 10)
  row.icon:SetDungeon()
  row.name = Theme.text(row, 16, "text", width - 68 - 10, true)
  row.name:SetMaxLines(2)
  row.about = Theme.text(row, 14, "secondary", width - 68 - 118)
  row.gph = Theme.text(row, 16, "profit", 104, false, "RIGHT")
  row:SetScript("OnClick", function(self)
    list.selected, offset = self.item.key, 0
    request()
  end)
end

local function fillRow(row, item)
  row.name:SetText(item.name)
  row.about:SetText(item.finished == 0 and "None finished" or
    count(item.finished, "run", "runs") .. ", " .. ns.Format.duration(item.done))
  row.gph:SetText(item.gph and gold(item.gph) .. "/h" or "Too few runs")
  Theme.color(row.gph, not item.gph and "secondary" or item.gph < 0 and "warn" or "profit")
  local tall = row.name:GetStringHeight()
  local top = math.max(4, math.floor((ROW_HEIGHT - tall - 19) / 2))
  Theme.place(row.name, row, 68, top)
  Theme.place(row.gph, row, list.frame:GetWidth() - 114, top + tall + 1)
  Theme.place(row.about, row, 68, top + tall + 2)
end

local function buildLine(index, width)
  local top = 32 + (index - 1) * LINE
  local edge = w.card:CreateTexture(nil, "ARTWORK")
  edge:SetColorTexture(Theme.rgb("line"))
  edge:SetSize(width - 24, 1)
  Theme.place(edge, w.card, 12, top)
  local mark = w.card:CreateTexture(nil, "ARTWORK")
  local color = ROWS[index][2]
  if type(color) == "number" then
    local r, g, b = C_Item.GetItemQualityColor(color)
    mark:SetColorTexture(r, g, b)
  else
    mark:SetColorTexture(Theme.rgb(color))
  end
  mark:SetSize(12, 12)
  Theme.place(mark, w.card, 12, top + 8)
  local line = { label = Theme.text(w.card, 16, "text", 190), count = Theme.text(w.card, 15, "secondary", 60, false, "RIGHT"),
    value = Theme.text(w.card, 16, "text", 120, false, "RIGHT") }
  line.label:SetText(ROWS[index][1])
  Theme.place(line.label, w.card, 34, top + 5)
  Theme.place(line.count, w.card, width - 206, top + 5)
  Theme.place(line.value, w.card, width - 132, top + 5)
  return line
end

local function buildRun(width)
  local row = CreateFrame("Frame", nil, detail)
  row:SetSize(width, RUN_HEIGHT)
  Theme.place(row, detail, 0, 0)
  row.when = Theme.text(row, 15, "text", 216)
  Theme.place(row.when, row, 0, 2)
  row.about = Theme.text(row, 14, "secondary", 216)
  Theme.place(row.about, row, 0, 21)
  row.gold = Theme.text(row, 16, "text", 100, false, "RIGHT")
  Theme.place(row.gold, row, width - 218, 10)
  row.change = Theme.button(row, 74, 32, "control", "Change", function()
    ns.DungeonRuns.change(row.entry.run)
  end)
  Theme.place(row.change, row, width - 110, 5)
  row.remove = Theme.button(row, 30, 32, "plain", "X", function()
    ns.DungeonRuns.remove(row.entry.run, row.entry.list)
  end)
  Theme.place(row.remove, row, width - 30, 5)
  return row
end

local function build()
  window = Theme.window("CoinwiseDungeons", WIDTH, LEAST, "dungeons", { "CENTER", 0, 0 })
  tinsert(UISpecialFrames, "CoinwiseDungeons")
  local title = Theme.text(window, 22, "accent", 300)
  title:SetText("Dungeon runs")
  Theme.place(title, window, PAD, 20)
  local close = Theme.button(window, 32, 32, "plain", "X", function() window:Hide() end)
  Theme.place(close, window, WIDTH - 46, 14)

  local left, x, right = Theme.split(WIDTH, PAD)
  w.listTitle = Theme.text(window, 18, "text", left)
  w.listTitle:SetText("Best gold per hour first")
  Theme.place(w.listTitle, window, PAD, TOP)
  list = Theme.list(window, left, ROW_HEIGHT, DUNGEONS, buildRow, fillRow)
  w.start = Theme.button(window, left, 42, "accent", "Start", ns.DungeonRuns.start)
  w.foot = Theme.text(window, 15, "secondary", left, true)
  w.foot:SetText("Unsold loot is an estimate. Only what you received counts. Repairs are subtracted.")
  w.empty = Theme.text(window, 18, "secondary", WIDTH - 2 * PAD, true)

  detail = CreateFrame("Frame", nil, window)
  detail:SetSize(right, LEAST - TOP)
  Theme.place(detail, window, x, TOP)
  flow = Theme.flow(detail, 0)
  w.icon = Theme.icon(detail, 50)
  Theme.place(w.icon, detail, 0, 0)
  w.icon:SetDungeon()
  w.name = Theme.text(detail, 20, "text", right - 64, true)
  w.name:SetMaxLines(2)
  Theme.place(w.name, detail, 64, 3)
  w.about = Theme.text(detail, 15, "secondary", right - 64)
  w.figures = Theme.figuresCard(detail, right, { "Gold per run", "Time per run", "Gold per hour" })
  w.card = Theme.card(detail, right, 100)
  w.cardTitle = Theme.text(w.card, 16, "accent", right - 24)
  w.cardTitle:SetText("What an average run brings")
  Theme.place(w.cardTitle, w.card, 12, 8)
  for i = 1, #ROWS do w.lines[i] = buildLine(i, right) end
  w.notes = Theme.text(w.card, 14, "secondary", right - 24, true)
  Theme.place(w.notes, w.card, 12, 36 + #ROWS * LINE)
  w.runsTitle = Theme.text(detail, 16, "text", right - 100)
  w.undo = Theme.button(detail, 90, 26, "control", "Undo", ns.DungeonRuns.undo)
  for i = 1, RUNS do w.runs[i] = buildRun(right) end

  detail:EnableMouseWheel(true)
  detail:SetScript("OnMouseWheel", function(_, delta)
    offset = offset - delta
    request()
  end)
  window:SetScript("OnHide", ns.DungeonRuns.forgetRemoved)
  request = Theme.watch(window, View.draw, 30)
  ns.Events.listen("DUNGEON_UPDATED", request)
end

local function tenth(n)
  return n > 0 and ("%.1f"):format(n) or ""
end

local function fillLine(line, value, n)
  line.count:SetText(n and tenth(n) or "")
  local empty = value == 0 and (n and n > 0 and "No price" or "None")
  line.value:SetText(empty or gold(value))
  Theme.color(line.value, empty and "secondary" or value < 0 and "warn" or "text")
end

local function notes(item)
  local parts = {}
  if item.sold > 0 then parts[1] = "Already sold: " .. gold(item.sold) .. " a run." end
  if item.boe > 0 then
    parts[#parts + 1] = "BoE items: " .. tenth(math.max(0.1, item.boe)) .. " a run" ..
      (item.boeValue > 0 and ", " .. gold(item.boeValue) .. " of the gold." or ", no price.")
  end
  if item.count[4] > 0 then parts[#parts + 1] = "Without epics: " .. gold(item.gold - item.value[4]) .. " a run." end
  if item.unpriced > 0 then
    parts[#parts + 1] = "Items without a price: " .. tenth(math.max(0.1, item.unpriced)) .. " a run."
  end
  if item.missing then
    parts[#parts + 1] = count(item.missing, "unfinished run is", "unfinished runs are") .. " not included."
  end
  return table.concat(parts, "\n")
end

local function when(t)
  local ago = ns.App.day() - ns.App.day(t)
  if ago == 0 then return "Today" end
  if ago == 1 then return "Yesterday" end
  return tonumber(date("%d", t)) .. " " .. date("%b", t)
end

local function fillRun(row, item, entry)
  local run, worth = entry.run, entry.worth
  row.entry = entry
  row.when:SetText(when(run.start) .. ", " .. ns.Format.duration(ns.Runs.seconds(run, run.leftAt or run.last)) ..
    (entry.char ~= UnitName("player") and ", " .. entry.char or ""))
  local about = { STATE[run.state] }
  if item.mixed then about[2] = run.size == 1 and "solo" or run.size .. " players" end
  local text = table.concat(about, ", ")
  if worth.count[4] > 0 then text = text .. ", " .. (worth.epicBoE and "epic BoE" or "epic") end
  row.about:SetText(text)
  row.gold:SetText(gold(math.floor(worth.total)))
end

local function drawDetail(item)
  w.name:SetText(item.name)
  local tall = w.name:GetStringHeight()
  Theme.place(w.about, detail, 64, 3 + tall + 3)
  flow.y = 39 + tall
  w.about:SetText(count(item.finished, "finished run", "finished runs") .. " in 30 days" ..
    (item.other > 0 and ", " .. item.other .. " not finished" or ""))
  local some = item.finished > 0
  w.figures:SetAmounts({ some and item.gold or "None yet", some and ns.Format.duration(item.done) or "None yet",
    item.gph or "Too few runs" }, 3)
  flow.put(w.figures, Theme.FIGURES_HEIGHT, 10)
  w.card:SetShown(some)
  if some then
    fillLine(w.lines[1], item.coin)
    fillLine(w.lines[2], item.value.other)
    for quality = 2, 4 do fillLine(w.lines[quality + 1], item.value[quality], item.count[quality]) end
    fillLine(w.lines[6], -item.repair)
    w.notes:SetText(notes(item))
    local height = 36 + #ROWS * LINE + (w.notes:GetText() and w.notes:GetStringHeight() + 8 or 0)
    w.card:SetHeight(height)
    flow.put(w.card, height, 12)
  end
end

local function drawRuns(item)
  offset = math.max(0, math.min(offset, #item.runs - RUNS))
  local removed = ns.DungeonRuns.removed()
  w.undo:SetShown(removed)
  if removed then Theme.place(w.undo, detail, detail:GetWidth() - 90, flow.y - 2) end
  local title = removed and "Run removed" or "Last runs"
  if not removed and #item.runs > RUNS then title = title .. ", scroll for more" end
  w.runsTitle:SetText(title)
  flow.put(w.runsTitle, w.runsTitle:GetStringHeight(), 8)
  for i, row in ipairs(w.runs) do
    local entry = item.runs[offset + i]
    row:SetShown(entry ~= nil)
    if entry then
      fillRun(row, item, entry)
      flow.put(row, RUN_HEIGHT)
    end
  end
end

function View.draw()
  local item = list.set(ns.DungeonRuns.dungeons())
  local current, removed = ns.DungeonRuns.current(), ns.DungeonRuns.removed()
  local left = (Theme.split(WIDTH, PAD))
  w.listTitle:SetShown(item ~= nil)
  list.frame:SetShown(item ~= nil)
  detail:SetShown(item ~= nil or removed)
  for _, region in ipairs({ w.icon, w.name, w.about, w.figures, w.card }) do region:SetShown(item ~= nil) end
  w.empty:SetShown(item == nil)
  w.empty:SetText(current and "Your first run is being timed." or "Enter a dungeon and Coinwise starts by itself.")
  Theme.place(w.empty, window, PAD, TOP)

  local height = item and LEAST or 220
  if item then
    drawDetail(item)
    drawRuns(item)
    height = math.max(LEAST, TOP + flow.y + PAD - 6)
  elseif removed then
    flow.y = 40
    drawRuns({ runs = {} })
  end
  detail:SetHeight(height - TOP)
  window:SetHeight(height)
  Theme.place(list.frame, window, PAD, TOP + 30)

  w.start:SetActive(ns.DungeonRuns.inside() and not current)
  w.start:SetLabel(current and not current.state and "Run going" or "Start")
  local foot = w.foot:GetStringHeight()
  Theme.place(w.start, window, PAD, height - PAD - 42)
  w.foot:SetShown(item ~= nil)
  Theme.place(w.foot, window, PAD, height - PAD - 42 - 8 - foot)
  list.frame:SetWidth(left)
  window:SetScale(math.min(1, (UIParent:GetHeight() - 20) / height))
end

-- Opens the window on one dungeon.
function View.show(key)
  if not window then build() end
  list.selected, offset = key, 0
  window:Show()
  request()
end

function View.toggle()
  if not window then build() end
  if window:IsShown() then return window:Hide() end
  window:Show()
end
