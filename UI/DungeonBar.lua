local _, ns = ...

local Theme = ns.Theme
local Bar = {}
ns.DungeonBar = Bar

local WIDTH, HEIGHT, TEXT, BUTTONS, SPACE = 660, 80, 188, 430, 10
local window
local w = {}

local function build()
  local Runs = ns.DungeonRuns
  -- Under the farm tracker, which may be up as well.
  window = Theme.window("CoinwiseDungeonBar", WIDTH, HEIGHT, "dungeonbar", { "TOP", 0, -210 })
  w.icon = Theme.icon(window, 44)
  Theme.place(w.icon, window, 14, 18)
  w.icon:SetDungeon()
  w.gph = Theme.text(window, 20, "profit", 120)
  Theme.place(w.gph, window, 68, 28)
  w.name = Theme.text(window, 16, "text", BUTTONS - TEXT - 8, true)
  w.name:SetMaxLines(2)
  w.looted = Theme.text(window, 14, "secondary", BUTTONS - TEXT - 8)
  w.unpriced = Theme.text(window, 14, "secondary", BUTTONS - TEXT - 8)
  w.complete = Theme.button(window, 104, 44, "accent", "Complete", Runs.complete)
  Theme.place(w.complete, window, BUTTONS, 18)
  w.early = Theme.button(window, 104, 44, "control", "Left early", Runs.early)
  Theme.place(w.early, window, BUTTONS + 110, 18)
  w.goOn = Theme.button(window, 214, 44, "control", "Not finished yet", Runs.goOn)
  Theme.place(w.goOn, window, BUTTONS, 18)
  w.start = Theme.button(window, 214, 44, "accent", "Start", Runs.start)
  Theme.place(w.start, window, BUTTONS, 18)
  w.leave = Theme.button(window, 28, 44, "plain", "X", Runs.leave)
  Theme.place(w.leave, window, WIDTH - 10, 18)
  Bar.request = Theme.watch(window, Bar.draw, 1)
end

-- Keeps clear of the farm tracker, wherever either was dragged.
local function moveClear()
  local farm = ns.TrackerBar.window
  if not farm or not farm:IsShown() or IsMouseButtonDown() then return end
  local x, y, width, height = window:GetRect()
  local farmX, farmY, farmWidth, farmHeight = farm:GetRect()
  if not x or not farmX then return end
  if x >= farmX + farmWidth or farmX >= x + width or y >= farmY + farmHeight or farmY >= y + height then return end
  local below = farmY - height - SPACE
  window:ClearAllPoints()
  window:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, below >= 0 and below or farmY + farmHeight + SPACE)
end

function Bar.draw()
  local live = ns.DungeonRuns.live()
  if not live and not ns.DungeonRuns.inside() then return window:Hide() end
  local state = live and live.run.state
  -- A run you have left can be ended at once.
  local left = live ~= nil and not ns.DungeonRuns.inside()
  w.leave:SetShown(left)
  window:SetWidth(left and WIDTH + 28 or WIDTH)
  w.complete:SetShown(live ~= nil and not state)
  w.early:SetShown(live ~= nil and not state)
  w.goOn:SetShown(state ~= nil)
  w.start:SetShown(live == nil)
  w.gph:SetText(live and Theme.shortMoney(live.gph) .. "/h" or "")
  Theme.color(w.gph, live and live.gph < 0 and "warn" or "profit")
  if live then
    local ending = state == "done" and "Done, " or state == "early" and "Left, " or ""
    w.name:SetText((live.run.name or "Dungeon") .. ", run " .. live.number)
    w.looted:SetText(ending .. ns.Format.duration(live.seconds) .. ". Looted " .. Theme.shortMoney(live.looted))
  else
    w.name:SetText("No run going")
    w.looted:SetText("Start one here.")
  end
  local unpriced = live and live.unpriced or 0
  w.unpriced:SetText(unpriced > 0 and ns.Format.unpriced(unpriced) or "")
  local tall, more = w.name:GetStringHeight(), unpriced > 0 and 17 or 0
  local top = math.floor((HEIGHT - tall - 19 - more) / 2)
  Theme.place(w.name, window, TEXT, top)
  Theme.place(w.looted, window, TEXT, top + tall + 2)
  Theme.place(w.unpriced, window, TEXT, top + tall + 19)
  moveClear()
end

ns.Events.listen("DUNGEON_UPDATED", function()
  if not ns.DungeonRuns.inside() and not ns.DungeonRuns.current() then
    if window then window:Hide() end
    return
  end
  if not window then build() end
  if window:IsShown() then return Bar.request() end
  window:Show()
end)

-- The farm tracker was loaded first, so it is up by now.
ns.Events.listen("SESSION_UPDATED", function()
  if window and window:IsShown() then Bar.request() end
end)
