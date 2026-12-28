local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test
local data = h.load({ "Data/Farms.lua" }).FarmData

test("every starter farm is well formed", function()
  local keys, kinds = {}, { mob = true, herb = true, mine = true }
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
  end
  eq(#data >= 20 and #data <= 30, true, "starter list size")
end)
