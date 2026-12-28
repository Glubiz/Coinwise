-- State is global so a second dofile of this file keeps the same counters.
CoinwiseTests = CoinwiseTests or { passed = 0, failed = 0 }
local state = CoinwiseTests
local h = {}

function h.load(paths)
  local ns = {}
  for _, path in ipairs(paths) do
    assert(loadfile(path))("Coinwise", ns)
  end
  return ns
end

local function show(value)
  if type(value) == "string" then return string.format("%q", value) end
  if type(value) ~= "table" then return tostring(value) end
  local parts = {}
  for k, v in pairs(value) do
    parts[#parts + 1] = tostring(k) .. "=" .. show(v)
  end
  table.sort(parts)
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

function h.eq(actual, expected, msg)
  if same(actual, expected) then return end
  error((msg or "eq") .. ": expected " .. show(expected) .. ", got " .. show(actual), 2)
end

function h.near(a, b, eps, msg)
  if type(a) == "number" and math.abs(a - b) <= (eps or 1e-9) then return end
  error((msg or "near") .. ": expected " .. show(b) .. ", got " .. show(a), 2)
end

function h.test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    state.passed = state.passed + 1
    return
  end
  state.failed = state.failed + 1
  print("FAIL " .. name .. "\n  " .. tostring(err))
end

h.DAY, h.NOW = 20000, 20000 * 86400

local CORE = { "Core/Stats.lua", "Core/Format.lua", "Core/Ladder.lua", "Core/History.lua", "Core/Patterns.lua",
  "Core/DB.lua", "Core/Holdings.lua", "Core/Ledger.lua", "Core/Pricing.lua", "Core/Deals.lua", "Core/Ranker.lua", "Core/Scout.lua",
  "Core/Seller.lua", "Core/Keep.lua", "Core/Cooldowns.lua", "Core/Pin.lua" }

-- A fresh ns with an empty market. put() lists an item and optionally gives it days of history.
function h.world()
  local w = { ns = h.load(CORE) }
  w.db = w.ns.DB.init()
  w.market = w.ns.DB.market(w.db, "test")
  w.items = w.db.items
  w.P = w.ns.Pricing.new({ market = w.market, items = w.items, day = h.DAY, now = h.NOW,
    vendorSeen = w.db.vendorSeen, vendorSold = w.db.vendorSold })

  function w.put(id, spec)
    w.items[id] = { name = spec.name or ("Thing " .. id), vendor = spec.vendor, bind = spec.bind, stack = spec.stack,
      commodity = spec.commodity }
    -- proven: a vendor has paid this account the price.
    if spec.proven then
      w.db.vendorSeen[id] = spec.vendor
      w.db.vendorSold[id] = { t = h.NOW, claim = spec.vendor }
    end
    if spec.tiers then
      local qty = 0
      for _, tier in ipairs(spec.tiers) do qty = qty + tier[2] end
      w.market.latest[id] = { t = h.NOW, qty = spec.qty or qty, tiers = spec.tiers }
    end
    for ago = 0, (spec.days or 0) - 1 do
      w.ns.History.record(w.market.history, id, h.DAY - ago, spec.usual or spec.tiers[1][1],
        spec.qty or w.market.latest[id].qty)
    end
    if spec.sold then w.market.sales[id] = { { t = h.NOW - 3600, count = spec.sold, gross = 0 } } end
  end

  return w
end

_G.load, _G.eq, _G.near, _G.test = h.load, h.eq, h.near, h.test

return h
