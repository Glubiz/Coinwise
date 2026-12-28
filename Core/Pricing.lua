local _, ns = ...

local Pricing = {}
Pricing.__index = Pricing
ns.Pricing = Pricing

local SALES_DAYS = 14
local OWN_SALES = 20
local CHANCE = { own = 0.9, some = 0.75, guess = 0.6 }
local DEPOSIT = 0.2
-- What the auction house keeps of a sale: faction houses, and the neutral one.
Pricing.CUT, Pricing.NEUTRAL_CUT = 0.05, 0.15
-- Percent of your gold one item may have at risk until your own sales vouch for it, and for a vendor price test.
Pricing.RISK_PERCENT, Pricing.TEST_PERCENT = 10, 1
-- Percent of your gold, carried and invested together, that may sit in unsold goods.
Pricing.INVESTED_PERCENT = 50
-- One or two listings can ask anything, so they do not make a price.
local MARKET_QTY = 3
-- Bind on pickup and quest items (retail Enum.ItemBind values, unverified in game).
local BOUND = { [1] = true, [4] = true }

function Pricing.new(context)
  return setmetatable({ market = context.market, items = context.items, day = context.day, now = context.now,
    stock = context.owned or {}, paid = context.paid or {}, money = context.money, seen = context.vendorSeen or {},
    invested = context.invested or ns.Holdings.invested({ context.paid or {} }), unpriced = context.unpriced or {}, cut = context.neutral and Pricing.NEUTRAL_CUT or Pricing.CUT, usuals = {} }, Pricing)
end

-- Copper carried; unlimited when the context does not say.
function Pricing:cash()
  return self.money or math.huge
end

-- New money that may still go into goods for the auction house.
function Pricing:room()
  if not self.money then return math.huge end
  return math.floor((self.money + self.invested) * Pricing.INVESTED_PERCENT / 100 - self.invested)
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

function Pricing:sell(id)
  if self:bound(id) or not self:commodity(id) then return nil end
  local low = self:low(id)
  if not low or not self:proven(id) then return nil end
  local usual = self:usual(id)
  if not usual then return low end
  return math.min(low, usual.mid)
end

-- The game's sell price is only a claim: proven means this account has sold the item to a vendor.
-- seen holds what was observed, per unit, and 0 for a refusal.
function Pricing:vendorProven(id)
  return (self.seen[id] or 0) > 0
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
  local sold = self:sold(id)
  if sold >= OWN_SALES then return sold / SALES_DAYS * 1.5 end
  return math.max(1, self:listed(id) * 0.1)
end

function Pricing:confidence(id)
  if self:sold(id) >= OWN_SALES then return "own" end
  local usual = self:usual(id)
  if usual and usual.n >= 5 then return "some" end
  return "guess"
end

function Pricing:saleChance(id)
  return CHANCE[self:confidence(id)]
end

function Pricing:net(id, unit, qty)
  if qty <= 0 then return 0 end
  local chance = self:saleChance(id)
  local item = self.items[id]
  -- The deposit is charged whether or not a vendor turns out to pay, so the claimed price still counts there.
  local claimed = item and item.vendor or 0
  local deposit = math.max(1, math.max(claimed, self:vendorFloor(id)) * qty * DEPOSIT)
  return math.floor(unit * qty * (1 - self.cut) * chance + (self:vendorFloor(id) * qty - deposit) * (1 - chance))
end

function Pricing:owned(id)
  return self.stock[id] or 0
end

-- Units you already have: bags, bank, mail and your auctions, seen by the last scan or posted since.
function Pricing:held(id)
  local latest, record = self.market.latest[id], self.paid[id]
  return self:owned(id) + math.max(latest and latest.mine or 0, record and record.listed or 0)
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
  return math.floor(cash + stuck + 0.5) * 100 <= math.floor(self.money + stuck + 0.5) * Pricing.RISK_PERCENT
end

-- The sale your own units would have made, and never nothing.
function Pricing:saleValue(id, qty)
  local vendor = self:vendorFloor(id) * qty
  local unit = self:sell(id)
  if not unit then
    -- One absurd listing must not set the value, so the usual price caps it.
    local low, usual = self:low(id), self:usual(id)
    unit = low
    if usual then unit = math.min(low or usual.mid, usual.mid) end
  end
  local value = vendor
  if unit and not self:bound(id) then value = math.max(value, self:net(id, unit, qty)) end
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
