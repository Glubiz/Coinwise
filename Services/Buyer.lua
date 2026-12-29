local _, ns = ...

local Buyer = {}
ns.Buyer = Buyer

local EXPIRE_SECONDS = 30
local NO_GOLD = "Your gold does not cover the total. Nothing was bought."
local pending, calling = nil, false

local function kept()
  return ns.Keep.gold(ns.App.char().keep)
end

-- Why the gold that may be spent does not cover a total, or nil.
local function short(total)
  local keep = kept()
  if total <= GetMoney() - keep then return nil end
  if keep == 0 then return NO_GOLD end
  return "You keep " .. ns.Format.money(keep) .. ", so your gold does not cover the total. Nothing was bought."
end
-- A purchase made in the game's own window, and the last total the server quoted.
local native, quoted

local function call(name, ...)
  calling = true
  C_AuctionHouse[name](...)
  calling = false
end

-- unknown: the purchase may have gone through anyway.
local function refuse(itemID, text, unknown)
  ns.Events.fire("BUY_FAILED", itemID, text, unknown)
  return false, text
end

local function fail(text, unknown)
  local itemID = pending.itemID
  pending = nil
  refuse(itemID, text, unknown)
end

-- Call only from OnClick: starting a purchase needs a hardware event.
function Buyer.start(itemID, qty, maxUnit, check)
  if not ns.Scanner.isOpen() then return refuse(itemID, "Open the auction house first.") end
  if pending and GetTime() - pending.at < EXPIRE_SECONDS then
    return refuse(itemID, "Finish or cancel the waiting purchase first.")
  end
  if ns.Items.commodity(itemID) == false then
    return refuse(itemID, "This item is sold one auction at a time. Open it in the auction house.")
  end
  pending = { itemID = itemID, qty = qty, maxUnit = maxUnit, check = check, at = GetTime() }
  call("StartCommoditiesPurchase", itemID, qty)
  return true
end

-- Call only from OnClick. `total` is the figure the player saw on the button.
function Buyer.confirm(total)
  if not pending or not pending.total or pending.confirming then return false end
  if total ~= pending.total then return false, "The price changed. Check the new total, then confirm again." end
  -- The quote stays: the amount takes effect on Enter.
  if ns.Keep.unapplied then return false, "Press Enter in Keep back first." end
  local why = short(total)
  if not why and kept() > pending.kept then why = "You keep more gold now than at the quote. Nothing was bought." end
  if why then
    call("CancelCommoditiesPurchase")
    fail(why)
    return false
  end
  if C_AuctionHouse.GetQuoteDurationRemaining() <= 0 then
    call("CancelCommoditiesPurchase")
    fail("The price quote ran out. Try again.")
    return false
  end
  pending.confirming = true
  pending.at = GetTime()
  local itemID, qty = pending.itemID, pending.qty
  ns.Events.fire("BUY_CONFIRMED", itemID, qty, total)
  call("ConfirmCommoditiesPurchase", itemID, qty)
  return true
end

function Buyer.cancel()
  if not pending or pending.confirming then return false end
  pending = nil
  call("CancelCommoditiesPurchase")
  return true
end

function Buyer.openNative(itemID)
  if not ns.Scanner.isOpen() then return false, "Open the auction house first." end
  local item = ns.Items.get(itemID)
  if not item then return false, "The item is still loading. Try again." end
  if not AuctionHouseFrame or not AuctionHouseFrame:SetSearchText(item.name) then
    return false, "Switch to the Buy tab first."
  end
  AuctionHouseFrame.SearchBar.SearchButton:Click()
  return true
end

-- The purchase events name no item, so another caller's Start, Confirm or Cancel ends ours.
local function replaced()
  if calling or not pending then return end
  fail(pending.confirming and "Another purchase took over. Check your mail to see what was bought."
    or "Another purchase replaced this one. Try again.", pending.confirming)
end

for _, name in ipairs({ "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase" }) do
  hooksecurefunc(C_AuctionHouse, name, replaced)
end

hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, qty)
  if calling then return end
  local latest = ns.DB.market(ns.App.db, ns.App.marketKey()).latest[itemID]
  local low = latest and latest.tiers[1] and latest.tiers[1][1] or 0
  -- Without a quote the cost is taken to be today's price, so the units are never free.
  native = { itemID = itemID, qty = qty, total = quoted or low * qty }
  quoted = nil
  ns.Events.fire("BUY_CONFIRMED", itemID, qty, native.total)
end)

ns.Events.on("COMMODITY_PRICE_UPDATED", function(unit, total)
  quoted = total
  if not pending or pending.confirming then return end
  if math.floor(total / pending.qty) ~= unit then return fail("That price was for another purchase. Try again.") end
  local itemID = pending.itemID
  if total > pending.maxUnit * pending.qty then
    pending = nil
    call("CancelCommoditiesPurchase")
    ns.Events.fire("BUY_QUOTE", itemID, total, false)
    return
  end
  local noGold = short(total)
  if noGold then
    call("CancelCommoditiesPurchase")
    return fail(noGold)
  end
  local why = pending.check and pending.check(total)
  if why then
    pending = nil
    call("CancelCommoditiesPurchase")
    ns.Events.fire("BUY_QUOTE", itemID, total, false, why)
    return
  end
  pending.total, pending.kept = total, kept()
  ns.Events.fire("BUY_QUOTE", itemID, total, true)
end)

ns.Events.on("COMMODITY_PRICE_UNAVAILABLE", function()
  if not pending or pending.confirming then return end
  fail("That many are not for sale right now.")
end)

local function removeBought(itemID, qty)
  local latest = ns.DB.market(ns.App.db, ns.App.marketKey()).latest[itemID]
  if not latest then return end
  latest.qty = math.max(0, latest.qty - qty)
  while qty > 0 and latest.tiers[1] do
    local tier = latest.tiers[1]
    local used = math.min(qty, tier[2])
    tier[2] = tier[2] - used
    qty = qty - used
    if tier[2] == 0 then table.remove(latest.tiers, 1) end
  end
end

ns.Events.on("COMMODITY_PURCHASE_SUCCEEDED", function()
  local done = native
  native = nil
  if pending and pending.confirming then done, pending = pending, nil end
  if not done then return end
  removeBought(done.itemID, done.qty)
  ns.Events.fire("BUY_DONE", done.itemID, done.qty, done.total)
  ns.Events.fire("DATA_CHANGED")
end)

ns.Events.on("COMMODITY_PURCHASE_FAILED", function()
  local failed = pending and pending.confirming and pending or native
  native = nil
  if failed then ns.Events.fire("BUY_REVERSED", failed.itemID, failed.qty) end
  if not pending or not pending.confirming then return end
  fail("The purchase did not go through. The price probably changed.")
end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  if not pending then return end
  fail(pending.confirming and "The auction house closed. Check your mail to see whether it was bought."
    or "The auction house closed. Nothing was bought.", pending.confirming)
end)
