local _, ns = ...

-- One pinned plan per character. It remembers and counts; every purchase and craft stays with its own button.
local Pins = {}
ns.Pins = Pins

local function have(itemID)
  local kept = ns.Keep.units(ns.App.char().keep, itemID)
  return math.max(0, ns.App.count(itemID) - kept)
end

local function inMail(itemID)
  return ns.App.inMail(itemID)
end

local function changed()
  ns.Events.fire("DATA_CHANGED")
end

function Pins.get()
  local char = ns.App.char()
  if char.pin and not ns.Pin.valid(char.pin) then char.pin = nil end
  return char.pin
end

local function count(itemID)
  return ns.App.count(itemID)
end

local function observe(pin)
  ns.Pin.observe(pin, have, count)
end

function Pins.pin(play)
  local recipe = play.recipeID and ns.App.char().recipes[play.recipeID]
  local spend, back, profit = ns.Pin.figures(play)
  local pin = ns.Pin.new(play, recipe, { spend = spend, back = back, profit = profit }, have, time())
  pin.seen = count(pin.itemID)
  ns.App.char().pin = pin
  changed()
end

function Pins.unpin()
  ns.App.char().pin = nil
  changed()
end

function Pins.pause(paused)
  local pin = Pins.get()
  if not pin then return end
  pin.paused = paused or nil
  changed()
end

-- Marks a step by hand, or takes the mark back.
function Pins.tick(key)
  local state = Pins.state()
  for _, step in ipairs(state and state.steps or {}) do
    if step.key == key then state.pin.manual[key] = not step.done end
  end
  changed()
end

local function lost(pin)
  if not pin.recipeID then return false end
  local char = ns.App.char()
  local recipe = char.recipes[pin.recipeID]
  if not recipe then return true end
  return recipe.profession ~= nil and next(char.professions) ~= nil and not char.professions[recipe.profession]
end

local function inspect(pin)
  observe(pin)
  local state = { pin = pin, steps = ns.Pin.steps(pin, have, inMail), bought = ns.Pin.bought(pin, have) }
  for _, step in ipairs(state.steps) do
    if not step.done then
      state.current = step
      break
    end
  end
  if not state.current then return state end
  if state.current.kind == "sell" then
    local left = ns.Pin.reserved(pin, have)[pin.itemID] or 0
    state.spare = math.min(left, have(pin.itemID))
    state.kept = state.spare == 0 and left > 0 and count(pin.itemID) > 0
    state.sale, state.pricing = ns.App.sale(pin.itemID, left)
  end
  if lost(pin) then
    state.lost, state.why = true, "You no longer know this recipe."
    return state
  end
  local buying = false
  for _, step in ipairs(state.steps) do
    buying = buying or step.kind == "buy" and not step.done
  end
  if not buying then return state end
  local recipe = pin.recipeID and ns.App.char().recipes[pin.recipeID]
  state.play, state.why, state.craftable = ns.Deals.pinned(ns.App.pricing(true), pin, recipe, have)
  return state
end

-- The pin, its steps, the current one, and the play for what is still to buy or why there is none. A pin that
-- fails to work out is marked broken, so that the panel can still offer to unpin it.
function Pins.state()
  local pin = Pins.get()
  if not pin then return nil end
  local ok, state = pcall(inspect, pin)
  if ok then return state end
  return { pin = pin, steps = {}, broken = true }
end

-- The kept items with the pin's goods added, so that no other plan or advice uses them.
function Pins.keep()
  local keep, pin = ns.App.char().keep, Pins.get()
  if not pin then return keep end
  local ok, reserved = pcall(function()
    observe(pin)
    return ns.Pin.reserved(pin, have)
  end)
  if not ok or not next(reserved) then return keep end
  local items = {}
  for itemID in pairs(keep and keep.items or {}) do items[itemID] = ns.Keep.units(keep, itemID) end
  for itemID, qty in pairs(reserved) do items[itemID] = (items[itemID] or 0) + qty end
  return { gold = keep and keep.gold, items = items }
end

ns.Events.listen("BUY_DONE", function(itemID, qty)
  local pin = Pins.get()
  if not pin then return end
  for _, material in ipairs(pin.materials) do
    if material.itemID == itemID then
      local got = (pin.got[itemID] or 0) + qty
      -- Goods for resale count towards their step from here, so never more than the plan's.
      pin.got[itemID] = pin.recipeID and got or math.min(material.need, got)
    end
  end
  pcall(observe, pin)
  changed()
end)

-- Only what the plan has made counts as listed or sold, so older units do not finish its last step.
local function sold(itemID, qty, toVendor)
  local pin = Pins.get()
  if not pin or pin.itemID ~= itemID then return end
  observe(pin)
  local counted = math.max(0, math.min(qty, ns.Pin.made(pin) - pin.listed))
  pin.listed = pin.listed + counted
  local by = toVendor and "vendored" or "posted"
  pin[by] = (pin[by] or 0) + counted
  changed()
end

-- Units that came back, from a vendor or unsold, are not listed or sold after all.
local function returned(itemID, qty, by)
  local pin = Pins.get()
  if not pin or pin.itemID ~= itemID then return end
  local back = math.min(qty, pin[by] or 0)
  pin.listed, pin[by] = pin.listed - back, (pin[by] or 0) - back
  changed()
end

ns.Events.listen("LISTED", function(itemID, qty) sold(itemID, qty) end)
ns.Events.listen("VENDOR_SOLD", function(itemID, qty) sold(itemID, qty, true) end)

ns.Events.listen("VENDOR_RETURNED", function(itemID, qty) returned(itemID, qty, "vendored") end)
ns.Events.listen("AUCTION_RETURNED", function(itemID, qty) returned(itemID, qty, "posted") end)

-- Mail arriving in the bags changes no total, so the steps are compared to tell the panel.
local seen
ns.Events.on("BAG_UPDATE_DELAYED", function()
  local state = Pins.state()
  if not state then return end
  local parts = {}
  for _, step in ipairs(state.steps) do parts[#parts + 1] = tostring(step.done) .. ":" .. (step.qty or "") end
  local now = table.concat(parts, " ")
  if now == seen then return end
  seen = now
  changed()
end)

ns.Events.on("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
  if ns.Events.secret(unit) or unit ~= "player" or ns.Events.secret(spellID) then return end
  local pin = Pins.get()
  if not pin or pin.recipeID ~= spellID then return end
  -- Counted on from what the bags already showed.
  pin.crafted = ns.Pin.crafted(pin) + 1
  changed()
end)
