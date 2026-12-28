local _, ns = ...

-- What a character keeps back: keep.gold is copper, keep.items is itemID to a number of units or "all".
local Keep = {}
ns.Keep = Keep

Keep.MAX_GOLD, Keep.MAX_AMOUNT = 9999999, 999999

function Keep.gold(keep)
  local gold = type(keep) == "table" and keep.gold
  -- A damaged value keeps nothing; 0/0 is not greater than 0 either.
  return type(gold) == "number" and gold > 0 and gold or 0
end

-- Units of an item that are kept; anything but a number of units means all of them.
function Keep.units(keep, itemID)
  local items = type(keep) == "table" and keep.items
  local amount = type(items) == "table" and items[itemID] or nil
  if amount == nil then return 0 end
  return type(amount) == "number" and amount > 0 and amount or math.huge
end

-- Drops what a damaged save left in the wrong shape.
function Keep.repair(char)
  if type(char.keep) ~= "table" then char.keep = nil return end
  if type(char.keep.items) ~= "table" then char.keep.items = {} end
  for itemID in pairs(char.keep.items) do
    if type(itemID) ~= "number" then char.keep.items[itemID] = nil end
  end
end

-- Whole gold as typed, in copper; nil when it is not a number.
function Keep.parseGold(text)
  local digits = text:match("^%s*(%d*)%s*$")
  if not digits then return nil end
  return math.min(tonumber(digits) or 0, Keep.MAX_GOLD) * 10000
end

function Keep.parseAmount(text)
  if text:lower():match("^%s*all%s*$") then return "all" end
  local amount = tonumber(text:match("^%s*(%d+)%s*$"))
  if amount and amount > 0 then return math.min(amount, Keep.MAX_AMOUNT) end
end

-- What to say when the kept gold leaves nothing to spend, or nil.
function Keep.nothing(money, kept)
  if kept <= 0 or money > kept then return nil end
  return "You carry " .. ns.Format.money(money) .. " and keep " .. ns.Format.money(kept) ..
    ", so there is nothing to spend."
end
