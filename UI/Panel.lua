local _, ns = ...

local Theme = ns.Theme
local Panel = {}
ns.Panel = Panel

local WIDTH, PAD = 410, 18
local CONTENT = WIDTH - 2 * PAD
local GAIN = 134
local NEXT, FARMS, TRIES, READY = 3, 3, 3, 6
-- The panel fits the game's 768 units high: what does not is folded away, a level at a time.
local MAX_HEIGHT, LEVELS = 700, 3
local TIMES = { { 30, "30 min" }, { 60, "1 hour" }, { 120, "2 hours" } }
local MODES = { "town", "farm" }

local window, request, flow
local w = { times = {}, cooldowns = {}, steps = {}, next = {}, farms = {}, tries = {}, ready = {} }
local message
-- How much is folded away, and which list was opened: "ready" or "options".
local level, opened = 0, nil
-- How many farms worth trying were passed over with "Show 3 more".
local passed = 0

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
  message, passed = nil, 0
  request()
end

-- Lines shown when a region that has them is pointed at.
local function showLines(region)
  if not region.lines or not region.lines[1] then return end
  GameTooltip:SetOwner(region, "ANCHOR_LEFT")
  GameTooltip:SetText(Theme.coins(region.lines[1]), 1, 1, 1, 1, true)
  for i = 2, #region.lines do GameTooltip:AddLine(Theme.coins(region.lines[i]), 1, 1, 1, true) end
  GameTooltip:Show()
end

local function explains(region)
  region:EnableMouse(true)
  region:SetScript("OnEnter", showLines)
  region:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function resize(button, width, height)
  button:SetSize(width, height)
  button.label:SetWidth(width - 8)
end

local function open(which)
  opened = opened ~= which and which or nil
  request()
end

local function link(onClick)
  local button = Theme.button(window, 150, 22, "plain", "", onClick)
  Theme.color(button.label, "accent")
  return button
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
  local height = math.max(8 + size, under + (frame.detail:IsShown() and detail or 0), frame.least or 0) + 8
  frame:SetSize(CONTENT, height)
  flow.put(frame, height)
end

local function stepRow()
  local frame = row(42, 86)
  frame.act = Theme.button(frame, 78, 42, "accent", "")
  Theme.place(frame.act, frame, CONTENT - 78, 8)
  explains(frame)
  return frame
end

local function farmButtons()
  local frame = row(42, 138, true)
  frame.pin = Theme.button(frame, 56, 32, "control", "Pin")
  Theme.place(frame.pin, frame, CONTENT - 130, 6)
  frame.act = Theme.button(frame, 68, 32, "accent", "Start")
  Theme.place(frame.act, frame, CONTENT - 68, 6)
  explains(frame)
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

  for i = 1, READY do w.cooldowns[i] = stepRow() end
  w.head = CreateFrame("Frame", nil, window)
  Theme.place(w.head, window, 0, 0)
  explains(w.head)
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
  for i = 1, READY do
    local line = row(38, GAIN + 6)
    line.gain = Theme.text(line, 18, "profit", GAIN, false, "RIGHT")
    Theme.place(line.gain, line, CONTENT - GAIN, 17)
    explains(line)
    w.ready[i] = line
  end
  w.readyMore = link(function() open("ready") end)
  w.options = link(function() open("options") end)
  w.why_link = link()
  w.why_link:SetLabel("Why this plan?")
  w.why_link:SetScript("OnEnter", showLines)
  w.why_link:SetScript("OnLeave", function() GameTooltip:Hide() end)
  w.keep = Theme.button(window, CONTENT, 36, "control", "Keep back", function() ns.KeepView.toggle() end)
  w.professions = Theme.button(window, CONTENT, 36, "control", "Professions",
    function() ns.ProfessionsView.toggle() end)
  w.pinPlan = Theme.button(window, (CONTENT - 6) / 2, 36, "control", "Pin this plan", function() ns.Pins.pin(w.top) end)
  w.resume = Theme.button(window, CONTENT, 36, "control", "Show pinned plan", function() ns.Pins.pause(false) end)
  ns.PinView.build(window, CONTENT, say)
  w.scan.button:SetScript("OnEnter", showLines)
  w.scan.button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  w.farmTitle = Theme.text(window, 17, "accent", CONTENT)
  for i = 1, FARMS do w.farms[i] = farmButtons() end
  w.tryTitle = Theme.text(window, 17, "accent", CONTENT)
  for i = 1, TRIES do w.tries[i] = farmButtons() end
  w.more = link()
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
    "here", "dungeons", "message", "half", "readyMore", "options",
    "why_link", "keep", "professions", "pinPlan", "resume", "more" }) do
    w[key]:Hide()
  end
  for _, group in ipairs({ w.cooldowns, w.steps, w.next, w.farms, w.tries, w.ready }) do
    for _, region in ipairs(group) do region:Hide() end
  end
end

-- The title line only; answers the settings.
local function header(pinned)
  local settings = ns.App.db.settings
  local age, color = Theme.age()
  w.age:SetText(age)
  Theme.color(w.age, color)
  w.scan:update()
  w.scan.button:SetShown(not pinned)
  for i, button in ipairs(w.times) do
    button:SetShown(not pinned)
    button:SetStyle(TIMES[i][1] == settings.minutes and "selected" or "tab")
  end
  for _, button in ipairs(w.modes) do button:SetShown(not pinned) end
  if pinned then
    w.scan.note:Hide()
    flow.y = 46
    return
  end
  flow.y = 90
  local note = w.scan.note:GetText()
  -- Folded, the line about scanning is read from the button.
  w.scan.button.lines = level >= 3 and note and { note } or nil
  flow.say(w.scan.note, level < 3 and note or nil)
  for i, button in ipairs(w.modes) do
    Theme.place(button, window, PAD + (i - 1) * ((CONTENT - 6) / 2 + 6), flow.y)
  end
  w.modes.select(settings.mode == MODES[1] and 1 or 2)
  flow.y = flow.y + (level < 3 and 54 or 48)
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
  frame.title:SetMaxLines(level >= 3 and 2 or 6)
  frame.detail:SetText(detail)
  frame.detail:SetShown(level < 3)
  frame.lines = level >= 3 and { title, detail } or nil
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
    step(n, play.itemID, "Craft " .. play.qty, "In your " .. (play.profession or "profession") .. " window", "Craft",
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
  head.title:SetMaxLines(level >= 3 and 2 or 5)
  head.title:SetText(title(P, play))
  head.lines = level >= 3 and { title(P, play) } or nil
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

-- One block for every ready cooldown: this character's plan first, then the others. Answers whether it is open.
local function readyBlock(P, result)
  local rows, shaker = {}, false
  for _, play in ipairs(result.first) do
    rows[#rows + 1] = { play = play }
    shaker = shaker or not play.recipeID
  end
  for _, other in ipairs(ns.App.cooldowns(true)) do
    -- A shaker already shown as a play is not listed again.
    if not (shaker and other.current and other.salt) then rows[#rows + 1] = other end
  end
  if not rows[1] then return false end
  local all = opened == "ready" and rows[2] ~= nil
  local crafts, others, shown = 0, 0, 0
  for i = 1, all and math.min(READY, #rows) or 1 do
    local ready = rows[i]
    local frame
    local play = ready.play
    if play then
      crafts = crafts + 1
      frame = w.cooldowns[crafts]
      frame.icon:SetItem(play.itemID)
      frame.title:SetText("Cooldown ready: " .. Theme.name(P, play.itemID))
      frame.detail:SetText(Theme.paint("Profit " .. Theme.money(play.gain), "profit") .. ", " .. Theme.outlay(play) ..
        (Theme.unconfirmed(P, play) and ", vendor price not confirmed" or "") ..
        (play.recipeID and (play.profession and ", " .. play.profession or "") or ". Use your Salt Shaker."))
      -- An addon cannot use an item for you.
      action(frame.act, "Craft", play.recipeID and function() craft(play, 1) end or nil)
    else
      others = others + 1
      frame = w.ready[others]
      frame.icon:SetItem(ready.itemID)
      frame.title:SetText(ready.name .. ": " .. Theme.name(P, ready.itemID))
      frame.detail:SetText((all and "" or "Ready now. ") ..
        (ready.current and "Use your Salt Shaker." or ("Log in to " .. ready.name .. ".")))
      if ready.profit then
        Theme.setGain(frame.gain, ready.profit)
      else
        frame.gain:SetText("No price yet")
        Theme.color(frame.gain, "secondary")
      end
    end
    frame.detail:SetShown(true)
    -- In the open list long names are cut to two lines; the rest is read by pointing at the row.
    frame.title:SetMaxLines(all and 2 or 4)
    frame.detail:SetMaxLines(all and 2 or 4)
    frame.lines = all and { frame.title:GetText(), frame.detail:GetText() } or nil
    -- Room for the link under what stands at the right.
    local linked = i == 1 and rows[2] and not all
    frame.least = linked and (play and 76 or 62) or 0
    local top = flow.y
    putRow(frame)
    if i > 1 and flow.y > MAX_HEIGHT - 90 then
      frame:Hide()
      flow.y = top
      break
    end
    shown = i
    if linked then
      w.readyMore:SetLabel(#rows - 1 .. " more")
      resize(w.readyMore, 86, 22)
      Theme.place(w.readyMore, window, PAD + CONTENT - 86, top + (play and 54 or 42))
      w.readyMore:Show()
    end
  end
  if all then
    local hidden = #rows - shown
    w.readyMore:SetLabel(hidden > 0 and ("Show less (" .. hidden .. " not shown)") or "Show less")
    resize(w.readyMore, CONTENT, 22)
    flow.put(w.readyMore, 22, 6)
  end
  return all
end

local function otherOptions(P, result)
  for i, line in ipairs(w.next) do
    local play = result.ranked[i + 1]
    if not play then break end
    line.icon:SetItem(play.itemID, play.qty)
    line.title:SetText(title(P, play))
    line.detail:SetText(ns.Format.duration(play.seconds) .. ", " .. Theme.outlay(play) ..
      (play.profession and ", " .. play.profession or "") ..
      (Theme.unconfirmed(P, play) and ", vendor price not confirmed" or ""))
    Theme.setGain(line.gain, play.gain)
    putRow(line)
  end
end

local function town(P, result)
  local top, hint = result.ranked[1], ns.Professions.hint()
  if not top then
    if result.first[1] or ns.Keep.nothing(P.money, P.kept) then return flow.say(w.empty, hint, 10) end
    return flow.say(w.empty, "Nothing pays after costs right now." .. (hint and " " .. hint or ""), 10)
  end
  local more = math.min(NEXT, #result.ranked - 1)
  if level >= 2 and opened == "options" and more > 0 then
    otherOptions(P, result)
    w.options:SetLabel("Back to the plan")
    resize(w.options, CONTENT, 22)
    return flow.put(w.options, 22, 6)
  end
  w.top = top
  if flow.y > 0 then flow.y = flow.y + 4 end
  headline(P, top)
  w.figures:SetPlay(top)
  flow.put(w.figures, Theme.FIGURES_HEIGHT, 8)
  local note = Theme.figuresNote(top)
  if level < 1 then flow.say(w.note, note, 8) end
  steps(P, top)
  -- The steps already say what a plain craft sells for.
  local special = (top.ownedCost or 0) + (top.vendorCost or 0) > 0
  local why = (special or not top.recipeID) and top.reason or nil
  if top.limitWhy then why = (why and why .. " " or "") .. top.limitWhy end
  flow.y = flow.y + 6
  if level < 1 then
    flow.say(w.why, why and Theme.coins(why), 4)
    flow.say(w.sure, Theme.coins(top.sure), 12)
    flow.say(w.empty, hint, 8)
  else
    -- A warning about the money stays on screen.
    local unconfirmed = Theme.unconfirmed(P, top)
    local shaky = unconfirmed or top.sure == ns.Deals.MOVED or top.confidence == "guess"
    local warning = unconfirmed and "The vendor price is not confirmed. " or ""
    if shaky then flow.say(w.sure, Theme.coins(warning .. top.sure), 8) end
    local lines = {}
    for _, line in ipairs({ note ~= "" and note or nil, why, top.sure }) do lines[#lines + 1] = line end
    lines[#lines + 1] = hint
    w.why_link.lines = lines
    Theme.place(w.why_link, window, PAD, flow.y)
    w.why_link:Show()
    if level >= 2 and more > 0 then
      w.options:SetLabel(more .. (more == 1 and " more option" or " more options"))
      resize(w.options, 150, 22)
      Theme.place(w.options, window, PAD + CONTENT - 150, flow.y)
      w.options:Show()
    end
    flow.y = flow.y + 28
  end

  if level >= 2 or more < 1 then return end
  flow.y = flow.y + 4
  flow.say(w.nextTitle, "Other good options", 6)
  otherOptions(P, result)
end

local function farmRow(frame, farm, itemID, heading, detail)
  if itemID then frame.icon:SetItem(itemID) else frame.icon:SetCoin() end
  frame.pin:Show()
  frame.act:SetLabel("Start")
  frame.title:SetMaxLines(level >= 2 and 2 or 6)
  frame.title:SetText(heading)
  frame.detail:SetText(detail)
  frame.detail:SetShown(level < 1)
  frame.below = level < 1 and 40 or 0
  frame.lines = level >= 1 and { heading, detail } or nil
  frame.pin:SetActive(farm.x ~= nil)
  frame.pin:SetScript("OnClick", function() pin(farm) end)
  frame.act:SetScript("OnClick", function() start(farm) end)
  putRow(frame)
end

-- A dungeon of your own runs, in a farm's row.
local function dungeonRow(frame, play)
  local detail = Theme.paint(Theme.money(play.gph) .. " an hour", "profit") .. ", about " ..
    ns.Format.duration(play.seconds) .. " a run. " .. play.runs .. " finished runs of your own."
  farmRow(frame, {}, nil, play.title, detail)
  frame.icon:SetDungeon()
  frame.pin:Hide()
  frame.act:SetLabel("Open")
  frame.act:SetScript("OnClick", function() ns.DungeonView.show(play.dungeon) end)
end

local function reportedText(reported)
  local low, high = reported.low, reported.high
  local figure = low == high and "about " .. low or low .. "-" .. high
  local lead = " Others report "
  if reported.estimated then lead, figure = " Estimated ", low == high and low or figure end
  return lead .. figure .. "g an hour (" .. reported.when .. "). Yours may differ."
end

local function farming(P, result)
  local measured, heading = {}, "Your measured farms"
  for _, play in ipairs(result.ranked) do
    if play.farm or play.dungeon then measured[#measured + 1] = play end
    if play.dungeon then heading = "Your measured farms and dungeons" end
  end
  if measured[1] then flow.say(w.farmTitle, heading, 6) end
  for i, frame in ipairs(w.farms) do
    local play = measured[i]
    if not play or level >= 3 and i > 2 then break end
    if play.dungeon then
      dungeonRow(frame, play)
    else
      farmRow(frame, play.farm, play.itemID, play.farm.name,
        Theme.paint(Theme.money(play.gph) .. " an hour", "profit") .. " in " .. play.farm.zone .. ". " ..
          Theme.coins(play.split) .. ". " .. play.sure)
    end
  end
  if result.worthTrying[1] then
    flow.y = flow.y + 6
    flow.say(w.tryTitle, "Worth trying, not measured yet", 6)
  end
  local tries, shown = result.worthTrying, level >= 3 and 2 or TRIES
  if passed >= #tries then passed = 0 end
  for i = 1, shown do
    local frame, try = w.tries[i], tries[passed + i]
    if not try then break end
    local drops = {}
    for _, itemID in ipairs(try.farm.drops) do drops[#drops + 1] = Theme.name(P, itemID) end
    local detail = try.farm.zone .. "."
    if try.farm.group then detail = detail .. " Elite, bring a group." end
    if drops[1] then detail = detail .. " Drops " .. table.concat(drops, ", ") .. "." end
    if try.farm.reported then detail = detail .. Theme.coins(reportedText(try.farm.reported)) end
    if try.also then detail = detail .. " Also good for your " .. table.concat(try.also, ", ") .. "." end
    farmRow(frame, try.farm, try.farm.drops[1], try.farm.name, detail)
  end
  if #tries > shown then
    w.more:SetLabel("Show " .. shown .. " more")
    w.more:SetScript("OnClick", function()
      passed = passed + shown
      request()
    end)
    flow.put(w.more, 22, 6)
  end
  if not measured[1] and not result.worthTrying[1] then
    flow.say(w.empty, "No listed farm fits your level. Start one where you stand.")
  end
  flow.y = flow.y + 6
  flow.put(w.here, 0)
  flow.put(w.dungeons, 42, 8, (CONTENT - 6) / 2 + 6)
end

local function content(pinned, P, result)
  hideAll()
  ns.PinView.hide()
  local showing = pinned and not pinned.pin.paused
  header(showing)
  if showing then
    if pinned.broken or not pcall(ns.PinView.draw, flow, pinned) then
      ns.PinView.hide()
      header(showing)
      ns.PinView.broken(flow)
    end
    return flow.say(w.message, message, 8)
  end
  local scanned = P.market.lastScan ~= nil
  local inTown = ns.App.db.settings.mode == MODES[1]
  -- Fully folded, the way back to a paused plan takes the place of "Pin this plan".
  local folded = pinned and level >= LEVELS
  if pinned and not folded then
    resize(w.resume, CONTENT, 36)
    flow.put(w.resume, 36, 8)
  end
  local nothing = ns.Keep.nothing(P.money, P.kept)
  local limit = nothing and Theme.coins(nothing) or P:full() and ns.Deals.HALF
  if limit then flow.say(w.half, limit, 10) end
  if not scanned then flow.say(w.empty, "Scan at the auction house first.", 10) end
  w.top = nil
  local listed = inTown and readyBlock(P, result)
  if not listed then
    if not inTown then
      farming(P, result)
    elseif scanned then
      town(P, result)
    end
  end
  flow.say(w.message, message, 8)
  flow.y = flow.y + 6
  if w.top or folded then
    local left = folded and w.resume or w.pinPlan
    -- Three in a row: the panel has no height for another.
    resize(left, 154, 36)
    resize(w.keep, 102, 36)
    resize(w.professions, 106, 36)
    Theme.place(left, window, PAD, flow.y)
    left:Show()
    Theme.place(w.keep, window, PAD + 160, flow.y)
    w.keep:Show()
    Theme.place(w.professions, window, PAD + 268, flow.y)
    w.professions:Show()
    flow.y = flow.y + 42
  else
    resize(w.keep, (CONTENT - 6) / 2, 36)
    resize(w.professions, (CONTENT - 6) / 2, 36)
    Theme.place(w.professions, window, PAD + (CONTENT - 6) / 2 + 6, flow.y)
    w.professions:Show()
    flow.put(w.keep, 36, 6)
  end
end

function Panel.draw()
  local pinned = ns.Pins.state()
  -- Priced once, however often the panel is laid out again.
  local P, result
  if not pinned or pinned.pin.paused then P, result = ns.App.pricing(), ns.App.plays() end
  local height
  for try = 0, LEVELS do
    level = try
    content(pinned, P, result)
    height = flow.y + PAD - 6
    if height <= MAX_HEIGHT then break end
  end
  window:SetHeight(height)
  window:SetScale(math.min(1, (UIParent:GetHeight() - 20) / height))
end

-- Opens on the town plans. A running pinned plan is paused to show them, or resumed when `what` is "pinned".
function Panel.show(what)
  if not window then build() end
  ns.App.db.settings.mode = MODES[1]
  opened, message = what == "ready" and "ready" or nil, nil
  window:Show()
  ns.Pins.pause(what ~= "pinned")
  request()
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
