local _, ns = ...

local Stats = {}
ns.Stats = Stats

function Stats.sortedKeys(map)
  local keys = {}
  for key in pairs(map or {}) do keys[#keys + 1] = key end
  table.sort(keys)
  return keys
end

-- The quantile of a list that is already sorted.
function Stats.at(sorted, f)
  if #sorted == 0 then return nil end
  local position = (#sorted - 1) * f + 1
  local below = math.floor(position)
  local above = math.ceil(position)
  return sorted[below] + (sorted[above] - sorted[below]) * (position - below)
end

function Stats.quantile(a, f)
  local sorted = {}
  for i = 1, #a do sorted[i] = a[i] end
  table.sort(sorted)
  return Stats.at(sorted, f)
end

function Stats.median(a)
  return Stats.quantile(a, 0.5)
end
