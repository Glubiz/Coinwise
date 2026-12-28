local _, ns = ...

local Theme = ns.Theme
local Panel = {}
ns.Panel = Panel

local WIDTH, PAD = 400, 20
local CONTENT = WIDTH - 2 * PAD
local COOLDOWNS, NEXT, FARMS, TRIES = 2, 3, 3, 3
local TIMES = { { 30, "30 min" }, { 60, "1 hour" }, { 120, "2 hours" } }

local window, request
local w = { modes = {}, times = {}, cooldowns = {}, steps = {}, next = {}, farms = {}, tries = {} }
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

local function craft(recipeID, n)
  local ok, text = ns.Professions.craft(recipeID, n)
  say(ok and "Crafting started." or text)
end

local function setting(key, value)
  ns.App.db.settings[key] = value
  message = nil
  request()
end

-- A row of text with up to two buttons on the right.
local function row(first, second)
  local frame = CreateFrame("Frame", nil, window)
  local used = (first and first[2] + 8 or 0) + (second and second[2] + 8 or 0)
  frame.title = Theme.text(frame, 16, "text", CONTENT - used, true)
  frame.title:SetMaxLines(2)
  Theme.place(frame.title, frame, 0, 6)
  frame.detail = Theme.text(frame, 14, "secondary", CONTENT - used, true)
  local x = CONTENT
  for _, spec in ipairs({ second or false, first or false }) do
    if spec then
      x = x - spec[2]
      local button = Theme.button(frame, spec[2], 36, "control", spec[1])
      Theme.place(button, frame, x, 8)
      frame[spec[3]] = button
      x = x - 8
    end
  end
  return frame
end

-- Puts the detail under a title of one or two lines and returns the height both need.
local function rowHeight(frame)
  local top = 8 + frame.title:GetStringHeight()
  Theme.place(frame.detail, frame, 0, top)
  return math.max(50, top + 4 + frame.detail:GetStringHeight())
end

local function build()
  window = Theme.window("CoinwisePanel", WIDTH, 400, "panel", { "RIGHT", -40, 0 })
  tinsert(UISpecialFrames, "CoinwisePanel")

  w.title = Theme.text(window, 20, "text", 120)
  w.title:SetText("Coinwise")
  w.close = Theme.button(window, 28, 28, "panel", "X", function() window:Hide() end)
  w.age = Theme.text(window, 14, "secondary", 200, false, "RIGHT")
  w.scan = Theme.scanWidget(window, CONTENT - 130)
  for i, mode in ipairs({ { "town", "Stay in town" }, { "farm", "Go farming" } }) do
    w.modes[i] = Theme.button(window, CONTENT / 2, 40, "control", mode[2], function() setting("mode", mode[1]) end)
    w.modes[i].mode = mode[1]
  end
  for i, choice in ipairs(TIMES) do
    w.times[i] = Theme.button(window, (CONTENT - 12) / 3, 30, "control", choice[2],
      function() setting("minutes", choice[1]) end)
    w.times[i].minutes = choice[1]
  end

  for i = 1, COOLDOWNS do w.cooldowns[i] = row({ "Craft", 64, "act" }) end
  w.headline = Theme.text(window, 22, "text", CONTENT, true)
  w.gain = Theme.text(window, 40, "accent", CONTENT)
  w.after = Theme.text(window, 16, "secondary", CONTENT, true)
  for i = 1, 3 do w.steps[i] = row({ "", 72, "act" }) end
  w.why = Theme.text(window, 14, "secondary", CONTENT, true)
  w.sure = Theme.text(window, 14, "text", CONTENT, true)
  w.empty = Theme.text(window, 16, "secondary", CONTENT, true)
  w.nextTitle = Theme.text(window, 14, "secondary", CONTENT)
  for i = 1, NEXT do
    local line = CreateFrame("Frame", nil, window)
    line.title = Theme.text(line, 16, "text", CONTENT - 110, true)
    line.title:SetMaxLines(2)
    Theme.place(line.title, line, 0, 6)
    line.detail = Theme.text(line, 14, "secondary", CONTENT - 110)
    line.gain = Theme.text(line, 18, "text", 100, false, "RIGHT")
    Theme.place(line.gain, line, CONTENT - 100, 14)
    w.next[i] = line
  end
  w.farmTitle = Theme.text(window, 14, "secondary", CONTENT)
  for i = 1, FARMS do w.farms[i] = row({ "Pin", 48, "pin" }, { "Start", 64, "act" }) end
  w.tryTitle = Theme.text(window, 14, "secondary", CONTENT)
  w.tryTitle:SetText("Worth trying")
  for i = 1, TRIES do w.tries[i] = row({ "Pin", 48, "pin" }, { "Start", 64, "act" }) end
  w.here = Theme.button(window, CONTENT, 40, "control", "Start here", function() start(nil) end)
  w.message = Theme.text(window, 14, "accent", CONTENT, true)

  request = Theme.watch(window, Panel.draw, 30)
end

-- Places regions from the top down and hides the ones not used this time.
local y
local function put(region, height, gap, x)
  Theme.place(region, window, PAD + (x or 0), y)
  region:Show()
  y = y + height + (gap or 0)
end

local function paragraph(text, value, gap)
  if not value or value == "" then return end
  text:SetText(value)
  put(text, text:GetStringHeight(), gap or 6)
end

local function hideAll()
  for _, key in ipairs({ "headline", "gain", "after", "why", "sure", "empty", "nextTitle", "farmTitle", "tryTitle",
    "here", "message" }) do
    w[key]:Hide()
  end
  for _, group in ipairs({ w.cooldowns, w.steps, w.next, w.farms, w.tries }) do
    for _, region in ipairs(group) do region:Hide() end
  end
end

local function header()
  local settings = ns.App.db.settings
  Theme.place(w.title, window, PAD, 16)
  Theme.place(w.close, window, WIDTH - PAD - 24, 12)
  local age, color = Theme.age()
  w.age:SetText(age)
  Theme.color(w.age, color)
  Theme.place(w.age, window, WIDTH - PAD - 236, 18)
  Theme.place(w.scan.button, window, PAD, 48)
  Theme.place(w.scan.note, window, PAD + 130, 50)
  w.scan:update()
  y = 48 + math.max(36, w.scan.note:GetStringHeight()) + 10
  for i, button in ipairs(w.modes) do
    button:SetStyle(button.mode == settings.mode and "accent" or "control")
    Theme.place(button, window, PAD + (i - 1) * CONTENT / 2, y)
  end
  y = y + 48
  for i, button in ipairs(w.times) do
    button:SetStyle(button.minutes == settings.minutes and "accent" or "control")
    Theme.place(button, window, PAD + (i - 1) * ((CONTENT - 12) / 3 + 6), y)
  end
  y = y + 42
end

local function action(button, label, onClick)
  button:SetShown(onClick ~= nil)
  button:SetLabel(label)
  button:SetScript("OnClick", onClick)
end

local function putRow(frame)
  local height = rowHeight(frame)
  frame:SetSize(CONTENT, height)
  put(frame, height)
end

local function step(index, title, detail, label, onClick)
  local frame = w.steps[index]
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
    detail = detail .. ", about " .. ns.Format.money(cost)
    if ns.Scanner.isOpen() then
      step(n, "Buy", detail, "Show", function() ns.AuctionView.show(first.itemID, play.id) end)
    else
      step(n, "Buy", detail .. ". Open the auction house to buy.")
    end
  end
  if play.recipeID then
    n = n + 1
    step(n, "Craft " .. play.qty, "With your profession window open.", "Craft",
      function() craft(play.recipeID, play.qty) end)
  end
  local row1 = play.sum[1]
  step(n + 1, toVendor(play) and "Sell to a vendor" or "Sell on the auction house",
    row1 and (row1.label .. ", " .. ns.Format.money(row1.copper) .. " in total") or "")
end

local function town(P, result)
  for i, play in ipairs(result.first) do
    local frame = w.cooldowns[i]
    if not frame then break end
    frame.title:SetText("Cooldown ready: " .. Theme.name(P, play.itemID))
    frame.detail:SetText(Theme.gain(play.gain) .. " after materials")
    action(frame.act, "Craft", function() craft(play.recipeID, 1) end)
    putRow(frame)
  end

  local top = result.ranked[1]
  if not top then
    if result.first[1] then return end
    local text = "Nothing pays after costs right now."
    if not next(ns.App.char().recipes) then
      text = text .. " Open your profession window once so Coinwise can read your recipes."
    end
    return paragraph(w.empty, text, 10)
  end
  Theme.name(P, top.itemID)
  paragraph(w.headline, top.title)
  w.gain:SetText(Theme.gain(top.gain))
  put(w.gain, 48)
  paragraph(w.after, "in about " .. ns.Format.duration(top.seconds) .. ", after costs" ..
    (toVendor(top) and "" or " and the 5% cut"))
  steps(P, top)
  local why = top.reason
  if top.limitWhy then why = why .. " " .. top.limitWhy end
  paragraph(w.why, why)
  paragraph(w.sure, top.sure, 12)

  if not result.ranked[2] then return end
  paragraph(w.nextTitle, "Next in town", 2)
  for i, line in ipairs(w.next) do
    local play = result.ranked[i + 1]
    if not play then break end
    Theme.name(P, play.itemID)
    line.title:SetText(play.title)
    local sale = toVendor(play) and "vendor price" or "auction sale"
    line.detail:SetText(ns.Format.duration(play.seconds) .. ", " .. sale)
    line.gain:SetText(Theme.gain(play.gain))
    local height = rowHeight(line)
    line:SetSize(CONTENT, height)
    put(line, height)
  end
end

local function farmRow(frame, farm, title, detail)
  frame.title:SetText(title)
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
  if measured[1] then paragraph(w.farmTitle, "Your measured farms", 2) end
  for i, frame in ipairs(w.farms) do
    local play = measured[i]
    if not play then break end
    farmRow(frame, play.farm, ns.Format.money(play.gph) .. "/h  " .. play.farm.name,
      play.farm.zone .. ". " .. play.sure)
  end
  if result.worthTrying[1] then put(w.tryTitle, 18, 2) end
  for i, frame in ipairs(w.tries) do
    local try = result.worthTrying[i]
    if not try then break end
    local drops = {}
    for _, itemID in ipairs(try.farm.drops) do drops[#drops + 1] = Theme.name(P, itemID) end
    local detail = try.farm.zone .. ". " .. try.note .. "."
    if drops[1] then detail = detail .. " Drops " .. table.concat(drops, ", ") .. "." end
    farmRow(frame, try.farm, try.farm.name, detail)
  end
  if not measured[1] and not result.worthTrying[1] then
    paragraph(w.empty, "No listed farm fits your level. Start one where you stand.")
  end
  y = y + 6
  put(w.here, 40, 6)
end

function Panel.draw()
  hideAll()
  header()
  local P = ns.App.pricing()
  local result = ns.App.plays()
  local scanned = P.market.lastScan ~= nil
  if not scanned then paragraph(w.empty, "Scan at the auction house first.", 10) end
  if ns.App.db.settings.mode == "farm" then
    farming(P, result)
  elseif scanned then
    town(P, result)
  end
  paragraph(w.message, message)
  local height = y + PAD - 6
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
