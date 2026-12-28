std = "lua51"
max_line_length = false
ignore = { "21./_.*" }

globals = { "CoinwiseDB", "SlashCmdList", "SLASH_COINWISE1", "SLASH_COINWISE2", "Coinwise_OnAddonCompartmentClick", "StaticPopupDialogs" }

read_globals = {
  "AuctionHouseFrame", "C_AuctionHouse", "C_Container", "C_TooltipInfo", "ClearCursor", "ERR_VENDOR_NOT_INTERESTED",
  "GetBuybackItemInfo", "GetCursorInfo", "GetNumBuybackItems", "C_Item", "C_Map", "C_MerchantFrame", "C_Spell", "C_TradeSkillUI",
  "BuyMerchantItem", "BuybackItem", "ATTACHMENTS_MAX_RECEIVE",
  "CreateFrame",
  "date", "debugprofilestop", "Enum", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItem", "GetInboxNumItems",
  "GetInstanceInfo", "IsMouseButtonDown", "GetInventoryItemID", "GetNumGroupMembers", "GetRepairAllCost", "C_EncounterJournal", "EJ_GetEncounterInfoByIndex",
  "GetInstanceLockTimeRemaining", "GetInstanceLockTimeRemainingEncounter",
  "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT",
  "GetCurrentRegion", "GetLootSlotInfo", "GetLootSlotLink", "GetLootSourceInfo", "GetMerchantItemID",
  "GetMerchantNumItems", "GetMoney", "GetNumLootItems", "GetProfessionInfo", "GetProfessions", "GetRealmName",
  "GetSubZoneText", "GetTime", "hooksecurefunc", "IsInInstance", "issecretvalue", "time", "UiMapPoint",
  "UIParent", "UnitFactionGroup", "UnitGUID", "UnitIsDeadOrGhost", "UnitLevel", "UnitName", "C_Timer", "GameFontNormal", "GetMoneyString", "tinsert",
  "UISpecialFrames", "GameTooltip", "GetCursorPosition", "Minimap",
}

-- The test harness and the WoW mock define globals on purpose.
files["tests"] = { ignore = { "11./.*", "12./.*" } }
