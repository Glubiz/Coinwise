local _, ns = ...

local Deals = {}
ns.Deals = Deals

local AUCTION_SECONDS = 60
local CAST_SECONDS = 10
local SPREAD = { own = 0.1, some = 0.2, guess = 0.3, vendor = 0, listing = 0.2 }
local money = ns.Format.money

Deals.MAX_CRAFTS = 200
Deals.FLIP_BELOW, Deals.FLIP_DAYS = 0.75, 5
-- Percent a craft, a price step or a whole play must earn over what it costs.
Deals.MIN_RETURN = 10
-- Percent above the planned cost a quoted total may be.
Deals.QUOTE_PERCENT = 5
-- How long the price of one item, asked for by itself, allows a purchase.
Deals.CHECK_SECONDS = 600
Deals.MOVED = "The price has moved a lot. Waiting for new data."
Deals.NO_GOLD = "That is all your gold pays for."
Deals.RISKY = "Limited to " .. ns.Pricing.RISK_PERCENT .. "% of your gold until you have sold this yourself."
Deals.SELL_FIRST = "You have one. Sell it to a vendor before getting more."
Deals.HALF = "Half your gold is in unsold goods. Sell some before buying more."
Deals.NEAR_HALF = "Limited so that at most half your gold is in unsold goods."
local TOO_RISKY = "Buying it would put over " .. ns.Pricing.RISK_PERCENT ..
  "% of your gold at risk before you have sold it yourself."
local TEST_DEAR = "One costs over " .. ns.Pricing.TEST_PERCENT ..
  "% of your gold, too much to test a price that is not proven."
local ONE_VERSION = "One at a time: versions of this item share an ID."
local NOT_PROVEN = "Not proven. Try one before you buy more."
local PAID_BEFORE = "A vendor has paid you this price before."

function Deals.pays(gain, cost)
  return gain > 0 and gain * 100 >= cost * Deals.MIN_RETURN
end

function Deals.sure(P, itemID, confidence)
  if confidence == "vendor" or confidence == "listing" then
    if not P:vendorProven(itemID) then return NOT_PROVEN end
    if confidence == "vendor" then return PAID_BEFORE end
    return PAID_BEFORE .. " The listings may be gone."
  end
  if confidence == "own" then
    return "Fairly sure. You sold " .. P:sold(itemID) .. " in the last two weeks."
  end
  if confidence == "some" then
    return "Less sure. Based on " .. P:usual(itemID).n .. " days of prices, not on your own sales."
  end
  return "A first guess. Scan for a few more days."
end

-- Why a quoted `total` for one of the play's purchases must be refused, or nil when the plan still holds at it.
function Deals.quoted(P, play, buy, total)
  if total * 100 > buy.cost * (100 + Deals.QUOTE_PERCENT) then
    return "The price is now " .. money(total) .. ", more than " .. Deals.QUOTE_PERCENT .. "% above the plan."
  end
  local extra = math.max(0, total - buy.cost)
  if play.cash + extra > P:cash() then return "At that price your gold does not cover the plan." end
  if not Deals.pays(play.gain - extra, play.cost + extra) then
    return "At that price the plan earns less than " .. Deals.MIN_RETURN .. "%."
  end
  local risk = play.risk
  if risk and not P:fits(play.itemID, risk.units, risk.cash + extra, risk.sunk, risk.sales) then
    return "At that price it passes your limit on unsold goods."
  end
end

-- Which of the two limits on unsold goods stops a purchase of `cash`.
function Deals.blocked(P, cash)
  if cash <= P:room() then return Deals.RISKY end
  return P:full() and Deals.HALF or Deals.NEAR_HALF
end

local function claimReason(price)
  return "The game lists a vendor price of " .. money(price) .. ", but it has been wrong for some items. " ..
    "The full amount appears once a vendor has paid for one."
end

local function vendorRow(P, itemID, price, copper)
  local label = "Vendor pays " .. money(price) .. " each"
  if not P:vendorProven(itemID) then label = "Listed vendor price " .. money(price) .. ", not proven" end
  return { label = label, copper = copper }
end

local function play(P, fields)
  local spread = SPREAD[fields.confidence]
  fields.gph = math.floor(fields.gain * 3600 / fields.seconds)
  fields.low = math.floor(fields.gph * (1 - spread))
  fields.high = math.floor(fields.gph * (1 + spread))
  fields.sure = fields.sure or Deals.sure(P, fields.itemID, fields.confidence)
  if fields.confidence ~= "vendor" and fields.confidence ~= "listing" and P:moved(fields.itemID) then
    fields.sure = Deals.MOVED
  end
  fields.id = fields.kind .. ":" .. (fields.recipeID or fields.itemID)
  return fields
end

-- A test of an unproven vendor price has to be cheap, on top of the limit on what you never sold.
local function testFits(P, itemID, units, cash, sunk)
  if P.money and cash * 100 > P:cash() * ns.Pricing.TEST_PERCENT then return false end
  return P:fits(itemID, units, cash, sunk)
end

-- The units about two days of demand take in.
local function absorbed(P, itemID, units)
  return math.min(units, math.floor(2 * P:demand(itemID)))
end

-- For a craft beyond demand only those count as sold, less the deposit on every unit.
local function slowSale(P, itemID, unit, units)
  return P:net(itemID, unit, absorbed(P, itemID, units), false, 0) - P:deposit(itemID, units)
end

local function daily(demand)
  if demand < 1 then return "less than 1 sells" end
  local whole = math.floor(demand)
  return "about " .. whole .. (whole == 1 and " sells" or " sell")
end

-- Auction sale of a batch: the rows of the sum, and the copper expected back.
local function auctionSale(P, itemID, unit, units, net)
  local gross = unit * units
  local cut = math.floor(gross * P.cut)
  net = net or P:net(itemID, unit, units)
  local sum = {
    { label = "Sales at " .. money(unit) .. " each", copper = gross },
    { label = "Auction house cut", copper = -cut },
  }
  local risk = net - (gross - cut)
  if risk ~= 0 then sum[#sum + 1] = { label = "Allowance for not selling", copper = risk } end
  return sum, net
end

-- Uses your own stock first, then buys from the cheaper of the auction ladder and a vendor.
-- Nil when there is not enough.
function Deals.shop(P, needs)
  local basket = { cost = 0, vendorCost = 0, ownedCost = 0, paidCost = 0, buys = {}, vendor = {}, owned = {} }
  for _, itemID in ipairs(ns.Stats.sortedKeys(needs)) do
    local need = needs[itemID]
    local held = math.min(need, P:owned(itemID))
    if need > held and P:holdsBack(itemID) then return nil end
    basket.paidCost = basket.paidCost + P:paidValue(itemID)
    if held > 0 then
      basket.owned[#basket.owned + 1] = { itemID = itemID, qty = held }
      basket.ownedCost = basket.ownedCost + P:ownedValue(itemID, held)
      need = need - held
    end
    local latest = P.market.latest[itemID]
    local tiers = latest and latest.tiers
    local price = ns.VendorGoods and ns.VendorGoods[itemID]
    local qty, cost = ns.Ladder.upTo(tiers, price and price - 1, need)
    if qty < need and not price then return nil end
    -- Coinwise cannot buy or follow what is sold one auction at a time.
    if qty > 0 and not P:commodity(itemID) then return nil end
    if qty > 0 then
      local _, _, topUnit = ns.Ladder.take(tiers, qty)
      basket.buys[#basket.buys + 1] = { itemID = itemID, qty = qty, cost = cost, maxUnit = topUnit }
    end
    if qty < need then
      local spent = (need - qty) * price
      basket.vendor[#basket.vendor + 1] = { itemID = itemID, qty = need - qty, cost = spent }
      basket.vendorCost = basket.vendorCost + spent
    end
    basket.cost = basket.cost + cost
  end
  basket.cost = basket.cost + basket.vendorCost + basket.ownedCost
  return basket
end

local function needsFor(recipe, crafts)
  local needs = {}
  for _, reagent in ipairs(recipe.reagents) do
    needs[reagent[1]] = (needs[reagent[1]] or 0) + reagent[2] * crafts
  end
  return needs
end

-- Adds crafts one at a time while the next one still earns enough, the gold lasts and `fits` allows it.
local function batch(P, recipe, limit, limitWhy, value, fits)
  local crafts, basket, worth, size, stopped = 0, nil, 0, 0, nil
  while size < limit do
    size = size + 1
    local nextBasket = Deals.shop(P, needsFor(recipe, size))
    if not nextBasket then return crafts, basket, worth, stopped or "Not enough materials listed for more." end
    local nextWorth = value(size)
    local added = nextBasket.cost - (basket and basket.cost or 0)
    local gain = nextWorth - worth - added
    if gain <= 0 then
      return crafts, basket, worth, stopped or "The next one would cost more in materials than it brings in."
    end
    if not Deals.pays(gain, added) then
      return crafts, basket, worth,
        stopped or "The next one would earn less than " .. Deals.MIN_RETURN .. "% on its materials."
    end
    local cash = nextBasket.cost - nextBasket.ownedCost
    if cash > P:cash() then return crafts, basket, worth, stopped or Deals.NO_GOLD end
    if fits and not fits(size, cash, nextBasket.paidCost) then
      stopped = stopped or Deals.blocked(P, cash)
      -- With materials you paid for, a larger batch can average lower and fit again.
      if nextBasket.paidCost == 0 or cash > P:room() then return crafts, basket, worth, stopped end
    else
      crafts, basket, worth, stopped = size, nextBasket, nextWorth, nil
    end
  end
  return crafts, basket, worth, stopped or limitWhy
end

local function castSeconds(recipe)
  return recipe.castSeconds or CAST_SECONDS
end

local function craftLimit(recipe, opts)
  local limit, why = Deals.MAX_CRAFTS, "One batch is capped at " .. Deals.MAX_CRAFTS .. "."
  if not opts or not opts.seconds then return limit, why end
  local fits = math.floor((opts.seconds - AUCTION_SECONDS) / castSeconds(recipe))
  if fits < limit then return fits, "That is what fits in your time." end
  return limit, why
end

local function craftPlay(P, recipe, kind, crafts, basket, fields)
  local bought = basket.cost - basket.vendorCost - basket.ownedCost
  if bought > 0 then
    fields.sum[#fields.sum + 1] = { label = "Materials from the auction house", copper = -bought }
  end
  if basket.ownedCost > 0 then
    fields.sum[#fields.sum + 1] = { label = "Materials you already have", copper = -basket.ownedCost }
    for _, held in ipairs(basket.owned) do
      fields.reason = fields.reason .. " Use " .. held.qty .. " " .. P:name(held.itemID) .. " you already have."
    end
  end
  if basket.vendorCost > 0 then
    fields.sum[#fields.sum + 1] = { label = "Materials from a vendor", copper = -basket.vendorCost }
    for _, stock in ipairs(basket.vendor) do
      fields.reason = fields.reason .. " Buy " .. stock.qty .. " " .. P:name(stock.itemID) .. " from a vendor."
    end
  end
  fields.kind, fields.recipeID, fields.itemID, fields.qty = kind, recipe.id, recipe.itemID, crafts
  fields.profession = recipe.profession
  fields.title = "Craft " .. crafts .. " x " .. (P:name(recipe.itemID))
  if fields.test then fields.title = "Test first: craft " .. crafts .. " x " .. P:name(recipe.itemID) .. " and sell it to a vendor" end
  fields.seconds = crafts * castSeconds(recipe) + AUCTION_SECONDS
  fields.town, fields.buys = true, basket.buys
  fields.cash, fields.cost = basket.cost - basket.ownedCost, basket.cost
  -- What plays selling the same item have to share; a proven vendor sale risks nothing.
  if fields.confidence ~= "vendor" or fields.test then
    fields.risk = { units = crafts * (recipe.min or 1), cash = fields.cash, sunk = basket.paidCost,
      sales = not fields.test }
  end
  fields.owned, fields.ownedCost, fields.vendorCost = basket.owned, basket.ownedCost, basket.vendorCost
  fields.vendor = basket.vendor
  if fields.confidence == "vendor" and not fields.test and #basket.buys > 0 then
    fields.sure = PAID_BEFORE .. " The material listings may be gone."
  end
  return play(P, fields)
end

function Deals.craft(P, recipe, opts)
  local itemID, yield = recipe.itemID, recipe.min or 1
  local unit = P:sell(itemID)
  if not unit or P:keptAll(itemID) then return nil end

  local limit, why = craftLimit(recipe, opts)
  local demand, open = P:demand(itemID), P:wanted(itemID)
  local wanted = math.floor(open / yield)
  -- Demand under one craft's yield allows one, while you hold none of it.
  local under = wanted == 0 and demand > 0 and P:held(itemID) == 0
  if under then wanted = 1 end
  if wanted < limit then
    limit, why = wanted, "Demand: " .. daily(demand) .. " a day."
    if under then why = "Makes " .. yield .. ", " .. daily(demand) .. " a day." end
    if open < demand then why = why .. " What you already have or listed counts against it." end
  end

  -- The least deposit is paid once, so the batch has to earn it and not the first craft.
  local crafts, basket, _, limitWhy = batch(P, recipe, limit, why, function(n)
    if under then return slowSale(P, itemID, unit, n * yield) end
    return P:net(itemID, unit, n * yield, false, P:stepDeposit(itemID, n * yield))
  end, function(n, cash, sunk)
    return P:fits(itemID, n * yield, cash, sunk, true)
  end)
  if crafts == 0 then return nil end

  local units, value = crafts * yield, nil
  if under then units, value = absorbed(P, itemID, units), slowSale(P, itemID, unit, units) end
  local sum, worth = auctionSale(P, itemID, unit, units, value)
  if not Deals.pays(worth - basket.cost, basket.cost) then return nil end
  return craftPlay(P, recipe, "craft", crafts, basket, {
    gain = worth - basket.cost, confidence = P:confidence(itemID), sum = sum, limitWhy = limitWhy, cut = P.cut,
    under = under or nil, unit = unit,
    reason = "Sells for about " .. money(unit) .. " each on the auction house.",
  })
end

function Deals.craftVendor(P, recipe, opts)
  local itemID, yield = recipe.itemID, recipe.min or 1
  local price = P:vendor(itemID)
  if not price or price <= 0 or P:keptAll(itemID) then return nil end

  local limit, why = craftLimit(recipe, opts)
  local test = not P:vendorProven(itemID)
  if test and limit > 1 then limit, why = 1, "One craft only, until a vendor has paid for this." end
  if not test and limit > 1 and not P:commodity(itemID) then limit, why = 1, ONE_VERSION end
  local crafts, basket, worth, limitWhy = batch(P, recipe, limit, why, function(n)
    return price * n * yield
  end)
  if crafts == 0 then return nil end
  if test then
    if P:held(itemID) > 0 then return nil, Deals.SELL_FIRST end
    if not testFits(P, itemID, yield, basket.cost - basket.ownedCost, basket.paidCost) then return nil, TEST_DEAR end
  end

  return craftPlay(P, recipe, "craftvendor", crafts, basket, {
    gain = worth - basket.cost, confidence = "vendor", limitWhy = limitWhy, test = test or nil,
    sum = { vendorRow(P, itemID, price, worth) },
    reason = test and (P:vendorStale(itemID) or claimReason(price)) or "A vendor pays more than the materials cost.",
  })
end

function Deals.cooldown(P, recipe, readyAt, now)
  if (readyAt and readyAt > now) or P:keptAll(recipe.itemID) then return nil end
  local basket = Deals.shop(P, needsFor(recipe, 1))
  if not basket then return nil end

  local itemID, yield = recipe.itemID, recipe.min or 1
  local unit = P:wanted(itemID) >= 1 and P:sell(itemID)
  local vendor = P:vendorFloor(itemID)
  local sum, worth, confidence, reason
  if unit then
    sum, worth = auctionSale(P, itemID, unit, yield)
    confidence = P:confidence(itemID)
    reason = "Sells for about " .. money(unit) .. " each on the auction house."
  end
  if not unit or vendor * yield > worth then
    worth, confidence = vendor * yield, "vendor"
    sum = { vendorRow(P, itemID, vendor, worth) }
    reason = "A vendor pays more than the materials cost."
  end
  local cash = basket.cost - basket.ownedCost
  if not Deals.pays(worth - basket.cost, basket.cost) or cash > P:cash() then return nil end
  if confidence ~= "vendor" and not P:fits(itemID, yield, cash, basket.paidCost, true) then return nil end

  return craftPlay(P, recipe, "cooldown", 1, basket,
    { gain = worth - basket.cost, confidence = confidence, sum = sum, reason = reason, cut = P.cut })
end

-- Buys whole cheap price steps only: what is left behind would be the competition.
-- Without a play, the second result says whether the return or the gold was too small.
function Deals.flip(P, itemID)
  if P:bound(itemID) or P:keptAll(itemID) then return nil end
  local low = P:low(itemID)
  if not low or not P:mayReach(itemID, low / Deals.FLIP_BELOW, Deals.FLIP_DAYS) then return nil end
  local usual = P:usual(itemID)
  if low > Deals.FLIP_BELOW * usual.mid or not P:sell(itemID) then return nil end
  if P:resalePaused(itemID) then return nil, Deals.MOVED end

  local tiers = P.market.latest[itemID].tiers
  local demand = P:wanted(itemID)
  local qty, cost, best, limitWhy, whyNone = 0, 0, nil, nil, nil
  for i, tier in ipairs(tiers) do
    if tier[1] > Deals.FLIP_BELOW * usual.mid or qty + tier[2] > demand then break end
    qty, cost = qty + tier[2], cost + tier[1] * tier[2]
    local following = tiers[i + 1]
    local unit = P:capped(itemID, usual.mid)
    if following then
      unit = math.min(unit, following[1])
    elseif P:listed(itemID) > qty then
      unit = tier[1]
    end
    local gain = P:net(itemID, unit, qty) - cost
    -- A bigger purchase must also pay on the money it adds to the best one so far.
    if Deals.pays(gain, cost) and (not best or Deals.pays(gain - best.gain, cost - best.cost)) then
      if cost > P:cash() then
        limitWhy, whyNone = Deals.NO_GOLD, "You do not carry enough gold to buy it."
        break
      end
      if not P:fits(itemID, qty, cost, 0, true) then
        limitWhy = Deals.blocked(P, cost)
        whyNone = limitWhy == Deals.RISKY and TOO_RISKY or limitWhy
        break
      end
      best = { gain = gain, qty = qty, cost = cost, unit = unit, maxUnit = tier[1] }
    elseif gain > 0 and not whyNone then
      whyNone = "Cheap, but relisting would earn less than " .. Deals.MIN_RETURN .. "% on what it costs."
    end
  end
  if not best then return nil, whyNone end

  local sum = auctionSale(P, itemID, best.unit, best.qty)
  sum[#sum + 1] = { label = "Purchase", copper = -best.cost }
  return play(P, {
    kind = "flip", itemID = itemID, qty = best.qty, gain = best.gain, seconds = AUCTION_SECONDS, town = true,
    confidence = P:confidence(itemID), sum = sum, cash = best.cost, cost = best.cost, limitWhy = limitWhy, cut = P.cut,
    risk = { units = best.qty, cash = best.cost, sunk = 0, sales = true },
    title = "Buy " .. best.qty .. " x " .. P:name(itemID) .. " and relist",
    reason = "Listed from " .. money(low) .. ", usually " .. money(usual.mid) .. " over " .. usual.n ..
      " days of prices. Relist at " .. money(best.unit) .. ".",
    buys = { { itemID = itemID, qty = best.qty, cost = best.cost, maxUnit = best.maxUnit } },
  })
end

-- Takes every listed unit that returns enough, or as many of them as the gold pays for.
-- Without a play, the second result says whether the return or the gold was too small.
function Deals.vendorFlip(P, itemID)
  local price, latest = P:vendor(itemID), P.market.latest[itemID]
  if not price or not latest or P:bound(itemID) or P:keptAll(itemID) then return nil end
  local test = not P:vendorProven(itemID)
  local single = test or not P:commodity(itemID)

  local qty, cost, maxUnit, limitWhy = 0, 0, nil, nil
  for _, tier in ipairs(latest.tiers) do
    local unit = tier[1]
    if not Deals.pays(price - unit, unit) then break end
    local offered = single and 1 or tier[2]
    local count = math.min(offered, math.floor((P:cash() - cost) / unit))
    if count > 0 then
      qty, cost, maxUnit = qty + count, cost + count * unit, unit
    end
    if count < offered then
      limitWhy = Deals.NO_GOLD
      break
    end
    if single then break end
  end
  if single and not test then limitWhy = limitWhy or ONE_VERSION end
  if qty == 0 then
    if limitWhy == Deals.NO_GOLD then return nil, "You do not carry enough gold to buy it." end
    local low = P:low(itemID)
    if not low or low >= price then return nil end
    if test then
      return nil, "The listed vendor price is under " .. Deals.MIN_RETURN .. "% above the cost, and not proven."
    end
    return nil, "A vendor pays more, but under " .. Deals.MIN_RETURN .. "% more than it costs."
  end
  if test then
    if P:held(itemID) > 0 then return nil, Deals.SELL_FIRST end
    if not testFits(P, itemID, qty, cost, 0) then return nil, TEST_DEAR end
  end

  local gain = price * qty - cost
  local title = "Buy " .. qty .. " x " .. P:name(itemID) .. " and sell to a vendor"
  if test then title = "Test first: buy " .. qty .. " x " .. P:name(itemID) .. " and sell it to a vendor" end
  return play(P, {
    kind = "vendorflip", test = test or nil, itemID = itemID, qty = qty, gain = gain, seconds = AUCTION_SECONDS, town = true,
    confidence = "listing", cash = cost, cost = cost, limitWhy = limitWhy,
    risk = test and { units = qty, cash = cost, sunk = 0 } or nil,
    title = title,
    reason = test and (P:vendorStale(itemID) or claimReason(price)) or "Listed below the " .. money(price) .. " a vendor pays.",
    sum = { vendorRow(P, itemID, price, price * qty),
      { label = "Purchase", copper = -cost } },
    buys = { { itemID = itemID, qty = qty, cost = cost, maxUnit = maxUnit } },
  })
end

local NO_LONGER = "At current prices this no longer pays."

local function missingPrice(P, itemID)
  return P:name(itemID) .. " cannot be priced now."
end

-- What the pinned plan can still do with what is held, without buying.
local function craftable(pin, recipe, have)
  local most = ns.Pin.left(pin)
  local needs = needsFor(recipe, 1)
  for itemID, per in pairs(needs) do most = math.min(most, math.floor(have(itemID) / per)) end
  return most
end

-- What `units` bought now would be relisted at, as a flip prices them.
local function relist(P, itemID, units, top)
  local usual, latest = P:usual(itemID), P.market.latest[itemID]
  if not usual or not P:sell(itemID) then return nil end
  local unit = P:capped(itemID, usual.mid)
  for _, tier in ipairs(latest.tiers) do
    if tier[1] > top then return math.min(unit, tier[1]) end
  end
  if P:listed(itemID) > units then return top end
  return unit
end

-- Why the player's own list stops a pinned plan from buying, or nil.
local function onHold(P, pin)
  local function hold(itemID)
    return "You keep " .. P:name(itemID) .. " back, so this plan is on hold."
  end
  if P:keptByPlayer(pin.itemID) then return hold(pin.itemID) end
  if not pin.recipeID then return nil end
  for _, material in ipairs(pin.materials) do
    local itemID = material.itemID
    if P:holdsBack(itemID) and ns.Pin.needs(pin, material) > P:owned(itemID) then return hold(itemID) end
  end
end

-- The most crafts up to `left` where each one past the `k` you can make now pays on its own, and their basket.
local function paying(P, pin, recipe, k, stepWorth)
  local crafts, basket = k, k > 0 and Deals.shop(P, needsFor(recipe, k)) or nil
  for n = k + 1, ns.Pin.left(pin) do
    local nextBasket = Deals.shop(P, needsFor(recipe, n))
    if not nextBasket then break end
    local added = nextBasket.cost - (basket and basket.cost or 0)
    if not Deals.pays(stepWorth(n * pin.yield) - stepWorth((n - 1) * pin.yield) - added, added) then break end
    crafts, basket = n, nextBasket
  end
  if crafts > k then return crafts, basket end
end

-- The most of `units` to resell where each further price step pays, its cost, dearest price and relisting price.
local function payingSteps(P, pin, units, price)
  local itemID, latest = pin.itemID, P.market.latest[pin.itemID]
  local best, qty = nil, 0
  for _, tier in ipairs(latest.tiers) do
    qty = math.min(units, qty + tier[2])
    local cost, _, top = ns.Ladder.take(latest.tiers, qty)
    local unit = pin.toVendor and price or relist(P, itemID, qty, top)
    if unit then
      local gain = (pin.toVendor and price * qty or P:net(itemID, unit, qty)) - cost
      if Deals.pays(gain, cost) and (not best or Deals.pays(gain - best.gain, cost - best.cost)) then
        best = { qty = qty, cost = cost, gain = gain, top = top, unit = unit }
      end
    end
    if qty == units then break end
  end
  return best
end

-- The play for what a pinned plan still has to buy, at today's prices and within today's limits. Without one, why
-- not, and how many crafts what you hold makes.
function Deals.pinned(P, pin, recipe, have)
  local itemID = pin.itemID
  local unit = not pin.toVendor and P:sell(itemID) or nil
  local price = pin.toVendor and P:vendor(itemID) or nil
  local bought = ns.Pin.bought(pin, have)
  local k = recipe and craftable(pin, recipe, have) or nil
  local slow = recipe and not pin.toVendor and P:demand(itemID) < pin.yield
  local function worth(units)
    if pin.toVendor then return price * units end
    if slow and units > 0 then return slowSale(P, itemID, unit, units) end
    return P:net(itemID, unit, units)
  end
  local function refuse(why)
    if not bought then return nil, why, k end
    if recipe and k > 0 then return nil, "Buying more does not pay now. Craft with what you have.", k end
    return nil, "Buying more does not pay now. See the Sell tab.", 0
  end

  local held = onHold(P, pin)
  if held then return nil, held, k end
  local missing = 0
  for _, material in ipairs(pin.materials) do missing = missing + ns.Pin.missing(pin, material, have) end
  if missing == 0 then return nil, "Nothing left to buy. Tick this step.", k end

  local priced = (price and price > 0) or unit ~= nil
  local basket, units, crafts
  if recipe then
    local left = ns.Pin.left(pin)
    local whole = Deals.shop(P, needsFor(recipe, left))
    if not whole then return refuse("Not enough is listed to finish this now.") end
    if not priced then return refuse(missingPrice(P, itemID)) end
    local own = k > 0 and worth(k * pin.yield) - Deals.shop(P, needsFor(recipe, k)).cost or 0
    local cash = whole.cost - whole.ownedCost
    if not Deals.pays(worth(left * pin.yield) - whole.cost - math.max(0, own), cash > 0 and cash or whole.cost) then
      return refuse(NO_LONGER)
    end
    -- As in a new plan, the least deposit is paid once, so the whole batch has to earn it and not the first craft.
    crafts, basket = paying(P, pin, recipe, k, function(n)
      if pin.toVendor or slow or n == 0 then return worth(n) end
      return P:net(itemID, unit, n, false, P:stepDeposit(itemID, n))
    end)
    if not crafts then return refuse(NO_LONGER) end
    units = crafts * pin.yield
    local paid = basket.cost - basket.ownedCost
    if not Deals.pays(worth(units) - basket.cost - math.max(0, own), paid > 0 and paid or basket.cost) then
      return refuse(NO_LONGER)
    end
  else
    local latest = P.market.latest[itemID]
    local cost, filled, top = ns.Ladder.take(latest and latest.tiers, missing)
    if filled < missing then return refuse("Not enough is listed to finish this now.") end
    if pin.kind == "flip" then unit = relist(P, itemID, missing, top) end
    if not (price and price > 0 or unit) then return refuse(missingPrice(P, itemID)) end
    if not Deals.pays(worth(missing) - cost, cost) then return refuse(NO_LONGER) end
    local best = payingSteps(P, pin, missing, price)
    if not best then return refuse(NO_LONGER) end
    units = best.qty
    unit = not pin.toVendor and best.unit or nil
    basket = { cost = best.cost, vendorCost = 0, ownedCost = 0, paidCost = 0, vendor = {}, owned = {},
      buys = { { itemID = itemID, qty = units, cost = best.cost, maxUnit = best.top } } }
  end

  local cash = basket.cost - basket.ownedCost
  if cash > P:cash() then return refuse(ns.Keep.nothing(P.money, P.kept) or Deals.NO_GOLD) end
  if pin.kind == "flip" and P:resalePaused(itemID) then return refuse(Deals.MOVED) end
  local risk
  if not pin.toVendor then
    risk = { units = units, cash = cash, sunk = basket.paidCost, sales = true }
    if not P:fits(itemID, units, cash, basket.paidCost, true) then return refuse(Deals.blocked(P, cash)) end
  elseif not P:vendorProven(itemID) then
    -- A vendor nobody has seen pay is a test, with the test's own limit.
    risk = { units = units, cash = cash, sunk = basket.paidCost, sales = false }
    if not testFits(P, itemID, units, cash, basket.paidCost) then return refuse(TEST_DEAR) end
  end

  local gain = worth(units) - basket.cost
  local sum
  if pin.toVendor then
    sum = { vendorRow(P, itemID, price, worth(units)) }
  elseif slow then
    sum = auctionSale(P, itemID, unit, absorbed(P, itemID, units), worth(units))
  else
    sum = auctionSale(P, itemID, unit, units)
  end
  return {
    id = "pin", kind = pin.kind, recipeID = pin.recipeID, itemID = itemID, qty = crafts or units,
    gain = gain, cost = basket.cost, cash = cash, buys = basket.buys, vendor = basket.vendor,
    owned = basket.owned, ownedCost = basket.ownedCost, vendorCost = basket.vendorCost, sum = sum, cut = P.cut,
    confidence = pin.toVendor and "vendor" or P:confidence(itemID), seconds = 60, town = true,
    risk = risk, unit = unit,
    title = P:name(itemID), reason = "For your pinned plan.",
    sure = Deals.sure(P, itemID, pin.toVendor and "vendor" or P:confidence(itemID)),
  }, nil, k
end

-- What must be priced before buying for a play: what it buys, and what it sells at auction.
function Deals.checks(planned)
  local ids, seen = {}, {}
  local function add(itemID)
    if not seen[itemID] then ids[#ids + 1] = itemID end
    seen[itemID] = true
  end
  for _, buy in ipairs(planned.buys) do add(buy.itemID) end
  if planned.confidence ~= "vendor" and planned.confidence ~= "listing" then add(planned.itemID) end
  return ids
end

-- A check from ahead of the clock is no check.
function Deals.fresh(latest, now)
  if not latest or not latest.checked then return false end
  return latest.checked <= now and now - latest.checked <= Deals.CHECK_SECONDS
end

-- The ones without a recent price of their own.
function Deals.stale(P, planned)
  local ids = {}
  for _, itemID in ipairs(Deals.checks(planned)) do
    if not Deals.fresh(P.market.latest[itemID], P.now) then ids[#ids + 1] = itemID end
  end
  return ids
end

-- Why a play is gone after its prices were checked.
function Deals.gone(P, planned)
  for _, itemID in ipairs(Deals.checks(planned)) do
    if not P:low(itemID) then return P:name(itemID) .. " is not listed now, so this no longer pays." end
  end
  local why
  if planned.kind == "flip" then why = select(2, Deals.flip(P, planned.itemID)) end
  if planned.kind == "vendorflip" then why = select(2, Deals.vendorFlip(P, planned.itemID)) end
  return why or "At the new prices this no longer pays within your limits."
end
