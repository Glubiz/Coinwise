local _, ns = ...

local Events = {}
ns.Events = Events

local frame = CreateFrame("Frame")
local handlers, listeners = {}, {}

function Events.on(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    frame:RegisterEvent(event)
  end
  table.insert(handlers[event], fn)
end

function Events.listen(name, fn)
  listeners[name] = listeners[name] or {}
  table.insert(listeners[name], fn)
end

function Events.fire(name, ...)
  for _, fn in ipairs(listeners[name] or {}) do fn(...) end
end

-- Secret values error on any comparison or arithmetic, so test with this first.
function Events.secret(value)
  return issecretvalue ~= nil and issecretvalue(value)
end

frame:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event]) do fn(...) end
end)
