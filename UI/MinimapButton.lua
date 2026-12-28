local _, ns = ...

-- How far outside the minimap's edge the middle of the button sits.
local OUTSET = 5
local button

local function place()
  local angle = math.rad(ns.App.db.settings.minimapAngle)
  local radius = Minimap:GetWidth() / 2 + OUTSET
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", radius * math.cos(angle), radius * math.sin(angle))
end

local function follow()
  local x, y = GetCursorPosition()
  local centerX, centerY = Minimap:GetCenter()
  local scale = Minimap:GetEffectiveScale()
  ns.App.db.settings.minimapAngle = math.deg(math.atan2(y / scale - centerY, x / scale - centerX))
  place()
end

local function layer(kind, texture, size, x, y)
  local region = button:CreateTexture(nil, kind)
  region:SetTexture(texture)
  region:SetSize(size, size)
  region:SetPoint("TOPLEFT", button, "TOPLEFT", x, -y)
  return region
end

local function build()
  button = CreateFrame("Button", "CoinwiseMinimapButton", Minimap)
  button:SetSize(31, 31)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForDrag("LeftButton")
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  layer("BACKGROUND", "Interface\\Minimap\\UI-Minimap-Background", 20, 7, 5)
  -- Cropped so the icon's square frame stays inside the round border.
  layer("ARTWORK", "Interface\\Icons\\INV_Misc_Coin_01", 17, 7, 6):SetTexCoord(0.05, 0.95, 0.05, 0.95)
  layer("OVERLAY", "Interface\\Minimap\\MiniMap-TrackingBorder", 53, 0, 0)
  button:SetScript("OnClick", ns.Panel.toggle)
  button:SetScript("OnDragStart", function() button:SetScript("OnUpdate", follow) end)
  button:SetScript("OnDragStop", function() button:SetScript("OnUpdate", nil) end)
  button:SetScript("OnEnter", function()
    GameTooltip:SetOwner(button, "ANCHOR_LEFT")
    GameTooltip:SetText("Coinwise")
    GameTooltip:AddLine("Click to open or close the panel.")
    GameTooltip:AddLine("Drag to move this button.")
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  place()
end

-- Named by AddonCompartmentFunc in the TOC.
function Coinwise_OnAddonCompartmentClick()
  ns.Panel.toggle()
end

ns.Events.on("PLAYER_LOGIN", build)
