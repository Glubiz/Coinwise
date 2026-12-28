local _, ns = ...

local Theme = ns.Theme
local Bar = {}
ns.TrackerBar = Bar

local EARLY_SECONDS = 600
local window
local w = {}

local function build()
  window = Theme.window("CoinwiseTracker", 552, 80, "tracker", { "TOP", 0, -120 })
  Bar.window = window
  w.icon = Theme.icon(window, 44)
  Theme.place(w.icon, window, 14, 18)
  w.gph = Theme.text(window, 20, "profit", 124)
  w.early = Theme.text(window, 14, "secondary", 124)
  w.name = Theme.text(window, 16, "text", 212, true)
  w.name:SetMaxLines(2)
  w.looted = Theme.text(window, 14, "secondary", 212)
  w.unpriced = Theme.text(window, 14, "secondary", 212)
  w.time = Theme.text(window, 14, "secondary", 124)
  w.pause = Theme.button(window, 70, 44, "control", "Pause", ns.LootTracker.pause)
  Theme.place(w.pause, window, 414, 18)
  w.stop = Theme.button(window, 52, 44, "control", "Stop", ns.LootTracker.stop)
  Theme.place(w.stop, window, 488, 18)
  Theme.watch(window, Bar.draw, 1)
end

function Bar.draw()
  local session, farm = ns.LootTracker.session, ns.LootTracker.farm
  if not session then return end
  local stats = session:stats(ns.App.pricing(), time())
  local early = stats.seconds < EARLY_SECONDS
  local drop = farm.drops[1]
  if drop then w.icon:SetItem(drop) else w.icon:SetCoin() end
  w.gph:SetText(Theme.shortMoney(stats.gph) .. "/h")
  Theme.color(w.gph, early and "secondary" or "profit")
  Theme.place(w.gph, window, 68, early and 12 or 20)
  Theme.place(w.early, window, 68, 38)
  w.early:SetText(early and "Early figure" or "")
  w.time:SetText(session.forDungeon and "In a dungeon" or session.pausedAt and "Paused" or ns.Format.duration(stats.seconds))
  Theme.place(w.time, window, 68, early and 56 or 46)
  w.name:SetText(farm.name)
  w.looted:SetText(Theme.coins(ns.Format.split(stats.coin, stats.loot)))
  w.unpriced:SetText(stats.unpriced > 0 and ns.Format.unpriced(stats.unpriced) or "")
  local tall, more = w.name:GetStringHeight(), stats.unpriced > 0 and 17 or 0
  local top = math.floor((80 - tall - 19 - more) / 2)
  Theme.place(w.name, window, 196, top)
  Theme.place(w.looted, window, 196, top + tall + 2)
  Theme.place(w.unpriced, window, 196, top + tall + 19)
  w.pause:SetLabel(session.pausedAt and not session.forDungeon and "Resume" or "Pause")
end

ns.Events.listen("SESSION_UPDATED", function()
  if not ns.LootTracker.session then
    if window then window:Hide() end
    return
  end
  if not window then build() end
  if window:IsShown() then return Bar.draw() end
  window:Show()
end)
