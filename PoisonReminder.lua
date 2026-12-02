-- Poison Reminder: an icon on screen when a rogue's weapon has no poison
-- on it, or the poison is about to run out.
--
-- On Forever a poison is a coating on the weapon: it lasts 30 minutes and,
-- except for Crippling Poison, has a number of charges (ForeverChanges,
-- rogue spellbook, 02.12.2026). So the weapon is asked, not the player's
-- buffs: GetWeaponEnchantInfo gives, per hand, whether there is a temporary
-- enchant, the milliseconds left and the charges left. Any temporary
-- enchant counts (a sharpening stone is a coating too); the icon only says
-- that a weapon is bare.
--
-- Two states:
--   missing  a weapon has no coating: the icon pulses, the text says which
--            hand.
--   low      under LOW_SECONDS or LOW_CHARGES left on a weapon: a steady,
--            dimmer icon with the hand and what is left, one line per
--            hand.
--
-- Shown only on a rogue that knows Poisons (spell 2842, skill line 40,
-- class mask rogue in the Forever client's own SkillLineAbility table,
-- build 71139; level 20 on ForeverChanges). The off hand counts only when
-- a weapon is held there, and a fishing pole in the main hand is left
-- alone. Hidden while dead, on a flight and in a rested area (inns and
-- cities), where there is nothing to hit.
--
-- It reminds and does nothing else: the icon takes no mouse input and
-- applies nothing. The frame is our own and unprotected, so showing and
-- hiding it in combat is allowed. If the client hands out secret values
-- here (retail 12.x UI), the last answer that could be read is kept and
-- /ur poison says so.

local POISONS_SPELL = 2842
local LOW_SECONDS = 60
local LOW_CHARGES = 5
local SIZE = 52
local CHECK_SECONDS = 1

local ICON_TEXTURE = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
local GLOW_TEXTURE = "Interface\\AddOns\\UlRemedyForever\\media\\glow.tga"
local MASK_TEXTURE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local MAIN_SLOT, OFF_SLOT = 16, 17
local CLASS_WEAPON, SUBCLASS_FISHING_POLE = 2, 20

local frame, ticker
local isRogue                 -- nil until asked
local last = {}               -- what the last check saw, for /ur poison

local function Secret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

------------------------------------------------------------------------
-- What the client knows
------------------------------------------------------------------------

local function IsRogue()
    if isRogue == nil and UnitClass then
        local _, token = UnitClass("player")
        if token then isRogue = (token == "ROGUE") end
    end
    return isRogue
end

-- true, false, or nil when no API could say.
local function KnowsPoisons()
    local asked
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, POISONS_SPELL)
        asked = "C_SpellBook.IsSpellKnown"
        if ok and not Secret(known) and known ~= nil then last.knownBy = asked return known and true or false end
    end
    if IsPlayerSpell then
        local ok, known = pcall(IsPlayerSpell, POISONS_SPELL)
        asked = "IsPlayerSpell"
        if ok and not Secret(known) and known ~= nil then last.knownBy = asked return known and true or false end
    end
    if IsSpellKnown then
        local ok, known = pcall(IsSpellKnown, POISONS_SPELL)
        asked = "IsSpellKnown"
        if ok and not Secret(known) and known ~= nil then last.knownBy = asked return known and true or false end
    end
    last.knownBy = (asked or "no API") .. ", no answer"
    return nil
end

-- "weapon", "pole", "other" (something that is not a weapon) or nil (empty).
local function SlotHolds(slot)
    local itemID = GetInventoryItemID and GetInventoryItemID("player", slot)
    if not itemID or Secret(itemID) then return nil end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not getInstant then return "weapon" end
    local ok, _, _, _, _, _, classID, subclassID = pcall(getInstant, itemID)
    if not ok or classID == nil then return "weapon" end
    if classID ~= CLASS_WEAPON then return "other" end
    if subclassID == SUBCLASS_FISHING_POLE then return "pole" end
    return "weapon"
end

-- Reads both hands. Returns nil when the client gave nothing usable (no
-- API, or secret values), else { main = {...}, off = {...} } with has,
-- seconds and charges per hand.
local function ReadEnchants()
    if not GetWeaponEnchantInfo then
        last.read = "GetWeaponEnchantInfo does not exist"
        return nil
    end
    local ok, hasMain, mainMs, mainCharges, _, hasOff, offMs, offCharges = pcall(GetWeaponEnchantInfo)
    if not ok then
        last.read = "GetWeaponEnchantInfo failed: " .. tostring(hasMain)
        return nil
    end
    if Secret(hasMain) or Secret(mainMs) or Secret(mainCharges) or Secret(hasOff) or Secret(offMs) or Secret(offCharges) then
        last.read = "secret values" .. (InCombatLockdown and InCombatLockdown() and " (in combat)" or " (out of combat)")
        last.secretSeen = (last.secretSeen or 0) + 1
        return nil
    end
    last.read = "plain values" .. (InCombatLockdown and InCombatLockdown() and " (in combat)" or " (out of combat)")
    local function Hand(has, ms, charges)
        return {
            has = has and true or false,
            seconds = type(ms) == "number" and ms / 1000 or nil,
            charges = type(charges) == "number" and charges or nil,
        }
    end
    return { main = Hand(hasMain, mainMs, mainCharges), off = Hand(hasOff, offMs, offCharges) }
end

------------------------------------------------------------------------
-- State
------------------------------------------------------------------------

-- "missing", "low" or nil for one hand that holds a weapon. Charges of 0
-- mean "no charges on this coating" (Crippling Poison), not "none left".
local function HandState(hand)
    if not hand.has then return "missing" end
    if hand.seconds and hand.seconds < LOW_SECONDS then return "low" end
    if hand.charges and hand.charges > 0 and hand.charges < LOW_CHARGES then return "low" end
    return nil
end

local function WhyHidden()
    if not (UlRemedy.enabled and UlRemedy.enabled.poisonreminder) then return "feature off" end
    if not IsRogue() then return "not a rogue" end
    local known = KnowsPoisons()
    if known == false then return "Poisons not learned" end
    if known == nil and UnitLevel and (UnitLevel("player") or 0) < 20 then return "below level 20, and the client could not say whether Poisons is known" end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then return "dead" end
    if UnitOnTaxi and UnitOnTaxi("player") then return "on a flight" end
    if IsResting and IsResting() then return "rested area" end
    return nil
end

-- What to show: nil, or { state, label, detail }.
local function Evaluate()
    local why = WhyHidden()
    last.hidden = why
    if why then return nil end

    local mainHolds, offHolds = SlotHolds(MAIN_SLOT), SlotHolds(OFF_SLOT)
    last.mainHolds, last.offHolds = mainHolds, offHolds
    if mainHolds ~= "weapon" then
        last.hidden = mainHolds == "pole" and "fishing pole in the main hand" or "no weapon in the main hand"
        return nil
    end

    local enchants = ReadEnchants()
    if not enchants then
        last.hidden = nil
        return last.shown           -- keep what was last readable
    end
    last.main, last.off = enchants.main, enchants.off

    local mainState = HandState(enchants.main)
    local offState = offHolds == "weapon" and HandState(enchants.off) or nil
    if not mainState and not offState then
        last.hidden = "both weapons coated"
        return nil
    end

    if mainState == "missing" or offState == "missing" then
        local label
        if mainState == "missing" and offState == "missing" then label = "No poison"
        elseif mainState == "missing" then label = "Main hand"
        else label = "Off hand" end
        return { state = "missing", label = label }
    end

    -- Low: one line per hand that is running out, with what is left.
    local function Left(name, hand)
        local detail = "low"
        if hand.charges and hand.charges > 0 and hand.charges < LOW_CHARGES then
            detail = hand.charges .. (hand.charges == 1 and " charge" or " charges")
        elseif hand.seconds then
            local s = math.max(0, math.floor(hand.seconds))
            detail = string.format("%d:%02d", math.floor(s / 60), s % 60)
        end
        return name .. " " .. detail
    end
    local lines = {}
    if mainState then lines[#lines + 1] = Left("Main hand", enchants.main) end
    if offState then lines[#lines + 1] = Left("Off hand", enchants.off) end
    return { state = "low", label = table.concat(lines, "\n") }
end

------------------------------------------------------------------------
-- The icon
------------------------------------------------------------------------

local function Build()
    local f = CreateFrame("Frame", "UlRemedyPoisonReminder", UIParent)
    f:SetSize(SIZE, SIZE)
    f:SetFrameStrata("MEDIUM")
    f:EnableMouse(false)
    f:Hide()

    f.glow = f:CreateTexture(nil, "BACKGROUND")
    f.glow:SetTexture(GLOW_TEXTURE)
    f.glow:SetBlendMode("ADD")
    f.glow:SetPoint("CENTER")
    f.glow:SetSize(SIZE * 2.4, SIZE * 2.4)

    f.back = f:CreateTexture(nil, "BORDER")
    f.back:SetColorTexture(0.02, 0.06, 0.02, 0.85)
    f.back:SetAllPoints()

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetTexture(ICON_TEXTURE)
    f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    f.icon:SetDesaturated(true)
    f.icon:SetPoint("TOPLEFT", 2, -2)
    f.icon:SetPoint("BOTTOMRIGHT", -2, 2)

    -- Round, like the map pins: the square icon border reads as an action
    -- button otherwise.
    local ok = pcall(function()
        local mask = f:CreateMaskTexture()
        mask:SetTexture(MASK_TEXTURE)
        mask:SetAllPoints(f)
        f.back:AddMaskTexture(mask)
        f.icon:AddMaskTexture(mask)
    end)
    last.mask = ok and "round" or "square (mask not available)"

    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.text:SetPoint("TOP", f, "BOTTOM", 0, -4)
    f.text:SetShadowOffset(1, -1)

    f.pulse = f:CreateAnimationGroup()
    f.pulse:SetLooping("BOUNCE")
    local fade = f.pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.35)
    fade:SetDuration(0.7)
    fade:SetSmoothing("IN_OUT")
    return f
end

-- Halfway between the middle of the screen and its top edge.
local function Place()
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, UIParent:GetHeight() * 0.25)
end

local function Show(what)
    if not frame then frame = Build() end
    Place()
    if what.state == "missing" then
        frame.icon:SetVertexColor(0.45, 1.0, 0.25)
        frame.glow:SetVertexColor(0.25, 1.0, 0.15)
        frame.glow:SetAlpha(0.55)
        frame.text:SetTextColor(0.55, 1.0, 0.35)
        frame:SetAlpha(1)
        if not frame.pulse:IsPlaying() then frame.pulse:Play() end
    else
        if frame.pulse:IsPlaying() then frame.pulse:Stop() end
        frame.icon:SetVertexColor(0.85, 0.9, 0.35)
        frame.glow:SetVertexColor(0.7, 0.8, 0.15)
        frame.glow:SetAlpha(0.25)
        frame.text:SetTextColor(0.9, 0.9, 0.45)
        frame:SetAlpha(0.75)
    end
    frame.text:SetText(what.label or "")
    frame:Show()
end

local function Hide()
    if frame and frame:IsShown() then
        frame.pulse:Stop()
        frame:Hide()
    end
end

local function Check()
    local ok, what = pcall(Evaluate)
    if not ok then
        last.error = tostring(what)
        Hide()
        return
    end
    last.shown = what
    if what then Show(what) else Hide() end
end

------------------------------------------------------------------------
-- Driver
------------------------------------------------------------------------

-- The coating runs out by the clock and loses charges on hits without an
-- event that can be relied on, so a slow ticker runs while the feature is
-- on for a rogue. Events make the obvious moments immediate.
local function Wanted()
    return UlRemedy.enabled and UlRemedy.enabled.poisonreminder and IsRogue()
end

function UlRemedy.RefreshPoisonReminder()
    if Wanted() then
        if not ticker and C_Timer and C_Timer.NewTicker then
            ticker = C_Timer.NewTicker(CHECK_SECONDS, Check)
        end
        Check()
    else
        if ticker then ticker:Cancel() ticker = nil end
        last.hidden = WhyHidden()
        last.shown = nil
        Hide()
    end
end

function UlRemedy.PoisonReminderDebug()
    local function Hand(name, holds, hand)
        if not hand then return "  " .. name .. ": holds " .. tostring(holds) .. ", not read" end
        return "  " .. name .. ": holds " .. tostring(holds) .. ", coated " .. tostring(hand.has)
            .. ", seconds left " .. (hand.seconds and math.floor(hand.seconds) or "?")
            .. ", charges " .. tostring(hand.charges)
    end
    Check()
    print(UlRemedy.name .. ": poison reminder " .. ((UlRemedy.enabled and UlRemedy.enabled.poisonreminder) and "on" or "off")
        .. ", rogue " .. tostring(IsRogue()) .. ", Poisons known " .. tostring(KnowsPoisons()) .. " (" .. tostring(last.knownBy) .. ")")
    print("  last read: " .. tostring(last.read) .. ", secret answers this session " .. tostring(last.secretSeen or 0))
    print(Hand("main hand", last.mainHolds, last.main))
    print(Hand("off hand", last.offHolds, last.off))
    print("  showing: " .. (last.shown and (last.shown.state .. ", \"" .. tostring(last.shown.label) .. "\"") or "nothing")
        .. (last.hidden and (", because: " .. last.hidden) or ""))
    print("  low means under " .. LOW_SECONDS .. " seconds or under " .. LOW_CHARGES .. " charges; icon " .. tostring(last.mask)
        .. (last.error and (", last error: " .. last.error) or ""))
end

local driver = CreateFrame("Frame", "UlRemedyPoisonReminderDriver")
driver:RegisterEvent("PLAYER_LOGIN")
driver:RegisterEvent("PLAYER_ENTERING_WORLD")
driver:RegisterEvent("PLAYER_UPDATE_RESTING")
driver:RegisterEvent("PLAYER_DEAD")
driver:RegisterEvent("PLAYER_ALIVE")
driver:RegisterEvent("PLAYER_UNGHOST")
driver:RegisterEvent("PLAYER_CONTROL_LOST")
driver:RegisterEvent("PLAYER_CONTROL_GAINED")
driver:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
driver:RegisterEvent("SPELLS_CHANGED")
driver:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
driver:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        UlRemedy.RefreshPoisonReminder()
    elseif ticker then
        Check()
    end
end)
