-- Run from the repository root: luajit tests/run.lua
-- The game runs without a JIT, and LuaJIT 2.1 on arm64 miscompiles these tests now and then.
if jit then jit.off() end
local helper = dofile("tests/helper.lua")
package.loaded["helper"] = helper
package.loaded["tests.helper"] = helper

local files = {}
local list = assert(io.popen("ls tests/*_test.lua"))
for path in list:lines() do
  files[#files + 1] = path
end
list:close()

local state = CoinwiseTests
for _, path in ipairs(files) do
  local ok, err = pcall(dofile, path)
  if not ok then
    state.failed = state.failed + 1
    print("FAIL " .. path .. "\n  " .. tostring(err))
  end
end

print(string.format("%d passed, %d failed, %d files", state.passed, state.failed, #files))
os.exit((state.failed == 0 and #files > 0) and 0 or 1)
