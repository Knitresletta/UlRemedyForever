-- Craft Profit: what a craft earns or loses, on each row of the recipe
-- list in the profession window.
--
--   profit = auction price of what the recipe makes, times how many it
--            makes, less the auction house's 5% cut, minus the materials.
--
-- The materials are bought at the auction house, except the ones a vendor
-- sells (thread, vials, flux), which cost what the vendor charges. A row
-- shows the sum in green or red, or a grey "?" when a price is missing.
-- Recipes that make no item (enchants) get nothing. The row's tooltip
-- lists each material with its price and where the price is from, and how
-- old the oldest auction price in the sum is.
--
-- Prices, in the order they are trusted:
--   * What a vendor charged you for the item (seen at a merchant window,
--     unlimited supply). The client has the last word, reputation discount
--     and all.
--   * VendorPriceData.lua, generated from ForeverChanges by
--     tools/build_vendor_prices.py: what vendors charge for it, for items
--     that at least 15 vendors sell. The pages
--     do not say whether the supply is limited, so an item you have only
--     ever seen in limited supply at a vendor is priced at auction instead.
--   * Auction Prices (UlRemedy.AuctionMarket): the lowest buyout last seen.
--     One mispriced auction moves the sum; the tooltip shows the age.
--
-- Reads: C_TradeSkillUI.GetRecipeSchematic, the auction price table, the
-- merchant window. Writes: UlRemedyForeverVendorDB.materials (what vendors
-- were seen selling). Nothing is bought, sold or crafted.
--
-- The rows belong to Blizzard's list (ProfessionsFrame.CraftingPage
-- .RecipeList.ScrollBox; read in Blizzard_ProfessionsRecipeList.lua of the
-- Forever client, 16.12.2026). The module only adds a font string to a
-- row and narrows the row's label so the two do not overlap; it runs
-- after the list has drawn itself (a post-hook on the scroll box's
-- Update).

local AH_CUT = 0.05
local CACHE_SECONDS = 5

local DB                     -- UlRemedyForeverVendorDB.materials: itemID -> { p, limited, at }
local cache = {}             -- recipeID -> { at, result }
local hooked = false
local lastError
local stats = { rows = 0, drawn = 0, shape = nil }

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.craftprofit and UlRemedy.enabled.auction
end

local function Report(err)
    err = tostring(err)
    if err == lastError then return end
    lastError = err
    print(UlRemedy.name .. ": craft profit error: " .. err)
end

local function PlainNumber(v)
    if type(v) ~= "number" then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function InitDB()
    if not UlRemedyForeverVendorDB then UlRemedyForeverVendorDB = {} end
    UlRemedyForeverVendorDB.materials = UlRemedyForeverVendorDB.materials or {}
    DB = UlRemedyForeverVendorDB.materials
end

------------------------------------------------------------------------
-- Prices
------------------------------------------------------------------------

local function AuctionPrice(itemID)
    local market = UlRemedy.AuctionMarket and UlRemedy.AuctionMarket()
    local rec = market and market.items and market.items[itemID]
    if rec and PlainNumber(rec.p) then return rec.p, rec.at end
end

-- What one of the item costs and where that is from: "vendor" or
-- "auction". nil when nothing is known.
local function MaterialPrice(itemID)
    local seen = DB and DB[itemID]
    if seen and not seen.limited and seen.p then
        return seen.p, "vendor"
    end
    local listed = UlRemedy.VendorPrices and UlRemedy.VendorPrices[itemID]
    if listed and not (seen and seen.limited) then
        return listed, "vendor"
    end
    local price, at = AuctionPrice(itemID)
    if price then return price, "auction", at end
end

------------------------------------------------------------------------
-- The sum for one recipe
------------------------------------------------------------------------

-- The required materials: { { itemID, count }, ... }. A slot that takes
-- one of several items is listed with all of them; the cheapest known one
-- is what gets priced.
local function Materials(schematic)
    local slots = {}
    local basic = Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        local required = (slot.required ~= false)
            and (basic == nil or slot.reagentType == nil or slot.reagentType == basic)
        if required and slot.reagents then
            local options = {}
            for _, reagent in ipairs(slot.reagents) do
                if type(reagent.itemID) == "number" then options[#options + 1] = reagent.itemID end
            end
            if #options > 0 then
                slots[#slots + 1] = { options = options, count = PlainNumber(slot.quantityRequired) or 1 }
            end
        end
    end
    return slots
end

-- result: nil when the recipe makes no item. Otherwise a table:
--   output, yield        the item made and how many (the middle of the range)
--   price, priceAt       auction price of one, nil when unknown
--   lines                { itemID, count, each, source, at } per material; each is nil when unknown
--   cost                 the materials together, nil when one is unknown
--   income               after the cut, nil without a price
--   profit               income - cost, nil when either is missing
--   oldest               the oldest auction price used, as time()
local function Calculate(recipeID)
    local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
    if type(schematic) ~= "table" then return nil end
    local output = PlainNumber(schematic.outputItemID)
    if not output or output <= 0 then return nil end

    local low = PlainNumber(schematic.quantityMin) or 1
    local high = PlainNumber(schematic.quantityMax) or low
    local result = { output = output, yield = (low + high) / 2, lines = {} }
    if result.yield <= 0 then result.yield = 1 end

    local oldest
    local function Age(at)
        if at and (not oldest or at < oldest) then oldest = at end
    end

    local cost, complete = 0, true
    for _, slot in ipairs(Materials(schematic)) do
        local best
        for _, itemID in ipairs(slot.options) do
            local each, source, at = MaterialPrice(itemID)
            if each and (not best or each < best.each) then
                best = { itemID = itemID, count = slot.count, each = each, source = source, at = at }
            end
        end
        if best then
            cost = cost + best.each * best.count
            Age(best.at)
        else
            complete = false
            best = { itemID = slot.options[1], count = slot.count }
        end
        result.lines[#result.lines + 1] = best
    end
    if complete then result.cost = cost end

    local price, at = AuctionPrice(output)
    if price then
        result.price, result.priceAt = price, at
        local total = price * result.yield
        result.income = math.floor(total - total * AH_CUT)
        Age(at)
    end
    if result.cost and result.income then
        result.profit = result.income - result.cost
    end
    result.oldest = oldest
    return result
end

local function Cached(recipeID)
    local now = GetTime()
    local hit = cache[recipeID]
    if hit and now - hit.at < CACHE_SECONDS then return hit.result end
    local ok, result = pcall(Calculate, recipeID)
    if not ok then Report(result) result = nil end
    cache[recipeID] = { at = now, result = result }
    return result
end

------------------------------------------------------------------------
-- Text
------------------------------------------------------------------------

-- Short enough for a list row: 45c, 12s, 1.2g, 134g.
local function ShortMoney(copper)
    copper = math.abs(copper)
    if copper >= 100000 then return string.format("%dg", math.floor(copper / 10000 + 0.5)) end
    if copper >= 9950 then
        local text = string.format("%.1fg", copper / 10000)
        return (text:gsub("%.0g$", "g"))
    end
    if copper >= 100 then return string.format("%ds", math.floor(copper / 100 + 0.5)) end
    return string.format("%dc", math.floor(copper + 0.5))
end

local function RowText(result)
    if not result then return nil end
    if not result.profit then return "|cff808080?|r" end
    if result.profit >= 0 then return "|cff40d040+" .. ShortMoney(result.profit) .. "|r" end
    return "|cffff5040-" .. ShortMoney(result.profit) .. "|r"
end

local function ItemName(itemID)
    local name
    if C_Item and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(itemID) end
    if not name then
        local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        if getItemInfo then name = getItemInfo(itemID) end
    end
    if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) then
        return "item " .. tostring(itemID)
    end
    return name
end

local function AgeText(at)
    local s = time() - at
    if s < 3600 then return math.max(1, math.floor(s / 60)) .. " min" end
    if s < 86400 then return math.floor(s / 3600) .. " h" end
    return math.floor(s / 86400) .. " d"
end

local function Count(n)
    if n == math.floor(n) then return tostring(n) end
    return string.format("%.1f", n)
end

local function AddTooltipLines(tooltip, result)
    tooltip:AddLine(" ")
    tooltip:AddLine("Craft Profit", 1, 0.82, 0)
    for _, line in ipairs(result.lines) do
        local left = Count(line.count) .. " x " .. ItemName(line.itemID)
        if line.each then
            tooltip:AddDoubleLine(left, UlRemedy.MoneyText(math.floor(line.each * line.count + 0.5)) .. " (" .. line.source .. ")",
                1, 1, 1, 1, 1, 1)
        else
            tooltip:AddDoubleLine(left, "no price", 1, 1, 1, 0.5, 0.5, 0.5)
        end
    end
    if result.cost then
        tooltip:AddDoubleLine("Materials", UlRemedy.MoneyText(math.floor(result.cost + 0.5)), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    local made = Count(result.yield) .. " x " .. ItemName(result.output)
    if result.income then
        tooltip:AddDoubleLine(made .. ", after the 5% cut", UlRemedy.MoneyText(result.income), 0.8, 0.8, 0.8, 1, 1, 1)
    else
        tooltip:AddDoubleLine(made, "no auction price", 0.8, 0.8, 0.8, 0.5, 0.5, 0.5)
    end
    if result.profit then
        local amount = UlRemedy.MoneyText(math.floor(math.abs(result.profit) + 0.5))
        if result.profit >= 0 then
            tooltip:AddDoubleLine("Profit", amount, 0.25, 0.82, 0.25, 0.25, 0.82, 0.25)
        else
            tooltip:AddDoubleLine("Loss", amount, 1, 0.31, 0.25, 1, 0.31, 0.25)
        end
    end
    if result.oldest then
        tooltip:AddLine("Oldest auction price: " .. AgeText(result.oldest) .. " old", 0.5, 0.5, 0.5)
    end
end

------------------------------------------------------------------------
-- The rows
------------------------------------------------------------------------

local function RecipeList()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    return page and page.RecipeList
end

-- The recipe a row shows: the row's element data is a tree node whose
-- data holds recipeInfo; category rows and dividers have none.
local function RowRecipe(row)
    local node = row.GetElementData and row:GetElementData()
    if type(node) ~= "table" then return nil end
    local data = node.GetData and node:GetData() or node.data
    local info = type(data) == "table" and data.recipeInfo
    if type(info) ~= "table" or type(info.recipeID) ~= "number" then return nil end
    return info.recipeID, info.name
end

-- Blizzard's row shows a tooltip only when the recipe's name is cut off,
-- and then owned by the label. Ours is added to that one, or opened on
-- the row when there is none.
local function OnRowEnter(row)
    if not Enabled() then return end
    local ok, err = pcall(function()
        local recipeID, name = RowRecipe(row)
        if not recipeID then return end
        local result = Cached(recipeID)
        if not result then return end
        if not (row.Label and GameTooltip:IsOwned(row.Label)) then
            GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
            GameTooltip:AddLine(type(name) == "string" and name or "Recipe", 1, 1, 1)
            row.ulRemedyCraftTooltip = true
        end
        AddTooltipLines(GameTooltip, result)
        GameTooltip:Show()
    end)
    if not ok then Report(err) end
end

-- The list resets a row's OnEnter script every time it reuses the row,
-- which would drop a script hook, and announces the mouse entering a row
-- itself ("Professions.RecipeListOnEnter", with the row). That is what
-- we listen to. The registry passes the owner first when one is given, so
-- the row is picked out of the arguments rather than counted to.
local function OnListEnter(...)
    for i = 1, select("#", ...) do
        local arg = select(i, ...)
        if type(arg) == "table" and arg.GetElementData and arg.ulRemedyCraftProfit then
            OnRowEnter(arg)
            return
        end
    end
end

local function OnRowLeave(row)
    if row.ulRemedyCraftTooltip then
        row.ulRemedyCraftTooltip = nil
        if GameTooltip:IsOwned(row) then GameTooltip:Hide() end
    end
end

-- Keep the recipe's name clear of the sum: the list sets the label's width
-- every time it draws a row, so this is redone after each draw.
local function FitLabel(row, text)
    local label = row.Label
    if not (label and label.GetLeft and label.SetWidth) then return end
    local left, edge = PlainNumber(label:GetLeft()), PlainNumber(text:GetLeft())
    local width = PlainNumber(label:GetWidth())
    if not (left and edge and width) then return end
    local room = edge - 4 - left
    local count = row.Count
    if count and count.IsShown and count:IsShown() then
        room = room - (PlainNumber(count:GetWidth()) or 0)
    end
    if room > 20 and width > room then label:SetWidth(room) end
end

local function DrawRow(row)
    stats.rows = stats.rows + 1
    local recipeID = RowRecipe(row)
    local text = row.ulRemedyCraftProfit
    local shown = recipeID and Enabled() and RowText(Cached(recipeID))
    if not shown then
        if text then text:Hide() end
        return
    end
    if not text then
        text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetJustifyH("RIGHT")
        row.ulRemedyCraftProfit = text
        row:HookScript("OnLeave", OnRowLeave)
    end
    -- A recipe that cannot be made has a lock at the row's right edge.
    text:ClearAllPoints()
    local lock = row.LockedIcon
    if lock and lock.IsShown and lock:IsShown() then
        text:SetPoint("RIGHT", lock, "LEFT", -2, 0)
    else
        text:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    end
    text:SetText(shown)
    text:Show()
    FitLabel(row, text)
    stats.drawn = stats.drawn + 1
end

local function DrawRows()
    local list = RecipeList()
    local box = list and list.ScrollBox
    if not (box and box.ForEachFrame) then return end
    stats.rows, stats.drawn = 0, 0
    box:ForEachFrame(function(row)
        local ok, err = pcall(DrawRow, row)
        if not ok then Report(err) end
    end)
end

local function Hook()
    if hooked then return end
    local list = RecipeList()
    local box = list and list.ScrollBox
    if not box then
        stats.shape = "no ProfessionsFrame.CraftingPage.RecipeList.ScrollBox"
        return
    end
    if not (box.Update and box.ForEachFrame) then
        stats.shape = "the scroll box has no Update or ForEachFrame"
        return
    end
    hooked = true
    stats.shape = "hooked"
    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("Professions.RecipeListOnEnter", OnListEnter, "UlRemedyCraftProfit")
    else
        stats.shape = "hooked, no EventRegistry for the tooltip"
    end
    hooksecurefunc(box, "Update", function()
        local ok, err = pcall(DrawRows)
        if not ok then Report(err) end
    end)
    DrawRows()
end

------------------------------------------------------------------------
-- What vendors sell, learned at the merchant window
------------------------------------------------------------------------

-- Only items that are a material in some recipe are kept. An item seen in
-- unlimited supply anywhere stays a vendor item, whatever other vendors
-- stock; "limited" is only what has never been seen unlimited.
local function IsMaterial(itemID)
    return (UlRemedy.ReagentProfessions and UlRemedy.ReagentProfessions[itemID])
        or (UlRemedy.VendorPrices and UlRemedy.VendorPrices[itemID])
        or (UlRemedyForeverReagentDB and UlRemedyForeverReagentDB.items
            and UlRemedyForeverReagentDB.items[itemID])
end

local function MerchantItem(index)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local info = C_MerchantFrame.GetItemInfo(index)
        if not info then return nil end
        return info.price, info.stackCount, info.numAvailable, info.hasExtendedCost
    end
    if GetMerchantItemInfo then
        local _, _, price, stackCount, numAvailable, _, _, hasExtendedCost = GetMerchantItemInfo(index)
        return price, stackCount, numAvailable, hasExtendedCost
    end
end

local function ReadMerchant()
    if not DB or not GetMerchantNumItems or not GetMerchantItemID then return end
    local changed = false
    for index = 1, GetMerchantNumItems() do
        local itemID = PlainNumber(GetMerchantItemID(index))
        local price, stack, available, extended = MerchantItem(index)
        price, stack, available = PlainNumber(price), PlainNumber(stack) or 1, PlainNumber(available)
        if itemID and price and price > 0 and not extended and IsMaterial(itemID) then
            if stack < 1 then stack = 1 end
            local limited = available ~= nil and available >= 0
            local cur = DB[itemID]
            if not limited then
                DB[itemID] = { p = price / stack, at = time() }
                changed = true
            elseif not cur then
                DB[itemID] = { limited = true, at = time() }
                changed = true
            end
        end
    end
    if changed then wipe(cache) end
end

------------------------------------------------------------------------
-- Commands and events
------------------------------------------------------------------------

function UlRemedy.RefreshCraftProfit()
    wipe(cache)
    if ProfessionsFrame then
        Hook()
        if hooked then
            local ok, err = pcall(DrawRows)
            if not ok then Report(err) end
        end
    end
end

function UlRemedy.CraftProfitDebug()
    local listed, seen, limited = 0, 0, 0
    for _ in pairs(UlRemedy.VendorPrices or {}) do listed = listed + 1 end
    for _, rec in pairs(DB or {}) do
        if rec.limited then limited = limited + 1 else seen = seen + 1 end
    end
    print(UlRemedy.name .. ": craft profit: " .. (Enabled() and "on" or "off (needs Craft Profit and Auction Prices)") .. ".")
    print("  vendor materials: " .. listed .. " listed (" .. tostring(UlRemedy.VendorPriceSource or "no table") .. "), "
        .. seen .. " seen at a vendor, " .. limited .. " seen only in limited supply")
    print("  recipe list: " .. tostring(stats.shape or "profession window not opened yet")
        .. ", last draw " .. stats.drawn .. " of " .. stats.rows .. " rows")
    local list = RecipeList()
    local box = list and list.ScrollBox
    if box and box.ForEachFrame then
        local n = 0
        box:ForEachFrame(function(row)
            n = n + 1
            if n > 3 then return end
            local recipeID, name = RowRecipe(row)
            local result = recipeID and Cached(recipeID)
            print("  row " .. n .. ": label " .. tostring(row.Label ~= nil) .. ", recipe " .. tostring(recipeID)
                .. " " .. tostring(name) .. ", output " .. tostring(result and result.output)
                .. ", cost " .. tostring(result and result.cost) .. ", income " .. tostring(result and result.income))
        end)
    end
    if lastError then print("  last error: " .. lastError) end
end

local frame = CreateFrame("Frame", "UlRemedyCraftProfitFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("TRADE_SKILL_SHOW")
frame:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
frame:RegisterEvent("MERCHANT_SHOW")
frame:RegisterEvent("MERCHANT_UPDATE")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == UlRemedy.name then InitDB() end
        if ProfessionsFrame then Hook() end
    elseif event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
        local ok, err = pcall(ReadMerchant)
        if not ok then Report(err) end
    else
        wipe(cache)
        if ProfessionsFrame then Hook() end
    end
end)

-- For the headless test.
UlRemedy.CraftProfitCalculate = Calculate
UlRemedy.CraftProfitShortMoney = ShortMoney
UlRemedy.CraftProfitReadMerchant = ReadMerchant
