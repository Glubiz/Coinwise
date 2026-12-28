local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local DAY = 86400

-- One item held, with `spec` for the market and `held` for the record and the bags.
local function goods(spec, held, opts)
  local w = h.world()
  spec.commodity = spec.commodity == nil or spec.commodity
  w.put(1, spec)
  opts = opts or {}
  -- Looked up by itself, unless only a scan saw it.
  w.market.latest[1].checked = not opts.scanned and h.NOW or nil
  local holdings = { test = { [1] = held.record } }
  local log = w.ns.Ledger.new(holdings, h.NOW)
  for _, post in ipairs(opts.posts or {}) do
    w.ns.Ledger.post(log, 1, "test", post[1], post[2], post[3], h.NOW - (post[4] or 60))
  end
  if opts.lost then log.lost = { [1] = opts.lost } end
  if opts.setup then opts.setup(w) end
  local P = w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY, now = h.NOW,
    vendorSeen = w.db.vendorSeen, vendorSold = w.db.vendorSold, neutral = opts.neutral,
    unpriced = opts.unpriced, deposit = opts.deposit, keep = opts.keep })
  local list = w.ns.Seller.list(P, { holdings = holdings, key = "test", log = log, now = h.NOW,
    count = function(id) return id == 1 and held.bags or 0 end })
  return list[1], P, w
end

local function flat(price, extra)
  local spec = { tiers = { { price, 100 } }, usual = price, days = 10, sold = 60 }
  for key, value in pairs(extra or {}) do spec[key] = value end
  return spec
end

test("break-even covers the cost, the cut of either house and the deposits to be lost", function()
  for _, neutral in ipairs({ false, true }) do
    local item, P = goods(flat(5000, { vendor = 500 }), { record = { qty = 5, unit = 1000 }, bags = 5 }, { neutral = neutral })
    -- 60% of what a vendor is said to pay, for 48 hours.
    local lost = 300 * (1 - 0.9) / 0.9
    local cut = neutral and 0.15 or 0.05
    eq(P.cut, cut)
    assert(item.breakEven * (1 - cut) - lost > 1000, "a profit at " .. item.breakEven)
    assert((item.breakEven - 1) * (1 - cut) - lost <= 1000, "no lower price does")
  end
end)

test("a break-even over 1g is one the shown price really reaches", function()
  local item, _, w = goods(flat(50000), { record = { qty = 1, unit = 10049 }, bags = 1 })
  eq(item.breakEven % 100, 0)
  assert(item.breakEven * 0.95 > 10049)
  eq(w.ns.Format.money(item.breakEven), "1g 6s")
end)

test("List it names the price and no more than sells in a day", function()
  local item = goods(flat(1000), { record = { qty = 40, unit = 500 }, bags = 40 })
  eq({ item.verdict, item.headline, item.price, item.count }, { "list", "List 6 now at 10s each", 1000, 6 })
  eq({ item.spent, item.back, item.gain }, { 3000, 5700, 2700 })
  assert(item.reason:find("Only about 6 more will sell in a day", 1, true), item.reason)
end)

test("goods without a recorded cost have no cost, profit or break-even, rather than zero", function()
  local item = goods(flat(1000), { bags = 5 })
  eq({ item.verdict, item.unit, item.spent, item.gain, item.breakEven }, { "list" })
  item = goods(flat(1000), { record = { qty = 2, unit = 500 }, bags = 5 })
  eq({ item.paid, item.qty, item.gain, item.breakEven ~= nil }, { 2, 5, nil, true })
end)

test("Wait below break-even, below the usual price and before a weekly peak", function()
  local item = goods(flat(1000), { record = { qty = 5, unit = 990 }, bags = 5 })
  eq({ item.verdict, item.headline }, { "wait", "Wait for 10s 45c or more" })
  item = goods(flat(1000, { usual = 1300 }), { record = { qty = 5, unit = 10 }, bags = 5 })
  eq({ item.verdict, item.headline }, { "wait", "Wait for a better price" })

  local function weekly(day)
    return goods({ tiers = { { 1000, 100 } } }, { record = { qty = 5, unit = 10 }, bags = 5 }, { setup = function(w)
      w.market.history[1] = {}
      for ago = 0, 34 do
        local weekday = w.ns.History.weekday(h.DAY - ago)
        w.ns.History.record(w.market.history, 1, h.DAY - ago, weekday == day and 1500 or 1000, 100)
      end
    end })
  end
  local today = h.world().ns.History.weekday(h.DAY)
  local names = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }
  local peak = today % 7 + 1
  item = weekly(peak)
  eq({ item.verdict, item.headline }, { "wait", "Wait for " .. names[peak] })
end)

test("undercut auctions are to be listed lower, and the lost deposit is named", function()
  local record = { qty = 5, unit = 100, listed = 5 }
  local item = goods(flat(1000), { record = record, bags = 0 }, { posts = { { 5, 1200, 20 } } })
  eq({ item.verdict, item.headline, item.back }, { "lower", "List 5 again at 10s each", 4750 - 100 })
  eq(item.reason, "You ask 12s, others ask 10s. Cancelling loses the deposit, 1s.")
  item = goods(flat(1000), { record = record, bags = 0 }, { posts = { { 5, 1200 } } })
  assert(item.reason:find("loses the deposit, about ", 1, true), "an unknown deposit is an estimate: " .. item.reason)
  item = goods(flat(1000), { record = record, bags = 0 }, { posts = { { 5, 1000, 20 } } })
  eq({ item.verdict, item.headline }, { "wait", "Leave them listed" })
end)

test("an auction is not relisted when the second deposit eats the profit", function()
  local record = { qty = 5, unit = 900, listed = 5 }
  local item = goods(flat(1000), { record = record, bags = 0 }, { posts = { { 5, 1200, 60 } } })
  eq({ item.verdict, item.headline }, { "wait", "Leave them listed" })
end)

test("auctions with an unseen price or a past end say so", function()
  local record = { qty = 5, unit = 100, listed = 5 }
  eq(goods(flat(1000), { record = record, bags = 0 }).headline, "Compare your price")
  local ended = { posts = { { 5, 1200, 20, 2 * DAY + 1 } } }
  eq(goods(flat(1000), { record = record, bags = 0 }, ended).headline, "Check your mail")
end)

test("a vendor is advised only once one has paid, and only when that beats the auction", function()
  local held = { record = { qty = 5, unit = 10 }, bags = 5 }
  local item = goods(flat(100, { vendor = 500, proven = true }), held)
  eq({ item.verdict, item.headline, item.back }, { "vendor", "Sell 5 to a vendor", 2500 })
  item = goods(flat(100, { vendor = 500 }), held)
  assert(item.verdict ~= "vendor", "unproven")
  assert(item.hint:find("no vendor has paid it to you yet", 1, true))
  item = goods(flat(1000, { vendor = 500, proven = true }), held)
  eq(item.verdict, "list")
  -- An auction that loses money on its deposit does not make an unproven price any better.
  item = goods(flat(1, { vendor = 5000 }), { bags = 5 })
  assert(item.verdict ~= "vendor", "unproven, against a losing auction")
end)

test("a vendor needs a sale of the last 7 days at the price the game still shows, else one is sold first", function()
  local held = { record = { qty = 5, unit = 10 }, bags = 5 }
  local function proof(age, claim)
    return goods(flat(100, { vendor = 500, proven = true }), held, { setup = function(w)
      w.db.vendorSold[1] = age and { t = h.NOW - age, claim = claim }
    end })
  end
  eq(proof(7 * DAY, 500).verdict, "vendor")
  for _, case in ipairs({ { 9 * DAY, 500, "You last sold this to a vendor 9 days ago. Sell one again first." },
    { 60, 400, "The game's vendor price changed since you sold this. Sell one again first." },
    { nil, nil, "You sold this to a vendor before, on an unknown day. Sell one again first." } }) do
    local item = proof(case[1], case[2])
    eq({ item.verdict, item.headline, item.hint, item.back }, { "test", "Sell 1 to a vendor first", case[3] })
  end
  local item = goods(flat(100, { vendor = 500 }), held)
  eq({ item.verdict, item.headline }, { "test", "Sell 1 to a vendor first" })
  item = goods(flat(100, { vendor = 500 }), held, { setup = function(w) w.db.vendorSeen[1] = 0 end })
  eq({ item.verdict, item.hint }, { "list" }, "a vendor refused it")
  item = goods(flat(100, { vendor = 500 }), held, { unpriced = setmetatable({}, { __index = function(cache, id)
    cache[id] = true
    return true
  end }) })
  eq({ item.verdict, item.hint }, { "list" }, "the game's own tooltip offers no price")
end)

test("a market that moved is not waited on, and the advice says why", function()
  local MOVED = "The price moved a lot lately, so the usual price and weekly peaks do not count for now."
  local function moved(w) w.market.moved = { [1] = { day = h.DAY, price = 1000 } } end
  local held = { record = { qty = 5, unit = 10 }, bags = 5 }
  local item = goods(flat(1000, { usual = 2000 }), held)
  eq(item.headline, "Wait for a better price")
  item = goods(flat(1000, { usual = 2000 }), held, { setup = moved })
  eq({ item.verdict, item.reason }, { "list", "Others ask 10s. " .. MOVED })
  local function peak(alsoMoved)
    return goods({ tiers = { { 1000, 100 } } }, held, { setup = function(w)
      local tomorrow = w.ns.History.weekday(h.DAY + 1)
      w.market.history[1] = {}
      for ago = 0, 34 do
        local price = w.ns.History.weekday(h.DAY - ago) == tomorrow and 1500 or 1000
        w.ns.History.record(w.market.history, 1, h.DAY - ago, price, 100)
      end
      if alsoMoved then moved(w) end
    end })
  end
  eq({ peak(false).verdict, peak(true).verdict }, { "wait", "list" })
  -- A loss is a loss whatever the market does.
  item = goods(flat(1000, { usual = 2000 }), { record = { qty = 5, unit = 990 }, bags = 5 }, { setup = moved })
  eq(item.verdict, "wait")
  assert(item.reason:find(MOVED, 1, true), item.reason)
end)

test("a price is old an hour after it was seen, also when only the item was looked up", function()
  local _, P, w = goods(flat(1000), { bags = 5 })
  eq(w.ns.Seller.old(P, 1), false)
  w.market.latest[1].t = h.NOW - 3601
  eq(w.ns.Seller.old(P, 1), true)
  w.market.latest[1].t = h.NOW + 60
  eq(w.ns.Seller.old(P, 1), true)
end)

test("learning lists fewer, but never turns goods into a vendor sale", function()
  local function advised(rounds)
    return goods(flat(20000, { vendor = 3000, proven = true, sold = 0 }), { record = { qty = 10, unit = 10000 }, bags = 10 },
      { setup = function(w)
        for i = 1, rounds do w.ns.Ledger.miss(w.market, 1, 10, h.NOW - i) end
      end })
  end
  eq({ advised(0).headline, advised(2).headline }, { "List 10 now at 2g each", "List 1 now at 2g each" })
  -- Without a recorded cost there is no loss to stop it, only the plain value of an auction.
  local item = goods(flat(20000, { vendor = 9000, proven = true, sold = 0 }), { bags = 10 }, { setup = function(w)
    for i = 1, 2 do w.ns.Ledger.miss(w.market, 1, 10, h.NOW - i) end
  end })
  assert(item.verdict ~= "vendor", item.headline)
end)

test("a vendor sale below cost needs an auction that brings less even when it sells, and names the loss", function()
  local function advised(vendor)
    return goods(flat(5000, { vendor = vendor, proven = true, sold = 0 }), { record = { qty = 10, unit = 10000 }, bags = 10 })
  end
  -- 47s 50c is left of 50s after the cut.
  eq(advised(4700).verdict, "wait")
  local item = advised(4800)
  eq({ item.verdict, item.gain }, { "vendor", -52000 })
  assert(item.reason:find("You lose 52s on each.", 1, true), item.reason)
end)

local LISTED = { qty = 10, unit = 100, listed = 10 }
local function lowered(low, ask, deposit, more, record)
  local opts = { posts = { { 10, ask, deposit } } }
  for key, value in pairs(more or {}) do opts[key] = value end
  local item = goods(flat(low), { record = record or LISTED, bags = 0 }, opts)
  return item.verdict == "lower", item
end

test("lowering needs others 5% cheaper, a day since the last time and no more than two times", function()
  eq({ (lowered(950, 1000, 20)), (lowered(951, 1000, 20)) }, { true, false })
  -- Shown prices are compared: 1g 23s is no lower than 1g 23s 45c.
  local yes, item = lowered(12345, 12345, 20)
  eq({ yes, item.reason }, { false, "Nobody asks less than you. Give them time to sell." })
  local function after(seconds, times)
    return (lowered(900, 1000, 20, { lost = { each = 0, lowered = times, again = 0, t = 0, relisted = h.NOW - seconds } }))
  end
  eq({ after(DAY, 1), after(DAY - 1, 1), after(9 * DAY, 2) }, { true, false, false })
end)

test("all of what was cancelled goes back up, also when fewer sell in a day", function()
  local function count(again)
    return goods(flat(1000), { record = { qty = 20, unit = 100 }, bags = 20 },
      { lost = { each = 0, lowered = 1, again = again, t = h.NOW, relisted = h.NOW } }).count
  end
  eq({ count(0), count(10) }, { 6, 10 })
end)

test("lowering has to leave clearly more than waiting, also when no cost was recorded", function()
  eq((lowered(500, 1000, 20, nil, { qty = 0, unit = 0, listed = 10 })), true)
  for _, deposit in ipairs({ 240, 2400 }) do
    local yes, item = lowered(500, 1000, deposit, nil, { qty = 0, unit = 0, listed = 10 })
    eq({ yes, item.headline }, { false, "Leave them listed" })
  end
end)

test("auctions are left alone when a vendor would be the better place for what comes back", function()
  local function advised(vendor)
    local item = goods(flat(1000, { vendor = vendor }), { record = { qty = 10, unit = 10, listed = 10 }, bags = 0 },
      { posts = { { 10, 1200, 20 } }, deposit = function() return 20 end })
    return item.headline
  end
  eq({ advised(500), advised(980) }, { "List 10 again at 10s each", "Leave them listed" })
end)

test("deposits already lost count in the break-even", function()
  local function least(each)
    local item = goods(flat(5000), { record = { qty = 10, unit = 1000 }, bags = 10 },
      { lost = { each = each, lowered = 0, again = 0, t = h.NOW } })
    return item.breakEven
  end
  assert(least(500) * 0.95 >= 1500, "500 lost on each")
  eq(math.floor((least(500) - least(0)) * 0.95 + 0.5), 500)
end)

test("lowering waits until the item itself was looked up, as a scan does not tell your other characters apart", function()
  local yes, item = lowered(900, 1000, 20, { scanned = true })
  eq({ yes, item.headline }, { false, "Check the price first" })
  assert(item.reason:find("Click this item in the list to look it up.", 1, true), item.reason)
  -- The first part of a long list shows the cheapest, with their owners.
  yes = lowered(900, 1000, 20, { scanned = true, setup = function(w) w.market.latest[1].part = true end })
  eq(yes, true)
end)

test("goods without a cost are not listed for less than their deposit", function()
  local item = goods(flat(5), { bags = 1 }, {})
  eq({ item.verdict, item.headline, item.breakEven }, { "wait", "Wait for 12c or more" })
end)

test("the game's own deposit is used where known, else 60% and at least 1s", function()
  local _, P, w = goods(flat(5000, { vendor = 500 }), { bags = 10 }, { deposit = function(_, qty) return qty == 10 and 77 or nil end })
  eq({ P:deposit(1, 10), P:deposit(1, 2) }, { 770, 600 })
  w.items[1].vendor = 1
  eq(P:deposit(1, 2), 100)
  local item = goods(flat(5000), { bags = 1 })
  assert(item.how:find("for 48 hours", 1, true), item.how)
end)

test("your other characters' auctions are no rivals", function()
  local function other(rival)
    return goods(flat(900), { record = LISTED, bags = 0 }, { posts = { { 10, 950, 5 } }, setup = function(w)
      w.market.latest[1].rival = rival
    end })
  end
  eq({ other(nil).headline, other(990).headline, other(false).headline }, { "List 10 again at 9s each", "Leave them listed", "No advice yet" })
end)

test("missing data gives no advice and names what is missing", function()
  local held = { record = { qty = 5, unit = 10 }, bags = 5 }
  local item = goods(flat(1000, { tiers = {}, qty = 5 }), held)
  eq({ item.verdict, item.reason }, { "none",
    "Nobody else listed it at the last scan, so today's price is missing. It usually goes for 10s." })
  item = goods({ tiers = { { 1000, 1 } } }, held)
  eq({ item.verdict, item.reason }, { "none", "Too few are listed to trust the price." })
  item = goods({ tiers = { { 1000, 50 } }, commodity = false }, held)
  eq(item.verdict, "none")
end)

test("bound goods and goods that cannot be priced are left out", function()
  eq(goods(flat(1000, { bind = 1 }), { bags = 5 }), nil)
  eq(goods({ tiers = { { 1000, 1 } } }, { bags = 5 }), nil)
  eq(goods(flat(1000), { bags = 0 }), nil)
end)

-- What the advice allows with and without `lesson` applied to the product and the flipped item.
local function advice(lesson, spec)
  local w = h.world()
  w.put(1, { tiers = { { 500, 5 }, { 1000, 300 } }, usual = 1000, days = 10, sold = spec and spec.sold })
  w.put(2, { tiers = { { 100, 500 } }, usual = 100, days = 10 })
  w.put(3, { tiers = { { 1000, 200 } }, usual = 1000, days = 10, sold = spec and spec.sold })
  w.db.vendorSeen[1] = 1
  for id = 1, 3, 2 do lesson(w, id) end
  local owned = { [2] = 3 }
  local P = w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY, now = h.NOW, owned = owned, money = 100000,
    vendorSeen = w.db.vendorSeen })
  local craft = w.ns.Deals.craft(P, { id = 1, itemID = 3, min = 1, reagents = { { 2, 2 } } })
  local flip = w.ns.Deals.flip(P, 1)
  return { craft = craft and craft.qty or 0, craftGain = craft and craft.gain or 0, flip = flip and flip.qty or 0,
    flipGain = flip and flip.gain or 0, demand = P:demand(3), chance = P:saleChance(3), room = P:room(),
    stock = P:ownedValue(3, 10), fits = P:fits(3, 8, 10000, 0, true), overFits = P:fits(3, 8, 10100, 0, true) }, P, w
end

local function none() end

test("returned auctions shrink the advice, two rounds without a sale end it, and time brings it back", function()
  local before = advice(none)
  assert(before.craft > 0 and before.flip > 0, "suggested before")
  local once, P, w = advice(function(world, id) world.ns.Ledger.miss(world.market, id, 20, h.NOW - 60) end)
  assert(once.craft < before.craft, "fewer after one round")
  eq({ once.demand, once.chance }, { before.demand / 2, 0.5 })
  eq(w.ns.Seller.learned(P)[2], "Thing 3: 20 came back unsold, so fewer are suggested.")
  local twice, P2, w2 = advice(function(world, id)
    world.ns.Ledger.miss(world.market, id, 20, h.NOW - 60)
    world.ns.Ledger.miss(world.market, id, 20, h.NOW - 30)
  end)
  eq({ twice.craft, twice.flip }, { 0, 0 })
  eq(w2.ns.Seller.learned(P2)[2], "Thing 3: 40 came back unsold, so none are suggested for now.")
  local later = advice(function(world, id)
    world.ns.Ledger.miss(world.market, id, 20, h.NOW - 14 * DAY - 2)
    world.ns.Ledger.miss(world.market, id, 20, h.NOW - 14 * DAY - 1)
  end)
  eq(later, before)
end)

test("later sales restore the share of returned goods", function()
  local function missed(w, id)
    w.ns.Ledger.miss(w.market, id, 20, h.NOW - 60)
    w.ns.Ledger.miss(w.market, id, 20, h.NOW - 30)
  end
  local few = advice(function(w, id)
    missed(w, id)
    w.market.sales[id] = { { t = h.NOW, count = 10 } }
  end)
  local many = advice(function(w, id)
    missed(w, id)
    w.market.sales[id] = { { t = h.NOW, count = 360 } }
  end)
  eq({ few.chance, many.chance }, { 0.2, 0.9 })
end)

test("a cheap sale lowers the price counted on until one reaches the plan again", function()
  local before = advice(none)
  local cheap, P, w = advice(function(world, id) world.ns.Ledger.compare(world.market, id, 700, 1000, h.NOW) end)
  assert(cheap.craftGain < before.craftGain and cheap.flipGain < before.flipGain, "less is expected")
  eq(P:sell(3), 700)
  eq(w.ns.Seller.learned(P)[2], "Thing 3: sold for less than planned, so 7s is now expected.")
  w.ns.Ledger.compare(w.market, 3, 890, nil, h.NOW)
  eq(w.market.cheap[3].unit, 890, "still short of the plan")
  w.ns.Ledger.compare(w.market, 3, 900, nil, h.NOW)
  eq(w.market.cheap[3], nil)
end)

test("learning never raises an amount, a limit or the value of your own goods", function()
  local lessons = {}
  for _, n in ipairs({ 1, 5, 200 }) do
    for rounds = 1, 3 do
      for _, unit in ipairs({ 1, 700, 5000 }) do
        lessons[#lessons + 1] = function(w, id)
          for i = 1, rounds do w.ns.Ledger.miss(w.market, id, n, h.NOW - i) end
          w.market.cheap = { [id] = { t = h.NOW, unit = unit, planned = 9000 } }
        end
      end
    end
  end
  for _, sold in ipairs({ 0, 5, 60 }) do
    local before = advice(none, { sold = sold })
    for _, lesson in ipairs(lessons) do
      local after = advice(lesson, { sold = sold })
      for _, key in ipairs({ "craft", "craftGain", "flip", "flipGain", "demand", "chance" }) do
        assert(after[key] <= before[key], key .. " rose from " .. before[key] .. " to " .. after[key])
      end
      eq({ after.room, after.fits, after.overFits, after.stock }, { before.room, before.fits, before.overFits, before.stock })
    end
  end
end)

test("what was learned and a moved market both hold back resale", function()
  local lesson = function(w, id) w.ns.Ledger.compare(w.market, id, 700, 1000, h.NOW) end
  local _, P, w = advice(lesson)
  w.market.moved = { [1] = { day = h.DAY, price = 500 } }
  local play, why = w.ns.Deals.flip(P, 1)
  eq({ play, why }, { nil, w.ns.Deals.MOVED })
  eq(P:sell(3), 700)
end)

test("kept units get no advice, also when cancelled ones would come back", function()
  local function keeping(n) return { items = { [1] = n } } end
  -- Ten listed and nothing on hand: with four kept, only six are advised for listing again.
  local _, item = lowered(900, 1000, 10, { keep = keeping(4) }, { qty = 10, unit = 100, listed = 10 })
  eq({ item.verdict, item.count }, { "lower", 6 })
  assert(item.headline:find("List 6 again", 1, true), item.headline)
  _, item = lowered(900, 1000, 10, { keep = keeping(10) }, { qty = 10, unit = 100, listed = 10 })
  eq(item.verdict, "wait")
  assert(item.reason:find("You keep these back", 1, true), item.reason)
  -- Cancelled and back in the bags: what is kept does not go up again.
  item = goods(flat(1000), { record = { qty = 40, unit = 500 }, bags = 40 },
    { keep = keeping(38), lost = { each = 0, lowered = 1, again = 40, t = h.NOW } })
  eq({ item.verdict, item.count }, { "list", 2 })
end)

test("a kept unit is left out of a vendor sale", function()
  local item = goods(flat(100, { vendor = 500 }), { record = { qty = 5, unit = 10 }, bags = 5 },
    { keep = { items = { [1] = 3 } }, setup = function(w)
      w.db.vendorSeen[1], w.db.vendorSold[1] = 500, { t = h.NOW, claim = 500 }
    end })
  eq({ item.verdict, item.count }, { "vendor", 2 })
end)
