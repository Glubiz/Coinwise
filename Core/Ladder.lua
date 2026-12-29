local _, ns = ...

local Ladder = {}
ns.Ladder = Ladder

-- tiers are {unit, qty} pairs, cheapest first.
function Ladder.take(tiers, qty)
  local cost, filled, topUnit = 0, 0, nil
  for _, tier in ipairs(tiers or {}) do
    if filled >= qty then break end
    local count = math.min(tier[2], qty - filled)
    if count > 0 then
      cost = cost + count * tier[1]
      filled = filled + count
      topUnit = tier[1]
    end
  end
  return cost, filled, topUnit
end

function Ladder.upTo(tiers, maxUnit, maxQty)
  local qty, cost = 0, 0
  for _, tier in ipairs(tiers or {}) do
    if maxUnit and tier[1] > maxUnit then break end
    local count = tier[2]
    if maxQty then count = math.min(count, maxQty - qty) end
    qty = qty + count
    cost = cost + count * tier[1]
  end
  return qty, cost
end
