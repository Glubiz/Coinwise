local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local data = h.load({ "Data/Farms.lua" }).FarmData

test("every starter farm is well formed", function()
  local keys, kinds = {}, { mob = true, herb = true, mine = true, skin = true, fish = true }
  local lines = { [129] = true, [164] = true, [165] = true, [171] = true, [182] = true, [185] = true, [186] = true,
    [197] = true, [202] = true, [333] = true, [356] = true, [393] = true }
  for _, f in ipairs(data) do
    local function check(ok, what) if not ok then error(tostring(f.key) .. ": " .. what) end end
    check(type(f.key) == "string" and not keys[f.key], "unique key")
    keys[f.key] = true
    check(kinds[f.kind], "kind")
    check(type(f.name) == "string" and f.name ~= "", "name")
    check(type(f.zone) == "string" and f.zone ~= "", "zone")
    check((f.x == nil) == (f.y == nil), "x and y together")
    check(not f.x or (f.x >= 0 and f.x <= 100 and f.y >= 0 and f.y <= 100), "pin in range")
    check(f.min >= 1 and f.min <= f.max and f.max <= 63, "levels")
    check(type(f.elite) == "boolean", "elite")
    check((f.kind == "mob") == (f.skill == nil), "skill only on gathering")
    check(not f.skill or (f.skill >= 1 and f.skill <= 300), "skill range")
    check(#f.drops > 0, "drops")
    for _, id in ipairs(f.drops) do check(type(id) == "number" and id > 0 and id % 1 == 0, "item id") end
    check(f.group == nil or f.group == true and f.elite, "only an elite is for a group")
    check(f.key ~= "herb:hyjal:marefoil", "no farm on one figure for unchecked drops")
    for _, line in ipairs(f.also or {}) do check(lines[line], "profession " .. tostring(line)) end
    local r = f.reported
    if r then
      check(r.estimated == nil or r.estimated == true, "estimated")
      check(r.low >= 1 and r.low <= r.high and r.high <= 400, "reported range")
      check(type(r.when) == "string" and type(r.src) == "string", "reported date and source")
    end
  end
  local byKey = {}
  for _, f in ipairs(data) do byKey[f.key] = f end
  -- A player's own run against figures that were only worked out.
  eq(byKey["skin:winterspring:frostsabers"].reported.estimated, nil)
  eq(byKey["fish:deadwind:salmon"].reported.estimated, true)
  eq(byKey["skin:ungoro:devilsaurs"].group, true)
  eq(byKey["mob:feralas:chimaerok"].group, true)
  eq(#data >= 75 and #data <= 90, true, "catalogue size")
end)

local byKey = {}
for _, f in ipairs(data) do byKey[f.key] = f end

local function range(key)
  local r = byKey[key].reported
  return r and { r.low, r.high, r.estimated }
end

test("gathering farms among creatures are marked as needing kills", function()
  local kills = {}
  for _, f in ipairs(data) do
    if f.kills then kills[#kills + 1] = f.key end
  end
  eq(kills, { "mine:western-plaguelands:weeping-cave", "mine:eastern-plaguelands:fungal-vale", "mine:winterspring:frostmaul" })
  local giants = byKey["mine:winterspring:frostmaul"]
  eq({ giants.elite, giants.group }, { true, true })
end)

test("reported ranges cover every figure", function()
  eq(range("skin:hyjal:stags"), { 15, 60 })
  eq(range("mob:eastern-plaguelands:plague-lake"), { 17, 70 })
  eq(range("skin:winterspring:frostsabers"), { 23, 63 })
  eq(range("skin:western-plaguelands:bears"), { 18, 60 })
  local widened = {
    ["herb:burning-steppes:dreamfoil"] = { 33, 80, true }, ["herb:swamp-of-sorrows:blindweed"] = { 20, 98, true },
    ["mine:eastern-plaguelands:fungal-vale"] = { 10, 86 }, ["skin:burning-steppes:dragonkin"] = { 12, 55 },
    ["mob:azshara:legashi"] = { 10, 65 }, ["mob:felwood:jadefire-run"] = { 10, 50 }, ["mob:felwood:entropic"] = { 13, 30 },
    ["mob:arathi:inner-binding"] = { 15, 16, true }, ["mob:arathi:east-binding"] = { 15, 16, true },
    ["skin:burning-steppes:firetail"] = { 25, 26, true }, ["fish:azshara:elemental-water"] = { 27, 28, true },
  }
  for key, expected in pairs(widened) do eq(range(key), expected, key) end
end)

test("drops are what the farm itself gives", function()
  eq(byKey["skin:winterspring:frostsabers"].drops, { 8170 })
  eq(byKey["skin:western-plaguelands:bears"].drops, { 8170, 15419 })
  eq({ byKey["fish:darkshore:schools"].drops, range("fish:darkshore:schools") }, { { 6358 } })
end)

test("low farms in one side's starting or home zones name that side", function()
  local home = { ["Elwynn Forest"] = "Alliance", Westfall = "Alliance", Darkshore = "Alliance", ["The Barrens"] = "Horde", Durotar = "Horde" }
  for _, f in ipairs(data) do eq(f.faction, home[f.zone], f.key) end
end)

test("a new Alliance character has a herb and an ore farm", function()
  local herb, ore = byKey["herb:elwynn:silverleaf"], byKey["mine:elwynn:copper"]
  eq({ herb.kind, herb.zone, herb.min, herb.max, herb.skill, herb.drops }, { "herb", "Elwynn Forest", 1, 10, 1, { 2447, 765 } })
  eq({ ore.kind, ore.zone, ore.min, ore.max, ore.skill, ore.drops }, { "mine", "Elwynn Forest", 1, 10, 1, { 2770 } })
  eq({ herb.reported, ore.reported }, {})
end)
