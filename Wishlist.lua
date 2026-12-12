-- Wishlist: per character, a hand-made list of the materials that
-- character uses (for a profession, for its class). Nothing is guessed:
-- an item is on a list because you put it there, from that character or
-- from any other. The list has no amounts; it says where an item belongs,
-- so everything of it that lies elsewhere can be sent there.
--
-- Three ways in:
--   Alt-click an item (bags, bank, a chat link) for a small chooser with
--     one line per character; click a name to put the item on, or take it
--     off, that character's list.
--   /ur wish opens the window: characters on the left, the chosen one's
--     list on the right. Drop an item on the list to add it, right-click a
--     line to remove it. Each line says how much the character has and
--     how much lies with your other characters.
--   An item's tooltip says who uses it.
--
-- The characters, and what each of them has, come from the Inventory
-- Tracker (UlRemedy.Inventory), so that module must be on. Its numbers
-- for another character are from that character's last login, and its
-- bank from the last bank visit there. Lists live in their own saved
-- variable (UlRemedyForeverWishlistDB), together with the ledger of what
-- has been mailed to whom (see Wishlist.RecordSent). WishlistBank.lua
-- marks the bank and WishlistMail.lua fills in mail.

local Wishlist = {}
UlRemedy.Wishlist = Wishlist

local DB
local listeners = {}
local chooser, window
local ROW_H = 22

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.wishlist and UlRemedy.Inventory ~= nil
end

local function Print(msg) print(UlRemedy.name .. ": " .. msg) end

local function Inv() return UlRemedy.Inventory end

local function Changed()
    for _, fn in ipairs(listeners) do pcall(fn) end
end

function Wishlist.OnChange(fn) listeners[#listeners + 1] = fn end

------------------------------------------------------------------------
-- Lists
------------------------------------------------------------------------

local function List(key, create)
    if not DB then return nil end
    local list = DB.lists[key]
    if not list and create then
        list = {}
        DB.lists[key] = list
    end
    return list
end

function Wishlist.Has(key, itemID)
    local list = List(key)
    return list and list[itemID] and true or false
end

function Wishlist.Set(key, itemID, on)
    if type(itemID) ~= "number" or not DB then return end
    local list = List(key, true)
    list[itemID] = on and true or nil
    if not next(list) then DB.lists[key] = nil end
    Changed()
end

-- The characters to choose between: those the Inventory Tracker knows on
-- this realm and in this ruleset (mail crosses neither), this one first.
function Wishlist.Chars()
    local inv = Inv()
    if not inv then return {} end
    local mine = inv.MyKey()
    local _, _, realm = inv.CharKey()
    local out = {}
    for _, rec in ipairs(inv.Chars()) do
        -- A character in another ruleset cannot be mailed, so it is not
        -- offered anywhere in the wishlist.
        if rec.realm == realm and inv.Standing(rec) ~= "other" then out[#out + 1] = rec end
    end
    table.sort(out, function(a, b)
        if (a.key == mine) ~= (b.key == mine) then return a.key == mine end
        return (a.name or "") < (b.name or "")
    end)
    return out
end

-- Who has the item on their list: every such character, and the same
-- without the one you are playing.
function Wishlist.Users(itemID)
    local all, others = {}, {}
    if not (DB and Enabled()) then return all, others end
    local mine = Inv().MyKey()
    for _, rec in ipairs(Wishlist.Chars()) do
        if Wishlist.Has(rec.key, itemID) then
            all[#all + 1] = rec
            if rec.key ~= mine then others[#others + 1] = rec end
        end
    end
    return all, others
end

-- Who an item lying with you should go to: the others who use it, unless
-- the character you are playing uses it too. Then it is where it belongs
-- and goes nowhere.
function Wishlist.Receivers(itemID)
    local all, others = Wishlist.Users(itemID)
    if #all > #others then return {} end
    return others
end

-- The ledger behind the even split: how much of an item has been mailed
-- to each character, DB.sent[itemID][charKey]. A character with no entry
-- counts as level with the one who has received least, so a newcomer to
-- an item does not get everything until it has "caught up".
function Wishlist.SentTotals(itemID, recs)
    local sent = DB and DB.sent[itemID] or {}
    local low
    for _, rec in ipairs(recs) do
        local n = sent[rec.key]
        if type(n) == "number" and (low == nil or n < low) then low = n end
    end
    local out = {}
    for _, rec in ipairs(recs) do
        out[rec.key] = type(sent[rec.key]) == "number" and sent[rec.key] or (low or 0)
    end
    return out
end

function Wishlist.RecordSent(itemID, key, count)
    if not DB or type(count) ~= "number" or count <= 0 then return end
    local users = Wishlist.Users(itemID)
    local totals = Wishlist.SentTotals(itemID, users)
    if totals[key] == nil then return end   -- not on that character's list
    totals[key] = totals[key] + count
    -- Keep the numbers small: only the differences matter.
    local low
    for _, n in pairs(totals) do if low == nil or n < low then low = n end end
    for k, n in pairs(totals) do totals[k] = n - low end
    DB.sent[itemID] = totals
end

-- The item IDs on a character's list, by name.
function Wishlist.Items(key)
    local ids = {}
    for itemID in pairs(List(key) or {}) do ids[#ids + 1] = itemID end
    local inv = Inv()
    table.sort(ids, function(a, b)
        local na, nb = inv.ItemDisplay(a), inv.ItemDisplay(b)
        if na ~= nb then return na < nb end
        return a < b
    end)
    return ids
end

local function ItemIDOf(link)
    if type(link) == "number" then return link end
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

------------------------------------------------------------------------
-- Chooser (Alt-click)
------------------------------------------------------------------------

local function HasAll(key, items)
    for _, itemID in ipairs(items) do
        if not Wishlist.Has(key, itemID) then return false end
    end
    return #items > 0
end

local function RefreshChooser()
    if not (chooser and chooser:IsShown()) then return end
    local chars = Wishlist.Chars()
    if chooser.items then
        chooser.title:SetText(chooser.label or "")
    else
        local name, _, _, icon = Inv().ItemDisplay(chooser.itemID)
        chooser.title:SetText((icon and ("|T" .. icon .. ":16|t ") or "") .. name)
    end
    for i, rec in ipairs(chars) do
        local row = chooser.rows[i]
        if not row then
            row = CreateFrame("Button", nil, chooser)
            row:SetHeight(20)
            row:SetPoint("TOPLEFT", 10, -30 - (i - 1) * 20)
            row:SetPoint("RIGHT", -10, 0)
            row.check = row:CreateTexture(nil, "ARTWORK")
            row.check:SetSize(16, 16)
            row.check:SetPoint("LEFT")
            row.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
            row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            row.text:SetPoint("LEFT", 20, 0)
            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.1)
            row:SetScript("OnClick", function(self)
                if chooser.items then
                    -- A recipe: all of its materials on, or all off again.
                    local on = not HasAll(self.key, chooser.items)
                    for _, itemID in ipairs(chooser.items) do Wishlist.Set(self.key, itemID, on) end
                else
                    Wishlist.Set(self.key, chooser.itemID, not Wishlist.Has(self.key, chooser.itemID))
                end
            end)
            chooser.rows[i] = row
        end
        row.key = rec.key
        row.text:SetText(Inv().ColoredName(rec))
        if chooser.items then
            row.check:SetShown(HasAll(rec.key, chooser.items))
        else
            row.check:SetShown(Wishlist.Has(rec.key, chooser.itemID))
        end
        row:Show()
    end
    for i = #chars + 1, #chooser.rows do chooser.rows[i]:Hide() end
    chooser:SetHeight(40 + #chars * 20)
end

local function OpenChooser(itemID, items, label)
    if not chooser then
        chooser = CreateFrame("Frame", "UlRemedyWishlistChooser", UIParent, "BackdropTemplate")
        chooser:SetWidth(210)
        chooser:SetFrameStrata("DIALOG")
        chooser:SetClampedToScreen(true)
        chooser:EnableMouse(true)
        chooser:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        chooser:SetBackdropColor(0, 0, 0, 0.92)
        chooser.title = chooser:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        chooser.title:SetPoint("TOPLEFT", 10, -9)
        chooser.title:SetPoint("RIGHT", -28, 0)
        chooser.title:SetJustifyH("LEFT")
        chooser.title:SetWordWrap(false)
        local close = CreateFrame("Button", nil, chooser, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 2, 2)
        close:SetScript("OnClick", function() chooser:Hide() end)
        chooser.rows = {}
        tinsert(UISpecialFrames, "UlRemedyWishlistChooser")
    end
    chooser.itemID = itemID
    chooser.items = items
    chooser.label = label
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    chooser:ClearAllPoints()
    chooser:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale + 12, y / scale + 12)
    chooser:Show()
    RefreshChooser()
end

------------------------------------------------------------------------
-- Tooltip
------------------------------------------------------------------------

local function AddTooltipLine(tooltip, itemID)
    if not (itemID and Enabled()) then return end
    local all = Wishlist.Users(itemID)
    if #all == 0 then return end
    local names = {}
    for _, rec in ipairs(all) do names[#names + 1] = Inv().ColoredName(rec) end
    tooltip:AddLine("Used by " .. table.concat(names, ", "), 0.6, 0.9, 0.6)
    tooltip:Show()
end

local function HookTooltips()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
       and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
            local ok, err = pcall(AddTooltipLine, tooltip, data and data.id)
            if not ok and not Wishlist.tooltipError then
                Wishlist.tooltipError = err
                Print("wishlist tooltip: " .. tostring(err))
            end
        end)
    end
end

------------------------------------------------------------------------
-- Window
------------------------------------------------------------------------

-- What a character has of an item, and what lies with the others.
local function Where(key, itemID)
    local have, elsewhere, places = 0, 0, {}
    for _, rec in ipairs(Wishlist.Chars()) do
        local bags, bank = rec.bags[itemID] or 0, rec.bank[itemID] or 0
        if rec.key == key then
            have = bags + bank
        elseif bags + bank > 0 then
            elsewhere = elsewhere + bags + bank
            places[#places + 1] = string.format("%s %d", rec.name or "?", bags + bank)
        end
    end
    return have, elsewhere, table.concat(places, ", ")
end

local function RefreshWindow()
    if not (window and window:IsShown()) then return end
    local chars = Wishlist.Chars()
    if not window.selected and chars[1] then window.selected = chars[1].key end

    local cdp = CreateDataProvider()
    for _, rec in ipairs(chars) do
        local n = 0
        for _ in pairs(List(rec.key) or {}) do n = n + 1 end
        cdp:Insert({ key = rec.key, rec = rec, count = n })
    end
    window.charBox:SetDataProvider(cdp, ScrollBoxConstants.RetainScrollPosition)

    local idp = CreateDataProvider()
    for _, itemID in ipairs(window.selected and Wishlist.Items(window.selected) or {}) do
        local have, elsewhere, places = Where(window.selected, itemID)
        idp:Insert({ itemID = itemID, have = have, elsewhere = elsewhere, places = places })
    end
    window.itemBox:SetDataProvider(idp, ScrollBoxConstants.RetainScrollPosition)
    window.empty:SetShown(idp:GetSize() == 0)
end

local function InitCharRow(button, data)
    if not button.name then
        button.name = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        button.name:SetPoint("LEFT", 6, 0)
        button.name:SetPoint("RIGHT", -4, 0)
        button.name:SetJustifyH("LEFT")
        button.sel = button:CreateTexture(nil, "BACKGROUND")
        button.sel:SetAllPoints()
        button.sel:SetColorTexture(1, 0.82, 0, 0.18)
        local hl = button:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        button:SetScript("OnClick", function(self)
            window.selected = self.data.key
            RefreshWindow()
        end)
    end
    button.data = data
    button.name:SetText(Inv().ColoredName(data.rec) .. (data.count > 0 and (" |cffaaaaaa(" .. data.count .. ")|r") or ""))
    button.sel:SetShown(window.selected == data.key)
end

-- Put the item on the cursor on the selected character's list.
local function DropItem()
    local kind, itemID = GetCursorInfo()
    if kind ~= "item" or not window.selected then return false end
    Wishlist.Set(window.selected, itemID, true)
    ClearCursor()
    return true
end

local function InitItemRow(button, data)
    if not button.icon then
        button.icon = button:CreateTexture(nil, "ARTWORK")
        button.icon:SetSize(18, 18)
        button.icon:SetPoint("LEFT", 4, 0)
        button.name = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        button.name:SetPoint("LEFT", 28, 0)
        button.name:SetWidth(170)
        button.name:SetJustifyH("LEFT")
        button.name:SetWordWrap(false)
        button.have = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.have:SetPoint("LEFT", 204, 0)
        button.have:SetWidth(50)
        button.have:SetJustifyH("RIGHT")
        button.places = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        button.places:SetPoint("LEFT", 266, 0)
        button.places:SetPoint("RIGHT", -4, 0)
        button.places:SetJustifyH("LEFT")
        button.places:SetWordWrap(false)
        local hl = button:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        button:SetScript("OnClick", function(self, mouse)
            if DropItem() then return end
            if mouse == "RightButton" then
                Wishlist.Set(window.selected, self.data.itemID, false)
            end
        end)
        button:SetScript("OnReceiveDrag", DropItem)
        button:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.data.itemID) end
            GameTooltip:AddLine("Right-click to take it off the list.", 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    button.data = data
    local name, _, _, icon = Inv().ItemDisplay(data.itemID)
    button.icon:SetTexture(icon)
    button.name:SetText(name)
    button.have:SetText(tostring(data.have))
    button.places:SetText(data.elsewhere > 0 and data.places or "|cff777777nothing elsewhere|r")
end

local function MakeList(parent, initializer)
    local box = CreateFrame("Frame", nil, parent, "WowScrollBoxList")
    local bar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_H)
    view:SetElementInitializer("Button", initializer)
    ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
    return box, bar
end

local function CreateWindow()
    local f = CreateFrame("Frame", "UlRemedyWishlistWindow", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(640, 420)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    tinsert(UISpecialFrames, "UlRemedyWishlistWindow")
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    local title = f.TitleText or (f.TitleContainer and f.TitleContainer.TitleText)
    if title then title:SetText("Wishlist") end

    f.help = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.help:SetPoint("TOPLEFT", 16, -32)
    f.help:SetPoint("RIGHT", -16, 0)
    f.help:SetJustifyH("LEFT")
    f.help:SetText("Materials each character uses. Drop an item on the list or Alt-click it anywhere to add it; right-click a line to remove it.")

    local head = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    head:SetPoint("TOPLEFT", 178, -52)
    head:SetText("Item")
    local headHave = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headHave:SetPoint("TOPLEFT", 366, -52)
    headHave:SetWidth(50)
    headHave:SetJustifyH("RIGHT")
    headHave:SetText("Has")
    local headElse = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headElse:SetPoint("TOPLEFT", 428, -52)
    headElse:SetText("With your other characters")

    local cbar, ibar
    f.charBox, cbar = MakeList(f, InitCharRow)
    f.charBox:SetPoint("TOPLEFT", 12, -68)
    f.charBox:SetPoint("BOTTOMLEFT", 12, 12)
    f.charBox:SetWidth(134)
    cbar:SetPoint("TOPLEFT", f.charBox, "TOPRIGHT", 2, 0)
    cbar:SetPoint("BOTTOMLEFT", f.charBox, "BOTTOMRIGHT", 2, 0)

    f.itemBox, ibar = MakeList(f, InitItemRow)
    f.itemBox:SetPoint("TOPLEFT", 162, -68)
    f.itemBox:SetPoint("BOTTOMRIGHT", -30, 12)
    ibar:SetPoint("TOPLEFT", f.itemBox, "TOPRIGHT", 4, 0)
    ibar:SetPoint("BOTTOMLEFT", f.itemBox, "BOTTOMRIGHT", 4, 0)

    -- The whole list area takes a dropped item, also where there are no rows.
    f.drop = CreateFrame("Button", nil, f)
    f.drop:SetAllPoints(f.itemBox)
    f.drop:SetFrameLevel(f.itemBox:GetFrameLevel() - 1)
    f.drop:SetScript("OnReceiveDrag", DropItem)
    f.drop:SetScript("OnClick", DropItem)

    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("CENTER", f.itemBox)
    f.empty:SetText("Nothing on this character's list yet. Drop an item here.")
    return f
end

function UlRemedy.ToggleWishlistWindow()
    if not Enabled() then
        Print("the wishlist needs both Wishlist and Inventory Tracker switched on (/ur wishlist, /ur inventory).")
        return
    end
    if not window then
        -- A new frame is shown from the start, so the first toggle must
        -- not flip it to hidden.
        window = CreateWindow()
        window:Show()
    else
        window:SetShown(not window:IsShown())
    end
    RefreshWindow()
end

function UlRemedy.RefreshWishlist()
    if not Enabled() then
        if window then window:Hide() end
        if chooser then chooser:Hide() end
    end
    Changed()
end

Wishlist.OnChange(function()
    local ok, err = pcall(function()
        RefreshChooser()
        RefreshWindow()
    end)
    if not ok then Print("wishlist: " .. tostring(err)) end
end)

if UlRemedy.Register then
    UlRemedy.Register({
        id = UlRemedy.name .. ".wishlist",
        title = "Wishlist",
        icon = "Interface\\Icons\\INV_Misc_Note_01",
        open = function() UlRemedy.ToggleWishlistWindow() end,
        hidden = function() return not Enabled() end,
    })
end

-- The chooser for several items at once (a recipe's materials): a click
-- on a character puts all of them on its list, or takes all off again.
function Wishlist.ChooseFor(items, label)
    if Enabled() and #items > 0 then OpenChooser(nil, items, label) end
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local frame = CreateFrame("Frame", "UlRemedyWishlistFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == UlRemedy.name then
        if type(UlRemedyForeverWishlistDB) ~= "table" then UlRemedyForeverWishlistDB = {} end
        DB = UlRemedyForeverWishlistDB
        if type(DB.lists) ~= "table" then DB.lists = {} end
        if type(DB.sent) ~= "table" then DB.sent = {} end
    elseif event == "PLAYER_LOGIN" then
        HookTooltips()
        -- Every modified click on an item ends here (bags, bank, chat links).
        if HandleModifiedItemClick then
            hooksecurefunc("HandleModifiedItemClick", function(link)
                if not (Enabled() and IsAltKeyDown()) then return end
                if IsShiftKeyDown() or IsControlKeyDown() then return end
                local itemID = ItemIDOf(link)
                if itemID then OpenChooser(itemID) end
            end)
        end
    end
end)
