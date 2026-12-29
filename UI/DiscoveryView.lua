local _, ns = ...

local Theme = ns.Theme

local PAD = 18
local CROWD = { few = "Few are listed, so there is little competition.",
  some = "Some are listed, about as many as usual.", many = "Many are listed, so expect competition." }

local w = {}
local list, redraw, cache, current, message

local function per(find)
  if find.kind == "mob" then return "per looted corpse" end
  if find.kind == "scarce" and not find.play then return "per item" end
  return "for the batch"
end

local function canPin(find)
  return find.place ~= nil and find.place.x ~= nil
end

local function canCraft(find)
  return find.play ~= nil and find.play.recipeID ~= nil
end

local function act()
  if not current then return end
  if canCraft(current) then
    local ok, text = ns.Professions.craft(current.play.recipeID, current.play.qty)
    if ok then ns.Events.fire("PLAN_STARTED", current.play, "craft") end
    message = ok and "Crafting started." or text
  else
    local ok, text = ns.Buyer.openNative(current.itemID)
    message = ok and "Shown in the auction house." or text
  end
  redraw()
end

local function pin()
  if not current then return end
  message = ns.Waypoint.set(current.place) and "Pin set on your map." or "A pin could not be set there."
  redraw()
end

local function build(page, width, height, request)
  redraw = request
  local left, x, detail = Theme.split(width, PAD)
  w.title = Theme.text(page, 20, "text", left)
  w.title:SetText("Discoveries")
  Theme.place(w.title, page, PAD, 4)
  w.sub = Theme.text(page, 15, "secondary", left, true)
  w.sub:SetText("From your own scans, loot and vendor visits")
  Theme.place(w.sub, page, PAD, 32)
  local rows = math.max(3, math.floor((height - 74 - 38) / 90))
  list = Theme.list(page, left, 84, rows, function(row, rowWidth)
    row.icon = Theme.icon(row, 46)
    Theme.place(row.icon, row, 10, 19)
    row.title = Theme.text(row, 16, "text", rowWidth - 78, true)
    row.title:SetMaxLines(2)
    row.gain = Theme.text(row, 16, "profit", 114, false, "RIGHT")
    row.per = Theme.text(row, 14, "secondary", rowWidth - 78 - 118)
    row:SetScript("OnClick", function(self)
      list.selected, message = self.item.key, nil
      redraw()
    end)
  end, function(row, find)
    row.icon:SetItem(find.itemID)
    row.title:SetText(find.title)
    Theme.setGain(row.gain, find.gain)
    row.per:SetText(per(find))
    local tall = row.title:GetStringHeight()
    local top = math.floor((84 - tall - 22) / 2)
    Theme.place(row.title, row, 68, top)
    Theme.place(row.per, row, 68, top + tall + 5)
    Theme.place(row.gain, row, row:GetWidth() - 124, top + tall + 4)
  end)
  Theme.place(list.frame, page, PAD, 74)

  local panel = CreateFrame("Frame", nil, page)
  panel:SetSize(detail, height)
  Theme.place(panel, page, x, 0)
  w.detail, w.flow = panel, Theme.flow(panel, 0)
  w.icon = Theme.icon(panel, 60)
  Theme.place(w.icon, panel, 0, 0)
  w.head = Theme.text(panel, 20, "text", detail - 74, true)
  w.head:SetMaxLines(4)
  w.worth = Theme.card(panel, detail, 62)
  w.per = Theme.text(w.worth, 15, "secondary", detail - 24)
  Theme.place(w.per, w.worth, 12, 9)
  w.gain = Theme.text(w.worth, 21, "profit", detail - 24)
  Theme.place(w.gain, w.worth, 12, 31)
  w.why = Theme.text(panel, 16, "text", detail, true)
  w.why:SetMaxLines(9)
  w.sure = Theme.text(panel, 16, "text", detail, true)
  w.evidence = Theme.text(panel, 15, "secondary", detail, true)
  w.crowd = Theme.text(panel, 15, "secondary", detail, true)
  w.message = Theme.text(panel, 15, "accent", detail, true)
  Theme.place(w.message, panel, 0, height - 108)
  w.act = Theme.button(panel, 220, 48, "accent", "", act)
  Theme.place(w.act, panel, 0, height - 66)
  w.pin = Theme.button(panel, 130, 48, "control", "Pin on map", pin)
  Theme.place(w.pin, panel, 230, height - 66)
  w.none = Theme.text(page, 17, "secondary", detail, true)
  w.none:SetText("Nothing found yet. This fills up as you scan on several days, loot creatures, visit vendors and " ..
    "open your profession windows.")
  Theme.place(w.none, page, x, 6)
end

local function draw()
  local P = ns.App.pricing()
  if not cache then
    cache = ns.App.discoveries()
    for _, find in ipairs(cache) do find.key = find.kind .. ":" .. find.itemID .. ":" .. find.title end
  end
  current = list.set(cache)
  w.detail:SetShown(current ~= nil)
  w.none:SetShown(current == nil)
  if not current then return end

  Theme.name(P, current.itemID)
  local flow = w.flow
  w.icon:SetItem(current.itemID)
  w.head:SetText(current.title)
  local tall = w.head:GetStringHeight()
  Theme.place(w.head, w.detail, 74, math.max(0, math.floor((60 - tall) / 2)))
  local profession = current.play and current.play.profession
  w.per:SetText("Estimated profit " .. per(current) .. (profession and ", " .. profession or ""))
  Theme.setGain(w.gain, current.gain)
  flow.y = math.max(60, tall) + 12
  flow.put(w.worth, 62, 12)
  flow.say(w.why, Theme.coins(current.why), 12)
  flow.say(w.sure, Theme.coins(ns.Deals.sure(P, current.itemID, current.confidence)), 8)
  flow.say(w.crowd, CROWD[current.crowd], 8)
  flow.say(w.evidence, "Evidence: " .. current.evidence .. ".")
  local craft, open = canCraft(current), ns.Scanner.isOpen()
  w.act:SetLabel(craft and ("Craft " .. current.play.qty) or (open and "Open item" or "Auction house is closed"))
  w.act:SetActive(craft or open)
  w.pin:SetShown(canPin(current))
  w.message:SetText(message or "")
end

ns.Events.listen("DATA_CHANGED", function() cache = nil end)

ns.AuctionView.addTab({ title = "Discoveries", build = build, draw = draw })
