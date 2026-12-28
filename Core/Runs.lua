local _, ns = ...

-- Dungeon runs and what they brought. A run is saved as what was looted, so older runs are valued by today's rules.
-- state is nil while it goes on, then "done", "early" or "unfinished"; leftAt is when the player last left,
-- gotAt when it last brought something, and backAt when a ghost came back to a finished one. since holds what came in
-- after that, and leftAt and gotAt from before, in case the player came back to a new instance.
local Runs = {}
ns.Runs = Runs

Runs.LIMIT = 200
-- The least one entry can take, from the most entries a dungeon allows in an hour.
Runs.ENTRY_SECONDS = 3600 / 5
local GAP_SECONDS, KILL_SECONDS, EMPTY_SECONDS = 600, 300, 120
local DAYS, MIN_FINISHED = 30 * 86400, 3
local ON_EQUIP, UNCOMMON, EPIC = 2, 2, 4

function Runs.new(id, name, size, now)
  return { id = id, name = name, size = size, start = now, last = now, coin = 0, items = {}, open = true, due = true }
end

local function numbers(from, fields, optional)
  for _, field in ipairs(fields) do
    local value = from[field]
    if type(value) ~= "number" and not (optional and value == nil) then return false end
  end
  return true
end

local function validItems(items)
  if type(items) ~= "table" then return false end
  for itemID, entry in pairs(items) do
    if type(itemID) ~= "number" or type(entry) ~= "table" or not numbers(entry, { "n" })
      or not numbers(entry, { "q", "sold", "got", "vendor" }, true) then
      return false
    end
  end
  return true
end

local function valid(run)
  if type(run) ~= "table" or not numbers(run, { "start", "last", "coin", "size" }) or not validItems(run.items)
    or not numbers(run, { "id", "leftAt", "doneAt", "backAt", "gotAt", "repair" }, true) then
    return false
  end
  local finished = run.state == "done" or run.state == "early"
  if finished and not run.doneAt or not finished and run.state ~= nil and run.state ~= "unfinished" then return false end
  if run.name ~= nil and type(run.name) ~= "string" or run.names ~= nil and type(run.names) ~= "table" then return false end
  if run.boss ~= nil and (type(run.boss) ~= "table" or not run.boss.id) then return false end
  if run.kill ~= nil and (type(run.kill) ~= "table" or not run.kill.id or not numbers(run.kill, { "t" })) then return false end
  if (run.since ~= nil) ~= (run.backAt ~= nil) and run.open then return false end
  local since = run.since
  return since == nil or type(since) == "table" and numbers(since, { "coin" }) and validItems(since.items)
    and numbers(since, { "leftAt", "gotAt" }, true)
end

local function validSale(sale)
  if type(sale) ~= "table" or not numbers(sale, { "id", "n", "unit" }) or type(sale.credits) ~= "table" then return false end
  for _, credit in ipairs(sale.credits) do
    if type(credit) ~= "table" or not credit.key or not numbers(credit, { "n" }) then return false end
  end
  return true
end

-- The valid entries of a saved list in their order, also when the list has holes.
local function sound(list, check)
  local places, kept = {}, {}
  for i, entry in pairs(list) do
    if type(i) == "number" and check(entry) then places[#places + 1] = i end
  end
  table.sort(places)
  for i, place in ipairs(places) do kept[i] = list[place] end
  return kept
end

-- Drops what a damaged save left in the wrong shape.
function Runs.mend(char)
  local all = char.dungeons
  if type(all) ~= "table" or type(all.runs) ~= "table" then char.dungeons = nil return end
  all.runs = sound(all.runs, valid)
  if all.keys ~= nil and type(all.keys) ~= "number" then
    -- Without the counter a new run could get the name of an old one, so old sales can no longer be undone.
    all.keys, all.vendor = nil, nil
    for _, run in ipairs(all.runs) do run.key = nil end
  end
  if all.vendor ~= nil then all.vendor = type(all.vendor) == "table" and sound(all.vendor, validSale) or nil end
end

-- Moves the run along when the clock was set back, so that no time is lost or added.
function Runs.sync(run, now)
  local back = run.last - now
  run.last = now
  if back <= 0 then return end
  for _, times in ipairs({ run, run.since }) do
    for _, field in ipairs({ "start", "leftAt", "doneAt", "backAt", "gotAt" }) do
      times[field] = times[field] and times[field] - back
    end
  end
  if run.kill then run.kill.t = run.kill.t - back end
end

local function put(items, itemID, qty, quality)
  local entry = items[itemID] or { n = 0 }
  items[itemID] = entry
  entry.n, entry.q = entry.n + qty, quality or entry.q
end

function Runs.loot(run, itemID, qty, quality, now)
  put(run.items, itemID, qty, quality)
  if run.since then put(run.since.items, itemID, qty, quality) end
  run.gotAt = now
end

-- Coins looted, or taken off again when they turn out to be something else.
function Runs.money(run, delta, now)
  run.coin = run.coin + delta
  if run.since then run.since.coin = run.since.coin + delta end
  if delta > 0 then run.gotAt = now end
end

-- A ghost is back in a finished run.
function Runs.back(run, now)
  if run.backAt then return end
  run.backAt, run.since = now, { leftAt = run.leftAt, gotAt = run.gotAt, coin = 0, items = {} }
end

-- The run was over after all: what came in since the ghost was back is moved to a new one, which is the answer.
function Runs.split(run)
  local since = run.since
  local new = Runs.new(run.id, run.name, run.size, run.backAt)
  new.last, new.gotAt, new.bags, new.names = run.last, run.gotAt, run.bags, run.names
  new.coin, run.coin = since.coin, run.coin - since.coin
  for itemID, got in pairs(since.items) do
    local entry = run.items[itemID]
    local n = math.min(got.n, entry.n - (entry.sold or 0))
    if n > 0 then new.items[itemID] = { n = n, q = got.q, vendor = entry.vendor } end
    entry.n = entry.n - n
    if entry.n == 0 then run.items[itemID] = nil end
  end
  run.leftAt, run.gotAt, run.backAt, run.since = since.leftAt, since.gotAt, nil, nil
  return new
end

-- bosses[instanceID][encounterID] is the last boss of a dungeon or wing, learned from the player's own Complete.
local function knows(bosses, run, encounterID)
  return bosses[run.id] ~= nil and bosses[run.id][encounterID] ~= nil
end

local function learn(bosses, run)
  if not run.id or not run.boss then return end
  bosses[run.id] = bosses[run.id] or {}
  bosses[run.id][run.boss.id] = run.boss.name or true
end

function Runs.complete(run, how, bosses, now)
  run.state, run.how, run.doneAt = "done", how, run.leftAt or now
  local kill = run.kill
  if not kill or run.doneAt - kill.t > KILL_SECONDS then return end
  run.boss = { id = kill.id, name = kill.name }
  if how ~= "hand" or knows(bosses, run, kill.id) then return end
  learn(bosses, run)
  run.taught = true
end

function Runs.early(run, now)
  run.state, run.doneAt = "early", run.leftAt or now
end

function Runs.kill(run, encounterID, name, bosses, now)
  -- More bosses after one that completed the run by itself: that one was not the last.
  if run.state == "done" and run.how == "boss" and run.boss.id ~= encounterID then Runs.change(run, bosses) end
  run.kill = { id = encounterID, name = name, t = now }
  if not run.state and knows(bosses, run, encounterID) then Runs.complete(run, "boss", bosses, now) end
end

-- Finished becomes unfinished and the other way round. A boss that wrongly completed a run is forgotten.
function Runs.change(run, bosses)
  if run.state ~= "done" then
    run.state, run.doneAt = "done", run.doneAt or run.leftAt or run.last
    if run.forgot then learn(bosses, run) end
    run.forgot = nil
    return
  end
  if run.boss and (run.how == "boss" or run.taught) and knows(bosses, run, run.boss.id) then
    bosses[run.id][run.boss.id] = nil
    run.forgot = true
  end
  if run.open then
    for _, field in ipairs({ "state", "doneAt", "backAt", "since", "how", "boss", "forgot", "taught" }) do run[field] = nil end
  else
    run.state = "unfinished"
  end
end

-- Ends a run for good. False when it was too short and empty to keep.
function Runs.close(run, now)
  run.open, run.reset, run.ghost = nil, nil, nil
  run.leftAt = run.leftAt or now
  if run.state then
    -- Time spent idle in a finished dungeon is not part of its run.
    local since = math.max(run.doneAt, run.backAt or 0, run.gotAt or 0)
    if run.leftAt - since >= GAP_SECONDS then run.leftAt = since end
    run.since = nil
    return true
  end
  run.state = "unfinished"
  return run.coin > 0 or next(run.items) ~= nil or run.leftAt - run.start >= EMPTY_SECONDS
end

-- A repair is shared by the runs since the last one; a run still going takes part in the next one too.
function Runs.repair(list, paid)
  local due = {}
  for _, run in ipairs(list) do
    if run.due then due[#due + 1] = run end
  end
  for _, run in ipairs(due) do
    run.repair = (run.repair or 0) + paid / #due
    run.due = run.open
  end
end

local function isBoE(P, itemID)
  local item = P.items[itemID]
  return item ~= nil and item.bind == ON_EQUIP and not P:commodity(itemID)
end

-- Fixes what a sale really paid on the runs that dropped the item, the oldest of the last 30 days first and then
-- older ones. newKey() names a run, so that a credit still finds it after a reload. Answers the credits and how many
-- units no run dropped.
function Runs.sale(lists, itemID, count, proceeds, now, newKey)
  local credits, left = {}, count
  local function give(run)
    local entry = run.items[itemID]
    local used = entry and math.min(left, entry.n - (entry.sold or 0)) or 0
    if used <= 0 then return end
    run.key = run.key or newKey()
    credits[#credits + 1] = { key = run.key, n = used }
    entry.sold, entry.got = (entry.sold or 0) + used, (entry.got or 0) + proceeds * used / count
    left = left - used
  end
  for _, recent in ipairs({ true, false }) do
    for _, list in ipairs(lists) do
      for _, run in ipairs(list) do
        if (now - run.start <= DAYS) == recent then give(run) end
      end
    end
  end
  return credits, left
end

-- Takes back `count` units of a sale, each at `unit` copper, the last credited first.
function Runs.unsell(lists, itemID, credits, count, unit)
  for i = #credits, 1, -1 do
    local credit = credits[i]
    local used = math.min(count, credit.n)
    credit.n, count = credit.n - used, count - used
    for _, list in ipairs(lists) do
      for _, run in ipairs(list) do
        local entry = run.key == credit.key and run.items[itemID]
        if entry then entry.sold, entry.got = entry.sold - used, entry.got - used * unit end
      end
    end
    if credit.n == 0 then table.remove(credits, i) end
    if count == 0 then return end
  end
end

-- Keeps the vendor prices proven now with the run, as a proof lasts only a week. Without an item, all of them.
function Runs.freeze(P, run, itemID)
  for id, entry in pairs(run.items) do
    if (not itemID or id == itemID) and P:vendorProven(id) then entry.vendor = P:vendorFloor(id) end
  end
end

-- The same prices, but a vendor price kept with the run still counts, unless the game now shows a lower one.
local function withFrozen(P, run)
  return setmetatable({ vendorFloor = function(_, id)
    local kept = run.items[id] and run.items[id].vendor
    if not kept or P:vendorProven(id) then return P:vendorFloor(id) end
    return math.min(kept, P:vendor(id) or kept)
  end }, { __index = P })
end

-- What a run brought: value and units by row (2 greens, 3 blues, 4 epics, "other" for the rest), and what has no price.
-- look(itemID) is the quality of an item whose link did not tell.
function Runs.worth(P, run, look)
  local worth = { value = { other = 0, [2] = 0, [3] = 0, [4] = 0 }, count = { [2] = 0, [3] = 0, [4] = 0 },
    boe = 0, boeValue = 0, unpriced = 0, listed = 0, sold = 0, total = run.coin - (run.repair or 0) }
  local prices = withFrozen(P, run)
  for itemID, entry in pairs(run.items) do
    local quality = entry.q or look(itemID)
    local left, each = entry.n - (entry.sold or 0), ns.Farms.value(prices, itemID)
    local value = (entry.got or 0) + left * each
    local row = "other"
    if quality and quality >= UNCOMMON and not P:commodity(itemID) then
      row = math.min(quality, EPIC)
      worth.count[row] = worth.count[row] + entry.n
    end
    worth.value[row] = worth.value[row] + value
    worth.total, worth.sold = worth.total + value, worth.sold + (entry.got or 0)
    if row ~= "other" and isBoE(P, itemID) then
      worth.boe, worth.boeValue = worth.boe + entry.n, worth.boeValue + value
      worth.epicBoE = worth.epicBoE or row == EPIC
    end
    if each == 0 then
      worth.unpriced = worth.unpriced + left
      worth.listed = worth.listed + left * (P:vendor(itemID) or 0)
    end
  end
  return worth
end

function Runs.seconds(run, now)
  return math.max(0, (run.doneAt or now) - run.start)
end

function Runs.perHour(gold, seconds, entries)
  return math.floor(gold * 3600 / math.max(seconds, entries * Runs.ENTRY_SECONDS))
end

local function ended(run)
  return run.leftAt or run.doneAt or run.last
end

-- One learned last boss is the whole dungeon; more are its wings.
local function wing(bosses, run)
  local known = run.id and bosses[run.id]
  local first = known and next(known)
  if not run.boss or not first or not next(known, first) or not known[run.boss.id] then return "", "" end
  return ":" .. run.boss.id, run.boss.name and ", " .. run.boss.name or ""
end

local function newGroup(key, name)
  return { key = key, name = name, runs = {}, finished = 0, other = 0, wall = 0, gained = 0, done = 0, gold = 0, coin = 0,
    repair = 0, boe = 0, boeValue = 0, unpriced = 0, listed = 0, sold = 0, value = { other = 0, [2] = 0, [3] = 0, [4] = 0 },
    count = { [2] = 0, [3] = 0, [4] = 0 } }
end

local function add(group, run, worth)
  group.finished = group.finished + 1
  group.done, group.gold = group.done + run.doneAt - run.start, group.gold + worth.total
  group.coin, group.repair = group.coin + run.coin, group.repair + (run.repair or 0)
  for _, field in ipairs({ "boe", "boeValue", "unpriced", "listed", "sold" }) do group[field] = group[field] + worth[field] end
  for row, value in pairs(worth.value) do group.value[row] = group.value[row] + value end
  for row, count in pairs(worth.count) do group.count[row] = group.count[row] + count end
end

-- Averages are taken over the finished runs; gold per hour over all of them, by the clock.
local function average(group)
  local n = group.finished
  if n >= MIN_FINISHED then group.gph = Runs.perHour(group.gained, group.wall, #group.runs) end
  if n == 0 then return end
  group.done = group.done / n
  for _, field in ipairs({ "gold", "coin", "repair", "boeValue", "listed", "sold" }) do
    group[field] = math.floor(group[field] / n + 0.5)
  end
  for _, field in ipairs({ "boe", "unpriced" }) do group[field] = group[field] / n end
  for row, value in pairs(group.value) do group.value[row] = math.floor(value / n + 0.5) end
  for row, count in pairs(group.count) do group.count[row] = count / n end
end

-- args: P, now, bosses, look and chars, a list of { name =, runs = } in the order they were made.
-- The dungeons of the last 30 days, the best gold per hour first, each with its runs, the newest first.
function Runs.dungeons(args)
  local groups, list = {}, {}
  for _, char in ipairs(args.chars) do
    local before
    for _, run in ipairs(char.runs) do
      local gap = before and run.start - ended(before) or 0
      before = run
      if run.state and args.now - run.start <= DAYS then
        local suffix, title = wing(args.bosses, run)
        local whole = run.id or run.name or "?"
        local key = whole .. suffix
        local group = groups[key]
        if not group then
          group = newGroup(key, (run.name or "Dungeon") .. title)
          group.whole = suffix ~= "" and tostring(whole) or nil
          groups[key], list[#list + 1] = group, group
        end
        local worth = Runs.worth(args.P, run, args.look)
        group.wall = group.wall + math.max(0, ended(run) - run.start) + (gap > 0 and gap < GAP_SECONDS and gap or 0)
        group.gained = group.gained + worth.total
        if run.state == "done" then add(group, run, worth) else group.other = group.other + 1 end
        group.runs[#group.runs + 1] = { run = run, list = char.runs, char = char.name, worth = worth }
        group.size = group.size or run.size
        group.mixed = group.mixed or group.size ~= run.size
      end
    end
  end
  for _, group in ipairs(list) do
    average(group)
    -- Runs that never reached a last boss may be of any wing.
    local rest = group.whole and groups[group.whole]
    group.missing = rest and rest.other > 0 and rest.other or nil
    table.sort(group.runs, function(a, b) return a.run.start > b.run.start end)
  end
  table.sort(list, function(a, b)
    if (a.gph == nil) ~= (b.gph == nil) then return a.gph ~= nil end
    if a.gph and a.gph ~= b.gph then return a.gph > b.gph end
    if #a.runs ~= #b.runs then return #a.runs > #b.runs end
    return a.name < b.name
  end)
  return list
end
