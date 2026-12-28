local _, ns = ...

local History = {}
ns.History = History

History.DAYS = 35

function History.weekday(day)
  return (day + 3) % 7 + 1
end

function History.record(history, itemID, day, low, qty)
  local days = history[itemID]
  if not days then
    days = {}
    history[itemID] = days
  end
  local entry = days[day]
  if not entry then
    days[day] = { low = low, qty = qty }
    return
  end
  entry.low = math.min(entry.low, low)
  entry.qty = qty
end

-- The scanned values from first to last, without the gaps.
function History.values(history, itemID, first, last, field)
  local days, values = history[itemID], {}
  if not days then return values end
  for day = first, last do
    local entry = days[day]
    if entry then values[#values + 1] = entry[field] end
  end
  return values
end

-- Days scanned from first to last, and how many had `field` at or above `atLeast`. Stops early once that
-- can no longer be half of them, so the counts are partial then.
function History.tally(history, itemID, first, last, field, atLeast)
  local days, scanned, reaching = history[itemID], 0, 0
  if not days then return 0, 0 end
  local half = (last - first + 1) / 2
  for day = first, last do
    local entry = days[day]
    if entry then
      scanned = scanned + 1
      if entry[field] >= atLeast then reaching = reaching + 1 end
      if scanned - reaching > half then break end
    end
  end
  return scanned, reaching
end

function History.series(history, itemID, day, n)
  local days = history[itemID] or {}
  local series = {}
  for i = 1, n do
    local entry = days[day - n + i]
    series[i] = entry and entry.low or false
  end
  return series
end

function History.scanned(series)
  local values = {}
  for i = 1, #series do
    if series[i] then values[#values + 1] = series[i] end
  end
  return values
end

-- The usual price of scanned values. Sorts them in place.
function History.summary(values)
  if #values == 0 then return nil end
  table.sort(values)
  return {
    mid = math.floor(ns.Stats.at(values, 0.5)),
    low = math.floor(ns.Stats.at(values, 0.25)),
    high = math.floor(ns.Stats.at(values, 0.75)),
    n = #values,
  }
end

function History.usual(series)
  return History.summary(History.scanned(series))
end

function History.weekdays(series, day)
  local usual = History.usual(series)
  local groups = { {}, {}, {}, {}, {}, {}, {} }
  for i = 1, #series do
    if series[i] then
      local group = groups[History.weekday(day - #series + i)]
      group[#group + 1] = series[i]
    end
  end
  local deviations = {}
  for weekday = 1, 7 do
    local mid = ns.Stats.median(groups[weekday])
    deviations[weekday] = mid and usual.mid > 0 and (mid / usual.mid - 1) or false
  end
  return deviations
end
