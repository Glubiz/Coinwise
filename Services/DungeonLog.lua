local _, ns = ...

-- Opt-in recorder of what the client lets an addon see in a dungeon. The player sends the saved file by hand.
local Log = {}
ns.DungeonLog = Log

local CAP = 3000
local TEXT = 120
local FILE = "Log out or type /reload so the game writes the file WTF/Account/<account>/SavedVariables/Coinwise.lua."

local EVENTS = {
  "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ENCOUNTER_START", "ENCOUNTER_END", "BOSS_KILL",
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
local money, durabilityAt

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

local function count()
  return #ns.App.db.dungeonLog.entries
end

local function halt()
  ns.App.db.dungeonLog.on = false
  frame:UnregisterAllEvents()
end

local function add(event, args)
  local log = ns.App.db.dungeonLog
  if not log.on then return end
  log.entries[#log.entries + 1] = { t = time() - log.start, e = event, a = args }
  if #log.entries < CAP then return end
  halt()
  print("Coinwise: dungeon log is full and has stopped. " .. count() .. " notes kept on this computer. " .. FILE)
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
  if event == "CHAT_MSG_SYSTEM" and not hidden and not own then return end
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

frame:SetScript("OnEvent", function(_, event, ...)
  if OWN_TEXT[event] then return chat(event, ...) end
  if event == "PLAYER_MONEY" then return moneyChanged() end
  if event == "UPDATE_INVENTORY_DURABILITY" then
    if durabilityAt and GetTime() - durabilityAt < 60 then return end
    durabilityAt = GetTime()
  end
  note(event, ...)
  if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
    note("GetInstanceInfo", GetInstanceInfo())
  elseif event == "MERCHANT_SHOW" then
    note("GetRepairAllCost", GetRepairAllCost())
  elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
    slots()
  end
end)

local function listen()
  local log = ns.App.db.dungeonLog
  money, durabilityAt = GetMoney(), nil
  if secret(money) then money = nil end
  log.failed = {}
  for _, event in ipairs(EVENTS) do
    -- Registering an event this client does not know raises an error.
    if not pcall(frame.RegisterEvent, frame, event) then log.failed[#log.failed + 1] = event end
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

function Log.toggle()
  local log = ns.App.db.dungeonLog
  if log and log.on then
    halt()
    print("Coinwise: dungeon log off. " .. count() .. " notes kept on this computer. " .. FILE)
    return
  end
  ns.App.db.dungeonLog = { on = true, start = time(), entries = {} }
  listen()
  print("Coinwise: dungeon log on. It takes notes on your dungeon run, and they stay on this computer. " ..
    "Older notes are cleared. Type /cw log again to stop.")
end

ns.Events.on("PLAYER_LOGIN", function()
  local log = ns.App.db.dungeonLog
  if not log or not log.on then return end
  listen()
  print("Coinwise: dungeon log is still on. Type /cw log to stop.")
end)
