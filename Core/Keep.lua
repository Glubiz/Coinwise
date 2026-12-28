local _, ns = ...

-- What a character keeps back: keep.gold is copper, keep.items is itemID to a number of units or "all".
local Keep = {}
ns.Keep = Keep

Keep.MAX_GOLD, Keep.MAX_AMOUNT = 9999999, 999999

function Keep.gold(keep)
  local gold = keep and keep.gold
  -- A damaged value keeps nothing; 0/0 is not greater than 0 either.
  return type(gold) == "number" and gold > 0 and gold or 0
end

-- Units of an item that are kept; anything but a number of units means all of them.
function Keep.units(keep, itemID)
  local amount = keep and keep.items and keep.items[itemID]
  if amount == nil then return 0 end
  return type(amount) == "number" and amount > 0 and amount or math.huge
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
