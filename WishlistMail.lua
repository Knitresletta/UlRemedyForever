-- Wishlist at the mailbox: send what you carry to the character who uses it.
--
-- A panel beside the mail window has one row per other character with
-- something on its wishlist lying in your bags. A click on a row opens
-- the Send Mail tab, writes the character's name as the recipient and
-- attaches the stacks, as many as one mail holds. You press Send yourself.
-- With more stacks than one mail takes, send and click the row again.
--
-- An item several others use is shared out between them, whole stacks at
-- a time: each stack goes to the one who has been mailed least of that
-- item so far, so a single stack alternates and over time they end up
-- level. Each row shows and attaches only that character's share. The
-- ledger (Wishlist.RecordSent) is written when a mail has actually been
-- sent, from what was attached to it. An item the character you are
-- playing uses itself is left out. So are soulbound items. Nothing is
-- sent for you.
--
-- The recipient is written "Name Surname". The surname is read by the
-- Inventory Tracker when a character logs in; until a character has been
-- logged in once, its row says so and fills in nothing.
--
-- Names verified by probe on Forever 12.12.2026: MailFrame, SendMailFrame,
-- SendMailNameEditBox, MailFrameTab_OnClick, ClickSendMailItemButton,
-- HasSendMailItem, ATTACHMENTS_MAX_SEND (12) and
-- C_Container.PickupContainerItem.

local Wishlist = UlRemedy.Wishlist
local panel
local pending = false
local MAX_ROWS = 10
local ROW_HEIGHT = 20
local groups = {}

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.wishlist and UlRemedy.Inventory ~= nil
end

local function Print(msg) print(UlRemedy.name .. ": " .. msg) end

local function MailShown()
    return MailFrame and MailFrame:IsShown()
end

-- The name the mailbox wants: "Name Surname" (verified by probe). nil
-- when the surname or the ruleset has not been read yet, which takes one
-- login on that character.
local function Recipient(rec)
    if type(rec.surname) ~= "string" then return nil end
    -- Not known to be in your ruleset: no mail is filled in on a guess.
    if UlRemedy.Inventory.Standing(rec) ~= "same" then return nil end
    if rec.surname == "" then return rec.name end
    return (rec.name or "") .. " " .. rec.surname
end

local function LastBag()
    return type(NUM_TOTAL_EQUIPPED_BAG_SLOTS) == "number" and NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4
end

local function MaxAttachments()
    return type(ATTACHMENTS_MAX_SEND) == "number" and ATTACHMENTS_MAX_SEND or 12
end

------------------------------------------------------------------------
-- What lies in the bags, per character who uses it
------------------------------------------------------------------------

local writing   -- what the mail being written will add to the ledger: { key, items = { [itemID] = count } }

-- { { rec, stacks = { { bag, slot, itemID, count } }, items = { { itemID, count, name } } } }
local function Collect()
    -- Every stack in the bags of an item that should go somewhere.
    local byItem, receivers = {}, {}
    for bag = 0, LastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and type(info.itemID) == "number" and not info.isBound then
                local recs = receivers[info.itemID]
                if recs == nil then
                    recs = Wishlist.Receivers(info.itemID)
                    receivers[info.itemID] = recs
                end
                if #recs > 0 then
                    byItem[info.itemID] = byItem[info.itemID] or {}
                    table.insert(byItem[info.itemID], { bag = bag, slot = slot, itemID = info.itemID,
                        count = type(info.stackCount) == "number" and info.stackCount or 1 })
                end
            end
        end
    end
    local byChar, order = {}, {}
    local function Give(rec, stack)
        local group = byChar[rec.key]
        if not group then
            group = { rec = rec, stacks = {}, counts = {}, items = {} }
            byChar[rec.key] = group
            order[#order + 1] = group
        end
        group.stacks[#group.stacks + 1] = stack
        group.counts[stack.itemID] = (group.counts[stack.itemID] or 0) + stack.count
    end
    for itemID, stacks in pairs(byItem) do
        local recs = receivers[itemID]
        if #recs == 1 then
            for _, stack in ipairs(stacks) do Give(recs[1], stack) end
        else
            -- Largest stack first, each to the one with least so far. What
            -- is attached to the mail being written counts as received.
            local totals = Wishlist.SentTotals(itemID, recs)
            if writing and writing.items[itemID] and totals[writing.key] then
                totals[writing.key] = totals[writing.key] + writing.items[itemID]
            end
            table.sort(stacks, function(a, b)
                if a.count ~= b.count then return a.count > b.count end
                if a.bag ~= b.bag then return a.bag < b.bag end
                return a.slot < b.slot
            end)
            for _, stack in ipairs(stacks) do
                local best
                for _, rec in ipairs(recs) do
                    if not best or totals[rec.key] < totals[best.key]
                        or (totals[rec.key] == totals[best.key] and (rec.name or "") < (best.name or "")) then
                        best = rec
                    end
                end
                totals[best.key] = totals[best.key] + stack.count
                Give(best, stack)
            end
        end
    end
    table.sort(order, function(a, b) return (a.rec.name or "") < (b.rec.name or "") end)
    for _, group in ipairs(order) do
        for itemID, count in pairs(group.counts) do
            group.items[#group.items + 1] = { itemID = itemID, count = count, name = UlRemedy.Inventory.ItemDisplay(itemID) }
        end
        table.sort(group.items, function(a, b) return a.name < b.name end)
        table.sort(group.stacks, function(a, b)
            if a.bag ~= b.bag then return a.bag < b.bag end
            return a.slot < b.slot
        end)
    end
    return order
end

------------------------------------------------------------------------
-- Filling in the mail
------------------------------------------------------------------------

local function FreeAttachmentSlots()
    local free = 0
    for i = 1, MaxAttachments() do
        if not HasSendMailItem(i) then free = free + 1 end
    end
    return free
end

local function Fill(group)
    if not (MailShown() and SendMailFrame and SendMailNameEditBox) then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if not SendMailFrame:IsShown() and MailFrameTab_OnClick then
        MailFrameTab_OnClick(nil, 2)
    end
    if not SendMailFrame:IsShown() then
        Print("wishlist: could not open the Send Mail tab.")
        return
    end
    local to = Recipient(group.rec)
    if not to then
        Print(string.format("wishlist: the full name and ruleset of %s are not known yet. Log in on that character once.", group.rec.name or "?"))
        return
    end
    ClearCursor()
    local free, attached, left = FreeAttachmentSlots(), 0, 0
    -- A mail already holding things for someone else is not readdressed.
    local current = SendMailNameEditBox:GetText() or ""
    if free < MaxAttachments() and current ~= "" and current:lower() ~= to:lower() then
        Print(string.format("wishlist: this mail is addressed to %s and has attachments. Send or clear it first.", current))
        return
    end
    SendMailNameEditBox:SetText(to)
    for _, stack in ipairs(group.stacks) do
        local info = C_Container.GetContainerItemInfo(stack.bag, stack.slot)
        if info and info.itemID == stack.itemID and not info.isLocked then
            if attached < free then
                C_Container.PickupContainerItem(stack.bag, stack.slot)
                ClickSendMailItemButton()
                if CursorHasItem and CursorHasItem() then
                    ClearCursor()
                    left = left + 1
                else
                    attached = attached + 1
                    if not writing or writing.key ~= group.rec.key then
                        writing = { key = group.rec.key, items = {} }
                    end
                    writing.items[stack.itemID] = (writing.items[stack.itemID] or 0) + stack.count
                end
            else
                left = left + 1
            end
        end
    end
    if SendMailSubjectEditBox and SendMailSubjectEditBox:GetText() == "" and group.items[1] then
        SendMailSubjectEditBox:SetText(group.items[1].name:gsub("|T.-|t%s*", ""))
    end
    if left > 0 then
        Print(string.format("wishlist: %d stacks attached for %s, %d did not fit. Send, then click the row again.",
            attached, to, left))
    end
end

------------------------------------------------------------------------
-- Panel
------------------------------------------------------------------------

local function RowTooltip(row)
    local group = row.group
    if not group then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(UlRemedy.Inventory.ColoredName(group.rec))
    for _, item in ipairs(group.items) do
        GameTooltip:AddLine(string.format("%dx %s", item.count, item.name), 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    if Recipient(group.rec) then
        GameTooltip:AddLine("Click to address a mail to " .. Recipient(group.rec) .. " and attach these.", 0.6, 0.6, 0.6, true)
    else
        GameTooltip:AddLine("Full name or ruleset not known yet. Log in on this character once, then it can be mailed from here.", 1, 0.3, 0.3, true)
    end
    if #group.stacks > MaxAttachments() then
        GameTooltip:AddLine(string.format("%d stacks, one mail holds %d.", #group.stacks, MaxAttachments()), 0.6, 0.6, 0.6)
    end
    GameTooltip:Show()
end

local function CreatePanel()
    panel = CreateFrame("Frame", "UlRemedyWishlistMailPanel", MailFrame, "BackdropTemplate")
    panel:SetWidth(210)
    panel:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, -20)
    panel:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    panel:SetBackdropColor(0, 0, 0, 0.85)
    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.title:SetPoint("TOPLEFT", 10, -9)
    panel.title:SetText("Send to")
    panel.rows = {}
    for i = 1, MAX_ROWS do
        local row = CreateFrame("Button", nil, panel)
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", 6, -26 - (i - 1) * ROW_HEIGHT)
        row:SetPoint("RIGHT", -6, 0)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.name:SetPoint("LEFT", 4, 0)
        row.count = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.count:SetPoint("RIGHT", -4, 0)
        row:SetScript("OnClick", function(self)
            if not self.group then return end
            local ok, err = pcall(Fill, self.group)
            if not ok then Print("wishlist at the mailbox: " .. tostring(err)) end
        end)
        row:SetScript("OnEnter", RowTooltip)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        panel.rows[i] = row
    end
    panel.more = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
end

local function ShowPanel()
    groups = Enabled() and MailShown() and Collect() or {}
    if #groups == 0 then
        if panel then panel:Hide() end
        return
    end
    if not panel then CreatePanel() end
    local shown = math.min(#groups, MAX_ROWS)
    for i, row in ipairs(panel.rows) do
        local group = groups[i]
        row.group = group
        if group then
            row.name:SetText(UlRemedy.Inventory.ColoredName(group.rec))
            row.count:SetText(not Recipient(group.rec) and "log in once"
                or (#group.items == 1 and "1 item" or (#group.items .. " items")))
            row:Show()
        else
            row:Hide()
        end
    end
    local height = 34 + shown * ROW_HEIGHT
    if #groups > MAX_ROWS then
        panel.more:ClearAllPoints()
        panel.more:SetPoint("TOPLEFT", 10, -28 - shown * ROW_HEIGHT)
        panel.more:SetText("and " .. (#groups - MAX_ROWS) .. " more")
        panel.more:Show()
        height = height + 16
    else
        panel.more:Hide()
    end
    panel:SetHeight(height)
    panel:Show()
end

------------------------------------------------------------------------
-- Refresh
------------------------------------------------------------------------

local lastError
local function RefreshNow()
    pending = false
    if not MailFrame then return end
    local ok, err = pcall(ShowPanel)
    if not ok and err ~= lastError then
        lastError = err
        Print("wishlist at the mailbox: " .. tostring(err))
    end
end

local function Refresh()
    if pending then return end
    pending = true
    C_Timer.After(0, RefreshNow)
end

Wishlist.OnChange(Refresh)

-- The ledger is written from the mail that went out: who it was to and
-- what was attached, read at the moment Send is pressed and booked when
-- the server says it was sent. That also covers a mail you filled in by
-- hand. If the attachments cannot be read, what this panel attached is
-- used instead.
local outgoing

local function KeyOfRecipient(text)
    if type(text) ~= "string" then return nil end
    text = text:lower()
    for _, rec in ipairs(Wishlist.Chars()) do
        local to = Recipient(rec)
        if to and to:lower() == text then return rec.key end
    end
    return nil
end

local function OnSendMail(recipient)
    outgoing = nil
    if not Enabled() then return end
    local key = KeyOfRecipient(recipient)
    if not key then return end
    local items, any = {}, false
    if GetSendMailItem then
        for i = 1, MaxAttachments() do
            local _, itemID, _, count = GetSendMailItem(i)
            if type(itemID) == "number" and type(count) == "number" then
                items[itemID] = (items[itemID] or 0) + count
                any = true
            end
        end
    end
    if not any and writing and writing.key == key then items = writing.items end
    outgoing = { key = key, items = items }
end

local frame = CreateFrame("Frame", "UlRemedyWishlistMailFrame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("MAIL_SHOW")
frame:RegisterEvent("MAIL_CLOSED")
frame:RegisterEvent("MAIL_SEND_SUCCESS")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        if SendMail then
            hooksecurefunc("SendMail", function(recipient)
                local ok, err = pcall(OnSendMail, recipient)
                if not ok then Print("wishlist at the mailbox: " .. tostring(err)) end
            end)
        end
        return
    end
    if event == "MAIL_SEND_SUCCESS" then
        if outgoing then
            for itemID, count in pairs(outgoing.items) do Wishlist.RecordSent(itemID, outgoing.key, count) end
        end
        outgoing, writing = nil, nil
    elseif event == "MAIL_CLOSED" then
        outgoing, writing = nil, nil
    end
    if event == "MAIL_SHOW" or MailShown() then Refresh() end
end)

Wishlist.MailOnSend = OnSendMail

-- For the headless test.
Wishlist.MailCollect = Collect
Wishlist.MailFill = Fill
