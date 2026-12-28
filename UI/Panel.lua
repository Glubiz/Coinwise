local _, ns = ...

local Theme = ns.Theme
local Panel = {}
ns.Panel = Panel

local WIDTH, PAD = 410, 18
local CONTENT = WIDTH - 2 * PAD
local GAIN = 134
local COOLDOWNS, NEXT, FARMS, TRIES, READY = 2, 3, 3, 3, 3
local TIMES = { { 30, "30 min" }, { 60, "1 hour" }, { 120, "2 hours" } }
local MODES = { "town", "farm" }

local window, request, flow
local w = { times = {}, cooldowns = {}, steps = {}, next = {}, farms = {}, tries = {}, ready = {} }
local message

local function say(text)
  message = text
  request()
end

local function pin(farm)
  say(ns.Waypoint.set(farm) and "Pin set on your map." or "A pin could not be set there.")
end

local function start(farm)
  local ok, text = ns.LootTracker.start(farm)
  say(ok and nil or text)
end

local function craft(play, n)
  local ok, text = ns.Professions.craft(play.recipeID, n)
  if ok then ns.Events.fire("PLAN_STARTED", play, "craft") end
  say(ok and "Crafting started." or text)
end

local function setting(key, value)
  ns.App.db.settings[key] = value
  message = nil
  request()
end

-- A divider, an icon, a title and a detail. `right` is the room kept free beside the title for what stands there;
-- a wide detail runs on below it.
local function row(size, right, wideDetail)
  local frame = CreateFrame("Frame", nil, window)
  Theme.place(frame, window, 0, 0)
  frame.line = frame:CreateTexture(nil, "BACKGROUND")
  frame.line:SetColorTexture(Theme.rgb("line"))
  frame.line:SetSize(CONTENT, 1)
  Theme.place(frame.line, frame, 0, 0)
  frame.icon = Theme.icon(frame, size)
  Theme.place(frame.icon, frame, 0, 8)
  frame.left = size + 12
  local room = CONTENT - frame.left
  frame.title = Theme.text(frame, 17, "text", room - right, true)
  frame.title:SetMaxLines(6)
  frame.detail = Theme.text(frame, 15, "secondary", wideDetail and room or room - right, true)
  frame.below = wideDetail and 40 or 0
  return frame
end

-- Sets the detail under the title, centres short text on the icon, and places the row.
local function putRow(frame)
  local title, detail = frame.title:GetStringHeight(), frame.detail:GetStringHeight()
  local size = frame.icon:GetHeight()
  local top = 8
  if frame.below == 0 then top = top + math.max(0, math.floor((size - title - detail - 2) / 2)) end
  Theme.place(frame.title, frame, frame.left, top)
  local under = math.max(top + title + 2, frame.below)
  Theme.place(frame.detail, frame, frame.left, under)
  local height = math.max(8 + size, under + detail) + 8
  frame:SetSize(CONTENT, height)
  flow.put(frame, height)
end

local function stepRow()
  local frame = row(42, 86)
  frame.act = Theme.button(frame, 78, 42, "accent", "")
  Theme.place(frame.act, frame, CONTENT - 78, 8)
  return frame
end

local function farmButtons()
  local frame = row(42, 138, true)
  frame.pin = Theme.button(frame, 56, 32, "control", "Pin")
  Theme.place(frame.pin, frame, CONTENT - 130, 6)
  frame.act = Theme.button(frame, 68, 32, "accent", "Start")
  Theme.place(frame.act, frame, CONTENT - 68, 6)
  return frame
end

local function build()
  window = Theme.window("CoinwisePanel", WIDTH, 400, "panel", { "RIGHT", -40, 0 })
  tinsert(UISpecialFrames, "CoinwisePanel")
  flow = Theme.flow(window, PAD)

  w.title = Theme.text(window, 22, "accent", 120)
  w.title:SetText("Coinwise")
  Theme.place(w.title, window, PAD, 14)
  w.close = Theme.button(window, 28, 28, "plain", "X", function() window:Hide() end)
  Theme.place(w.close, window, WIDTH - 38, 11)
  w.age = Theme.text(window, 15, "secondary", CONTENT - 146, false, "RIGHT")
  Theme.place(w.age, window, PAD + 120, 18)
  w.scan = Theme.scanWidget(window, CONTENT)
  Theme.place(w.scan.button, window, PAD, 48)
  for i, choice in ipairs(TIMES) do
    w.times[i] = Theme.button(window, 76, 36, "tab", choice[2], function() setting("minutes", choice[1]) end)
    Theme.place(w.times[i], window, PAD + CONTENT - (4 - i) * 82 + 6, 48)
  end
  w.modes = Theme.tabs(window, { "In town", "Farming" }, (CONTENT - 6) / 2, 42,
    function(i) setting("mode", MODES[i]) end)

  for i = 1, COOLDOWNS do w.cooldowns[i] = stepRow() end
  w.head = CreateFrame("Frame", nil, window)
  Theme.place(w.head, window, 0, 0)
  w.head.icon = Theme.icon(w.head, 60)
  Theme.place(w.head.icon, w.head, 0, 0)
  w.head.title = Theme.text(w.head, 21, "text", CONTENT - 74, true)
  w.head.title:SetMaxLines(5)
  w.head.detail = Theme.text(w.head, 16, "secondary", CONTENT - 74, true)
  w.figures = Theme.figuresCard(window, CONTENT)
  w.note = Theme.text(window, 15, "secondary", CONTENT, true)
  for i = 1, 3 do w.steps[i] = stepRow() end
  w.why = Theme.text(window, 15, "secondary", CONTENT, true)
  w.sure = Theme.text(window, 16, "text", CONTENT, true)
  w.empty = Theme.text(window, 17, "secondary", CONTENT, true)
  w.nextTitle = Theme.text(window, 17, "accent", CONTENT)
  for i = 1, NEXT do
    local line = row(38, GAIN + 6)
    line.gain = Theme.text(line, 18, "profit", GAIN, false, "RIGHT")
    Theme.place(line.gain, line, CONTENT - GAIN, 17)
    w.next[i] = line
  end
  w.readyTitle = Theme.text(window, 17, "accent", CONTENT)
  for i = 1, READY do
    local line = row(38, GAIN + 6)
    line.gain = Theme.text(line, 18, "profit", GAIN, false, "RIGHT")
    Theme.place(line.gain, line, CONTENT - GAIN, 17)
    w.ready[i] = line
  end
  w.readyMore = Theme.text(window, 15, "secondary", CONTENT)
  w.keep = Theme.button(window, CONTENT, 36, "control", "Keep back", function() ns.KeepView.toggle() end)
  w.farmTitle = Theme.text(window, 17, "accent", CONTENT)
  for i = 1, FARMS do w.farms[i] = farmButtons() end
  w.tryTitle = Theme.text(window, 17, "accent", CONTENT)
  for i = 1, TRIES do w.tries[i] = farmButtons() end
  w.here = Theme.button(window, (CONTENT - 6) / 2, 42, "control", "Start here", function() start(nil) end)
  w.dungeons = Theme.button(window, (CONTENT - 6) / 2, 42, "control", "Dungeons",
    function() ns.DungeonView.toggle() end)
  w.message = Theme.text(window, 16, "accent", CONTENT, true)
  w.half = Theme.text(window, 16, "warn", CONTENT, true)

  request = Theme.watch(window, Panel.draw, 30)
  w.scan.changed = request
end

local function hideAll()
  for _, key in ipairs({ "head", "figures", "note", "why", "sure", "empty", "nextTitle", "farmTitle", "tryTitle",
    "here", "dungeons", "message", "half", "readyTitle", "readyMore" }) do
    w[key]:Hide()
  end
  for _, group in ipairs({ w.cooldowns, w.steps, w.next, w.farms, w.tries, w.ready }) do
    for _, region in ipairs(group) do region:Hide() end
  end
end

local function header()
  local settings = ns.App.db.settings
  local age, color = Theme.age()
  w.age:SetText(age)
  Theme.color(w.age, color)
  w.scan:update()
  for i, button in ipairs(w.times) do
    button:SetStyle(TIMES[i][1] == settings.minutes and "selected" or "tab")
  end
  flow.y = 90
  flow.say(w.scan.note, w.scan.note:GetText())
  for i, button in ipairs(w.modes) do
    Theme.place(button, window, PAD + (i - 1) * ((CONTENT - 6) / 2 + 6), flow.y)
  end
  w.modes.select(settings.mode == MODES[1] and 1 or 2)
  flow.y = flow.y + 54
end

local function action(button, label, onClick)
  button:SetShown(onClick ~= nil)
  button:SetLabel(label)
  button:SetScript("OnClick", onClick)
end

local function step(index, itemID, title, detail, label, onClick)
  local frame = w.steps[index]
  frame.icon:SetItem(itemID)
  frame.title:SetText(index .. ". " .. title)
  frame.detail:SetText(detail)
  action(frame.act, label or "", onClick)
  putRow(frame)
end

local function toVendor(play)
  return play.kind == "craftvendor" or play.kind == "vendorflip"
end

local function steps(P, play)
  local n, cost = 0, 0
  for _, buy in ipairs(play.buys) do cost = cost + buy.cost end
  local first = play.buys[1]
  if first then
    n = n + 1
    local detail = first.qty .. " x " .. Theme.name(P, first.itemID)
    if #play.buys > 1 then detail = detail .. " and " .. (#play.buys - 1) .. " more" end
    detail = detail .. ", about " .. Theme.money(cost)
    local title = play.recipeID and "Buy materials" or first.qty == 1 and "Buy it" or "Buy them"
    if ns.Scanner.isOpen() then
      step(n, first.itemID, title, detail, "Show", function() ns.AuctionView.show(first.itemID, play.id) end)
    else
      step(n, first.itemID, title, detail .. ". Open the auction house to buy.")
    end
  end
  if play.recipeID then
    n = n + 1
    step(n, play.itemID, "Craft " .. play.qty, "In your profession window", "Craft",
      function() craft(play, play.qty) end)
  end
  local sale = Theme.coins(play.sum[1].label:gsub("^Sales at", "List at"))
  if Theme.unconfirmed(P, play) then
    sale = "Vendor price " .. Theme.money(P:vendor(play.itemID)) .. " each, not confirmed"
  end
  step(n + 1, play.itemID, toVendor(play) and "Sell to a vendor" or "Sell at auction", sale)
end

local function title(P, play)
  -- An unconfirmed vendor sale keeps the plan's own title, which says when it is a test.
  if Theme.unconfirmed(P, play) then return play.title end
  local name = Theme.name(P, play.itemID)
  if play.kind == "flip" then return "Resell " .. name end
  if play.kind == "vendorflip" then return "Sell " .. name .. " to a vendor" end
  return "Craft " .. name .. (play.kind == "craftvendor" and " for a vendor" or "")
end

local function headline(P, play)
  local head = w.head
  head.icon:SetItem(play.itemID, play.qty)
  head.title:SetText(title(P, play))
  head.detail:SetText("About " .. ns.Format.duration(play.seconds) ..
    (toVendor(play) and ". No auction cut." or ""))
  local tall, small = head.title:GetStringHeight(), head.detail:GetStringHeight()
  local top = math.max(0, math.floor((60 - tall - small - 4) / 2))
  Theme.place(head.title, head, 74, top)
  Theme.place(head.detail, head, 74, top + tall + 4)
  local height = math.max(60, top + tall + 4 + small)
  head:SetSize(CONTENT, height)
  flow.put(head, height, 10)
end

-- Cooldowns of other characters, and this one's Salt Shaker; this one's recipes are at the top already.
local function readyNow(P)
  local rows = ns.App.cooldowns(true)
  if not rows[1] then return end
  flow.y = flow.y + 6
  flow.say(w.readyTitle, "Ready now", 6)
  for i, line in ipairs(w.ready) do
    local ready = rows[i]
    if not ready then break end
    line.icon:SetItem(ready.itemID)
    line.title:SetText(ready.name .. ": " .. Theme.name(P, ready.itemID))
    line.detail:SetText(ready.current and "Use your Salt Shaker." or ("Log in to " .. ready.name .. "."))
    if ready.profit then
      Theme.setGain(line.gain, ready.profit)
    else
      line.gain:SetText("No price yet")
      Theme.color(line.gain, "secondary")
    end
    putRow(line)
  end
  flow.say(w.readyMore, rows[READY + 1] and (#rows - READY .. " more") or nil, 8)
end

local function town(P, result)
  for i, play in ipairs(result.first) do
    local frame = w.cooldowns[i]
    if not frame then break end
    frame.icon:SetItem(play.itemID)
    frame.title:SetText("Cooldown ready: " .. Theme.name(P, play.itemID))
    frame.detail:SetText(Theme.paint("Profit " .. Theme.money(play.gain), "profit") .. ", " .. Theme.outlay(play) ..
      (Theme.unconfirmed(P, play) and ", vendor price not confirmed" or ""))
    action(frame.act, "Craft", function() craft(play, 1) end)
    putRow(frame)
  end

  local top = result.ranked[1]
  if not top then
    if result.first[1] or ns.Keep.nothing(P.money, P.kept) then return end
    local text = "Nothing pays after costs right now."
    if not next(ns.App.char().recipes) then
      text = text .. " Open your profession window once so Coinwise can read your recipes."
    end
    return flow.say(w.empty, text, 10)
  end
  if result.first[1] then flow.y = flow.y + 6 end
  headline(P, top)
  w.figures:SetPlay(top)
  flow.put(w.figures, Theme.FIGURES_HEIGHT, 8)
  flow.say(w.note, Theme.figuresNote(top), 8)
  steps(P, top)
  -- The steps already say what a plain craft sells for.
  local special = (top.ownedCost or 0) + (top.vendorCost or 0) > 0
  local why = (special or not top.recipeID) and top.reason or nil
  flow.y = flow.y + 6
  if top.limitWhy then why = (why and why .. " " or "") .. top.limitWhy end
  flow.say(w.why, why and Theme.coins(why), 4)
  flow.say(w.sure, Theme.coins(top.sure), 12)

  if not result.ranked[2] then return end
  flow.y = flow.y + 4
  flow.say(w.nextTitle, "Other good options", 6)
  for i, line in ipairs(w.next) do
    local play = result.ranked[i + 1]
    if not play then break end
    line.icon:SetItem(play.itemID, play.qty)
    line.title:SetText(title(P, play))
    line.detail:SetText(ns.Format.duration(play.seconds) .. ", " .. Theme.outlay(play) ..
      (Theme.unconfirmed(P, play) and ", vendor price not confirmed" or ""))
    Theme.setGain(line.gain, play.gain)
    putRow(line)
  end
end

local function farmRow(frame, farm, itemID, heading, detail)
  if itemID then frame.icon:SetItem(itemID) else frame.icon:SetCoin() end
  frame.title:SetText(heading)
  frame.detail:SetText(detail)
  frame.pin:SetActive(farm.x ~= nil)
  frame.pin:SetScript("OnClick", function() pin(farm) end)
  frame.act:SetScript("OnClick", function() start(farm) end)
  putRow(frame)
end

local function farming(P, result)
  local measured = {}
  for _, play in ipairs(result.ranked) do
    if play.farm then measured[#measured + 1] = play end
  end
  if measured[1] then flow.say(w.farmTitle, "Your measured farms", 6) end
  for i, frame in ipairs(w.farms) do
    local play = measured[i]
    if not play then break end
    farmRow(frame, play.farm, play.itemID, play.farm.name,
      Theme.paint(Theme.money(play.gph) .. " an hour", "profit") .. " in " .. play.farm.zone .. ". " ..
        Theme.coins(play.split) .. ". " .. play.sure)
  end
  if result.worthTrying[1] then
    flow.y = flow.y + 6
    flow.say(w.tryTitle, "Worth trying, not measured yet", 6)
  end
  for i, frame in ipairs(w.tries) do
    local try = result.worthTrying[i]
    if not try then break end
    local drops = {}
    for _, itemID in ipairs(try.farm.drops) do drops[#drops + 1] = Theme.name(P, itemID) end
    local detail = try.farm.zone .. "."
    if drops[1] then detail = detail .. " Drops " .. table.concat(drops, ", ") .. "." end
    farmRow(frame, try.farm, try.farm.drops[1], try.farm.name, detail)
  end
  if not measured[1] and not result.worthTrying[1] then
    flow.say(w.empty, "No listed farm fits your level. Start one where you stand.")
  end
  flow.y = flow.y + 6
  flow.put(w.here, 0)
  flow.put(w.dungeons, 42, 8, (CONTENT - 6) / 2 + 6)
end

function Panel.draw()
  hideAll()
  header()
  local P = ns.App.pricing()
  local result = ns.App.plays()
  local scanned = P.market.lastScan ~= nil
  local nothing = ns.Keep.nothing(P.money, P.kept)
  local limit = nothing and Theme.coins(nothing) or P:full() and ns.Deals.HALF
  if limit then flow.say(w.half, limit, 10) end
  if not scanned then flow.say(w.empty, "Scan at the auction house first.", 10) end
  if ns.App.db.settings.mode == "farm" then
    farming(P, result)
  elseif scanned then
    town(P, result)
  end
  if ns.App.db.settings.mode == "town" then readyNow(P) end
  flow.say(w.message, message, 8)
  flow.y = flow.y + 6
  flow.put(w.keep, 36, 6)
  local height = flow.y + PAD - 6
  window:SetHeight(height)
  window:SetScale(math.min(1, (UIParent:GetHeight() - 20) / height))
end

function Panel.toggle()
  if not window then build() end
  if window:IsShown() then return window:Hide() end
  message = nil
  window:Show()
end

SLASH_COINWISE1, SLASH_COINWISE2 = "/coinwise", "/cw"
SlashCmdList.COINWISE = function(input)
  if input:lower():match("^%s*scan%s*$") then
    local ok, text = Theme.startScan()
    print("Coinwise: " .. (ok and "scan started." or text))
    return
  end
  Panel.toggle()
end
