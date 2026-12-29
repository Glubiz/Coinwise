local _, ns = ...

local Pricing = {}
Pricing.__index = Pricing
ns.Pricing = Pricing

local SALES_DAYS = 14
local OWN_SALES = 20
-- One round of auctions coming back lowers the share counted on to this at most; from the second on, the real share.
local FIRST_ROUND = 0.5
local CHANCE = { own = 0.9, some = 0.75, guess = 0.6 }
-- Share of the vendor price a deposit takes: at least, and for 48 hours, where one post costs no less than 1s.
local DEPOSIT, LONG_DEPOSIT, LEAST_DEPOSIT = 0.2, 0.6, 100
-- What the auction house keeps of a sale: faction houses, and the neutral one.
Pricing.CUT, Pricing.NEUTRAL_CUT = 0.05, 0.15
-- Percent of your gold one item may have at risk until your own sales vouch for it, and for a vendor price test.
Pricing.RISK_PERCENT, Pricing.TEST_PERCENT = 10, 1
-- Percent of your gold, carried and invested together, that may sit in unsold goods.
Pricing.INVESTED_PERCENT = 50
-- One or two listings can ask anything, so they do not make a price.
local MARKET_QTY = 3
-- How long a sale to a vendor vouches for its price.
local PROOF_SECONDS = 7 * 86400
-- A price this far from the last week's is a moved market, until this many newer days are scanned. A fall counts
-- only when it reaches this share of what is normally listed.
local MOVED, MOVED_DAYS, MOVED_WAIT, MOVED_DEPTH = 0.3, 7, 3, 0.25
-- Bind on pickup and quest items (retail Enum.ItemBind values, unverified in game).
local BOUND = { [1] = true, [4] = true }

-- context.deposit(id, qty) is the game's own deposit for one unit over 48 hours, or nil.
-- context.lessons is the market whose sales and returned auctions teach; without it, the one priced.
function Pricing.new(context)
  return setmetatable({ market = context.market, items = context.items, day = context.day, now = context.now,
    stock = context.owned or {}, paid = context.paid or {}, money = context.money, seen = context.vendorSeen or {},
    proofs = context.vendorSold or {}, keep = context.keep,
    -- The player's own list; `keep` may also hold what a pinned plan has set aside.
    mine = context.mine or context.keep, kept = ns.Keep.gold(context.keep),
    invested = context.invested or ns.Holdings.invested({ context.paid or {} }), unpriced = context.unpriced or {}, cut = context.neutral and Pricing.NEUTRAL_CUT or Pricing.CUT, usuals = {},
    lessons = context.lessons or context.market, learned = {}, ask = context.deposit }, Pricing)
end

-- What plans may spend: the carried gold less what is kept; unlimited when the context does not say.
function Pricing:cash()
  if not self.money then return math.huge end
  return math.max(0, self.money - self.kept)
end

-- The gold a percent limit is taken of: carried plus `invested`, less what is kept.
function Pricing:base(invested)
  return math.max(0, self.money + invested - self.kept)
end

-- New money that may still go into goods for the auction house.
function Pricing:room()
  if not self.money then return math.huge end
  return math.floor(self:base(self.invested) * Pricing.INVESTED_PERCENT / 100 - self.invested)
end

function Pricing:full()
  return self.invested > 0 and self:room() <= 0
end

function Pricing:usual(id)
  local usual = self.usuals[id]
  if usual == nil then
    local first = self.day - ns.History.DAYS + 1
    usual = ns.History.summary(ns.History.values(self.market.history, id, first, self.day, "low")) or false
    self.usuals[id] = usual
  end
  return usual or nil
end

-- False when fewer than `days` were scanned or the usual price cannot reach `price`. Much cheaper than usual().
function Pricing:mayReach(id, price, days)
  local scanned, reaching = ns.History.tally(self.market.history, id, self.day - ns.History.DAYS + 1, self.day, "low", price)
  return scanned >= days and 2 * reaching >= scanned
end

function Pricing:low(id)
  local latest = self.market.latest[id]
  local tier = latest and latest.tiers[1]
  return tier and tier[1]
end

function Pricing:name(id)
  local item = self.items[id]
  return item and item.name or "item " .. id
end

function Pricing:bound(id)
  local item = self.items[id]
  return item ~= nil and BOUND[item.bind] == true
end

function Pricing:listed(id)
  local latest = self.market.latest[id]
  return latest and latest.qty or 0
end

-- True when enough units are usually listed, or your own sales show the item moves.
function Pricing:proven(id)
  if self:sold(id) >= OWN_SALES then return true end
  local history, first = self.market.history, self.day - ns.History.DAYS + 1
  local scanned, enough = ns.History.tally(history, id, first, self.day, "qty", MARKET_QTY)
  if scanned == 0 then return self:listed(id) >= MARKET_QTY end
  -- The median is only needed on an even split.
  if 2 * enough ~= scanned then return 2 * enough > scanned end
  return ns.Stats.median(ns.History.values(history, id, first, self.day, "qty")) >= MARKET_QTY
end

-- Gear variants share one item ID, so their listings do not make one price.
function Pricing:commodity(id)
  local item = self.items[id]
  if not item then return true end
  if item.commodity ~= nil then return item.commodity end
  return item.stack ~= 1
end

-- What your own last two weeks teach about an item, or nil: back (units returned unsold), share (of the units that
-- sold, 1 when none came back) and price (what they fetched when that was under the plan). It only ever lowers.
function Pricing:lesson(id)
  local lesson = self.learned[id]
  if lesson ~= nil then return lesson or nil end
  local since, back, rounds = self.now - SALES_DAYS * 86400, 0, 0
  for _, miss in ipairs(self.lessons.misses and self.lessons.misses[id] or {}) do
    if miss.t >= since then back, rounds = back + miss.n, rounds + 1 end
  end
  local cheap = self.lessons.cheap and self.lessons.cheap[id]
  local price = cheap and cheap.t >= since and cheap.unit or nil
  lesson = false
  if back > 0 or price then
    local sold = 0
    for _, sale in ipairs(self.lessons.sales[id] or {}) do
      if sale.t >= since then sold = sold + sale.count end
    end
    local share = back > 0 and sold / (sold + back) or 1
    if rounds == 1 then share = math.max(share, FIRST_ROUND) end
    lesson = { back = back, share = share, price = price }
  end
  self.learned[id] = lesson
  return lesson or nil
end

-- A price no higher than what your own sales were found to fetch.
function Pricing:capped(id, unit)
  local lesson = self:lesson(id)
  return lesson and lesson.price and math.min(unit, lesson.price) or unit
end

-- `plain` leaves out what was learned: a lower value of your own goods would make using them look cheaper.
function Pricing:sell(id, plain)
  if self:bound(id) or not self:commodity(id) then return nil end
  local low = self:low(id)
  if not low or not self:proven(id) then return nil end
  local usual = self:usual(id)
  local unit = usual and math.min(low, usual.mid) or low
  return plain and unit or self:capped(id, unit)
end

-- The game's sell price is only a claim: proven means this account has sold the item to a vendor.
-- seen holds what was observed, per unit, and 0 for a refusal.
function Pricing:vendorProven(id)
  return (self.seen[id] or 0) > 0 and not self:vendorStale(id)
end

-- Why an earlier sale to a vendor no longer proves the price; nil when it does or there was none.
function Pricing:vendorStale(id)
  if (self.seen[id] or 0) <= 0 then return nil end
  local sale, item = self.proofs[id], self.items[id]
  if not sale or self.now < sale.t then return "You sold this to a vendor before, on an unknown day. Sell one again first." end
  local age = self.now - sale.t
  if age > PROOF_SECONDS then
    return "You last sold this to a vendor " .. math.floor(age / 86400) .. " days ago. Sell one again first."
  end
  if not sale.claim or not item or item.vendor ~= sale.claim then
    return "The game's vendor price changed since you sold this. Sell one again first."
  end
end

-- The price of the nth cheapest unit; nil when the listings held do not reach it.
local function unitPrice(tiers, n)
  local qty = 0
  for _, tier in ipairs(tiers) do
    qty = qty + tier[2]
    if qty >= n then return tier[1] end
  end
end

-- How deep a fall must reach to move a market; nil when no scan says how many are normally listed.
local function fallDepth(market, id, day)
  local normal = ns.Stats.median(ns.History.values(market.history, id, day - ns.History.DAYS + 1, day, "qty"))
  if not normal then return nil end
  return math.max(MARKET_QTY, math.ceil(normal * MOVED_DEPTH))
end

local function newerDays(market, id, mark, day)
  return (ns.History.tally(market.history, id, mark.day + 1, day, "low", 0))
end

-- Call with each fresh price from the game, before it is added to the history.
function Pricing.watch(market, id, day, tiers)
  -- The third unit, so that a listing or two cannot move a market.
  local price = unitPrice(tiers, MARKET_QTY)
  if not price then return end
  local usual = ns.Stats.median(ns.History.values(market.history, id, day - MOVED_DAYS + 1, day, "low"))
  if usual and usual - price > usual * MOVED then
    local depth = fallDepth(market, id, day)
    price = depth and unitPrice(tiers, depth)
    if not price then return end
  end
  local mark = market.moved and market.moved[id]
  if mark and newerDays(market, id, mark, day) < MOVED_WAIT and math.abs(price - mark.price) <= mark.price * MOVED then
    return
  end
  if not usual or math.abs(price - usual) <= usual * MOVED then return end
  market.moved = market.moved or {}
  market.moved[id] = { day = day, price = price }
end

-- True while the usual price says nothing about an item.
function Pricing:moved(id)
  local mark = self.market.moved and self.market.moved[id]
  return mark ~= nil and newerDays(self.market, id, mark, self.day) < MOVED_WAIT
end

-- Resale also waits when a fall cannot be ruled out: a few cheap units over normal ones are a bargain.
function Pricing:resalePaused(id)
  if self:moved(id) then return true end
  local latest = self.market.latest[id]
  if not latest or not latest.tiers[1] then return false end
  local usual = ns.Stats.median(ns.History.values(self.market.history, id, self.day - MOVED_DAYS, self.day - 1, "low"))
  if not usual then return true end
  local lowest = usual * (1 - MOVED)
  if latest.tiers[1][1] >= lowest then return false end
  local depth = fallDepth(self.market, id, self.day)
  local deep = depth and unitPrice(latest.tiers, depth)
  if deep then return deep < lowest end
  -- Not all steps are kept: enough listed, with a kept step at the usual price, leaves the bulk there.
  return not depth or latest.qty < depth or latest.tiers[#latest.tiers][1] < lowest
end

function Pricing:vendorRefused(id)
  local seen = self.seen[id]
  if seen then return seen == 0 end
  if ns.VendorRefused and ns.VendorRefused[id] then return true end
  return rawget(self.unpriced, id) == true
end

function Pricing:vendor(id)
  if self:vendorRefused(id) then return 0 end
  local item, paid = self.items[id], self.seen[id]
  local claim = item and item.vendor
  if not paid then return claim end
  -- Either may be out of date, so the lower one is planned on.
  if claim and claim > 0 then return math.min(paid, claim) end
  return paid
end

-- Also asks the game's tooltip, so only call it for an item about to be offered as a vendor sale.
function Pricing:vendorSellable(id)
  if self:vendorProven(id) then return true end
  return not self.unpriced[id] and not self:vendorRefused(id)
end

-- What unsold goods can be counted on to fetch.
function Pricing:vendorFloor(id)
  return self:vendorProven(id) and self:vendor(id) or 0
end

function Pricing:sold(id)
  local count = 0
  for _, sale in ipairs(self.market.sales[id] or {}) do
    if sale.t >= self.now - SALES_DAYS * 86400 then count = count + sale.count end
  end
  return count
end

function Pricing:demand(id)
  local sold, lesson = self:sold(id), self:lesson(id)
  local share = lesson and lesson.share or 1
  if sold >= OWN_SALES then return sold / SALES_DAYS * 1.5 * share end
  return math.max(1, self:listed(id) * 0.1) * share
end

function Pricing:confidence(id)
  if self:sold(id) >= OWN_SALES then return "own" end
  local usual = self:usual(id)
  if usual and usual.n >= 5 then return "some" end
  return "guess"
end

function Pricing:saleChance(id, plain)
  local chance, lesson = CHANCE[self:confidence(id)], self:lesson(id)
  if plain or not lesson then return chance end
  return math.min(chance, lesson.share)
end

-- The deposit is charged whether or not a vendor turns out to pay, so the claimed price still counts.
local function depositShare(P, id, qty, share)
  local item = P.items[id]
  return math.max(item and item.vendor or 0, P:vendorFloor(id)) * qty * share
end

-- What listing `qty` for 48 hours costs up front; it comes back with a sale.
function Pricing:deposit(id, qty)
  local each = self.ask and self.ask(id, qty)
  if each and each > 0 then return each * qty end
  return math.max(LEAST_DEPOSIT, depositShare(self, id, qty, LONG_DEPOSIT))
end

-- Without `deposit`, one high enough that neither the total nor a further unit looks better than it is.
function Pricing:net(id, unit, qty, plain, deposit)
  if qty <= 0 then return 0 end
  local chance = self:saleChance(id, plain)
  deposit = deposit or math.max(LEAST_DEPOSIT + depositShare(self, id, qty, DEPOSIT), self:deposit(id, qty))
  return math.floor(unit * qty * (1 - self.cut) * chance + (self:vendorFloor(id) * qty - deposit) * (1 - chance))
end

-- A deposit without the 1s a post costs at least, whatever its size: for comparing one more unit with one less.
function Pricing:stepDeposit(id, qty)
  return math.max(1, depositShare(self, id, qty, DEPOSIT), self:deposit(id, qty) - LEAST_DEPOSIT + 1)
end

-- Units free to use as materials: what is kept back is not.
function Pricing:owned(id)
  return math.max(0, (self.stock[id] or 0) - ns.Keep.units(self.keep, id))
end

function Pricing:keptAll(id)
  return ns.Keep.units(self.keep, id) == math.huge
end

-- A material the player keeps back is not bought while you hold no more of it than that.
function Pricing:holdsBack(id)
  local units = ns.Keep.units(self.mine, id)
  return units > 0 and (self.stock[id] or 0) <= units
end

function Pricing:keptByPlayer(id)
  return ns.Keep.units(self.mine, id) == math.huge
end

-- What the units you hold of a material cost, kept and set aside ones too.
function Pricing:paidValue(id)
  local record = self.paid[id]
  if not record then return 0 end
  return record.unit * math.max(0, math.min(self.stock[id] or 0, record.qty - (record.listed or 0)))
end

-- Units you already have: bags, bank, mail and your auctions, seen by the last scan or posted since.
function Pricing:held(id)
  local latest, record = self.market.latest[id], self.paid[id]
  return (self.stock[id] or 0) + math.max(latest and latest.mine or 0, record and record.listed or 0)
end

-- Units a day you can still add, after what you already hold or have listed.
function Pricing:wanted(id)
  return math.max(0, self:demand(id) - self:held(id))
end

-- How many of `qty` units used from your own were paid for. The free ones go first, so buying more of an item
-- never changes what a plan already held.
function Pricing:paidUnits(id, qty)
  local record = self.paid[id]
  if not record then return 0 end
  local paid = math.max(0, record.qty - (record.listed or 0))
  local free = math.max(0, self:owned(id) - paid)
  return math.max(0, math.min(paid, qty - free))
end

-- Whether a plan that leaves you `units` more of an item stays within the limit. cash is new money and sunk what
-- already went into its materials. With `sales`, your own sales of the item raise the limit.
function Pricing:fits(id, units, cash, sunk, sales)
  if not self.money or cash == 0 then return true end
  if sales and cash > self:room() then return false end
  local held = self:held(id)
  if sales and (self:confidence(id) == "own" or held + units <= self:sold(id)) then return true end
  local record = self.paid[id]
  local bought = record and math.min(held, record.qty) or 0
  -- Units without a paid record are taken to have cost what you paid last, or else what they would today.
  local each = record and record.unit > 0 and record.unit or (cash + sunk) / units
  local stuck = sunk + (record and record.unit * bought or 0) + (held - bought) * each
  return math.floor(cash + stuck + 0.5) * 100 <= math.floor(self:base(stuck) + 0.5) * Pricing.RISK_PERCENT
end

-- The sale your own units would have made, and never nothing.
function Pricing:saleValue(id, qty)
  -- A cost, not an income, so an old vendor sale still counts: dearer materials are the cautious side.
  local vendor = (self.seen[id] or 0) > 0 and self:vendor(id) * qty or 0
  local unit = self:sell(id, true)
  if not unit then
    -- One absurd listing must not set the value, so the usual price caps it.
    local low, usual = self:low(id), self:usual(id)
    unit = low
    if usual then unit = math.min(low or usual.mid, usual.mid) end
  end
  local value = vendor
  if unit and not self:bound(id) then
    -- A cost again, so the low deposit is the cautious one.
    value = math.max(value, self:net(id, unit, qty, true, math.max(1, depositShare(self, id, qty, DEPOSIT))))
  end
  local shop = ns.VendorGoods and ns.VendorGoods[id]
  if shop then value = math.min(value, shop * qty) end
  return math.max(value, qty)
end

-- What using your own units costs: units bought through Coinwise never more than you paid.
function Pricing:ownedValue(id, qty)
  local record, bought = self.paid[id], self:paidUnits(id, qty)
  if bought == 0 then return self:saleValue(id, qty) end
  local cost = math.min(self:saleValue(id, bought), math.floor(record.unit * bought + 0.5))
  if qty > bought then cost = cost + self:saleValue(id, qty - bought) end
  return cost
end
