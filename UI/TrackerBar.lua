local _, ns = ...

local Theme = ns.Theme
local Bar = {}
ns.TrackerBar = Bar

local EARLY_SECONDS = 600
local window
local w = {}

local function build()
  window = Theme.window("CoinwiseTracker", 440, 72, "tracker", { "TOP", 0, -120 })
  w.gph = Theme.text(window, 22, "accent", 134)
  w.early = Theme.text(window, 13, "secondary", 134)
  Theme.place(w.early, window, 14, 48)
  w.name = Theme.text(window, 16, "text", 156)
  Theme.place(w.name, window, 154, 17)
  w.looted = Theme.text(window, 14, "secondary", 156)
  Theme.place(w.looted, window, 154, 40)
  w.pause = Theme.button(window, 58, 44, "control", "Pause", ns.LootTracker.pause)
  Theme.place(w.pause, window, 316, 14)
  w.stop = Theme.button(window, 52, 44, "control", "Stop", ns.LootTracker.stop)
  Theme.place(w.stop, window, 378, 14)
  Theme.watch(window, Bar.draw, 1)
end

function Bar.draw()
  local session, farm = ns.LootTracker.session, ns.LootTracker.farm
  if not session then return end
  local stats = session:stats(ns.App.pricing(), time())
  local early = stats.seconds < EARLY_SECONDS
  w.gph:SetText(ns.Format.money(stats.gph) .. "/h")
  Theme.color(w.gph, early and "secondary" or "accent")
  Theme.place(w.gph, window, 14, early and 16 or 24)
  w.early:SetText(early and "Early figure" or "")
  w.name:SetText(farm.name)
  local state = session.pausedAt and "Paused" or ns.Format.duration(stats.seconds)
  w.looted:SetText(state .. ", " .. ns.Format.money(stats.value) .. " looted")
  w.pause:SetLabel(session.pausedAt and "Resume" or "Pause")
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
