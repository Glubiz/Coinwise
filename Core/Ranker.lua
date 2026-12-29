local _, ns = ...

local Ranker = {}
ns.Ranker = Ranker

-- One-unit tests of unproven vendor prices go below everything else, and only a few of them.
local TESTS = 6

-- A craft beyond demand with at least half of its cost already paid.
local function started(play)
  return play.under and play.risk.sunk > 0 and play.risk.sunk >= play.risk.cash
end

local function better(a, b)
  if not a then return b end
  if not b then return a end
  -- A craft beyond demand that is not started gives way. Only `a`, the auction craft, can be one.
  if a.under and not started(a) then return b end
  if b.gph > a.gph then return b end
  return a
end

local function byGph(a, b)
  if a.gph ~= b.gph then return a.gph > b.gph end
  return a.id < b.id
end

-- Who a product belongs to: the best started craft beyond demand, or false when a normal play sells it too.
local function owners(first, ranked)
  local owner = {}
  for _, list in ipairs({ first, ranked }) do
    for _, play in ipairs(list) do
      local product = not play.farm and play.itemID
      if product and started(play) then
        owner[product] = owner[product] or play
      elseif product and not play.under and owner[product] == nil then
        owner[product] = false
      end
    end
  end
  return owner
end

-- Plays selling the same item share its limit: a later one stays only if both fit together. With a craft beyond
-- demand among them, only one stays.
local function share(P, taken, owner, slow, list, dropped)
  local kept = {}
  for _, play in ipairs(list) do
    local risk, before = play.risk, taken[play.itemID]
    -- Farms sell nothing you have to buy or make, so they are left out.
    local product = not play.farm and play.itemID
    local own, alone = owner[product or 0], false
    if own then
      alone = own ~= play
    elseif product then
      -- A craft beyond demand gives way to a normal play, and is never shown beside another.
      alone = own == false and play.under or slow[product] ~= nil and (slow[product] or play.under)
    end
    local sum = risk
    if risk and before then
      sum = { units = before.units + risk.units, cash = before.cash + risk.cash, sunk = before.sunk + risk.sunk,
        sales = before.sales and risk.sales }
    end
    if not alone and (not before or not sum or P:fits(play.itemID, sum.units, sum.cash, sum.sunk, sum.sales)) then
      kept[#kept + 1] = play
      if product then slow[product] = slow[product] or play.under or false end
      -- Farms name no item and risk nothing.
      if risk then taken[play.itemID] = sum end
    -- A hidden craft beyond demand stays hidden: offered again it would be a second plan for the product.
    elseif dropped and not play.under then
      dropped[#dropped + 1] = play
    end
  end
  return kept
end

-- The cheapest test of each item, best first. Only the ones shown are checked against the game's tooltip.
local function shownTests(P, tests)
  local cheapest = {}
  for _, test in ipairs(tests) do
    local other = cheapest[test.itemID]
    if not other or test.cash < other.cash or (test.cash == other.cash and byGph(test, other)) then
      cheapest[test.itemID] = test
    end
  end
  local ordered, shown = {}, {}
  for _, test in pairs(cheapest) do ordered[#ordered + 1] = test end
  table.sort(ordered, byGph)
  -- Together the tests also stay within the limit on unsold goods.
  local room = math.max(0, P:room())
  for _, test in ipairs(ordered) do
    if #shown == TESTS then break end
    if test.cash <= room and P:vendorSellable(test.itemID) then
      shown[#shown + 1], room = test, room - test.cash
    end
  end
  return shown
end

function Ranker.plays(args)
  local P, char = args.P, args.char or {}
  local limit = args.minutes and args.minutes * 60
  local first, ranked, tests, sellFirst = {}, {}, {}, {}

  local function add(list, play)
    if not play or (limit and play.seconds > limit) then return end
    -- A pinned product is planned by its pin alone.
    if play.itemID and play.itemID == args.pinned then return end
    if play.test then list = tests end
    list[#list + 1] = play
  end

  local opts = { seconds = limit }
  for _, recipeID in ipairs(ns.Stats.sortedKeys(char.recipes)) do
    local recipe = char.recipes[recipeID]
    if ns.Cooldowns.has(recipe) then
      if not ns.Cooldowns.unread(recipe) then
        add(first, ns.Deals.cooldown(P, recipe, (char.cooldowns or {})[recipeID], args.now))
      end
    else
      local auction = ns.Deals.craft(P, recipe, opts)
      local vendor, why = ns.Deals.craftVendor(P, recipe, opts)
      if why == ns.Deals.SELL_FIRST then sellFirst[recipe.itemID] = true end
      if vendor and vendor.test then
        add(ranked, auction)
        add(ranked, vendor)
      else
        add(ranked, better(auction, vendor))
      end
    end
  end

  local salt = char.salt
  if salt then add(first, ns.Deals.cooldown(P, ns.Cooldowns.SALT, salt.ready, args.now)) end

  -- Both kinds of flip buy the same listings, so only the larger one is offered.
  for itemID in pairs(P.market.latest) do
    local flip = ns.Deals.flip(P, itemID)
    local vendorFlip, why = ns.Deals.vendorFlip(P, itemID)
    if why == ns.Deals.SELL_FIRST then sellFirst[itemID] = true end
    if flip and vendorFlip then
      add(ranked, not vendorFlip.test and vendorFlip.gain >= flip.gain and vendorFlip or flip)
    else
      add(ranked, flip or vendorFlip)
    end
  end

  local worthTrying = {}
  if args.mode ~= "town" then
    local ctx = {}
    for key, value in pairs(args.ctx or {}) do ctx[key] = value end
    ctx.minutes = ctx.minutes or args.minutes
    local farms, own = args.farms or {}, args.ownFarms or {}
    -- A farm estimate is already scaled to the session length.
    for _, farm in ipairs(ns.Farms.candidates(farms, ctx)) do
      ranked[#ranked + 1] = ns.Farms.estimate(P, farm, own[farm.key], ctx)
    end
    worthTrying = ns.Farms.untried(P, farms, own, ctx)
    -- Only dungeons with enough finished runs of your own have a gold per hour.
    for _, group in ipairs(args.dungeons or {}) do
      if group.gph and group.gph > 0 then
        add(ranked, { id = "dungeon:" .. group.key, kind = "dungeon", dungeon = group.key, title = group.name,
          gph = group.gph, gain = group.gold, seconds = math.floor(group.done), runs = group.finished, buys = {} })
      end
    end
  end

  table.sort(first, function(a, b)
    if a.gain ~= b.gain then return a.gain > b.gain end
    return a.id < b.id
  end)
  table.sort(ranked, byGph)
  local taken, owner, slow, dropped = {}, owners(first, ranked), {}, {}
  first = share(P, taken, owner, slow, first, dropped)
  ranked = share(P, taken, owner, slow, ranked, dropped)
  for _, test in ipairs(shownTests(P, share(P, taken, owner, slow, tests))) do ranked[#ranked + 1] = test end
  return { first = first, ranked = ranked, dropped = dropped, worthTrying = worthTrying, sellFirst = sellFirst }
end

function Ranker.buys(result)
  local buys = {}
  for _, plays in ipairs({ result.first, result.ranked }) do
    for _, play in ipairs(plays) do
      for _, buy in ipairs(play.buys or {}) do
        buys[#buys + 1] = { itemID = buy.itemID, qty = buy.qty, cost = buy.cost, maxUnit = buy.maxUnit, play = play }
      end
    end
  end
  return buys
end

local function whySkip(P, itemID, flipWhy, vendorWhy)
  if P:bound(itemID) then return "Binds to you, so it cannot be resold." end
  local low = P:low(itemID)
  if not low then return "Not listed right now." end
  if vendorWhy then return vendorWhy end
  if P:moved(itemID) then return ns.Deals.MOVED end
  if not P:commodity(itemID) then return "Gear variants share one price, so it is not flipped." end
  local usual = P:usual(itemID)
  local days = usual and usual.n or 0
  if days < ns.Deals.FLIP_DAYS then return "Only " .. days .. " days of prices. Five are needed." end
  if not P:proven(itemID) then return "Too few are listed to trust the price." end
  if low > ns.Deals.FLIP_BELOW * usual.mid then
    return "At " .. ns.Format.money(low) .. " it is not cheap against the usual " .. ns.Format.money(usual.mid) .. "."
  end
  if P:wanted(itemID) < 1 then return "You already have or list enough of it." end
  return flipWhy or "Cheap, but relisting would not earn anything after the cut and the next listing."
end

function Ranker.skips(P, ids)
  local skips = {}
  for _, itemID in ipairs(ids) do
    local flip, flipWhy = ns.Deals.flip(P, itemID)
    local vendorFlip, vendorWhy = ns.Deals.vendorFlip(P, itemID)
    if not flip and not vendorFlip and not P:keptAll(itemID) then
      skips[#skips + 1] = { itemID = itemID, reason = whySkip(P, itemID, flipWhy, vendorWhy) }
    end
  end
  return skips
end
