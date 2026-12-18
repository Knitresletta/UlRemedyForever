-- Mana Regen: a spark that crosses the player's mana bar after mana was
-- spent. When it reaches the right end, Spirit regenerates mana in full
-- again.
--
-- The rule it shows: spending mana on a spell holds back Spirit
-- regeneration for RULE_SECONDS. ForeverChanges lists no change to it
-- (checked 18.12.2026), and the Paladin talent Reverence there is worded
-- as an exception to it, but the number itself comes from no Forever
-- source, so /ur mana prints what was measured: when mana came back after
-- the last spend, and how much.
--
-- How a spend is noticed, in this order:
--   1. The mana number drops (UNIT_POWER_UPDATE). Used whenever the client
--      lets an addon read the player's mana.
--   2. The client marks UnitPower as a value it may keep secret from
--      addons. While it does, a spell the player cast that costs mana
--      counts instead (UNIT_SPELLCAST_SUCCEEDED and the spell's cost), and
--      when the cost cannot be read either, any spell the player cast.
--
-- What it does not do: show the single regeneration ticks, or anything on
-- other players' bars. Nothing of Blizzard's is hooked; the spark sits on
-- frames of its own, one over the player frame's mana bar and one over
-- the personal resource display's (1.54.1).

local RULE_SECONDS = 5
local FADE_SECONDS = 0.4
local SPARK_W = 18
local LOG_MAX = 8

local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0

local driver = CreateFrame("Frame", "UlRemedyManaRegenDriver")   -- runs the clock while a spark is out
driver:Hide()
local startedAt          -- GetTime() of the spend the spark is running for
local lastMana           -- last readable mana value
local powerSecret = false   -- the last read of the player's mana was secret
local lastError

-- For /ur mana.
local stats = { byDrop = 0, byCost = 0, byCast = 0 }
local spendAt            -- when the last spend was noticed
local gains = {}         -- mana gained since then: { { at =, amount = }, ... }

local function Enabled()
    return UlRemedy.enabled.manaregen
end

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

-- The bars the spark is drawn on. The personal resource display (the
-- bars under your character) is anchored to rather than parented to: it
-- is an Edit Mode system the client lays out itself, and a frame of ours
-- among its children is not worth the risk.
local TARGETS = {
    {
        name = "player frame",
        bar = function()
            if PlayerFrame_GetManaBar then
                local ok, bar = pcall(PlayerFrame_GetManaBar)
                if ok and bar then return bar end
            end
            return PlayerFrameManaBar
        end,
    },
    {
        name = "personal resource display", outside = true,
        bar = function()
            return PersonalResourceDisplayFrame and PersonalResourceDisplayFrame.PowerBar
        end,
    },
}

-- The player's main bar is mana now (not a druid in a form, not rage).
local function UsesMana()
    local powerType = UnitPowerType("player")
    return not IsSecret(powerType) and powerType == MANA
end

-- Current and max mana, or nil when the client keeps them secret.
local function ReadMana()
    local cur, max = UnitPower("player", MANA), UnitPowerMax("player", MANA)
    if IsSecret(cur) or IsSecret(max) or type(cur) ~= "number" or type(max) ~= "number" then
        powerSecret = true
        return nil
    end
    powerSecret = false
    return cur, max
end

------------------------------------------------------------------------
-- The spark
------------------------------------------------------------------------

-- The overlay for a target, built the first time its bar exists.
local function OverlayFor(target)
    if target.overlay then return target.overlay end
    local bar = target.bar()
    if not bar then return nil end
    local f = CreateFrame("Frame", nil, target.outside and UIParent or bar)
    f:SetAllPoints(bar)
    if target.outside and bar.GetFrameStrata then f:SetFrameStrata(bar:GetFrameStrata()) end
    f:SetFrameLevel((bar:GetFrameLevel() or 1) + 5)
    f.bar = bar

    local spark = f:CreateTexture(nil, "OVERLAY")
    spark:SetTexture("Interface\\CastingBar\\UI-CastingBar-Spark")
    spark:SetBlendMode("ADD")
    spark:SetPoint("CENTER", f, "LEFT", 0, 0)
    f.spark = spark

    f:Hide()
    target.overlay = f
    return f
end

local function HideAll()
    startedAt = nil
    for _, target in ipairs(TARGETS) do
        if target.overlay then target.overlay:Hide() end
    end
    driver:Hide()
end

-- One clock for every bar. A bar that is hidden now (the personal
-- resource display outside combat) gets its spark the moment it shows.
local function OnUpdate()
    if not startedAt then
        HideAll()
        return
    end
    local elapsed = GetTime() - startedAt
    if elapsed >= RULE_SECONDS + FADE_SECONDS then
        HideAll()
        return
    end
    local progress = math.min(elapsed / RULE_SECONDS, 1)
    -- Arrived: it stays at the end and fades out.
    local alpha = elapsed < RULE_SECONDS and 1 or (1 - (elapsed - RULE_SECONDS) / FADE_SECONDS)
    for _, target in ipairs(TARGETS) do
        local f = OverlayFor(target)
        if f then
            if f.bar:IsVisible() then
                f.spark:SetSize(SPARK_W, f:GetHeight() * 2.4)
                f.spark:SetAlpha(alpha)
                f.spark:SetPoint("CENTER", f, "LEFT", f:GetWidth() * progress, 0)
                f:Show()
            else
                f:Hide()
            end
        end
    end
end

driver:SetScript("OnUpdate", function()
    local ok, err = pcall(OnUpdate)
    if not ok then
        if err ~= lastError then
            lastError = err
            print(UlRemedy.name .. ": Mana Regen error: " .. tostring(err))
        end
        pcall(HideAll)
        driver:Hide()
    end
end)

-- Mana was spent now: the spark starts over from the left.
local function Spent(how)
    stats[how] = stats[how] + 1
    spendAt = GetTime()
    gains = {}
    if not Enabled() or not UsesMana() then return end
    startedAt = spendAt
    driver:Show()
end

------------------------------------------------------------------------
-- Noticing a spend
------------------------------------------------------------------------

local function OnPower()
    local cur, max = ReadMana()
    if not cur then return end
    local before = lastMana
    lastMana = cur
    if not before or cur == before then return end
    if cur < before then
        Spent("byDrop")
    else
        if spendAt and #gains < LOG_MAX then
            gains[#gains + 1] = { at = GetTime() - spendAt, amount = cur - before }
        end
        -- Full again: nothing left to wait for.
        if cur >= max and startedAt then HideAll() end
    end
end

-- Only while the mana number cannot be read. True when the spell costs
-- mana, false when it costs none, nil when the client will not say.
local function CostsMana(spellID)
    if not C_Spell or not C_Spell.GetSpellPowerCost then return nil end
    local ok, costs = pcall(C_Spell.GetSpellPowerCost, spellID)
    if not ok or IsSecret(costs) then return nil end
    if type(costs) ~= "table" then return false end
    for _, info in ipairs(costs) do
        if IsSecret(info) or IsSecret(info.type) or IsSecret(info.cost) then return nil end
        if info.type == MANA and (info.cost or 0) > 0 then return true end
    end
    return false
end

local function OnCast(spellID)
    ReadMana()
    if not powerSecret or not UsesMana() then return end
    local costs = CostsMana(spellID)
    if costs == true then
        Spent("byCost")
    elseif costs == nil then
        Spent("byCast")
    end
end

------------------------------------------------------------------------
-- Toggle, chat command
------------------------------------------------------------------------

function UlRemedy.RefreshManaRegen()
    if not Enabled() then HideAll() end
end

function UlRemedy.ManaRegenDebug()
    local cur, max = ReadMana()
    print(string.format("|cffffcc00%s|r Mana Regen: enabled %s, main bar is mana %s",
        UlRemedy.name, tostring(Enabled()), tostring(UsesMana())))
    for _, target in ipairs(TARGETS) do
        local ok, bar = pcall(target.bar)
        bar = ok and bar or nil
        print(string.format("  %s: bar found %s, visible now %s, spark built %s",
            target.name, tostring(bar ~= nil), tostring(bar ~= nil and bar:IsVisible() and true or false), tostring(target.overlay ~= nil)))
    end
    print(string.format("  mana readable now: %s (%s / %s), in combat: %s",
        tostring(cur ~= nil), tostring(cur), tostring(max), tostring(InCombatLockdown and InCombatLockdown() or false)))
    print(string.format("  spends noticed: %d by the number dropping, %d by a spell's cost, %d by a cast alone",
        stats.byDrop, stats.byCost, stats.byCast))
    if spendAt then
        local parts = {}
        for i, gain in ipairs(gains) do
            parts[i] = string.format("%.1fs +%d", gain.at, gain.amount)
        end
        print(string.format("  last spend %.1fs ago; mana back since: %s",
            GetTime() - spendAt, #parts > 0 and table.concat(parts, ", ") or "nothing yet"))
        print(string.format("  the spark runs for %d s; regeneration in full shows as the larger gains above", RULE_SECONDS))
    else
        print("  no spend noticed yet")
    end
    print("  last error: " .. tostring(lastError))
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
events:SetScript("OnEvent", function(_, event, _, arg2, arg3)
    local ok, err
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        ok, err = pcall(OnCast, arg3)
    elseif event == "PLAYER_ENTERING_WORLD" then
        ok, err = pcall(function() lastMana = ReadMana() end)
    else
        ok, err = pcall(OnPower)
    end
    if not ok and err ~= lastError then
        lastError = err
        print(UlRemedy.name .. ": Mana Regen error: " .. tostring(err))
    end
end)
