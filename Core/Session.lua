local _, ns = ...

local Session = {}
Session.__index = Session
ns.Session = Session

function Session.new(farmKey, t)
  return setmetatable({ farmKey = farmKey, started = t, pausedSeconds = 0, kills = 0, coin = 0, items = {}, seen = {} },
    Session)
end

function Session:pause(t)
  self.pausedAt = self.pausedAt or t
end

function Session:resume(t)
  if not self.pausedAt then return end
  self.pausedSeconds = self.pausedSeconds + t - self.pausedAt
  self.pausedAt = nil
end

function Session:loot(itemID, qty)
  if self.pausedAt then return end
  self.items[itemID] = (self.items[itemID] or 0) + qty
end

function Session:kill(sourceKey)
  if self.pausedAt or self.seen[sourceKey] then return end
  self.seen[sourceKey] = true
  self.kills = self.kills + 1
end

-- Spending during a run (repairs, flights) is not a farming result.
function Session:money(delta)
  if self.pausedAt or delta <= 0 then return end
  self.coin = self.coin + delta
end

function Session:seconds(t)
  return (self.pausedAt or t) - self.started - self.pausedSeconds
end

function Session:stats(P, t)
  local value = self.coin
  for itemID, qty in pairs(self.items) do value = value + qty * ns.Farms.value(P, itemID) end
  local seconds = self:seconds(t)
  local gph = 0
  if seconds > 0 then gph = math.floor(value * 3600 / seconds) end
  return { seconds = seconds, value = math.floor(value), gph = gph, kills = self.kills }
end

function Session:store(farms, t)
  local seconds = self:seconds(t)
  if seconds <= 0 or (self.coin == 0 and not next(self.items)) then return end
  local own = farms[self.farmKey] or { runs = 0, seconds = 0, kills = 0, money = 0, loot = {} }
  farms[self.farmKey] = own
  own.runs = own.runs + 1
  own.seconds = own.seconds + seconds
  own.kills = own.kills + self.kills
  own.money = own.money + self.coin
  for itemID, qty in pairs(self.items) do own.loot[itemID] = (own.loot[itemID] or 0) + qty end
end
