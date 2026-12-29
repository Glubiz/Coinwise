local _, ns = ...

-- Follows dungeon runs on its own: when they start and end, and what the player received in them.
local Tracker = {}
ns.DungeonRuns = Tracker

local Runs = ns.Runs
-- How long after a quest or a craft new goods in the bags are not taken for loot, and a repair is looked for.
local SOON = 2
-- How long the goods of a loot window can arrive after it closed.
local LATE = 0.5
-- The bags fill in only a moment after a login or reload.
local LOADING_SECONDS = 5
local EQUIPPED = 19
local DISENCHANT, TRADE_GOODS = 13262, 7
-- The vendor sales the client lets you undo.
local BUYBACK = 12
-- Several items at once come first, as the single form also fits them.
local LOOTED = { "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE",
  "LOOT_ITEM_BONUS_ROLL_SELF" }

local inside, money = false, nil
-- What the bags held last, what they gained last, and loot heard of in chat that the bags did not show yet.
local held, recent, heard = nil, nil, {}
local ignoreUntil = 0
-- Until when materials come from the player's own disenchanting; its loot window can stay open for long.
local dustUntil, disenchanted = 0, false
local repairCost, fellAt, spent, spentAt = nil, nil, 0, 0
local removed

local function secret(value)
  return ns.Events.secret(value)
end

-- runs, and stay: the dungeon the player is still in after its run ended.
local function store()
  local char = ns.App.char()
  char.dungeons = char.dungeons or { runs = {} }
  return char.dungeons
end

local function changed()
  ns.Events.fire("DUNGEON_UPDATED")
end

local function finish(run)
  local runs = store().runs
  if Runs.close(run, time()) then return end
  for i, other in ipairs(runs) do
    if other == run then return table.remove(runs, i) end
  end
end

-- The run going on, if any. Ends one that has been left, or finished, for long enough.
function Tracker.current()
  local all = store()
  local run = all.runs[#all.runs]
  if not run or not run.open then return nil end
  Runs.sync(run, time())
  -- One completed by a learned boss, or that a ghost came back to, goes on until the player leaves: that boss may
  -- not be the last, and this may be a new instance.
  local over = run.state and run.how ~= "boss" and not run.backAt and not run.leftAt
    and time() - run.doneAt >= ns.Dungeon.GRACE
  if not over and not ns.Dungeon.expired(run) then return run end
  if over then all.stay = run.id or true end
  finish(run)
end

-- The run that loot and coins count for right now.
function Tracker.counting()
  return inside and Tracker.current() or nil
end

function Tracker.inside()
  return inside
end

local function check()
  Tracker.current()
  changed()
end

local function groupSize()
  return math.max(1, GetNumGroupMembers())
end

-- Bags and worn gear together, so that changing gear gains nothing.
local function holding()
  local counts = {}
  local function count(itemID, qty)
    if itemID and not secret(itemID) and not secret(qty) then counts[itemID] = (counts[itemID] or 0) + qty end
  end
  for bag = 0, 5 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info then count(info.itemID, info.stackCount or 1) end
    end
  end
  for slot = 1, EQUIPPED do count(GetInventoryItemID("player", slot), 1) end
  return counts
end

local function readMoney()
  local now = GetMoney()
  return not secret(now) and now or nil
end

local function begin(run)
  local all = store()
  all.stay = nil
  all.runs[#all.runs + 1] = run
  while #all.runs > Runs.LIMIT do table.remove(all.runs, 1) end
end

local function follow()
  local all, run = store(), Tracker.current()
  local here, mapID, _, name = ns.Dungeon.place()
  if not here then
    inside, all.stay = false, nil
    if not run then return changed() end
    if not run.leftAt then run.leftAt, run.ghost = time(), UnitIsDeadOrGhost("player") or nil end
    -- A ghost comes back for the loot of the last boss.
    if run.state and not run.ghost then
      finish(run)
    else
      C_Timer.After(run.leftAt + ns.Dungeon.GRACE - time(), check)
    end
    return changed()
  end
  if run and ns.Dungeon.another(run, mapID) then
    finish(run)
    run = nil
  end
  if run then
    if run.ghost and run.state then Runs.back(run, time()) end
    run.ghost = nil
    run.leftAt, run.reset, run.id, run.name = nil, nil, run.id or mapID, run.name or name
  elseif not all.stay or (mapID and all.stay ~= mapID) then
    begin(Runs.new(mapID, name, groupSize(), time()))
  end
  if not inside then money, held, recent, heard = readMoney(), holding(), nil, {} end
  inside = true
  changed()
end

function Tracker.start()
  local here, mapID, _, name = ns.Dungeon.place()
  if not here or Tracker.current() then return end
  begin(Runs.new(mapID, name, groupSize(), time()))
  inside, money, held, recent, heard = true, readMoney(), holding(), nil, {}
  changed()
end

local function stopped(run)
  if inside then
    C_Timer.After(ns.Dungeon.GRACE, check)
  elseif not (run.ghost and run.state == "done") then
    finish(run)
  end
  changed()
end

local function complete(how)
  local run = Tracker.current()
  if not run or run.state then return end
  Runs.complete(run, how, ns.App.db.dungeonBosses, time())
  stopped(run)
end

function Tracker.complete()
  complete("hand")
end

function Tracker.early()
  local run = Tracker.current()
  if not run or run.state then return end
  Runs.early(run, time())
  stopped(run)
end

-- Ends a run the player has left and is not coming back to.
function Tracker.leave()
  local run = Tracker.current()
  if not run or inside then return end
  finish(run)
  changed()
end

-- Goes on with a run that was stopped by mistake.
function Tracker.goOn()
  local run = Tracker.current()
  if not run or not run.state then return end
  if run.state == "done" then
    Runs.change(run, ns.App.db.dungeonBosses)
  else
    run.state, run.doneAt = nil, nil
  end
  changed()
end

function Tracker.change(run)
  Runs.change(run, ns.App.db.dungeonBosses)
  changed()
end

local function newKey()
  local all = store()
  all.keys = (all.keys or 0) + 1
  return UnitName("player") .. ":" .. all.keys
end

-- list is the character's runs the run is in.
function Tracker.remove(run, list)
  for i, other in ipairs(list) do
    if other == run then
      if run.open then
        Runs.sync(run, time())
        Runs.close(run, time())
        store().stay = inside and (run.id or true) or nil
      end
      table.remove(list, i)
      removed = { run = run, list = list, index = i, missed = {} }
      return changed()
    end
  end
end

function Tracker.removed()
  return removed ~= nil
end

function Tracker.undo()
  if not removed then return end
  table.insert(removed.list, math.min(removed.index, #removed.list + 1), removed.run)
  -- What was sold meanwhile and no other run dropped.
  for _, sale in ipairs(removed.missed) do
    local credits = Runs.sale({ { removed.run } }, sale.id, sale.n, sale.n * sale.unit, time(), newKey)
    for _, credit in ipairs(credits) do sale.credits[#sale.credits + 1] = credit end
  end
  removed = nil
  changed()
end

function Tracker.forgetRemoved()
  removed = nil
end

local function look(itemID)
  return (select(2, ns.Items.look(itemID)))
end

-- What the run going on brought so far, its place among the last 30 days' runs of this dungeon, and its rate.
function Tracker.live()
  local run = Tracker.current()
  if not run then return nil end
  local worth, seconds = Runs.worth(ns.App.pricing(), run, look), Runs.seconds(run, time())
  local number = 0
  for _, other in ipairs(store().runs) do
    if other.id == run.id and time() - other.start <= 30 * 86400 then number = number + 1 end
  end
  return { run = run, number = number, seconds = seconds, looted = worth.total + (run.repair or 0),
    unpriced = worth.unpriced, gph = Runs.perHour(worth.total, seconds, 1) }
end

-- This character first, then the others on the realm; `faction` leaves out the other side.
local function characters(faction)
  local own = ns.App.char()
  local list = { { name = UnitName("player"), runs = store().runs } }
  for _, key in ipairs(ns.Stats.sortedKeys(ns.App.db.chars)) do
    local char = ns.App.db.chars[key]
    if char ~= own and char.dungeons and char.realm == own.realm and (not faction or char.faction == own.faction) then
      list[#list + 1] = { name = key:sub(#own.realm + 2), runs = char.dungeons.runs }
    end
  end
  return list
end

function Tracker.dungeons()
  return Runs.dungeons({ P = ns.App.pricing(), now = time(), bosses = ns.App.db.dungeonBosses, look = look,
    chars = characters() })
end

-- The dungeons this character has finished a run of: the only ones the panel suggests to them.
function Tracker.ownDungeons()
  local mine, result = store().runs, {}
  for _, group in ipairs(Tracker.dungeons()) do
    for _, entry in ipairs(group.runs) do
      if entry.list == mine and entry.run.state == "done" then
        result[#result + 1] = group
        break
      end
    end
  end
  return result
end

-- Full names of looted gear that differ from the item's own, to its item ID.
function Tracker.names()
  local names = {}
  for _, char in ipairs(characters(true)) do
    for _, run in ipairs(char.runs) do
      for name, itemID in pairs(run.names or {}) do names[name] = itemID end
    end
  end
  return names
end

-- link and name are what the chat line says of this very item.
local function received(run, itemID, qty, link, name)
  local item = ns.Items.get(itemID)
  Runs.loot(run, itemID, qty, C_Item.GetItemQualityByID(link or itemID), time())
  if name and not (item and (item.name == name or item.stack ~= 1)) then
    run.names = run.names or {}
    run.names[name] = itemID
  end
end

local function dust(itemID)
  return GetTime() <= dustUntil and select(6, C_Item.GetItemInfoInstant(itemID)) == TRADE_GOODS
end

-- From the first chat line the client hides, the bags count for the rest of the run instead.
local function useBags(run)
  if run.bags then return end
  run.bags = true
  if not recent or GetTime() - recent.t > SOON then return end
  for itemID, qty in pairs(recent.gains) do received(run, itemID, qty) end
end

ns.Events.on("CHAT_MSG_LOOT", function(text)
  local run = Tracker.counting()
  if not run or run.bags then return end
  if secret(text) then
    useBags(run)
    return changed()
  end
  for _, format in ipairs(LOOTED) do
    local found = ns.Dungeon.match(text, format)
    local itemID = found and tonumber(text:match("|Hitem:(%d+)"))
    if itemID and dust(itemID) then return end
    if itemID then
      local qty = tonumber(found) or 1
      received(run, itemID, qty, text:match("|H(item:[^|]+)|h"), text:match("|h%[(.-)%]|h"))
      local seen = recent and math.min(qty, recent.gains[itemID] or 0) or 0
      if seen > 0 then recent.gains[itemID] = recent.gains[itemID] - seen end
      heard[itemID] = (heard[itemID] or 0) + qty - seen
      return changed()
    end
  end
end)

ns.Events.on("BAG_UPDATE_DELAYED", function()
  local run = Tracker.counting()
  if not run then return end
  local now, before, gains = holding(), held, {}
  held = now
  local ignored = GetTime() < ignoreUntil or ns.LootTracker.atCounter()
  if before and next(before) and not ignored then
    for itemID, n in pairs(now) do
      local gain = n - (before[itemID] or 0) - (heard[itemID] or 0)
      if gain > 0 and not dust(itemID) then gains[itemID] = gain end
    end
  end
  heard = {}
  if not run.bags then
    recent = { t = GetTime(), gains = gains }
    return
  end
  if not next(gains) then return end
  for itemID, qty in pairs(gains) do received(run, itemID, qty) end
  changed()
end)

local function ignoreGoods()
  ignoreUntil = math.max(ignoreUntil, GetTime() + SOON)
end

-- The reward reaches the purse before or after this, and counts as coins there.
ns.Events.on("QUEST_TURNED_IN", function(_, _, reward)
  ignoreGoods()
  local run = Tracker.counting()
  if not run or secret(reward) or not reward or ns.LootTracker.atCounter() then return end
  Runs.money(run, -reward, time())
  changed()
end)
ns.Events.on("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
  if not inside or secret(unit) or unit ~= "player" or secret(spellID) then return end
  if ns.App.char().recipes[spellID] then ignoreGoods() end
  if spellID == DISENCHANT then dustUntil, disenchanted = GetTime() + SOON, true end
end)
ns.Events.on("LOOT_READY", function()
  -- The first window after the cast is its own; the client can announce an open one again.
  if dustUntil ~= math.huge then dustUntil = disenchanted and GetTime() <= dustUntil and math.huge or 0 end
  disenchanted = false
end)
ns.Events.on("LOOT_CLOSED", function()
  if dustUntil == math.huge then dustUntil = GetTime() + LATE end
end)

-- A repair lowers the price of a full one and costs gold, in either order. A fall without a payment is no repair.
local function checkRepair()
  if not repairCost then return end
  local cost = GetRepairAllCost()
  if secret(cost) then return end
  if fellAt and GetTime() - fellAt > SOON then repairCost, fellAt = cost, nil end
  local paid = GetTime() - spentAt <= SOON and math.min(repairCost - cost, spent) or 0
  if paid <= 0 then
    if cost < repairCost then fellAt = fellAt or GetTime() end
    return
  end
  repairCost, fellAt, spent = cost, nil, spent - paid
  Runs.repair(store().runs, paid)
  changed()
end

ns.Events.on("MERCHANT_SHOW", function()
  local cost = GetRepairAllCost()
  repairCost, fellAt, spent = not secret(cost) and cost or nil, nil, 0
end)
ns.Events.on("UPDATE_INVENTORY_DURABILITY", checkRepair)
ns.Events.on("MERCHANT_CLOSED", function()
  checkRepair()
  repairCost = nil
end)

ns.Events.on("PLAYER_MONEY", function()
  local now = readMoney()
  local delta = now and money and now - money or 0
  -- An unreadable purse keeps the last value, except at a counter, whose money could not be told apart later.
  if now or ns.LootTracker.atCounter() then money = now end
  if delta < 0 and repairCost then
    if GetTime() - spentAt > SOON then spent = 0 end
    spent, spentAt = spent - delta, GetTime()
  end
  checkRepair()
  local run = Tracker.counting()
  if delta <= 0 or not run or ns.LootTracker.atCounter() then return end
  Runs.money(run, delta, time())
  changed()
end)

ns.Events.on("GROUP_ROSTER_UPDATE", function()
  local run = Tracker.counting()
  if run and not run.state then run.size = math.max(run.size, groupSize()) end
end)

ns.Events.on("CHAT_MSG_SYSTEM", function(text)
  if secret(text) or not ns.Dungeon.match(text, "INSTANCE_RESET_SUCCESS") then return end
  local run = Tracker.current()
  if run and run.leftAt then run.reset = true end
end)

-- Registering an event this client does not know raises an error; the buttons work without these two.
pcall(ns.Events.on, "ENCOUNTER_END", function(encounterID, name, _, _, success)
  local run = Tracker.counting()
  if not run or secret(success) or secret(encounterID) or success ~= 1 then return end
  -- No boss is left in a finished instance, so the ghost came back to a new one.
  if run.backAt then
    local new = Runs.split(run)
    finish(run)
    begin(new)
    run = new
  end
  Runs.kill(run, encounterID, not secret(name) and name or nil, ns.App.db.dungeonBosses, time())
  if run.state == "done" then return stopped(run) end
  changed()
end)
pcall(ns.Events.on, "LFG_COMPLETION_REWARD", function()
  if inside then complete("game") end
end)

ns.Events.on("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if isLogin or isReload then
    ignoreUntil, money = GetTime() + LOADING_SECONDS, readMoney()
    if isLogin then store().stay = nil end
  end
  follow()
end)
ns.Events.on("ZONE_CHANGED_NEW_AREA", follow)

-- Logging out counts as leaving; coming back inside in time goes on with the run.
ns.Events.on("PLAYER_LOGOUT", function()
  local run = Tracker.current()
  if run then run.leftAt = run.leftAt or time() end
end)

local function allRuns()
  local lists = {}
  for i, char in ipairs(characters(true)) do lists[i] = char.runs end
  return lists
end

-- qty units went for `proceeds`, and `bought` of them were bought, so no run dropped those.
local function credit(itemID, qty, bought, proceeds)
  local rest = qty - bought
  if rest <= 0 then return {} end
  local credits, left = Runs.sale(allRuns(), itemID, rest, proceeds * rest / qty, time(), newKey)
  if removed and left > 0 then
    table.insert(removed.missed, { id = itemID, n = left, unit = proceeds / qty, credits = credits })
  end
  return credits
end

function Tracker.auctioned(itemID, qty, bought, proceeds)
  if ns.App.pricing():bound(itemID) then return end
  credit(itemID, qty, bought, proceeds)
  changed()
end

-- The last vendor sales are kept, as they can be bought back.
function Tracker.vendored(itemID, qty, bought, proceeds)
  local all = store()
  all.vendor = all.vendor or {}
  table.insert(all.vendor, { id = itemID, n = qty, unit = proceeds / qty, credits = credit(itemID, qty, bought, proceeds) })
  if #all.vendor > BUYBACK then table.remove(all.vendor, 1) end
  changed()
end

function Tracker.boughtBack(itemID, qty, price)
  local sales = store().vendor or {}
  local found, credited
  -- As in the ledger: a sale of just as many units comes first, then the one with the most bought units, which no
  -- run dropped.
  for i = #sales, 1, -1 do
    local sale = sales[i]
    if sale.id == itemID and sale.n >= qty and (not price or math.abs(sale.unit - price / qty) < 0.001) then
      local units = 0
      for _, part in ipairs(sale.credits) do units = units + part.n end
      local best = found and sales[found]
      local exact, before = sale.n == qty, best and best.n == qty
      if not best or exact and not before or exact == before and units / sale.n < credited / best.n then
        found, credited = i, units
      end
    end
  end
  if not found then return end
  local sale, lists = sales[found], allRuns()
  lists[#lists + 1] = { removed and removed.run }
  -- Units no run dropped are taken to come back first.
  Runs.unsell(lists, itemID, sale.credits, math.max(0, credited - (sale.n - qty)), sale.unit)
  sale.n = sale.n - qty
  for _, missed in ipairs(removed and removed.missed or {}) do
    if missed.credits == sale.credits then missed.n = math.min(missed.n, math.max(0, sale.n - credited)) end
  end
  if sale.n == 0 then table.remove(sales, found) end
  changed()
end
