local _, ns = ...

local Ranker = {}
ns.Ranker = Ranker

-- One-unit tests of unproven vendor prices go below everything else, and only a few of them.
local TESTS = 3

local function better(a, b)
  if not a then return b end
  if not b then return a end
  if b.gph > a.gph then return b end
  return a
end

local function byGph(a, b)
  if a.gph ~= b.gph then return a.gph > b.gph end
  return a.id < b.id
end

function Ranker.plays(args)
  local P, char = args.P, args.char or {}
  local limit = args.minutes and args.minutes * 60
  local first, ranked, tests = {}, {}, {}

  local function add(list, play)
    if not play or (limit and play.seconds > limit) then return end
    if play.test then list = tests end
    list[#list + 1] = play
  end

  local opts = { seconds = limit }
  for _, recipeID in ipairs(ns.Stats.sortedKeys(char.recipes)) do
    local recipe = char.recipes[recipeID]
    if recipe.cooldown then
      add(first, ns.Deals.cooldown(P, recipe, (char.cooldowns or {})[recipeID], args.now))
    else
      local auction, vendor = ns.Deals.craft(P, recipe, opts), ns.Deals.craftVendor(P, recipe, opts)
      if vendor and vendor.test then
        add(ranked, auction)
        add(ranked, vendor)
      else
        add(ranked, better(auction, vendor))
      end
    end
  end

  -- Both kinds of flip buy the same listings, so only the larger one is offered.
  for itemID in pairs(P.market.latest) do
    local flip, vendorFlip = ns.Deals.flip(P, itemID), ns.Deals.vendorFlip(P, itemID)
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
  end

  table.sort(first, function(a, b)
    if a.gain ~= b.gain then return a.gain > b.gain end
    return a.id < b.id
  end)
  table.sort(ranked, byGph)
  table.sort(tests, byGph)
  for i = 1, math.min(TESTS, #tests) do ranked[#ranked + 1] = tests[i] end
  return { first = first, ranked = ranked, worthTrying = worthTrying }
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
    if not flip and not vendorFlip then
      skips[#skips + 1] = { itemID = itemID, reason = whySkip(P, itemID, flipWhy, vendorWhy) }
    end
  end
  return skips
end
