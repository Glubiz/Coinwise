local _, ns = ...

-- The pinned plan, drawn in the panel in place of its usual content.
local Theme = ns.Theme
local View = {}
ns.PinView = View

local STEPS = 6
local window, content, width, flow, say
local w = { rows = {} }

local function toSell()
  ns.Pins.unpin()
  ns.AuctionView.showTitle("Sell")
end

local function toProfit()
  ns.Pins.unpin()
  ns.AuctionView.showTitle("Profit")
end

local function row()
  local frame = CreateFrame("Frame", nil, window)
  Theme.surface(frame, "window", "window")
  Theme.place(frame, window, 0, 0)
  frame.line = frame:CreateTexture(nil, "ARTWORK")
  frame.line:SetColorTexture(Theme.rgb("line"))
  frame.line:SetSize(width, 1)
  Theme.place(frame.line, frame, 0, 0)
  frame.box = Theme.button(frame, 24, 24, "control", "")
  frame.check = frame.box:CreateTexture(nil, "OVERLAY")
  frame.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
  frame.check:SetAllPoints(frame.box)
  frame.title = Theme.text(frame, 17, "text", width - 56, true)
  frame.title:SetMaxLines(2)
  frame.detail = Theme.text(frame, 15, "secondary", width - 56, true)
  frame.detail:SetMaxLines(2)
  frame.act = Theme.button(frame, width - 24, 44, "accent", "")
  return frame
end

function View.build(parent, contentWidth, report)
  window, width, say = parent, contentWidth, report
  w.heading = Theme.text(window, 17, "accent", width)
  w.heading:SetText("Your plan")
  w.head = CreateFrame("Frame", nil, window)
  Theme.place(w.head, window, 0, 0)
  w.head.icon = Theme.icon(w.head, 60)
  Theme.place(w.head.icon, w.head, 0, 0)
  w.head.title = Theme.text(w.head, 20, "text", width - 74, true)
  w.head.title:SetMaxLines(3)
  w.figures = Theme.figuresCard(window, width)
  for i = 1, STEPS do w.rows[i] = row() end
  w.warn = Theme.text(window, 16, "warn", width, true)
  w.done = Theme.text(window, 17, "profit", width, true)
  w.sure = Theme.text(window, 16, "warn", width, true)
  w.profit = Theme.button(window, width, 44, "accent", "Show Profit", toProfit)
  w.unpin = Theme.button(window, 90, 32, "plain", "Unpin", ns.Pins.unpin)
  w.pause = Theme.button(window, 90, 32, "plain", "Pause", function() ns.Pins.pause(true) end)
  -- The panel's own row with these two is not drawn while a plan is pinned.
  w.keep = Theme.button(window, 100, 32, "plain", "Keep back", function() ns.KeepView.toggle() end)
  w.professions = Theme.button(window, 104, 32, "plain", "Professions", function() ns.ProfessionsView.toggle() end)
  w.foot = Theme.text(window, 15, "secondary", width, true)
  w.foot:SetText("Prices are checked again before you buy anything.")
  content = { w.heading, w.head, w.figures, w.sure, w.warn, w.done, w.profit, w.unpin, w.pause, w.keep, w.professions, w.foot }
end

function View.hide()
  for _, region in ipairs(content) do region:Hide() end
  for _, frame in ipairs(w.rows) do frame:Hide() end
end

local function name(P, itemID)
  return Theme.name(P, itemID)
end

local function title(P, pin)
  local item = pin.qty .. " x " .. name(P, pin.itemID)
  if pin.recipeID then return "Craft " .. item end
  return (pin.toVendor and "Sell " or "Resell ") .. item
end

local function stepTitle(P, pin, step)
  if step.kind == "mail" then return "Collect it from the mail" end
  if step.kind == "craft" then return "Craft " .. pin.qty end
  if step.kind == "sell" then return "Sell them" end
  if #step.materials > 1 then return "Buy " .. #step.materials .. " materials" end
  local material = step.materials[1]
  return "Buy " .. material.buy + material.vendor .. " x " .. name(P, material.itemID) ..
    (material.buy == 0 and " from a vendor" or "")
end

-- The first material of a buy step still missing, and whether the auction house still has a part in it.
local function nextBuy(state, step)
  for _, material in ipairs(step.materials) do
    local missing = ns.Pin.missing(state.pin, material, function(itemID) return ns.App.count(itemID) end)
    if missing > 0 then
      for _, buy in ipairs(state.play and state.play.buys or {}) do
        if buy.itemID == material.itemID then return material.itemID, missing, true end
      end
      return material.itemID, missing, false
    end
  end
end

local function atAuction(label, onClick)
  if ns.Scanner.isOpen() then return label, onClick end
  return "Go to the auction house", function() say("Open the auction house first.") end
end

local function craft(pin, n)
  local ok, text = ns.Professions.craft(pin.recipeID, n)
  say(ok and "Crafting started." or text)
end

local function toVendor()
  return "Go to a vendor", function() say("Open any vendor that trades it.") end
end

local function showInAuction(pin)
  return atAuction("Show in auction house", function()
    local ok, text = ns.Buyer.openNative(pin.itemID)
    say(ok and "Shown in the auction house." or text)
  end)
end

-- The last step's line, button and action follow the Sell tab's advice for the product.
local function sellAction(state, step)
  local pin, item = state.pin, state.sale
  local going = step.qty .. " to go"
  if state.spare == 0 then
    return state.kept and "The rest is kept back." or "Nothing left to sell.", "Unpin", ns.Pins.unpin
  end
  if not item then
    if pin.toVendor then return going, toVendor() end
    return going, showInAuction(pin)
  end
  local _, reason, old, outdated = ns.Seller.said(state.pricing, item)
  if old then return reason, atAuction("Scan now", function() Theme.startScan() end) end
  if item.verdict == "list" or item.verdict == "lower" then return going .. ", for 48 hours", showInAuction(pin) end
  local detail = Theme.coins(reason .. (outdated and " " .. outdated or ""))
  if item.verdict == "vendor" or item.verdict == "test" then return detail, toVendor() end
  return detail
end

-- The current step's line under its title, its button, and what that does.
local function action(P, state, step)
  local pin = state.pin
  if state.why then
    local n = state.craftable or 0
    if n > 0 then return nil, "Craft " .. n, function() craft(pin, n) end end
    if state.bought then return nil, "Unpin and show Sell", toSell end
    return nil, "Unpin", ns.Pins.unpin
  end
  if step.kind == "buy" then
    local itemID, missing, auction = nextBuy(state, step)
    local detail = itemID and ("You still need " .. missing .. " x " .. name(P, itemID) .. ".")
    if not auction then return detail, toVendor() end
    return detail, atAuction("Show what to buy", function() ns.AuctionView.show(itemID, "pin") end)
  end
  if step.kind == "mail" then
    return step.qty > 0 and (step.qty .. " are waiting") or nil, "Go to a mailbox",
      function() say("Open any mailbox and take it.") end
  end
  if step.kind == "craft" then
    local recipe = ns.App.char().recipes[pin.recipeID]
    return step.qty .. " to go, in your " .. (recipe and recipe.profession or "profession") .. " window", "Craft",
      function() craft(pin, step.qty) end
  end
  return sellAction(state, step)
end

local function drawStep(frame, P, state, step)
  local current = state.current == step
  local inset = current and 12 or 0
  Theme.highlight(frame, current and "accent" or "window", current and 2 or 1)
  frame.bg:SetColorTexture(Theme.rgb(current and "card" or "window"))
  frame.line:SetShown(not current)
  frame.check:SetShown(step.done)
  frame.box:SetScript("OnClick", function() ns.Pins.tick(step.key) end)
  local heading = stepTitle(P, state.pin, step)
  if current and step.kind == "sell" and state.sale and state.spare > 0 then
    heading = Theme.coins((ns.Seller.said(state.pricing, state.sale)))
  end
  -- Advice on selling is longer than the other steps' lines.
  frame.title:SetMaxLines(current and 3 or 2)
  frame.detail:SetMaxLines(current and 8 or 2)
  frame.title:SetText(heading)
  Theme.color(frame.title, step.done and "secondary" or "text")
  local detail, label, onClick
  if current then detail, label, onClick = action(P, state, step) end
  local room = width - 40 - 2 * inset
  frame.title:SetWidth(room)
  frame.detail:SetWidth(room)
  frame.detail:SetText(detail or "")
  frame.detail:SetShown(detail ~= nil)
  local tall = frame.title:GetStringHeight()
  local text = tall + (detail and frame.detail:GetStringHeight() + 2 or 0)
  local top = current and 12 or math.floor((math.max(40, text + 12) - text) / 2)
  Theme.place(frame.box, frame, inset, top + math.floor((math.min(text, 44) - 24) / 2))
  Theme.place(frame.title, frame, inset + 36, top)
  Theme.place(frame.detail, frame, inset + 36, top + tall + 2)
  local height = math.max(40, text + 2 * top)
  frame.act:SetShown(label ~= nil)
  if label then
    height = top + math.max(text, 24) + 10
    frame.act:SetLabel(label)
    frame.act:SetScript("OnClick", onClick)
    Theme.place(frame.act, frame, 12, height)
    height = height + 44 + 10
  end
  frame:SetSize(width, height)
  flow.put(frame, height, current and 4 or 0)
end

-- Between Unpin and Pause, so that they take no height of their own.
local function links(y)
  Theme.place(w.keep, window, 102, y)
  w.keep:Show()
  Theme.place(w.professions, window, 206, y)
  w.professions:Show()
end

-- All that is left of a plan that cannot be worked out.
function View.broken(panelFlow)
  panelFlow.say(w.warn, "Your pinned plan cannot be shown.", 8)
  Theme.place(w.unpin, window, 6, panelFlow.y + 4)
  w.unpin:Show()
  links(panelFlow.y + 4)
  panelFlow.y = panelFlow.y + 40
end

function View.draw(panelFlow, state)
  flow = panelFlow
  local P, pin = ns.App.pricing(true), state.pin
  flow.put(w.heading, 20, 6)
  w.head.icon:SetItem(pin.itemID, pin.units)
  w.head.title:SetText(title(P, pin))
  local tall = w.head.title:GetStringHeight()
  Theme.place(w.head.title, w.head, 74, math.max(0, math.floor((60 - tall) / 2)))
  w.head:SetSize(width, math.max(60, tall))
  flow.put(w.head, math.max(60, tall), 10)
  w.figures:SetAmounts({ pin.figures.spend, pin.figures.back, pin.figures.profit }, 3)
  flow.put(w.figures, Theme.FIGURES_HEIGHT, 10)
  if not state.current then
    flow.say(w.done, "Done. See how it went in Profit.", 10)
    flow.put(w.profit, 44, 6)
    links(flow.y)
    flow.y = flow.y + 32
    return
  end
  local unconfirmed = pin.toVendor and not P:vendorProven(pin.itemID) and "The vendor price is not confirmed."
  flow.say(w.sure, unconfirmed or nil, 8)
  flow.say(w.warn, state.why, 8)
  for i, frame in ipairs(w.rows) do
    if state.steps[i] then drawStep(frame, P, state, state.steps[i]) end
  end
  Theme.place(w.unpin, window, 6, flow.y + 4)
  w.unpin:Show()
  Theme.place(w.pause, window, width - 60, flow.y + 4)
  w.pause:Show()
  links(flow.y + 4)
  flow.y = flow.y + 40
  flow.say(w.foot, w.foot:GetText(), 6)
end
