local mock = dofile("tests/wowmock.lua")

local function recipe(learned, extra)
  local info = { learned = learned }
  for key, value in pairs(extra or {}) do info[key] = value end
  return { info = info, schematic = { name = "Potion", outputItemID = 100, quantityMin = 1, quantityMax = 2,
    reagentSlotSchematics = {
      { reagentType = 1, quantityRequired = 3, reagents = { { itemID = 10 } } },
      { reagentType = 2, quantityRequired = 1, reagents = { { itemID = 11 } } },
    } } }
end

test("learned recipes with basic reagents are read; enchants and salvage are left out", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = recipe(true), [2] = recipe(false), [3] = recipe(true, { isEnchantingRecipe = true }),
    [4] = recipe(true, { isSalvageRecipe = true }) }
  m.fire("TRADE_SKILL_SHOW")
  local char = ns.App.char()
  eq(char.professions, { Alchemy = 100, Cooking = 50 })
  eq(char.recipes[1], { id = 1, name = "Potion", profession = "Alchemy", itemID = 100, min = 1, max = 2,
    reagents = { { 10, 3 } }, cooldown = false })
  eq({ char.recipes[2], char.recipes[3], char.recipes[4] }, {})
end)

test("cooldowns are stored as a ready time and remembered as cooldown recipes", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = recipe(true) }
  m.recipes[1].cooldown = 3600
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.App.char().cooldowns[1], m.now + 3600)
  m.recipes[1].cooldown = nil
  m.fire("TRADE_SKILL_LIST_UPDATE")
  eq(ns.App.char().cooldowns[1], nil)
  eq(ns.App.char().recipes[1].cooldown, true)
end)

test("a secret cooldown leaves the stored one alone", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = recipe(true) }
  m.recipes[1].cooldown = { secret = true }
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.App.char().cooldowns[1], nil)
end)

test("guild windows are not this character's recipes", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = recipe(true) }
  m.guildWindow = true
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.App.char().recipes, {})
end)

test("craft only with the right profession open", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = recipe(true) }
  m.fire("TRADE_SKILL_SHOW")
  m.fire("TRADE_SKILL_CLOSE")
  local ok, text = ns.Professions.craft(1, 3)
  eq(ok, false)
  eq(text:find("Alchemy") ~= nil, true)
  eq(m.count("CraftRecipe"), 0)
  m.fire("TRADE_SKILL_SHOW")
  eq(ns.Professions.craft(1, 3), true)
  eq(m.count("CraftRecipe"), 1)
  eq(ns.Professions.craft(2, 1), false)
end)

test("the real cast time is stored", function()
  local ns, m = mock.boot()
  m.recipes = { [1] = recipe(true), [2] = recipe(true) }
  m.spells[1] = { castTime = 25000 }
  m.fire("TRADE_SKILL_SHOW")
  eq({ ns.App.char().recipes[1].castSeconds, ns.App.char().recipes[2].castSeconds }, { 25 })
end)

test("a ready cooldown recipe is known by its ID or its Transmute name", function()
  local ns, m = mock.boot()
  local named = recipe(true)
  named.schematic.name = "Transmute: Something New"
  m.recipes = { [1] = recipe(true), [2] = named, [17187] = recipe(true), [18560] = recipe(true) }
  m.fire("TRADE_SKILL_SHOW")
  local recipes = ns.App.char().recipes
  eq({ recipes[1].cooldown, recipes[2].cooldown, recipes[17187].cooldown, recipes[18560].cooldown },
    { false, true, true, true })
end)
