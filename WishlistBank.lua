-- Wishlist at the bank: what to take out for your other characters.
--
-- A bank slot holding an item that is on another character's wishlist
-- gets a frame in that character's class color, and a panel to the right
-- of the bank adds it up: one heading per character, under it what lies
-- in this bank for them. An item that is on the list of the character you
-- are playing is left alone, also when others use it too: it is where it
-- belongs. An item two others use is listed under both; who gets how
-- much is settled at the mailbox.
--
-- A click on a character's heading takes that character's items out of
-- the bank into your bags, and "All" takes out everything listed. It
-- happens only on that click, stack by stack, and stops when the bags
-- are full or the bank closes. Each stack is moved the way a right-click
-- on it moves it (C_Container.UseContainerItem).
--
-- The bank is read through the names verified for Wide Bank:
-- BankPanel.itemButtonPool, whose buttons carry bankTabID and
-- containerSlotID, and C_Bank.FetchPurchasedBankTabIDs for every slot,
-- also those on another page.

local Wishlist = UlRemedy.Wishlist
local panel
local pending = false
local MAX_LINES = 30
local LINE_H = 15
local job   -- the take-out in progress: { stacks = {...}, moved, passes }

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
                local others = Wishlist.Receivers(itemID)
                rec = others[1]
            end
        end
        Mark(button, rec)
    end
end

------------------------------------------------------------------------
-- What lies in the bank
------------------------------------------------------------------------

-- { { rec, stacks = { { bag, slot, itemID } }, items = { { itemID, count } } } } for what lies in this bank.
local function Collect()
    local counts, stacks = {}, {}
    local ok, ids = pcall(C_Bank.FetchPurchasedBankTabIDs, Enum.BankType.Character)
    if not ok or type(ids) ~= "table" then return {} end
    for _, bag in ipairs(ids) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and type(info.itemID) == "number" then
                counts[info.itemID] = (counts[info.itemID] or 0) + (type(info.stackCount) == "number" and info.stackCount or 1)
                stacks[info.itemID] = stacks[info.itemID] or {}
                table.insert(stacks[info.itemID], { bag = bag, slot = slot, itemID = info.itemID })
            end
        end
    end
    local byChar, order = {}, {}
    for itemID, count in pairs(counts) do
        local others = Wishlist.Receivers(itemID)
        for _, rec in ipairs(others) do
            local group = byChar[rec.key]
            if not group then
                group = { rec = rec, items = {}, stacks = {} }
                byChar[rec.key] = group
                order[#order + 1] = group
            end
            group.items[#group.items + 1] = { itemID = itemID, count = count, name = UlRemedy.Inventory.ItemDisplay(itemID) }
            for _, stack in ipairs(stacks[itemID]) do group.stacks[#group.stacks + 1] = stack end
        end
    end
    table.sort(order, function(a, b) return (a.rec.name or "") < (b.rec.name or "") end)
    for _, group in ipairs(order) do
        table.sort(group.items, function(a, b) return a.name < b.name end)
    end
    return order
end

------------------------------------------------------------------------
-- Taking out
------------------------------------------------------------------------

local function Print(msg) print(UlRemedy.name .. ": " .. msg) end

local function FreeBagSlots()
    local free = 0
    local last = type(NUM_TOTAL_EQUIPPED_BAG_SLOTS) == "number" and NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4
    for bag = 0, last do
        local n = C_Container.GetContainerNumFreeSlots(bag)
        if type(n) == "number" then free = free + n end
    end
    return free
end

-- One pass: every stack still lying where it was and not locked is moved,
-- as many as there are free bag slots. Returns how many are still left,
-- and how many of those were asked for in this pass and are on their way.
local function Pass()
    local free, left, asked = FreeBagSlots(), 0, 0
    for _, stack in ipairs(job.stacks) do
        if not stack.done then
            local info = C_Container.GetContainerItemInfo(stack.bag, stack.slot)
            if not info or info.itemID ~= stack.itemID then
                stack.done = true          -- gone: moved by the last pass or by hand
            elseif info.isLocked or free <= 0 then
                left = left + 1
            else
                C_Container.UseContainerItem(stack.bag, stack.slot)
                stack.asked = true
                free = free - 1
                left = left + 1            -- confirmed gone on the next pass
                asked = asked + 1
            end
        end
    end
    return left, asked
end

local function Step()
    if not job then return end
    if not BankShown() then job = nil return end
    job.passes = job.passes + 1
    local ok, left, asked = pcall(Pass)
    if not ok then
        Print("wishlist at the bank: " .. tostring(left))
        job = nil
        return
    end
    if left == 0 then job = nil return end
    if FreeBagSlots() <= 0 and left > asked then
        Print(string.format("wishlist: your bags are full, %d stacks are still in the bank.", left - asked))
        job = nil
        return
    end
    if job.passes >= 40 then
        Print(string.format("wishlist: %d stacks would not move. Try again, or take them out by hand.", left))
        job = nil
        return
    end
    C_Timer.After(0.3, Step)
end

local function TakeOut(stackLists)
    if job or not BankShown() then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local stacks, seen = {}, {}
    for _, list in ipairs(stackLists) do
        for _, stack in ipairs(list) do
            local id = stack.bag .. ":" .. stack.slot
            if not seen[id] then
                seen[id] = true
                stacks[#stacks + 1] = { bag = stack.bag, slot = stack.slot, itemID = stack.itemID }
            end
        end
    end
    if #stacks == 0 then return end
    if FreeBagSlots() <= 0 then
        Print("wishlist: your bags are full.")
        return
    end
    job = { stacks = stacks, passes = 0 }
    Step()
end

------------------------------------------------------------------------
-- Panel
------------------------------------------------------------------------

local shownGroups = {}

local function CreatePanel()
    panel = CreateFrame("Frame", "UlRemedyWishlistBankPanel", BankFrame, "BackdropTemplate")
    panel:SetWidth(230)
    -- Clear of the bank's page tabs, which hang on its right edge.
    panel:SetPoint("TOPLEFT", BankFrame, "TOPRIGHT", 64, -20)
    panel:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    panel:SetBackdropColor(0, 0, 0, 0.85)
    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.title:SetPoint("TOPLEFT", 10, -9)
    panel.title:SetText("Take out for")
    panel.all = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    panel.all:SetSize(44, 18)
    panel.all:SetPoint("TOPRIGHT", -8, -6)
    panel.all:SetText("All")
    panel.all:SetScript("OnClick", function()
        local lists = {}
        for _, group in ipairs(shownGroups) do lists[#lists + 1] = group.stacks end
        TakeOut(lists)
    end)
    panel.all:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Take everything listed out of the bank into your bags.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    panel.all:SetScript("OnLeave", function() GameTooltip:Hide() end)
    panel.rows = {}
    for i = 1, MAX_LINES + 1 do
        local row = CreateFrame("Button", nil, panel)
        row:SetHeight(LINE_H)
        row:SetPoint("TOPLEFT", 8, -28 - (i - 1) * LINE_H)
        row:SetPoint("RIGHT", -8, 0)
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT", 2, 0)
        row.text:SetPoint("RIGHT", -2, 0)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)
        row.hl = row:CreateTexture(nil, "HIGHLIGHT")
        row.hl:SetAllPoints()
        row.hl:SetColorTexture(1, 1, 1, 0.12)
        row:SetScript("OnClick", function(self)
            if self.group then TakeOut({ self.group.stacks }) end
        end)
        row:SetScript("OnEnter", function(self)
            if not self.group then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Click to take these out of the bank into your bags.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        panel.rows[i] = row
    end
end

local function ShowPanel()
    local groups = Enabled() and BankShown() and Collect() or {}
    shownGroups = groups
    if #groups == 0 then
        if panel then panel:Hide() end
        return
    end
    if not panel then CreatePanel() end
    local lines, more = {}, 0
    for _, group in ipairs(groups) do
        if #lines < MAX_LINES then lines[#lines + 1] = { text = UlRemedy.Inventory.ColoredName(group.rec), group = group } end
        for _, item in ipairs(group.items) do
            if #lines < MAX_LINES then
                lines[#lines + 1] = { text = string.format("   %dx %s", item.count, item.name) }
            else
                more = more + 1
            end
        end
    end
    if more > 0 then lines[#lines + 1] = { text = "|cff999999and " .. more .. " more|r" } end
    for i, row in ipairs(panel.rows) do
        local line = lines[i]
        if line then
            row.text:SetText(line.text)
            row.group = line.group
            row:EnableMouse(line.group ~= nil)
            row:Show()
        else
            row.group = nil
            row:Hide()
        end
    end
    panel:SetHeight(#lines * LINE_H + 38)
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

-- For the headless test.
Wishlist.BankTakeOut = TakeOut
Wishlist.BankCollect = Collect
