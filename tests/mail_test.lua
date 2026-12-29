local mock = dofile("tests/wowmock.lua")

local function ready(saved)
  local ns, m = mock.boot({ saved = saved })
  ns.App.db.items[10] = { name = "Herb" }
  return ns, m
end

local function sale(daysLeft, extra)
  local mail = { name = "Herb", bid = 500, count = 5, daysLeft = daysLeft }
  for key, value in pairs(extra or {}) do mail[key] = value end
  return mail
end

local function sales(ns)
  return ns.DB.market(ns.App.db, ns.App.marketKey(true)).sales[10] or {}
end

local function inbox(m, mails)
  m.inbox = mails
  m.fire("MAIL_INBOX_UPDATE")
end

test("the same invoice counts once across refresh, reopen and shrink", function()
  local ns, m = ready()
  local first, second = sale(29.9), sale(29.5, { bid = 700 })
  inbox(m, { first, second })
  inbox(m, { first, second })
  m.advance(5000)
  inbox(m, { first, second })
  inbox(m, { second })
  inbox(m, {})
  inbox(m, { first, second })
  eq(#sales(ns), 2)
  eq(sales(ns)[1].count, 5)
  eq(sales(ns)[1].gross, 500)
end)

test("a refreshed list with a counted down daysLeft is the same mail", function()
  local ns, m = ready()
  inbox(m, { sale(29.9) })
  m.advance(3600)
  inbox(m, { sale(29.9 - 3600 / 86400) })
  eq(#sales(ns), 1)
end)

test("two identical sales in one inbox both count", function()
  local ns, m = ready()
  inbox(m, { sale(29.9), sale(29.9) })
  inbox(m, { sale(29.9), sale(29.9) })
  eq(#sales(ns), 2)
end)

test("an identical sale arriving later counts", function()
  local ns, m = ready()
  inbox(m, { sale(29.9) })
  m.advance(7200)
  inbox(m, { sale(29.9 + 7200 / 86400 - 7200 / 86400 + 1 / 24), sale(29.9 - 7200 / 86400) })
  eq(#sales(ns), 2)
end)

test("saved state survives a reload", function()
  local ns, m = ready()
  inbox(m, { sale(29.9) })
  local ns2, m2 = ready(ns.App.db)
  m2.now = m.now + 86400
  inbox(m2, { sale(28.9) })
  eq(#sales(ns2), 1)
end)

test("pending invoices, purchases and unknown items are not sales, unknown ones count once known", function()
  local ns, m = ready()
  inbox(m, { sale(29, { kind = "seller_temp_invoice" }), sale(29, { kind = "buyer" }), sale(29, { name = "Ore" }) })
  eq(ns.DB.market(ns.App.db, ns.App.marketKey(true)).sales, {})
  ns.App.db.items[11] = { name = "Ore" }
  inbox(m, { sale(29, { name = "Ore" }) })
  eq(#ns.DB.market(ns.App.db, ns.App.marketKey(true)).sales[11], 1)
end)

test("sales read in the neutral zone stay in the faction market", function()
  local ns, m = ready()
  m.mapID = 1434
  inbox(m, { sale(29.9) })
  eq(#sales(ns), 1)
end)
