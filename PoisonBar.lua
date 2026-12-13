-- Weapon Buffs (the feature key is still "poisonbar"): a small strip
-- under the weapon slots in the character window with what you carry
-- that coats a weapon: poisons, sharpening stones, weightstones, oils,
-- the warlock's Firestone and Spellstone, the mage's Scrolls of Imbue.
-- Left-click puts one on the main hand, right-click on the off hand.
-- For every class; you are shown only what your class may use. Whether
-- it fits the weapon you hold (a sharpening stone on a mace) is the
-- client's call: it refuses with its usual message.
--
-- Each button does what this macro does:
--     /use item:<poison>
--     /use 16          (17 for the off hand)
-- You click; nothing is ever applied for you.
--
-- Which items these are, and which classes may use each, comes from
-- PoisonData.lua, generated from the Forever client's own tables
-- (tools/build_poisons.py), not from the item's name.
--
-- The buttons are secure action buttons, and the client does not let an
-- addon show, hide, move or change those in combat. So:
--   * the strip is hidden in combat (it is taken down the moment combat
--     starts, while that is still allowed),
--   * it is its own frame under UIParent, placed where the weapon slots
--     are on screen. It is deliberately not a child of the character
--     window and not anchored to it: either would make the character
--     window itself restricted in combat.
-- A small unprotected watcher under the paper doll tells it when the
-- character page is shown, hidden or moved.

local MAIN_SLOT, OFF_SLOT = 16, 17
local MAX_BUTTONS = 8
local SIZE, GAP, PAD = 30, 3, 5

local bar, watcher
local buttons = {}
local classBit
local lastLeft, lastTop, lastScale
local last = {}   -- for /ur poisonbar

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.poisonbar
end

local function Combat()
    return InCombatLockdown and InCombatLockdown()
end

-- The bit for your class in an item's class mask: 2^(classID - 1).
local function ClassBit()
    if not classBit and UnitClass then
        local _, _, classID = UnitClass("player")
        if type(classID) == "number" and classID >= 1 then classBit = 2 ^ (classID - 1) end
    end
    return classBit
end

-- mask 0: any class. Unknown class: show it, the client has the last word.
local function ForMe(mask)
    if mask == 0 then return true end
    local mine = ClassBit()
    if not mine then return true end
    return math.floor(mask / mine) % 2 == 1
end

local function LastBag()
    return type(NUM_TOTAL_EQUIPPED_BAG_SLOTS) == "number" and NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4
end

-- What you carry that coats a weapon: { { itemID, count, name, icon, own } }.
-- What only your class can use comes first (a rogue's poisons), then by name.
local function Poisons()
    local counts, order = {}, {}
    local known = UlRemedy.WeaponBuffItems or {}
    for bag = 0, LastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and type(info.itemID) == "number" and known[info.itemID] and ForMe(known[info.itemID]) then
                if not counts[info.itemID] then
                    counts[info.itemID] = 0
                    order[#order + 1] = info.itemID
                end
                counts[info.itemID] = counts[info.itemID] + (type(info.stackCount) == "number" and info.stackCount or 1)
            end
        end
    end
    local out = {}
    for _, itemID in ipairs(order) do
        local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
        local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID)
        out[#out + 1] = { itemID = itemID, count = counts[itemID], name = type(name) == "string" and name or ("item " .. itemID), icon = icon, own = known[itemID] ~= 0 }
    end
    table.sort(out, function(a, b)
        if a.own ~= b.own then return a.own end
        if a.name ~= b.name then return a.name < b.name end
        return a.itemID < b.itemID
    end)
    return out
end

------------------------------------------------------------------------
-- Building (out of combat only)
------------------------------------------------------------------------

local function Build()
    bar = CreateFrame("Frame", "UlRemedyPoisonBar", UIParent, "BackdropTemplate")
    bar:SetFrameStrata("HIGH")
    bar:SetHeight(SIZE + PAD * 2)
    bar:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    bar:SetBackdropColor(0, 0, 0, 0.85)
    bar:Hide()
    for i = 1, MAX_BUTTONS do
        local b = CreateFrame("Button", "UlRemedyPoisonBarButton" .. i, bar, "SecureActionButtonTemplate")
        b:SetSize(SIZE, SIZE)
        b:SetPoint("LEFT", PAD + (i - 1) * (SIZE + GAP), 0)
        -- Both edges: the client acts on the one its key-down setting picks.
        b:RegisterForClicks("AnyUp", "AnyDown")
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        b.count:SetPoint("BOTTOMRIGHT", -1, 2)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.2)
        b:HookScript("OnEnter", function(self)
            if not self.itemID then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.itemID) end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Left-click: main hand", 0.6, 0.8, 1)
            GameTooltip:AddLine("Right-click: off hand", 0.6, 0.8, 1)
            GameTooltip:Show()
        end)
        b:HookScript("OnLeave", function() GameTooltip:Hide() end)
        b:Hide()
        buttons[i] = b
    end
end

-- Where the strip goes: under the bottom edge of the character window,
-- starting at the left edge of the main hand slot. Returns nil when the
-- character page is not on screen.
local function Target()
    if not (PaperDollFrame and PaperDollFrame:IsVisible() and CharacterFrame) then return nil end
    local slot = CharacterMainHandSlot
    local left = slot and slot:GetLeft() or CharacterFrame:GetLeft()
    local bottom = CharacterFrame:GetBottom()
    if not (left and bottom) then return nil end
    local from = (slot or CharacterFrame):GetEffectiveScale()
    local scale = from / UIParent:GetEffectiveScale()
    return left, bottom - 2, scale
end

local function Place()
    local left, top, scale = Target()
    if not left then return false end
    if left ~= lastLeft or top ~= lastTop or scale ~= lastScale then
        bar:SetScale(scale)
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        lastLeft, lastTop, lastScale = left, top, scale
    end
    return true
end

local function Fill()
    local list = Poisons()
    for i, b in ipairs(buttons) do
        local p = list[i]
        if p then
            b.itemID = p.itemID
            b:SetAttribute("type1", "macro")
            b:SetAttribute("macrotext1", "/use item:" .. p.itemID .. "\n/use " .. MAIN_SLOT)
            b:SetAttribute("type2", "macro")
            b:SetAttribute("macrotext2", "/use item:" .. p.itemID .. "\n/use " .. OFF_SLOT)
            b.icon:SetTexture(p.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.count:SetText(p.count)
            b:Show()
        else
            b.itemID = nil
            b:Hide()
        end
    end
    local n = math.min(#list, MAX_BUTTONS)
    if n > 0 then bar:SetWidth(PAD * 2 + n * SIZE + (n - 1) * GAP) end
    last.poisons = #list
    return n
end

------------------------------------------------------------------------
-- Refresh
------------------------------------------------------------------------

local function Refresh()
    if Combat() then last.why = "in combat" return end
    if not Enabled() then
        if bar then bar:Hide() end
        last.why = "switched off"
        return
    end
    if not (PaperDollFrame and PaperDollFrame:IsVisible()) then
        if bar then bar:Hide() end
        last.why = "character page not shown"
        return
    end
    if not bar then Build() end
    if Fill() == 0 then
        bar:Hide()
        last.why = "nothing for a weapon in the bags"
        return
    end
    if Place() then
        bar:Show()
        last.why = "shown"
    else
        bar:Hide()
        last.why = "could not find the weapon slots"
    end
end

local function Safe()
    local ok, err = pcall(Refresh)
    if not ok and err ~= last.error then
        last.error = err
        print(UlRemedy.name .. ": weapon buffs: " .. tostring(err))
    end
end

function UlRemedy.RefreshPoisonBar() Safe() end

function UlRemedy.PoisonBarDebug()
    local n = 0
    for _ in pairs(UlRemedy.WeaponBuffItems or {}) do n = n + 1 end
    print(UlRemedy.name .. ": weapon buffs: " .. tostring(last.why or "not run yet")
        .. ", kinds in bags: " .. tostring(last.poisons or "?")
        .. ", items known: " .. n
        .. ", class bit: " .. tostring(ClassBit())
        .. (last.error and (", last error: " .. tostring(last.error)) or ""))
end

-- The watcher is a plain frame under the paper doll: it is shown and
-- hidden with the character page, and follows the window when it moves.
local function Watch()
    if watcher or not PaperDollFrame then return end
    watcher = CreateFrame("Frame", nil, PaperDollFrame)
    watcher:SetScript("OnShow", Safe)
    watcher:SetScript("OnHide", Safe)
    local since = 0
    watcher:SetScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 0.05 then return end
        since = 0
        if bar and bar:IsShown() and not Combat() then pcall(Place) end
    end)
end

local frame = CreateFrame("Frame", "UlRemedyPoisonBarFrame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        -- Still allowed here: combat lockdown starts after this event.
        if bar then pcall(bar.Hide, bar) end
        last.why = "in combat"
        return
    end
    Watch()
    if event == "ADDON_LOADED" then return end
    Safe()
end)
