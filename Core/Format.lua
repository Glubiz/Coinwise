local _, ns = ...

local Format = {}
ns.Format = Format

local function pair(big, bigUnit, small, smallUnit)
  if big == 0 then return small .. smallUnit end
  if small == 0 then return big .. bigUnit end
  return big .. bigUnit .. " " .. small .. smallUnit
end

function Format.money(copper)
  if copper < 0 then return "-" .. Format.money(-copper) end
  if copper >= 10000 then
    local silver = math.floor((copper + 50) / 100)
    return pair(math.floor(silver / 100), "g", silver % 100, "s")
  end
  return pair(math.floor(copper / 100), "s", math.floor(copper % 100), "c")
end

-- Only the largest coin, rounded down, for a line with room for two amounts.
function Format.rough(copper)
  local unit = copper >= 10000 and 10000 or copper >= 100 and 100 or 1
  return Format.money(copper - copper % unit)
end

function Format.split(coins, loot)
  return "Coins " .. Format.rough(coins) .. ", loot about " .. Format.rough(loot)
end

function Format.unpriced(n)
  return n .. (n == 1 and " item" or " items") .. " without a price"
end

function Format.duration(sec)
  local minutes = math.floor(sec / 60 + 0.5)
  if sec > 0 and minutes == 0 then minutes = 1 end
  if minutes < 60 then return minutes .. " min" end
  local hours = math.floor(minutes / 60)
  if minutes % 60 == 0 then return hours .. " h" end
  return hours .. " h " .. (minutes % 60) .. " min"
end

function Format.ago(sec)
  if sec < 60 then return "just now" end
  if sec < 86400 then return Format.duration(sec) .. " ago" end
  local days = math.floor(sec / 86400)
  if days == 1 then return "1 day ago" end
  return days .. " days ago"
end
