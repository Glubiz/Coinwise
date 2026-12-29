local _, ns = ...

local Professions = {}
ns.Professions = Professions

-- Enum.CraftingReagentType.Basic
local BASIC = 1
local MOONCLOTH = 18560
-- Nothing to read for gathering. By skill line ID (Herbalism, Fishing, Skinning), by name where the client gives none.
local GATHERING = { [182] = true, [356] = true, [393] = true, Herbalism = true, Fishing = true, Skinning = true }
local openName

local function readSkills()
  local skills, lines, icons = {}, {}, {}
  for _, index in pairs({ GetProfessions() }) do
    local name, icon, rank, _, _, _, line = GetProfessionInfo(index)
    skills[name], lines[name], icons[name] = rank, line, icon
  end
  local char = ns.App.char()
  char.professions, char.skillLines, char.skillIcons = skills, lines, icons
end

local function reagentsOf(schematic)
  local reagents = {}
  for _, slot in ipairs(schematic.reagentSlotSchematics) do
    if slot.reagentType == BASIC then
      local reagent = slot.reagents[1]
      if not reagent or not reagent.itemID then return nil end
      reagents[#reagents + 1] = { reagent.itemID, slot.quantityRequired }
      ns.Items.get(reagent.itemID)
    end
  end
  return reagents
end

local function readRecipe(char, id)
  local info = C_TradeSkillUI.GetRecipeInfo(id)
  if not info or not info.learned or info.isEnchantingRecipe or info.isSalvageRecipe then return end
  local schematic = C_TradeSkillUI.GetRecipeSchematic(id, false)
  if not schematic or not schematic.outputItemID then return end
  local reagents = reagentsOf(schematic)
  if not reagents or #reagents == 0 then return end

  local left, isDay, _, maxCharges = C_TradeSkillUI.GetRecipeCooldown(id)
  -- The name catches new transmutes on English clients; other languages rely on the ID.
  local cooldown = (char.recipes[id] ~= nil and char.recipes[id].cooldown) or ns.Cooldowns.TRANSMUTES[id] == true or id == MOONCLOTH
    or (schematic.name or ""):find("^Transmute") ~= nil
  -- Unread: the client hid the cooldown and none was seen before, so it is not claimed to be ready.
  local unread
  if ns.Events.secret(left) then
    local old = char.recipes[id]
    unread = (not old or ns.Cooldowns.unread(old)) and not char.cooldowns[id] or nil
  else
    cooldown = cooldown or left ~= nil or isDay == true or (maxCharges or 0) > 0
    char.cooldowns[id] = left and left > 0 and math.floor(time() + left) or nil
  end

  local spell = C_Spell.GetSpellInfo(id)
  local castTime = spell and spell.castTime
  local castSeconds
  if castTime and not ns.Events.secret(castTime) and castTime > 0 then castSeconds = castTime / 1000 end

  ns.Items.get(schematic.outputItemID)
  char.recipes[id] = { id = id, name = schematic.name, profession = openName, itemID = schematic.outputItemID,
    min = schematic.quantityMin, max = schematic.quantityMax, reagents = reagents, cooldown = cooldown,
    castSeconds = castSeconds, unread = unread }
end

-- Guild and NPC windows show recipes that are not this character's.
local function ownProfession()
  if C_TradeSkillUI.IsTradeSkillGuild() or C_TradeSkillUI.IsNPCCrafting() then return nil end
  local name = C_TradeSkillUI.GetBaseProfessionInfo().professionName
  if not ns.App.char().professions[name] then return nil end
  return name
end

local function read()
  openName = ownProfession()
  if not openName or C_TradeSkillUI.IsDataSourceChanging() then return end
  local char = ns.App.char()
  local ids = C_TradeSkillUI.GetFilteredRecipeIDs()
  for _, id in ipairs(ids) do readRecipe(char, id) end
  char.read = char.read or {}
  if #ids > 0 then char.read[openName] = true end
  ns.Events.fire("DATA_CHANGED")
end

-- The professions whose window still has to be opened, by name.
function Professions.unread()
  local char = ns.App.char()
  local opened, lines = {}, char.skillLines or {}
  for name in pairs(char.read or {}) do opened[name] = true end
  for _, recipe in pairs(char.recipes) do
    if recipe.profession then opened[recipe.profession] = true end
  end
  local unread = {}
  for _, name in ipairs(ns.Stats.sortedKeys(char.professions)) do
    if not opened[name] and not GATHERING[lines[name] or name] then unread[#unread + 1] = name end
  end
  return unread
end

-- Which profession windows still have to be opened, or nil.
function Professions.hint()
  local char = ns.App.char()
  if not next(char.professions) then
    if next(char.recipes) then return nil end
    return "Open your profession window once so Coinwise can read your recipes."
  end
  local unread = Professions.unread()
  local last = table.remove(unread)
  if not last then return nil end
  if unread[1] then last = table.concat(unread, ", ") .. " and " .. last end
  return "Open " .. last .. " once so Coinwise can read your recipes."
end

-- Call only from OnClick: crafting needs a hardware event.
function Professions.craft(recipeID, n)
  local recipe = ns.App.char().recipes[recipeID]
  if not recipe then return false, "Open your profession window once so Coinwise can read the recipe." end
  -- The pinned recipe may use what was bought for it.
  local pin = ns.Pins.get()
  local keep = ns.App.char().keep
  if not pin or pin.recipeID ~= recipeID then keep = ns.Pins.keep() end
  for _, reagent in ipairs(recipe.reagents) do
    local kept = ns.Keep.units(keep, reagent[1])
    if kept > 0 and C_Item.GetItemCount(reagent[1]) - kept < reagent[2] * n then
      return false, "That would use items you keep back or pinned."
    end
  end
  if openName ~= recipe.profession then
    return false, "Open " .. recipe.profession .. " first, then press craft again."
  end
  C_TradeSkillUI.CraftRecipe(recipeID, n)
  return true
end

-- Saves when the Salt Shaker is ready: 0 when it is now. Only while the character has one.
local function readShaker(mayBeGone)
  local char = ns.App.char()
  if C_Item.GetItemCount(ns.Cooldowns.SHAKER, true) == 0 then
    -- Just after login the bags may read as empty, so only a bag update removes it.
    if mayBeGone then char.salt = nil end
    return
  end
  ns.Items.get(ns.Cooldowns.SALT.itemID)
  ns.Items.get(ns.Cooldowns.SALT.reagents[1][1])
  local start, duration = C_Container.GetItemCooldown(ns.Cooldowns.SHAKER)
  if not start or ns.Events.secret(start) or ns.Events.secret(duration) then return end
  if start == 0 then
    char.salt = { ready = 0 }
    return
  end
  local left = start + duration - GetTime()
  -- The game's timer can wrap after a restart; more left than the whole cooldown is not believed.
  if left > duration then return end
  char.salt = { ready = math.floor(time() + left) }
end

ns.Events.on("BAG_UPDATE_COOLDOWN", function() readShaker(false) end)
ns.Events.on("BAG_UPDATE_DELAYED", function() readShaker(true) end)
ns.Events.on("PLAYER_LOGIN", readSkills)
ns.Events.on("SKILL_LINES_CHANGED", readSkills)
for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "NEW_RECIPE_LEARNED",
  "UPDATE_TRADESKILL_CAST_STOPPED" }) do
  ns.Events.on(event, read)
end
ns.Events.on("TRADE_SKILL_CLOSE", function() openName = nil end)
