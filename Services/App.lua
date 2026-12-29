local addonName, ns = ...

local App = {}
ns.App = App

-- Stranglethorn Vale, Tanaris and Winterspring hold the neutral auction houses.
local NEUTRAL = { [1434] = true, [1446] = true, [1452] = true }
local reminded = {}
local openKey
local planned, plannedFor
local counts, announced = {}, nil
local redrawQueued, moneyMissed, trimQueued = false, false, false
-- Post clicks the auction house has not confirmed yet.
local posts = {}
local merchantBuys = {}
-- Reagents crafted away that the bag counts may not show yet.
local used = {}
-- The third auction length, 48 hours (as in retail, unverified in game).
local LONGEST = 3
local MERCHANT_SECONDS = 10
local MONEY_SECONDS = 5
-- The game removes goods and reports why in no fixed order, so a paid record waits before it shrinks.
local TRIM_SECONDS = 3
-- A purchase whose answer never came is looked for in the mail only after this long.
local ANSWER_SECONDS = 60
-- A post not confirmed by now has failed.
local POST_SECONDS = 10
local LOGIN_SECONDS = 10
local loginAt = 0

function App.day(t)
  t = t or time()
  local here = date("*t", t)
  here.isdst = false
  local offset = time(here) - time(date("!*t", t))
  return math.floor((t + offset) / 86400)
end

-- home: the faction market. The neutral one only counts while its auction house is open.
function App.marketKey(home)
  local faction = UnitFactionGroup("player")
  if not home and ns.Scanner.isOpen() and NEUTRAL[C_Map.GetBestMapForUnit("player") or 0] then faction = "Blackwater" end
  return GetCurrentRegion() .. "-" .. GetRealmName() .. "-" .. faction
end

function App.char()
  local char = ns.DB.char(App.db, GetRealmName() .. "-" .. UnitName("player"))
  char.level = UnitLevel("player")
  char.realm, char.faction = GetRealmName(), UnitFactionGroup("player")
  if not char.holdings or char.paid or char.bought then ns.Holdings.migrate(char, App.marketKey(true)) end
  char.profit = char.profit or ns.Ledger.new(char.holdings, time())
  return char
end

-- Bags, bank, reagent bank and account bank.
local function carried(itemID)
  return C_Item.GetItemCount(itemID, true, false, true, true)
end

-- Purchases and returned auctions wait in the mail, where the client does not count them.
local function inMail(itemID)
  local total = 0
  for _, records in pairs(App.char().holdings) do
    total = total + (records[itemID] and records[itemID].mail or 0)
  end
  return total
end

App.inMail = inMail

function App.count(itemID)
  return carried(itemID) + inMail(itemID)
end

local function holdings(key)
  local all = App.char().holdings
  all[key] = all[key] or {}
  return all[key]
end

-- The market whose records list the item; the faction one otherwise.
local function listedIn(itemID)
  local home = App.marketKey(true)
  for key, records in pairs(App.char().holdings) do
    local listed = records[itemID] and records[itemID].listed or 0
    local atHome = App.char().holdings[home]
    if listed > 0 and (key == home or not (atHome and atHome[itemID] and (atHome[itemID].listed or 0) > 0)) then
      return records
    end
  end
  return holdings(home)
end

local owned = setmetatable({}, { __index = function(_, itemID)
  counts[itemID] = counts[itemID] or carried(itemID) + inMail(itemID)
  return counts[itemID]
end })

-- Sales mail is read into the faction market, so what it teaches is kept there too.
local function lessons()
  return ns.DB.market(App.db, App.marketKey(true))
end

-- The deposit of one unit, or nil when the client does not tell.
local function depositOf(ask, item, duration, qty)
  if not ask then return nil end
  local ok, total = pcall(ask, item, duration, qty)
  return ok and total and total / qty or nil
end

local function longDeposit(itemID, qty)
  return depositOf(C_AuctionHouse.CalculateCommodityDeposit, itemID, LONGEST, qty)
end

-- `own` prices the pinned plan itself; everything else leaves its goods alone.
function App.pricing(own)
  local keep = App.char().keep
  if not own then keep = ns.Pins.keep() end
  local key, all = App.marketKey(), App.char().holdings
  return ns.Pricing.new({ market = ns.DB.market(App.db, key), lessons = lessons(), items = App.db.items,
    day = App.day(), now = time(), owned = owned, paid = ns.Holdings.merged(all, time()),
    invested = ns.Holdings.invested(all, time()),
    money = GetMoney(), keep = keep, mine = App.char().keep or {}, deposit = longDeposit,
    vendorSeen = App.db.vendorSeen, vendorSold = App.db.vendorSold, unpriced = ns.Items.unpriced, neutral = key:find("Blackwater$") ~= nil })
end

-- Ready cooldowns across characters, priced by the faction market alone. `current` is left to the plan's own.
function App.cooldowns(current)
  local P = ns.Pricing.new({ market = ns.DB.market(App.db, App.marketKey(true)), items = App.db.items,
    day = App.day(), now = time(), vendorSeen = App.db.vendorSeen, vendorSold = App.db.vendorSold,
    unpriced = ns.Items.unpriced, deposit = longDeposit })
  return ns.Cooldowns.ready({ P = P, chars = App.db.chars, now = time(), realm = GetRealmName(),
    faction = UnitFactionGroup("player"), current = current and GetRealmName() .. "-" .. UnitName("player") })
end

function App.context(minutes)
  local char = App.char()
  local place = ns.Waypoint.here()
  return { level = char.level, professions = char.professions, skillLines = char.skillLines, zone = place and place.zone,
    faction = char.faction, minutes = minutes or App.db.settings.minutes }
end

function App.farms()
  local all = {}
  for _, farm in ipairs(ns.FarmData or {}) do all[#all + 1] = farm end
  for _, key in ipairs(ns.Stats.sortedKeys(App.db.customFarms)) do all[#all + 1] = App.db.customFarms[key] end
  return all
end

-- GetTime only moves between frames, so windows redrawing after one change share the result.
function App.plays(mode, minutes)
  mode, minutes = mode or App.db.settings.mode, minutes or App.db.settings.minutes
  local request = GetTime() .. mode .. ":" .. minutes
  if plannedFor == request then return planned end
  local ctx = App.context(minutes)
  local pin = ns.Pins.get()
  planned = ns.Ranker.plays({ P = App.pricing(), pinned = pin and pin.itemID, char = App.char(), farms = App.farms(), ownFarms = App.db.farms,
    mode = mode, minutes = ctx.minutes, ctx = ctx, now = time(),
    dungeons = mode ~= "town" and ns.DungeonRuns.ownDungeons() or nil })
  plannedFor = request
  return planned
end

function App.discoveries()
  local P = App.pricing()
  return ns.Scout.find({ P = P, market = P.market, day = P.day, char = App.char(), merchants = App.db.merchants,
    observed = App.db.observed, farms = App.farms() })
end

-- What the Sell advice is worked out from. Bound copies in the bags cannot be sold.
local function saleArgs()
  local bound, char = {}, App.char()
  for bag = 0, 5 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.isBound then bound[info.itemID] = (bound[info.itemID] or 0) + (info.stackCount or 1) end
    end
  end
  return { holdings = char.holdings, key = App.marketKey(), log = char.profit,
    now = time(), count = function(itemID) return math.max(0, carried(itemID) - (bound[itemID] or 0)) end }
end

-- What you hold or have listed in this market, with advice.
function App.goods()
  return ns.Seller.list(App.pricing(), saleArgs())
end

-- The same advice for the `units` a pin has left of its product, and the pricing it came from. Every other unit is
-- the Sell tab's.
function App.sale(itemID, units)
  local P, args = App.pricing(true), saleArgs()
  args.limit = units
  return ns.Seller.item(P, itemID, args), P
end

local function reminderText(P, itemID, reminder)
  local name = P:name(itemID)
  if reminder.weekday then
    if P:moved(itemID) or reminder.weekday ~= ns.History.weekday(P.day) then return nil end
    return "today is the day you chose for " .. name .. "."
  end
  local low = P:low(itemID)
  if not low then return nil end
  local limit = reminder.below or reminder.above
  if reminder.below and low > limit then return nil end
  if reminder.above and low < limit then return nil end
  return name .. " was " .. ns.Format.money(low) .. " at the last scan, " ..
    (reminder.below and "at or under " or "at or over ") .. ns.Format.money(limit) .. "."
end

local function remind()
  local P = App.pricing()
  for itemID, reminder in pairs(App.db.reminders) do
    local text = not reminded[itemID] and reminderText(P, itemID, reminder)
    if text then
      reminded[itemID] = true
      print("Coinwise: " .. text)
    end
  end
end

ns.Events.on("ADDON_LOADED", function(name)
  if name ~= addonName then return end
  CoinwiseDB = ns.DB.init(CoinwiseDB)
  App.db = CoinwiseDB
end)

ns.Events.on("PLAYER_LOGIN", function()
  ns.DB.trim(App.db, App.day(), time())
  remind()
end)

local told = false

-- A reload is not a login.
ns.Events.on("PLAYER_ENTERING_WORLD", function(isLogin)
  if not isLogin or told then return end
  told = true
  App.char()
  for _, row in ipairs(App.cooldowns()) do
    if row.profit then
      local item = App.db.items[row.itemID]
      print("Coinwise: " .. (item and item.name or "item " .. row.itemID) .. " is ready on " .. row.name .. ".")
      return
    end
  end
end)

ns.Events.on("AUCTION_HOUSE_SHOW", function()
  openKey = App.marketKey()
  if moneyMissed or openKey ~= App.marketKey(true) then ns.Events.fire("DATA_CHANGED") end
  moneyMissed = false
end)

ns.Events.on("AUCTION_HOUSE_CLOSED", function()
  local closed = openKey
  openKey = nil
  if closed and closed ~= App.marketKey(true) then ns.Events.fire("DATA_CHANGED") end
end)

local function forget()
  plannedFor = nil
end

-- Recounts what is owned on the next look and tells the windows.
local function changed()
  counts = {}
  forget()
  ns.Events.fire("DATA_CHANGED")
end

local function settle()
  for _, records in pairs(App.char().holdings) do ns.Holdings.settle(records, carried, time()) end
end

-- Gives back what was unexplained and can now be seen.
local function match()
  -- Using the Salt Shaker is no recipe, so it is matched like a craft that was never announced.
  local recipes = { [0] = ns.Cooldowns.SALT }
  for id, recipe in pairs(App.char().recipes) do recipes[id] = recipe end
  return ns.Holdings.match(App.char().holdings, holdings(App.marketKey()), recipes, carried, time())
end

-- Just after login the counts may all read as nothing before the bags are loaded.
local function loaded()
  if C_Container.GetContainerNumSlots(0) == 0 then return false end
  if GetTime() - loginAt > LOGIN_SECONDS then return true end
  for _, records in pairs(App.char().holdings) do
    for itemID in pairs(records) do
      if carried(itemID) > 0 then return true end
    end
  end
  return false
end

local function listed(auction, qty)
  ns.Holdings.post(holdings(auction.key), auction.itemID, auction.before, qty, time())
  ns.Ledger.post(App.char().profit, auction.itemID, auction.key, qty, auction.price, auction.deposit, time())
  ns.Events.fire("LISTED", auction.itemID, qty)
end

local function trim()
  if not loaded() then return false end
  -- Goods that left right after a post click are listed, whether or not the auction house says so.
  for _, post in ipairs(posts) do
    local gone = math.min(post.qty, ns.Holdings.missing(App.char().holdings, post.itemID, carried))
    if gone > 0 and time() - post.t <= ANSWER_SECONDS then
      listed(post, gone)
    end
  end
  posts = {}
  local gone = ns.Holdings.trim(App.char().holdings, carried, time())
  return match() or gone
end

-- Carried, in the mail or listed anywhere.
local function held(itemID)
  local total = carried(itemID) + inMail(itemID)
  for _, records in pairs(App.char().holdings) do
    total = total + (records[itemID] and records[itemID].listed or 0)
  end
  return total
end

local function record(itemID, qty, total)
  trim()
  ns.Ledger.restock(App.char().profit, itemID, held(itemID), qty)
  ns.Holdings.buy(holdings(App.marketKey()), itemID, qty, total, carried(itemID), time())
  counts[itemID] = nil
  forget()
end

-- Confirmed purchases still without an answer. The answer can be lost to a closed window or a reload.
local function confirming()
  local char = App.char()
  char.confirming = char.confirming or {}
  return char.confirming
end

local function answered(itemID, qty)
  local list = confirming()
  for i = #list, 1, -1 do
    if list[i].itemID == itemID and list[i].qty == qty then return table.remove(list, i) end
  end
end

local function reverse(buy)
  ns.Holdings.unbuy(holdings(buy.key), buy.itemID, buy.qty, buy.total)
  counts[buy.itemID] = nil
  forget()
end

-- Gold gone as far as the purchase cost means it went through. It is kept a while for the answer to find.
local function paidFor()
  local list = confirming()
  for i = #list, 1, -1 do
    local buy = list[i]
    if buy.paid and time() - buy.t > ANSWER_SECONDS then
      table.remove(list, i)
    elseif GetMoney() <= buy.money - buy.total then
      buy.paid = true
    end
  end
end

-- A reload can lose the answer too.
ns.Events.on("PLAYER_LOGIN", function()
  loginAt = GetTime()
  paidFor()
end)

ns.Events.listen("BUY_CONFIRMED", function(itemID, qty, total)
  record(itemID, qty, total)
  local list = confirming()
  list[#list + 1] = { itemID = itemID, qty = qty, total = total, money = GetMoney(), had = carried(itemID),
    key = App.marketKey(), t = time() }
end)

ns.Events.listen("BUY_DONE", function(itemID, qty, total)
  if not answered(itemID, qty) then record(itemID, qty, total) end
  forget()
end)

ns.Events.listen("BUY_REVERSED", function(itemID, qty)
  local buy = answered(itemID, qty)
  if buy then reverse(buy) end
end)

-- With the whole inbox listed, a purchase that is neither there nor in the bags did not happen.
ns.Events.listen("INBOX_READ", function(attached, whole)
  paidFor()
  local list = confirming()
  for i = #list, 1, -1 do
    local buy = list[i]
    if whole and not buy.paid and time() - buy.t > ANSWER_SECONDS then
      table.remove(list, i)
      if (attached[buy.itemID] or 0) < buy.qty and carried(buy.itemID) < buy.had + buy.qty then reverse(buy) end
    end
  end
end)

ns.Events.listen("PLAN_STARTED", function(play, part)
  local recipe = play.recipeID and App.char().recipes[play.recipeID]
  ns.Ledger.plan(App.char().profit, play, play.qty * (recipe and recipe.min or 1), part, time())
end)

ns.Events.listen("AUCTION_SOLD", function(itemID, qty, proceeds, gross)
  local log, unit = App.char().profit, gross / qty
  ns.Ledger.compare(lessons(), itemID, unit, ns.Ledger.plannedUnit(log, itemID), time())
  local paid, cost = ns.Holdings.sale(App.char().holdings, listedIn(itemID), itemID, qty, proceeds, time())
  ns.Ledger.sale(log, App.day(), itemID, qty, paid, cost, proceeds, unit)
  ns.DungeonRuns.auctioned(itemID, qty, paid, proceeds)
  if held(itemID) == 0 then ns.Ledger.forgetLost(log, itemID) end
  forget()
end)

ns.Events.listen("AUCTION_RETURNED", function(itemID, qty, kind)
  ns.Holdings.returned(listedIn(itemID), itemID, qty, kind, carried(itemID), time())
  local log = App.char().profit
  local lost, unknown = ns.Ledger.returned(log, App.day(), itemID, qty, time())
  if unknown > 0 then lost = lost + App.pricing():deposit(itemID, unknown) end
  ns.Ledger.lose(log, itemID, lost, held(itemID), kind == "cancelled" and qty or 0, time())
  if kind == "expired" then ns.Ledger.miss(lessons(), itemID, qty, time()) end
  match()
  counts[itemID] = nil
  forget()
end)

ns.Events.listen("VENDOR_SOLD", function(itemID, qty, proceeds)
  local paid, cost, got = ns.Holdings.vendored(App.char().holdings, itemID, qty, proceeds)
  ns.Ledger.vendored(App.char().profit, App.day(), itemID, qty, paid, cost, got)
  ns.DungeonRuns.vendored(itemID, qty, paid, proceeds)
  forget()
end)

ns.Events.listen("VENDOR_RETURNED", function(itemID, qty, price)
  local units, cost = ns.Ledger.boughtBack(App.char().profit, itemID, qty)
  ns.Holdings.boughtBack(App.char().holdings, itemID, qty, units, cost, time())
  ns.DungeonRuns.boughtBack(itemID, qty, price)
  forget()
end)

local function dropFailedPosts()
  for i = #posts, 1, -1 do
    local failed = posts[i]
    if time() - failed.t > POST_SECONDS then
      table.remove(posts, i)
      for j = i, #posts do
        if posts[j].itemID == failed.itemID then posts[j].before = posts[j].before - failed.qty end
      end
    end
  end
end

-- The created event names no item, so the post call is remembered for it.
local function post(location, qty, price, deposit)
  dropFailedPosts()
  local itemID, key = C_Item.GetItemID(location), App.marketKey()
  local entry = holdings(key)[itemID]
  local before = entry and entry.listed or 0
  for _, earlier in ipairs(posts) do
    if earlier.itemID == itemID then before = before + earlier.qty end
  end
  posts[#posts + 1] = { itemID = itemID, qty = qty, key = key, before = before, price = price,
    deposit = deposit, had = carried(itemID), t = time() }
end

hooksecurefunc(C_AuctionHouse, "PostItem", function(location, duration, qty, bid, buyout)
  post(location, qty, buyout or bid, depositOf(C_AuctionHouse.CalculateItemDeposit, location, duration, qty))
end)
hooksecurefunc(C_AuctionHouse, "PostCommodity", function(location, duration, qty, unitPrice)
  post(location, qty, unitPrice,
    depositOf(C_AuctionHouse.CalculateCommodityDeposit, C_Item.GetItemID(location), duration, qty))
end)

ns.Events.on("AUCTION_HOUSE_AUCTION_CREATED", function()
  dropFailedPosts()
  if not posts[1] then return end
  -- The one whose goods left the bags, else the oldest.
  local pick = 1
  for i, waiting in ipairs(posts) do
    counts[waiting.itemID] = nil
    if carried(waiting.itemID) <= waiting.had - waiting.qty then
      pick = i
      break
    end
  end
  local confirmed = table.remove(posts, pick)
  ns.Items.get(confirmed.itemID)
  listed(confirmed, confirmed.qty)
  match()
  changed()
end)

ns.Events.on("OWNED_AUCTIONS_UPDATED", function()
  local active = {}
  for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
    if auction.status == Enum.AuctionStatus.Active then
      local itemID = auction.itemKey.itemID
      active[itemID] = (active[itemID] or 0) + auction.quantity
    end
  end
  local records, raised = holdings(App.marketKey()), false
  for itemID, qty in pairs(active) do raised = ns.Holdings.seen(records, itemID, qty, time()) or raised end
  if not raised then return end
  match()
  changed()
end)

ns.Events.on("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
  if ns.Events.secret(unit) or unit ~= "player" or ns.Events.secret(spellID) then return end
  local recipe = App.char().recipes[spellID]
  if not recipe then return end
  ns.Ledger.restock(App.char().profit, recipe.itemID, held(recipe.itemID), recipe.min or 1)
  ns.Holdings.craft(App.char().holdings, holdings(App.marketKey()), recipe,
    function(itemID) return carried(itemID) - (used[itemID] or 0) end, time())
  for _, reagent in ipairs(recipe.reagents) do used[reagent[1]] = (used[reagent[1]] or 0) + reagent[2] end
  forget()
end)

-- A merchant purchase counts once the gold is gone. Vendor goods are counted from the bags instead.
hooksecurefunc("BuyMerchantItem", function(index, quantity)
  local info, itemID = C_MerchantFrame.GetItemInfo(index), GetMerchantItemID(index)
  if not info or not itemID or ns.VendorGoods[itemID] or info.price <= 0 then return end
  local qty = quantity or info.stackCount
  merchantBuys[#merchantBuys + 1] = { itemID = itemID, qty = qty,
    cost = math.floor(info.price * qty / info.stackCount), money = GetMoney(), t = GetTime() }
end)

local function confirmMerchantBuys()
  while merchantBuys[1] do
    local buy = merchantBuys[1]
    local paid = GetMoney() <= buy.money - buy.cost
    if not paid and GetTime() - buy.t <= MERCHANT_SECONDS then return end
    table.remove(merchantBuys, 1)
    if paid then
      ns.Ledger.restock(App.char().profit, buy.itemID, held(buy.itemID), buy.qty)
      ns.Holdings.add(holdings(App.marketKey()), buy.itemID, buy.qty, buy.cost, time())
      for _, later in ipairs(merchantBuys) do later.money = later.money - buy.cost end
      forget()
    end
  end
end

ns.Events.on("BAG_UPDATE_DELAYED", function()
  used = {}
  if loaded() then
    settle()
    if match() then forget() end
  end
  ns.Holdings.assume(App.char().holdings, holdings(App.marketKey()), ns.VendorGoods, carried, time())
  if not trimQueued and loaded() and ns.Holdings.over(App.char().holdings, carried) then
    trimQueued = true
    C_Timer.After(TRIM_SECONDS, function()
      trimQueued = false
      if trim() then changed() end
    end)
  end
  local differs = false
  for itemID, count in pairs(counts) do
    if carried(itemID) + inMail(itemID) ~= count then differs = true end
  end
  if not differs then return end
  counts = {}
  forget()
  if announced == GetTime() then return end
  announced = GetTime()
  ns.Events.fire("DATA_CHANGED")
end)

-- Planning is slow enough to hitch while looting, so only an open auction house redraws for coins.
-- One redraw covers a few seconds of them; a closed one catches up when it opens.
ns.Events.on("PLAYER_MONEY", function()
  confirmMerchantBuys()
  paidFor()
  forget()
  if not ns.Scanner.isOpen() then
    moneyMissed = true
    return
  end
  if redrawQueued then return end
  redrawQueued = true
  C_Timer.After(MONEY_SECONDS, function()
    redrawQueued = false
    ns.Events.fire("DATA_CHANGED")
  end)
end)

ns.Events.listen("DATA_CHANGED", forget)
ns.Events.listen("LIVE_PRICE", forget)

ns.Events.listen("SCAN_DONE", function()
  remind()
  ns.Events.fire("DATA_CHANGED")
end)
