-- Headless check that the goblin auction house gets a price table of its own
-- (AuctionPrices.lua, 1.52.0): lua tools/auction_house_check.lua .
-- Not shipped (tools/ is excluded).
UlRemedy = { name = "UlRemedyForever", enabled = { auction = true } }
function UlRemedy.MoneyText(c) return c .. "c" end
local scripts = {}
CreateFrame = function(_, name) local f = {}
  function f:RegisterEvent() end function f:UnregisterEvent() end
  function f:SetScript(k, fn) if name == "UlRemedyAuctionPricesFrame" then scripts[k] = fn end end
  function f.HookScript() end
  return f end
GameTooltip = { HookScript = function() end } ItemRefTooltip = GameTooltip
GetTime = function() return 1000 end time = os.time date = os.date
GetNormalizedRealmName = function() return "Realm" end
local npcFaction = "Alliance"
UnitFactionGroup = function(u) if u == "npc" then return npcFaction end return "Alliance" end
UnitExists = function() return true end
C_Timer = { After = function() end }
hooksecurefunc = function() end
local results = {}
C_AuctionHouse = {
  GetCommoditySearchResultInfo = function(id, i) return results[i] end,
  GetNumCommoditySearchResults = function() return #results end,
}
dofile(arg[1] .. "/AuctionPrices.lua")
local ev = scripts.OnEvent
ev({ UnregisterEvent = function() end }, "ADDON_LOADED", "UlRemedyForever")
ev({ UnregisterEvent = function() end }, "PLAYER_LOGIN")
local function visit(faction, price)
  npcFaction = faction
  ev(nil, "AUCTION_HOUSE_SHOW")
  results = { { unitPrice = price, quantity = 1, itemID = 42 } }
  ev(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 42)
  ev(nil, "AUCTION_HOUSE_CLOSED")
end
visit("Alliance", 100)
assert(UlRemedy.AuctionMarket().items[42].p == 100, "home price")
assert(UlRemedy.AuctionCut() == 0.05)
visit(nil, 900)
assert(UlRemedy.AuctionCut() == 0.15, "goblin cut")
assert(UlRemedy.AuctionMarket().items[42].p == 100, "home untouched by goblin visit")
assert(UlRemedyForeverAuctionDB.realms["Realm-Alliance/neutral"].items[42].p == 900, "goblin table")
visit("Alliance", 120)
assert(UlRemedy.AuctionMarket().items[42].p == 120 and UlRemedy.AuctionCut() == 0.05)
assert(UlRemedyForeverAuctionDB.realms["Realm-Alliance/neutral"].items[42].p == 900)
print("house check: all passed")
