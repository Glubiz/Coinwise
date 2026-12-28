local _, ns = ...

local Theme = ns.Theme

local PAD = 20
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
  local left = math.floor(width * 0.4)
  local detail = width - left - 2 * PAD
  w.title = Theme.text(page, 20, "text", left - 2 * PAD)
  w.title:SetText("Discoveries")
  Theme.place(w.title, page, PAD, 10)
  w.sub = Theme.text(page, 14, "secondary", left - 2 * PAD, true)
  w.sub:SetText("Found in your own scans, loot and vendor visits")
  Theme.place(w.sub, page, PAD, 36)
  local rows = math.max(3, math.floor((height - 76 - 30) / 66))
  list = Theme.list(page, left - 2 * PAD, 60, rows, function(row, rowWidth)
    row.title = Theme.text(row, 15, "text", rowWidth - 130, true)
    row.title:SetMaxLines(2)
    Theme.place(row.title, row, 10, 10)
    row.gain = Theme.text(row, 16, "accent", 100, false, "RIGHT")
    Theme.place(row.gain, row, rowWidth - 110, 10)
    row.per = Theme.text(row, 13, "secondary", 100, false, "RIGHT")
    Theme.place(row.per, row, rowWidth - 110, 32)
    row:SetScript("OnClick", function(self)
      list.selected, message = self.item.key, nil
      redraw()
    end)
  end, function(row, find)
    row.title:SetText(find.title)
    row.gain:SetText(Theme.gain(find.gain))
    row.per:SetText(per(find))
  end)
  Theme.place(list.frame, page, PAD, 76)

  local panel = CreateFrame("Frame", nil, page)
  panel:SetSize(detail, height)
  Theme.place(panel, page, left + PAD, 0)
  w.detail = panel
  w.head = Theme.text(panel, 22, "text", detail, true)
  w.head:SetMaxLines(3)
  Theme.place(w.head, panel, 0, 10)
  w.gain = Theme.text(panel, 28, "accent", detail)
  Theme.place(w.gain, panel, 0, 92)
  w.why = Theme.text(panel, 16, "text", detail, true)
  w.why:SetMaxLines(8)
  Theme.place(w.why, panel, 0, 132)
  w.evidence = Theme.text(panel, 14, "secondary", detail, true)
  Theme.place(w.evidence, panel, 0, 300)
  w.sure = Theme.text(panel, 14, "secondary", detail, true)
  Theme.place(w.sure, panel, 0, 340)
  w.crowd = Theme.text(panel, 14, "secondary", detail, true)
  Theme.place(w.crowd, panel, 0, 384)
  w.message = Theme.text(panel, 15, "accent", detail, true)
  Theme.place(w.message, panel, 0, height - 98)
  w.act = Theme.button(panel, 200, 46, "accent", "", act)
  Theme.place(w.act, panel, 0, height - 58)
  w.pin = Theme.button(panel, 140, 46, "control", "Pin on map", pin)
  Theme.place(w.pin, panel, 210, height - 58)
  w.none = Theme.text(page, 17, "secondary", detail, true)
  w.none:SetText("Nothing found yet. This fills up as you scan on several days, loot creatures, visit vendors and " ..
    "open your profession windows.")
  Theme.place(w.none, page, left + PAD, 40)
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
  w.head:SetText(current.title)
  w.gain:SetText("about " .. Theme.gain(current.gain) .. " " .. per(current))
  w.why:SetText(current.why)
  w.evidence:SetText("Based on " .. current.evidence .. ".")
  w.sure:SetText(ns.Deals.sure(P, current.itemID, current.confidence))
  w.crowd:SetText(CROWD[current.crowd])
  local craft, open = canCraft(current), ns.Scanner.isOpen()
  w.act:SetLabel(craft and ("Craft " .. current.play.qty) or (open and "Open item" or "Auction house is closed"))
  w.act:SetActive(craft or open)
  w.pin:SetShown(canPin(current))
  w.message:SetText(message or "")
end

ns.Events.listen("DATA_CHANGED", function() cache = nil end)

ns.AuctionView.addTab({ title = "Discoveries", build = build, draw = draw })
