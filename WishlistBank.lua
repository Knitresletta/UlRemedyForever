-- Wishlist at the bank: what to take out for your other characters.
--
-- A bank slot holding an item that is on another character's wishlist
-- gets a frame in that character's class color, and a panel to the right
-- of the bank adds it up: one heading per character, under it what lies
-- in this bank for them. An item that is on the list of the character you
-- are playing is left alone, it is where it belongs. An item two others
-- use is listed under both.
--
-- It only shows. Nothing is taken out of the bank for you.
--
-- The bank is read through the names verified for Wide Bank:
-- BankPanel.itemButtonPool, whose buttons carry bankTabID and
-- containerSlotID, and C_Bank.FetchPurchasedBankTabIDs for every slot,
-- also those on another page.

local Wishlist = UlRemedy.Wishlist
local panel
local pending = false
local MAX_LINES = 30

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.wishlist and UlRemedy.Inventory ~= nil
end

local function BankShown()
    return BankFrame and BankPanel and BankFrame:IsShown() and BankPanel.bankType == Enum.BankType.Character
end

local function ClassColor(rec)
    local c = rec.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[rec.class]
    if c then return c.r, c.g, c.b end
    return 1, 0.82, 0
end

------------------------------------------------------------------------
-- Slots
------------------------------------------------------------------------

local function Mark(button, rec)
    local m = button.ulWish
    if not rec then
        if m then m:Hide() end
        return
    end
    if not m then
        m = CreateFrame("Frame", nil, button)
        m:SetAllPoints()
        m:SetFrameLevel(button:GetFrameLevel() + 3)
        m.edges = {}
        for i, p in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 2 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 2 },
                             { "TOPLEFT", "BOTTOMLEFT", 2, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 2, nil } }) do
            local t = m:CreateTexture(nil, "OVERLAY")
            t:SetPoint(p[1])
            t:SetPoint(p[2])
            if p[3] then t:SetWidth(p[3]) else t:SetHeight(p[4]) end
            m.edges[i] = t
        end
        button.ulWish = m
    end
    local r, g, b = ClassColor(rec)
    for _, t in ipairs(m.edges) do t:SetColorTexture(r, g, b, 1) end
    m:Show()
end

local function MarkSlots()
    local pool = BankPanel and BankPanel.itemButtonPool
    if not (pool and pool.EnumerateActive) then return end
    local on = Enabled() and BankShown()
    for button in pool:EnumerateActive() do
        local rec
        if on and button.bankTabID and button.containerSlotID then
            local itemID = C_Container.GetContainerItemID(button.bankTabID, button.containerSlotID)
            if type(itemID) == "number" then
                local _, others = Wishlist.Users(itemID)
                rec = others[1]
            end
        end
        Mark(button, rec)
    end
end

------------------------------------------------------------------------
-- Panel
------------------------------------------------------------------------

-- { { rec, items = { { itemID, count } } } } for what lies in this bank.
local function Collect()
    local counts = {}
    local ok, ids = pcall(C_Bank.FetchPurchasedBankTabIDs, Enum.BankType.Character)
    if not ok or type(ids) ~= "table" then return {} end
    for _, bag in ipairs(ids) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and type(info.itemID) == "number" then
                counts[info.itemID] = (counts[info.itemID] or 0) + (type(info.stackCount) == "number" and info.stackCount or 1)
            end
        end
    end
    local byChar, order = {}, {}
    for itemID, count in pairs(counts) do
        local _, others = Wishlist.Users(itemID)
        for _, rec in ipairs(others) do
            local group = byChar[rec.key]
            if not group then
                group = { rec = rec, items = {} }
                byChar[rec.key] = group
                order[#order + 1] = group
            end
            group.items[#group.items + 1] = { itemID = itemID, count = count, name = UlRemedy.Inventory.ItemDisplay(itemID) }
        end
    end
    table.sort(order, function(a, b) return (a.rec.name or "") < (b.rec.name or "") end)
    for _, group in ipairs(order) do
        table.sort(group.items, function(a, b) return a.name < b.name end)
    end
    return order
end

local function ShowPanel()
    local groups = Enabled() and BankShown() and Collect() or {}
    if #groups == 0 then
        if panel then panel:Hide() end
        return
    end
    if not panel then
        panel = CreateFrame("Frame", "UlRemedyWishlistBankPanel", BankFrame, "BackdropTemplate")
        panel:SetWidth(230)
        panel:SetPoint("TOPLEFT", BankFrame, "TOPRIGHT", 4, -20)
        panel:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        panel:SetBackdropColor(0, 0, 0, 0.85)
        panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        panel.title:SetPoint("TOPLEFT", 10, -9)
        panel.title:SetText("Take out for")
        panel.text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        panel.text:SetPoint("TOPLEFT", 10, -28)
        panel.text:SetWidth(210)
        panel.text:SetJustifyH("LEFT")
        panel.text:SetSpacing(2)
    end
    local lines, more = {}, 0
    for _, group in ipairs(groups) do
        if #lines < MAX_LINES then lines[#lines + 1] = UlRemedy.Inventory.ColoredName(group.rec) end
        for _, item in ipairs(group.items) do
            if #lines < MAX_LINES then
                lines[#lines + 1] = string.format("   %dx %s", item.count, item.name)
            else
                more = more + 1
            end
        end
    end
    if more > 0 then lines[#lines + 1] = "|cff999999and " .. more .. " more|r" end
    panel.text:SetText(table.concat(lines, "\n"))
    panel:SetHeight(panel.text:GetStringHeight() + 40)
    panel:Show()
end

------------------------------------------------------------------------
-- Refresh
------------------------------------------------------------------------

local lastError
local function RefreshNow()
    pending = false
    if not (BankFrame and BankPanel) then return end
    local ok, err = pcall(function()
        MarkSlots()
        ShowPanel()
    end)
    if not ok and err ~= lastError then
        lastError = err
        print(UlRemedy.name .. ": wishlist at the bank: " .. tostring(err))
    end
end

-- On the next frame, after Blizzard and Wide Bank have placed the buttons.
local function Refresh()
    if pending then return end
    pending = true
    C_Timer.After(0, RefreshNow)
end

Wishlist.OnChange(Refresh)

local frame = CreateFrame("Frame", "UlRemedyWishlistBankFrame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("BANKFRAME_OPENED")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        if BankPanel and BankPanel.GenerateItemSlotsForSelectedTab then
            hooksecurefunc(BankPanel, "GenerateItemSlotsForSelectedTab", Refresh)
        end
    elseif event == "BANKFRAME_OPENED" or BankShown() then
        Refresh()
    end
end)
