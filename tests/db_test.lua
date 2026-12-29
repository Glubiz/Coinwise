local h = dofile("tests/helper.lua")
local eq, test = h.eq, h.test

local ns = h.load({ "Core/History.lua", "Core/DB.lua" })
local DB = ns.DB

test("init fills defaults and keeps what is saved", function()
  local db = DB.init()
  eq(db.settings, { mode = "town", minutes = 60, minimapAngle = 225 })
  eq({ db.version, db.customFarms, db.observed, db.merchants }, { 1, {}, {}, {} })
  local kept = DB.init({ settings = { minutes = 30 }, items = { [1] = {} } })
  eq(kept.settings, { mode = "town", minutes = 30, minimapAngle = 225 })
  eq(kept.items, { [1] = {} })
end)

test("market and char are created once", function()
  local db = DB.init()
  eq(DB.market(db, "a"), { latest = {}, history = {}, sales = {}, seenMail = {} })
  eq(DB.market(db, "a") == DB.market(db, "a"), true)
  eq(DB.char(db, "b"), { professions = {}, recipes = {}, cooldowns = {} })
end)

test("trim keeps 35 days of history and 30 days of sales", function()
  local db = DB.init()
  local market = DB.market(db, "a")
  local now = 1000 * 86400
  market.history[1] = { [965] = { low = 1, qty = 1 }, [966] = { low = 2, qty = 1 } }
  market.history[2] = { [900] = { low = 1, qty = 1 } }
  market.sales[1] = { { t = now - 30 * 86400 - 1, count = 1 }, { t = now - 30 * 86400, count = 2 } }
  market.sales[2] = { { t = 0, count = 1 } }
  DB.trim(db, 1000, now)
  eq(market.history, { [1] = { [966] = { low = 2, qty = 1 } } })
  eq(market.sales, { [1] = { { t = now - 30 * 86400, count = 2 } } })
end)

test("observed creatures are trimmed to the 400 seen last", function()
  local db = DB.init()
  for i = 1, 402 do db.observed[i] = { t = i } end
  DB.trim(db, 1000, 0)
  eq({ db.observed[1], db.observed[2], db.observed[3].t, db.observed[402].t }, { nil, nil, 3, 402 })
end)
