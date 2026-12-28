local _, ns = ...

-- Records on its own what the client lets an addon see in a dungeon run, for building the tracker.
local CAP = 3000
local TEXT = 120
local RUNS = 2
local GRACE = 600

local ZONE_EVENTS = { PLAYER_ENTERING_WORLD = true, ZONE_CHANGED_NEW_AREA = true }
local EVENTS = {
  "LFG_COMPLETION_REWARD", "SCENARIO_COMPLETED", "ENCOUNTER_STATE_CHANGED", "ENCOUNTER_START", "ENCOUNTER_END", "BOSS_KILL",
  "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "CHAT_MSG_SYSTEM", "PLAYER_MONEY", "LOOT_READY", "LOOT_OPENED",
  "LOOT_SLOT_CLEARED", "LOOT_CLOSED", "START_LOOT_ROLL", "LOOT_ITEM_ROLL_WON", "LOOT_HISTORY_UPDATE_DROP",
  "LOOT_HISTORY_UPDATE_ENCOUNTER", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_REGEN_DISABLED",
  "PLAYER_REGEN_ENABLED", "MERCHANT_SHOW", "UPDATE_INVENTORY_DURABILITY", "QUEST_TURNED_IN",
}

-- A chat line is kept only when it is one of these; any other may name someone else.
local OWN_TEXT = {
  CHAT_MSG_LOOT = { "LOOT_ITEM_SELF", "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF",
    "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_BONUS_ROLL_SELF", "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE",
    "LOOT_ITEM_CREATED_SELF", "LOOT_ITEM_CREATED_SELF_MULTIPLE" },
  CHAT_MSG_MONEY = { "YOU_LOOT_MONEY", "YOU_LOOT_MONEY_GUILD", "LOOT_MONEY_SPLIT", "LOOT_MONEY_SPLIT_GUILD",
    "LOOT_MONEY_REFUND" },
  CHAT_MSG_SYSTEM = {},
}

local frame = CreateFrame("Frame")
local money, durabilityAt, recording

local function secret(value)
  return ns.Events.secret(value)
end

local function literal(text)
  return (text:gsub("%p", "%%%0"))
end

local function matches(text, globalName)
  local format = _G[globalName]
  if not format then return false end
  local pattern = literal((format:gsub("%%%d?%$?[sd]", "\1"))):gsub("\1", ".+")
  return text:match("^" .. pattern .. "$") ~= nil
end

local function ownText(event, text)
  for _, globalName in ipairs(OWN_TEXT[event]) do
    if matches(text, globalName) then return true end
  end
  return false
end

local function addName(names, unit, word)
  local name, surname = UnitName(unit)
  if not name or secret(name) then return end
  if surname and not secret(surname) and surname ~= "" then
    names[#names + 1] = { name .. " " .. surname, word }
    names[#names + 1] = { surname, word }
  end
  names[#names + 1] = { name, word }
end

local function scrub(text)
  text = text:gsub("Player%-%d+%-%x+", "Player")
  -- Creature and object GUIDs lose their last field, the spawn.
  text = text:gsub("(%a+%-%d+%-%d+%-%d+%-%d+%-%d+)%-%x+", "%1")
  local names = {}
  addName(names, "player", "self")
  for i = 1, 4 do addName(names, "party" .. i, "player") end
  for i = 1, 40 do addName(names, "raid" .. i, "player") end
  for _, entry in ipairs(names) do text = text:gsub(literal(entry[1]), entry[2]) end
  return text:sub(1, TEXT)
end

local function encode(value)
  local kind = type(value)
  if secret(value) then return { y = kind, s = true } end
  if kind == "string" then return { y = kind, v = scrub(value) } end
  if kind == "number" or kind == "boolean" then return { y = kind, v = value } end
  return { y = kind }
end

-- The run still being followed, if any.
local function current()
  local log = ns.App.db.dungeonLog
  local run = log and log.runs and log.runs[#log.runs]
  if run and not run.closed then return run end
end

local function expired(run)
  return run.leftAt and time() - run.leftAt >= GRACE
end

local function watchZones()
  for event in pairs(ZONE_EVENTS) do frame:RegisterEvent(event) end
end

local function idle()
  recording = false
  frame:UnregisterAllEvents()
  watchZones()
end

local function close(run)
  run.closed = true
  idle()
end

local function expire()
  local run = current()
  if run and expired(run) then close(run) end
end

local function add(event, args)
  local run = current()
  if not run or run.full then return end
  if expired(run) then return close(run) end
  run.entries[#run.entries + 1] = { t = time() - run.start, e = event, a = args }
  if #run.entries < CAP then return end
  run.full = true
  idle()
end

local function note(event, ...)
  local args = {}
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    args[i] = encode(value)
  end
  add(event, args)
end

-- Chat arguments keep type and secrecy only, apart from the player's own line. Names become "self" or "player".
local function chat(event, ...)
  local text = ...
  local hidden = secret(text)
  local own = not hidden and ownText(event, text)
  if event == "CHAT_MSG_SYSTEM" and not hidden then
    if not own then return end
    local run = current()
    if run and matches(text, "INSTANCE_RESET_SUCCESS") then run.reset = true end
  end
  local args = {}
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    args[i] = { y = type(value), s = secret(value) or nil }
    if not args[i].s then
      if i == 1 and own then
        args[i].v = scrub(value)
      elseif (i == 2 or i == 5) and value and value ~= "" then
        local name, surname = UnitName("player")
        local mine = value == name or value:sub(1, #name + 1) == name .. "-"
          or (surname ~= nil and value:sub(1, #name + #surname + 1) == name .. " " .. surname)
        args[i].v = mine and "self" or "player"
      end
    end
  end
  add(event, args)
end

local function slots()
  for i = 1, GetNumLootItems() do
    local link = GetLootSlotLink(i)
    local source = GetLootSourceInfo(i)
    local quality = select(5, GetLootSlotInfo(i))
    local bind
    if not secret(link) and link then bind = select(14, C_Item.GetItemInfo(link)) end
    note("LOOT_SLOT", i, link, source, quality, bind)
  end
end

local function moneyChanged()
  local now = GetMoney()
  if secret(now) then
    money = nil
    return note("PLAYER_MONEY", now)
  end
  local delta = money and now - money
  money = now
  note("PLAYER_MONEY", delta)
end

-- Calls an API this client may lack; the note starts with whether the call worked.
local function probe(label, fn, ...)
  note(label, pcall(fn, ...))
end

local function bossList(run, mapID)
  local ok, journal = pcall(function() return C_EncounterJournal.GetInstanceForGameMap(mapID) end)
  note("GetInstanceForGameMap", ok, journal)
  run.bosses = {}
  if not ok or secret(journal) or not journal then return end
  for i = 1, 30 do
    local found, name, _, bossID, _, _, _, encounterID = pcall(EJ_GetEncounterInfoByIndex, i, journal)
    note("EJ_BOSS", i, found, name, bossID, encounterID)
    if not found or (not secret(name) and not name) then return end
    if not secret(bossID) then run.bosses[#run.bosses + 1] = bossID end
  end
end

local function progress(run)
  local ok, left, extending, total, done = pcall(GetInstanceLockTimeRemaining)
  note("GetInstanceLockTimeRemaining", ok, left, extending, total, done)
  if ok and not secret(total) and type(total) == "number" then
    for i = 1, math.min(total, 30) do
      probe("GetInstanceLockTimeRemainingEncounter", GetInstanceLockTimeRemainingEncounter, i)
    end
  end
  for _, bossID in ipairs(run.bosses or {}) do
    probe("IsEncounterComplete", C_EncounterJournal and C_EncounterJournal.IsEncounterComplete, bossID)
  end
end

local function listen(run)
  if recording or run.full then return end
  recording = true
  money, durabilityAt = GetMoney(), nil
  if secret(money) then money = nil end
  run.failed = {}
  for _, event in ipairs(EVENTS) do
    -- Registering an event this client does not know raises an error.
    if not pcall(frame.RegisterEvent, frame, event) then run.failed[#run.failed + 1] = event end
  end
  -- The reset messages vary by client, so every one it defines counts.
  local resets = {}
  for name, value in pairs(_G) do
    if type(name) == "string" and name:match("^INSTANCE_RESET_") and type(value) == "string" then
      resets[#resets + 1] = name
    end
  end
  OWN_TEXT.CHAT_MSG_SYSTEM = resets
end

-- Whether this is a 5-man dungeon, its map ID, and whether the client hid the instance type.
local function place()
  local _, kind, _, _, _, _, _, mapID = GetInstanceInfo()
  local hidden = secret(kind)
  if hidden then kind = select(2, IsInInstance()) end
  if secret(mapID) then mapID = nil end
  return not secret(kind) and kind == "party", mapID, hidden
end

-- Starts, continues or ends a run for where the player is now. Returns a run that has just started.
local function follow()
  local run = current()
  if run and expired(run) then
    close(run)
    run = nil
  end
  local inside, mapID, hidden = place()
  if not inside then
    if not run then return end
    run.leftAt = run.leftAt or time()
    listen(run)
    C_Timer.After(run.leftAt + GRACE - time(), expire)
    return
  end
  if run and ((run.leftAt and run.reset) or (mapID and run.id and mapID ~= run.id)) then
    close(run)
    run = nil
  end
  local started
  if not run then
    local log = ns.App.db.dungeonLog
    if not log or not log.runs then
      log = { runs = {} }
      ns.App.db.dungeonLog = log
    end
    run = { start = time(), entries = {} }
    started = run
    log.runs[#log.runs + 1] = run
    while #log.runs > RUNS do table.remove(log.runs, 1) end
    if not log.told then
      log.told = true
      print("Coinwise: noting this dungeon run to prepare the dungeon tracker. Notes stay on this computer.")
    end
  end
  run.leftAt, run.reset, run.id = nil, nil, run.id or mapID
  listen(run)
  return started, hidden
end

frame:SetScript("OnEvent", function(_, event, ...)
  if ZONE_EVENTS[event] then
    local started, hidden = follow()
    note(event, ...)
    note("GetInstanceInfo", GetInstanceInfo())
    if not started then return end
    if hidden then note("SECRET_INSTANCE_TYPE") end
    bossList(started, started.id)
    return progress(started)
  end
  if OWN_TEXT[event] then return chat(event, ...) end
  if event == "PLAYER_MONEY" then return moneyChanged() end
  if event == "UPDATE_INVENTORY_DURABILITY" then
    if durabilityAt and GetTime() - durabilityAt < 60 then return end
    durabilityAt = GetTime()
  end
  note(event, ...)
  if event == "MERCHANT_SHOW" then
    note("GetRepairAllCost", GetRepairAllCost())
  elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
    slots()
  elseif event == "ENCOUNTER_END" or event == "LFG_COMPLETION_REWARD" or event == "SCENARIO_COMPLETED" then
    local run = current()
    if run then progress(run) end
  end
end)

-- Logging out counts as leaving, so a run is not continued the next day.
ns.Events.on("PLAYER_LOGOUT", function()
  local run = current()
  if run then run.leftAt = run.leftAt or time() end
end)

watchZones()
