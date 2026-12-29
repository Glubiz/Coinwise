local _, ns = ...

local Patterns = {}
ns.Patterns = Patterns

local DROP, SPIKE = 0.75, 1.15
local WEEKLY_SPREAD, WEEKLY_WEEKS, WEEKLY_HIT_RATE = 0.12, 3, 0.75
local TREND_DAYS, TREND_CHANGE, TREND_STEP = 14, 0.15, 0.07
local RECOVERY_DAYS = 7

local function result(kind, verdict, strength, extra)
  local out = extra or {}
  out.kind, out.verdict, out.strength = kind, verdict, strength
  out.seen, out.of = out.seen or 0, out.of or 0
  return out
end

-- Counts finished episodes only, and how many of them came back within a week.
local function earlier(series, inside, back)
  local seen, of, last = 0, 0, nil
  for i = 1, #series do
    local value = series[i]
    if value and inside(value) then
      last = i
    elseif value and last then
      of = of + 1
      for j = i, math.min(last + RECOVERY_DAYS, #series) do
        if series[j] and back(series[j]) then
          seen = seen + 1
          break
        end
      end
      last = nil
    end
  end
  return seen, of
end

local function weekGroups(series, day)
  local deviations = ns.History.weekdays(series, day)
  local lowest, highest
  for weekday = 1, 7 do
    local d = deviations[weekday]
    if d then
      lowest = math.min(lowest or d, d)
      highest = math.max(highest or d, d)
    end
  end
  if not lowest or highest - lowest < WEEKLY_SPREAD then return nil end

  local third = (highest - lowest) / 3
  local groups = { cheap = {}, dear = {} }
  local cheapSum, cheapCount, dearSum, dearCount = 0, 0, 0, 0
  for weekday = 1, 7 do
    local d = deviations[weekday]
    if d and d <= lowest + third then
      groups.cheap[weekday] = true
      cheapSum, cheapCount = cheapSum + d, cheapCount + 1
      if d == lowest then groups.buyDay = weekday end
    elseif d and d >= highest - third then
      groups.dear[weekday] = true
      dearSum, dearCount = dearSum + d, dearCount + 1
      if d == highest then groups.sellDay = weekday end
    end
  end
  groups.cheapDeviation, groups.dearDeviation = cheapSum / cheapCount, dearSum / dearCount
  groups.spread = (1 + groups.dearDeviation) / (1 + groups.cheapDeviation) - 1
  if groups.spread < WEEKLY_SPREAD then return nil end
  return groups
end

-- A week confirms only if its cheap days undercut every other day and its dear days top every other day.
local function weekConfirms(series, day, first, groups)
  local scanned, cheapSum, cheapCount, dearSum, dearCount = 0, 0, 0, 0, 0
  local cheapMax, otherMin, dearMin, otherMax = 0, math.huge, math.huge, 0
  for i = first, first + 6 do
    local value = series[i]
    if value then
      local weekday = ns.History.weekday(day - #series + i)
      scanned = scanned + 1
      if groups.cheap[weekday] then
        cheapMax = math.max(cheapMax, value)
        cheapSum, cheapCount = cheapSum + value, cheapCount + 1
      else
        otherMin = math.min(otherMin, value)
      end
      if groups.dear[weekday] then
        dearMin = math.min(dearMin, value)
        dearSum, dearCount = dearSum + value, dearCount + 1
      else
        otherMax = math.max(otherMax, value)
      end
    end
  end
  if scanned < 4 or cheapCount == 0 or dearCount == 0 then return nil end
  if cheapMax >= otherMin or dearMin <= otherMax then return false end
  return dearSum / dearCount >= (1 + WEEKLY_SPREAD) * cheapSum / cheapCount
end

local function weeklyVerdict(today, weekday, groups, buyAt, sellAt)
  if groups.cheap[weekday] then
    if today and today <= buyAt * 1.05 then return "Buy now" end
    return "Wait"
  end
  if groups.dear[weekday] then
    if today and today >= sellAt * 0.95 then return "Sell yours" end
    return "Hold yours"
  end
  for ahead = 1, 6 do
    local next = (weekday - 1 + ahead) % 7 + 1
    if groups.cheap[next] then return "Wait" end
    if groups.dear[next] then return "Hold yours" end
  end
end

local function weekly(series, day, mid)
  local first = 1
  while not series[first] do first = first + 1 end
  if #series - first < 7 * WEEKLY_WEEKS then return nil end
  local groups = weekGroups(series, day)
  if not groups then return nil end
  local seen, of = 0, 0
  -- Weeks end yesterday, so today is never counted as evidence.
  for start = #series - 7, 1, -7 do
    local confirms = weekConfirms(series, day, start, groups)
    if confirms ~= nil then of = of + 1 end
    if confirms then seen = seen + 1 end
  end
  if seen < WEEKLY_WEEKS or seen < WEEKLY_HIT_RATE * of then return nil end

  local buyAt = math.floor(mid * (1 + groups.cheapDeviation))
  local sellAt = math.floor(mid * (1 + groups.dearDeviation))
  local verdict = weeklyVerdict(series[#series], ns.History.weekday(day), groups, buyAt, sellAt)
  return result("weekly", verdict, groups.spread,
    { seen = seen, of = of, buyDay = groups.buyDay, sellDay = groups.sellDay, buyAt = buyAt, sellAt = sellAt })
end

local function weekMedian(series, last)
  local values = {}
  for i = math.max(1, last - 6), last do
    if series[i] then values[#values + 1] = series[i] end
  end
  if #values < 3 then return nil end
  return ns.Stats.median(values)
end

local function trend(series)
  local before, after = weekMedian(series, #series - 7), weekMedian(series, #series)
  if not before or not after then return nil end

  local n, sx, sy, sxx, sxy = 0, 0, 0, 0, 0
  for x = 1, TREND_DAYS do
    local y = series[#series - TREND_DAYS + x]
    if y then
      n, sx, sy, sxx, sxy = n + 1, sx + x, sy + y, sxx + x * x, sxy + x * y
    end
  end
  local slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)
  local start = (sy - slope * sx) / n + slope
  if start <= 0 then return nil end
  local change = slope * (TREND_DAYS - 1) / start

  if change >= TREND_CHANGE and after >= before * (1 + TREND_STEP) then return result("climb", "Hold yours", change) end
  if change <= -TREND_CHANGE and after <= before * (1 - TREND_STEP) then return result("fall", "Wait", -change) end
end

-- proven is P:proven(itemID): a thin market gets no verdict to act on.
function Patterns.analyse(series, day, proven, moved)
  if moved then return result("learning", "Learning", 0, { reason = ns.Deals.MOVED, moved = true }) end
  if proven == false then return result("learning", "Learning", 0, { reason = "Too few are listed to trust the price." }) end
  local usual = ns.History.usual(series)
  if not usual or usual.n < 3 then return result("learning", "Learning", 0) end

  local mid, today = usual.mid, series[#series]
  if today and today <= DROP * mid then
    local seen, of = earlier(series, function(v) return v <= DROP * mid end, function(v) return v >= mid end)
    return result("drop", "Buy now", 1 - today / mid, { seen = seen, of = of, buyAt = today, sellAt = mid })
  end
  if today and today >= SPIKE * mid then
    local seen, of = earlier(series, function(v) return v >= SPIKE * mid end, function(v) return v <= mid end)
    return result("spike", "Sell yours", today / mid - 1, { seen = seen, of = of, buyAt = mid, sellAt = today })
  end
  if usual.n < 5 then return result("learning", "Learning", 0) end
  return weekly(series, day, mid) or trend(series) or result("steady", "No edge", 0)
end
