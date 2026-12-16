-- Headless check of Craft Profit, run on the Mac with Homebrew Lua:
--
--     lua tools/craft_profit_check.lua .
--
-- Stubs the WoW API calls CraftProfit.lua touches and asserts the sum for
-- a few made-up recipes: vendor materials at vendor price, the rest at
-- auction price, the 5% cut, a missing price, a recipe that makes no
-- item, and a material only seen in limited supply at a vendor. The item
-- IDs and prices are invented. Not shipped (tools/ is excluded).

local ROOT = arg[1] or "."
UlRemedy = { name = "UlRemedyForever", enabled = { craftprofit = true, auction = true } }
function UlRemedy.MoneyText(c) return string.format("%dc", c or 0) end
local scripts = {}
CreateFrame = function()
    local f = {}
    function f:RegisterEvent() end
    function f:SetScript(k, fn) scripts[k] = fn end
    return f
end
GetTime = function() return 0 end
time = os.time
wipe = function(t) for k in pairs(t) do t[k] = nil end end
Enum = { CraftingReagentType = { Basic = 1, Optional = 0 } }

-- thread 100 is a vendor item, 200 and 300 are auction goods, 400 is
-- listed as a vendor item but the vendor has it in limited supply.
UlRemedy.VendorPrices = { [100] = 10, [400] = 800 }
UlRemedy.ReagentProfessions = { [100] = { 1 }, [200] = { 1 }, [400] = { 1 } }
local market = { items = {
    [100] = { p = 9999, at = 50 },   -- never used: a vendor sells it
    [200] = { p = 300, at = 100 },
    [400] = { p = 1500, at = 80 },
    [900] = { p = 2000, at = 200 },  -- the product
} }
function UlRemedy.AuctionMarket() return market end

local recipes = {
    [1] = { outputItemID = 900, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
        { reagents = { { itemID = 200 } }, quantityRequired = 2, reagentType = 1, required = true },
        { reagents = { { itemID = 100 } }, quantityRequired = 3, reagentType = 1, required = true },
        { reagents = { { itemID = 555 } }, quantityRequired = 1, reagentType = 0, required = false },
    } },
    [2] = { outputItemID = 900, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
        { reagents = { { itemID = 300 } }, quantityRequired = 1, reagentType = 1, required = true },
    } },
    [3] = { reagentSlotSchematics = {
        { reagents = { { itemID = 200 } }, quantityRequired = 1, reagentType = 1, required = true },
    } },
    [4] = { outputItemID = 900, quantityMin = 2, quantityMax = 4, reagentSlotSchematics = {
        { reagents = { { itemID = 400 } }, quantityRequired = 1, reagentType = 1, required = true },
    } },
    [5] = { outputItemID = 901, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
        { reagents = { { itemID = 100 } }, quantityRequired = 1, reagentType = 1, required = true },
    } },
}
C_TradeSkillUI = { GetRecipeSchematic = function(id) return recipes[id] end }

dofile(ROOT .. "/CraftProfit.lua")
scripts.OnEvent(nil, "ADDON_LOADED", "UlRemedyForever")

local failed = 0
local function eq(what, got, want)
    if got ~= want then
        failed = failed + 1
        print("FAIL " .. what .. ": got " .. tostring(got) .. ", want " .. tostring(want))
    end
end
local Calc = UlRemedy.CraftProfitCalculate

local r = Calc(1)
eq("1 cost: 2 x 300 auction + 3 x 10 vendor, optional left out", r.cost, 630)
eq("1 income: 2000 less 5%", r.income, 1900)
eq("1 profit", r.profit, 1270)
eq("1 lines", #r.lines, 2)
eq("1 thread is a vendor price", r.lines[2].source, "vendor")
eq("1 oldest auction price", r.oldest, 100)

r = Calc(2)
eq("2 cost unknown", r.cost, nil)
eq("2 profit unknown", r.profit, nil)
eq("2 income still known", r.income, 1900)

eq("3 makes no item", Calc(3), nil)

r = Calc(4)
eq("4 listed vendor price before any vendor visit", r.cost, 800)
eq("4 yield is the middle of the range", r.yield, 3)
eq("4 income", r.income, 5700)

r = Calc(5)
eq("5 no auction price for the product", r.income, nil)
eq("5 cost known", r.cost, 10)

-- A vendor with item 400 in limited supply, item 100 at a discount in
-- stacks of 5, and something that is not a material.
local shop = {
    { id = 400, price = 800, stackCount = 1, numAvailable = 2 },
    { id = 100, price = 45, stackCount = 5, numAvailable = -1 },
    { id = 777, price = 5, stackCount = 1, numAvailable = -1 },
}
GetMerchantNumItems = function() return #shop end
GetMerchantItemID = function(i) return shop[i].id end
C_MerchantFrame = { GetItemInfo = function(i) return shop[i] end }
scripts.OnEvent(nil, "MERCHANT_SHOW")

r = Calc(4)
eq("4 limited supply is priced at auction", r.cost, 1500)
eq("4 source", r.lines[1].source, "auction")
r = Calc(5)
eq("5 the vendor's own price per unit wins", r.cost, 9)
eq("non-materials are not kept", UlRemedyForeverVendorDB.materials[777], nil)

-- Seen unlimited at another vendor: a vendor item again.
shop = { { id = 400, price = 760, stackCount = 1, numAvailable = -1 } }
scripts.OnEvent(nil, "MERCHANT_SHOW")
eq("4 unlimited somewhere wins over limited", Calc(4).cost, 760)

local S = UlRemedy.CraftProfitShortMoney
eq("short 45c", S(45), "45c")
eq("short 12s", S(1234), "12s")
eq("short 1.2g", S(12345), "1.2g")
eq("short 1g", S(9990), "1g")
eq("short 134g", S(1340000), "134g")
eq("short negative", S(-250), "3s")

if failed > 0 then print(failed .. " failed") os.exit(1) end
print("craft profit check: all passed")
