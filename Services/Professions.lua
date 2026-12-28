local _, ns = ...

local Professions = {}
ns.Professions = Professions

-- Enum.CraftingReagentType.Basic
local BASIC = 1
local openName

local function readSkills()
  local skills = {}
  for _, index in pairs({ GetProfessions() }) do
    local name, _, rank = GetProfessionInfo(index)
    skills[name] = rank
  end
  ns.App.char().professions = skills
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
  local cooldown = char.recipes[id] ~= nil and char.recipes[id].cooldown
  if not ns.Events.secret(left) then
    cooldown = cooldown or left ~= nil or isDay == true or (maxCharges or 0) > 0
    char.cooldowns[id] = left and left > 0 and math.floor(time() + left) or nil
  end

  ns.Items.get(schematic.outputItemID)
  char.recipes[id] = { id = id, name = schematic.name, profession = openName, itemID = schematic.outputItemID,
    min = schematic.quantityMin, max = schematic.quantityMax, reagents = reagents, cooldown = cooldown }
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
  for _, id in ipairs(C_TradeSkillUI.GetFilteredRecipeIDs()) do readRecipe(char, id) end
  ns.Events.fire("DATA_CHANGED")
end

-- Call only from OnClick: crafting needs a hardware event.
function Professions.craft(recipeID, n)
  local recipe = ns.App.char().recipes[recipeID]
  if not recipe then return false, "Open your profession window once so Coinwise can read the recipe." end
  if openName ~= recipe.profession then
    return false, "Open " .. recipe.profession .. " first, then press craft again."
  end
  C_TradeSkillUI.CraftRecipe(recipeID, n)
  return true
end

ns.Events.on("PLAYER_LOGIN", readSkills)
ns.Events.on("SKILL_LINES_CHANGED", readSkills)
for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "NEW_RECIPE_LEARNED",
  "UPDATE_TRADESKILL_CAST_STOPPED" }) do
  ns.Events.on(event, read)
end
ns.Events.on("TRADE_SKILL_CLOSE", function() openName = nil end)
