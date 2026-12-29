local _, ns = ...

-- Timing of the last scans, to tell a slow server from a lost request. No names and no prices.
local ScanLog = {}
ns.ScanLog = ScanLog

-- Throttle events stop sooner, so a burst leaves room for the sends and the list.
local SCANS, EVENTS, THROTTLE_EVENTS, LATE_SECONDS = 10, 60, 40, 300
local PREFIX = "AUCTION_HOUSE_THROTTLED_"

local entry, old, started, openedAt, skipped

local function plain(value)
  if not ns.Events.secret(value) then return value end
end

local function since()
  return math.floor((GetTime() - started) * 10 + 0.5) / 10
end

-- A repeat of the last event is counted on it, except a send: each one's time matters.
local function add(name, rows, matched, ready, limit)
  local events, t = entry.events, since()
  local last = events[#events]
  if last and not skipped and name ~= "send" and last.e == name and last.rows == rows and last.old == matched then
    last.n, last.last = (last.n or 1) + 1, t
    return
  end
  skipped = #events >= (limit or EVENTS)
  if skipped then
    entry.dropped = (entry.dropped or 0) + 1
    return
  end
  events[#events + 1] = { t = t, e = name, rows = rows, old = matched, ready = ready }
end

-- Appends to the saved log. Only the new entry is ever written to, so damaged old ones do no harm.
function ScanLog.start(oldList)
  local log = ns.App.db.scanLog
  if type(log) ~= "table" then
    log = {}
    ns.App.db.scanLog = log
  end
  local previous = log[#log]
  local sentAt = type(previous) == "table" and type(previous.sentAt) == "number" and previous.sentAt
  old, started, skipped = oldList, GetTime(), false
  entry = { start = time(), sinceRequest = sentAt and time() - sentAt or nil,
    sinceOpen = openedAt and math.floor(started - openedAt) or nil, gap = 0, events = {} }
  log[#log + 1] = entry
  while #log > SCANS do table.remove(log, 1) end
end

-- Called just before each ReplicateItems.
function ScanLog.sent()
  entry.sentAt = time()
  add("send", nil, nil, plain(C_AuctionHouse.IsThrottledMessageSystemReady()))
end

function ScanLog.listening()
  return entry ~= nil and (not entry.finished or since() - entry.finished <= LATE_SECONDS)
end

function ScanLog.list(count, list)
  if not ScanLog.listening() then return end
  add("list", plain(count), list ~= nil and plain(list) ~= nil and list == old)
end

function ScanLog.rows(count)
  add("rows", plain(count))
end

function ScanLog.firstRead()
  entry.firstRead = entry.firstRead or since()
end

function ScanLog.frame(seconds)
  if seconds > entry.gap then entry.gap = seconds end
end

function ScanLog.finish(outcome, count)
  entry.outcome, entry.rows, entry.finished = outcome, plain(count), since()
end

for _, name in ipairs({ "MESSAGE_DROPPED", "MESSAGE_QUEUED", "MESSAGE_RESPONSE_RECEIVED", "MESSAGE_SENT",
  "SYSTEM_READY" }) do
  -- Registering an event this client does not know raises an error.
  pcall(ns.Events.on, PREFIX .. name, function()
    if entry and not entry.finished then add(name, nil, nil, nil, THROTTLE_EVENTS) end
  end)
end

ns.Events.on("AUCTION_HOUSE_SHOW", function() openedAt = GetTime() end)
