-- Headless check of Trainer Preview, run on the Mac with Homebrew Lua:
--
--     lua tools/trainer_preview_check.lua .
--
-- Stubs the handful of WoW API calls TrainerPreview.lua touches, loads
-- TrainerData.lua and TrainerPreview.lua and asserts what the tab would
-- show under the 1.48.0 model: the catalog says which ranks exist, the
-- spellbook says which are learned, a trainer visit only adds prices.
-- The trainer list is shaped like Loganaar's on 08.11.2026 (potions at
-- level 0, learned lines without a level, a line the catalog does not
-- know). Not shipped (tools/ is excluded from the zip).

local ROOT = arg[1]
UlRemedy = { name = "UlRemedyForever", enabled = { trainerpreview = true } }
function UlRemedy.MoneyText(c) return string.format("%dc", c or 0) end
local scripts = {}
local function Frame()
    local f = {}
    function f:RegisterEvent() end
    function f:SetScript(k, fn) scripts[k] = fn end
    function f:SetPoint() end function f:SetSize() end function f:Hide() end function f:Show() end
    function f:IsShown() return false end
    return f
end
CreateFrame = function() return Frame() end
C_Timer = { After = function(_, fn) end }
GetTime = function() return 0 end
UnitClass = function() return "Druid", "DRUID" end
local playerName, playerLevel, npcName = "Sofie", 34, "Loganaar"
UnitLevel = function() return playerLevel end
UnitName = function(u) if u == "npc" then return npcName end return playerName end
GetNormalizedRealmName = function() return "Realm" end
GetMoney = function() return 115000 end
date = os.date
local book = {}
C_SpellBook = { GetSpellBookItemName = function(i, bank)
    if bank ~= 0 then return nil end
    local e = book[i]; if e then return e[1], e[2] end
    return nil
end }
Enum = { SpellBookSpellBank = { Player = 0, Pet = 1 } }
print = print

-- Trainer API, as at Loganaar in the screenshot plus learned lines and potions
local services = {
    { "Discolored Healing Potion", "available", 0, 5 },
    { "Greater Discolored Healing Potion", "available", 0, 15 },
    { "Major Discolored Healing Potion", "available", 0, 10000 },
    { "Superior Discolored Healing Potion", "available", 0, 50 },
    { "Wrath", "used", 0, 0 }, { "Wrath", "used", 0, 0 }, { "Wrath", "used", 0, 0 },
    { "Wrath", "available", 22, 3300 },
    { "Wrath", "available", 30, 4600 },
    { "Starfire", "available", 20, 2400 },
    { "Starfire", "available", 26, 4400 },
    { "Starfire", "available", 34, 7000 },
    { "Starfire", "unavailable", 42, 9000 },
    { "Insect Swarm", "available", 30, 4600 },
    { "Insect Swarm", "unavailable", 40, 9000 },
    { "Track Humanoids", "available", 32, 6000 },
    { "Mystery Druid Thing", "available", 33, 100 },
    { "Frenzied Regeneration", "unavailable", 36, 8000 },
}
GetNumTrainerServices = function() return #services end
GetTrainerServiceInfo = function(i) local s = services[i]; return s[1], s[2], 134400 end
GetTrainerServiceLevelReq = function(i) return services[i][3] end
GetTrainerServiceCost = function(i) return services[i][4] end
GetTrainerServiceIcon = function(i) return 134400 end
GetTrainerServiceTypeFilter = function() return true end
SetTrainerServiceTypeFilter = function() end
ClassTrainerFrame = { IsShown = function() return true end }

dofile(ROOT .. "/TrainerData.lua")
dofile(ROOT .. "/TrainerPreview.lua")
UlRemedyForeverTrainerDB = nil
scripts.OnEvent(nil, "ADDON_LOADED", "UlRemedyForever")
local function upvalue(fn, want)
    for i = 1, 60 do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == want then return v end
    end
end
local Compute = upvalue(UlRemedy.TrainerPreviewDebug, "Compute")
local Label = upvalue(UlRemedy.TrainerPreviewDebug, "Label")
assert(Compute and Label, "Compute and Label reachable")
local function find(t, label) for _, r in ipairs(t) do if Label(r) == label then return r end end end
local function names(t, name) local n = 0 for _, r in ipairs(t) do if r.name == name then n = n + 1 end end return n end
local function changed() scripts.OnEvent(nil, "SPELLS_CHANGED") end

-- 1. Sofie, level 34, never at a trainer with this character. The
--    spellbook alone decides: Wrath to rank 4, Mark of the Wild to 4,
--    Moonfire to 6, no Starfire, no Insect Swarm talent.
book = { {"Wrath","Rank 1"},{"Wrath","Rank 2"},{"Wrath","Rank 3"},{"Wrath","Rank 4"},
    {"Mark of the Wild","Rank 4"}, {"Moonfire","Rank 6"}, {"Healing Touch","Rank 6"} }
changed()
local a, u, list = Compute(34)
assert(list == nil, "no trainer list yet")
assert(not find(a, "Wrath (Rank 4)") and find(a, "Wrath (Rank 5)"), "Wrath: learned ranks hidden without any trainer visit")
assert(find(a, "Wrath (Rank 5)").cost == nil, "no price before a visit")
assert(find(a, "Starfire (Rank 1)") and find(a, "Starfire (Rank 3)"), "Starfire: all ranks up to level are waiting")
assert(find(u, "Starfire (Rank 4)"), "Starfire rank 4 coming up")
assert(names(a, "Insect Swarm") == 0 and names(u, "Insect Swarm") == 0, "talent spell without the talent is not listed at all")
assert(names(a, "Moonfire") == 0 or not find(a, "Moonfire (Rank 6)"), "Moonfire rank 6 known")
assert(not find(a, "Mark of the Wild (Rank 4)"), "Mark of the Wild rank 4 known")

-- 2. She takes the talent: Insect Swarm rank 1 in the spellbook, higher ranks appear
book[#book + 1] = {"Insect Swarm","Rank 1"}
changed()
a, u = Compute(34)
assert(not find(a, "Insect Swarm (Rank 1)") and find(a, "Insect Swarm (Rank 2)"), "with the talent, rank 2 is waiting")

-- 3. A trainer visit adds prices and nothing else
local ScanTrainer = upvalue(UlRemedy.TrainerPreviewDebug, "ScanTrainer")
if not ScanTrainer then
    local sched = upvalue(scripts.OnEvent, "ScheduleScan")
    ScanTrainer = sched and upvalue(sched, "ScanTrainer")
end
assert(ScanTrainer, "ScanTrainer reachable")
ScanTrainer()
local spells = UlRemedyForeverTrainerDB.classes.DRUID.spells
for k, rec in pairs(spells) do assert(rec.level > 0, "level 0 stored: " .. k) end
local a2, u2, list2 = Compute(34)
assert(list2, "trainer list after the visit")
assert(#a2 == #a and #u2 == #u, "a visit changes no line, only prices")
assert(find(a2, "Wrath (Rank 5)").cost == 4600 and find(a2, "Starfire (Rank 3)").cost == 7000, "prices from the visit")
assert(find(u2, "Starfire (Rank 4)").cost == 9000, "price of a coming rank")
assert(names(a2, "Mystery Druid Thing") + names(u2, "Mystery Druid Thing") == 0, "a trainer line the catalog does not know is not shown")
assert(names(a2, "Discolored Healing Potion") == 0, "potions not shown")

-- 4. She learns Wrath rank 5 away from our eyes: the spellbook changes, the line goes at once
book[#book + 1] = {"Wrath","Rank 5"}
changed()
local a3, u3 = Compute(34)
assert(not find(a3, "Wrath (Rank 5)") and find(u3, "Wrath (Rank 6)"), "learned rank disappears without a trainer visit")

-- 5. Another druid, level 10, fresh: Sofie's spellbook and visit do not leak
playerName, playerLevel = "Nyx", 10
book = { {"Wrath","Rank 1"}, {"Healing Touch","Rank 1"}, {"Mark of the Wild","Rank 1"} }
changed()
local a5, u5 = Compute(10)
assert(find(a5, "Wrath (Rank 2)") and find(a5, "Moonfire (Rank 1)"), "Nyx: low ranks waiting")
assert(not find(a5, "Wrath (Rank 1)"), "Nyx: starting rank known from the spellbook")
assert(find(u5, "Wrath (Rank 5)").cost == 4600, "Nyx: prices are shared per class")
for _, r in ipairs(a5) do assert(r.level <= 10, "Nyx: nothing above her level is available: " .. Label(r)) end

-- 6. The trainer's learned lines as a second opinion: a name the spellbook
--    does not hold, listed as learned by the trainer on this character
UlRemedyForeverTrainerDB.chars["Nyx-Realm"] = { class = "DRUID", learned = { Moonfire = 1 }, learnedBelow = {} }
local a6 = Compute(10)
assert(not find(a6, "Moonfire (Rank 1)") and find(a6, "Moonfire (Rank 2)"), "trainer-listed learned rank counts when the spellbook lacks the name")

UlRemedy.TrainerPreviewDebug()
UlRemedy.TrainerPreviewLevelTest(10)
print("trainer preview check: all assertions passed")
