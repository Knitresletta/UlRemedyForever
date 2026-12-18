-- Headless check of Mana Regen, run on the Mac with Homebrew Lua:
--
--     lua tools/mana_regen_check.lua .
--
-- Stubs the WoW API calls ManaRegen.lua touches and moves the clock by
-- hand: a spend starts the spark, a second spend starts it over, it is
-- gone after 5 seconds and a fade, full mana ends it, rage never starts
-- it, and when the mana number is secret a spell's cost is used instead.
-- All numbers are invented. Not shipped (tools/ is excluded).

local ROOT = arg[1] or "."
UlRemedy = { name = "UlRemedyForever", enabled = { manaregen = true } }

local now, mana, maxMana, powerType = 100, 1000, 1000, 0
local SECRET = {}
local secretPower = false
Enum = { PowerType = { Mana = 0, Rage = 1 } }
GetTime = function() return now end
issecretvalue = function(v) return v == SECRET end
UnitPowerType = function() return powerType end
UnitPower = function() return secretPower and SECRET or mana end
UnitPowerMax = function() return secretPower and SECRET or maxMana end
InCombatLockdown = function() return false end
local costs = { [1] = { { type = 0, cost = 50 } }, [2] = { { type = 1, cost = 10 } }, [3] = SECRET }
C_Spell = { GetSpellPowerCost = function(id) return costs[id] end }

local frames = {}
local function Widget()
    local w = { scripts = {}, shown = true }
    return setmetatable(w, { __index = function(_, k)
        if k == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if k == "Show" then return function(self) self.shown = true end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "IsVisible" then return function(self) return self.shown end end
        if k == "GetWidth" then return function() return 120 end end
        if k == "GetHeight" then return function() return 10 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        if k == "SetPoint" then return function(self, _, _, _, x) self.x = x end end
        if k == "SetAlpha" then return function(self, a) self.alpha = a end end
        if k == "CreateTexture" then return function() return Widget() end end
        return function() end
    end })
end
CreateFrame = function(_, name)
    local w = Widget()
    if name then frames[name] = w end
    frames[#frames + 1] = w
    return w
end
local manaBar = Widget()
PlayerFrame_GetManaBar = function() return manaBar end
UIParent = Widget()
PersonalResourceDisplayFrame = { PowerBar = Widget() }
PersonalResourceDisplayFrame.PowerBar.shown = false

dofile(ROOT .. "/ManaRegen.lua")
local events = frames[2]
local function fire(event, ...) events.scripts.OnEvent(events, event, "player", ...) end
-- Frames are made in file order: the driver, the event frame, then one
-- overlay per bar the first time a spark runs (player frame first).
local function overlay() return frames[3] end
local function prd() return frames[4] end
local function wait(seconds)
    for _ = 1, math.floor(seconds * 10 + 0.5) do
        now = now + 0.1
        local d = frames.UlRemedyManaRegenDriver
        if d.shown then d.scripts.OnUpdate(d, 0.1) end
    end
end
local function spend(amount)
    mana = mana - amount
    fire("UNIT_POWER_UPDATE", "MANA")
end

local failed = 0
local function ok(what, cond, detail)
    if not cond then
        failed = failed + 1
        print("FAIL " .. what .. (detail and (": " .. tostring(detail)) or ""))
    end
end

fire("PLAYER_ENTERING_WORLD")
ok("0 nothing shown at login", overlay() == nil)

-- 1. A spend starts the spark at the left, and it moves right.
spend(100)
wait(0.1)
ok("1 spark shown after a spend", overlay() and overlay().shown)
ok("1 none on the hidden personal resource display", prd() and not prd().shown)
wait(1)
PersonalResourceDisplayFrame.PowerBar.shown = true
wait(0.1)
ok("1 it joins in when that bar shows", prd().shown and math.abs(prd().spark.x - overlay().spark.x) < 0.01)
wait(1.3)
ok("1 half way after 2.5 s", math.abs(overlay().spark.x - 60) < 3, overlay().spark.x)

-- 2. A second spend starts it over.
spend(100)
wait(0.5)
ok("2 back near the left", overlay().spark.x < 15, overlay().spark.x)
wait(4.3)
ok("2 still shown just before 5 s", overlay().shown)
wait(0.3)
ok("2 at the right end while fading", overlay().shown and overlay().spark.x == 120, overlay().spark.x)
wait(0.5)
ok("2 gone after the fade", not overlay().shown)

-- 3. Mana coming back does not start it; reaching full ends it.
mana = mana + 30
fire("UNIT_POWER_UPDATE", "MANA")
ok("3 a gain starts nothing", not overlay().shown)
spend(10)
wait(1)
ok("3 running before full", overlay().shown)
mana = maxMana
fire("UNIT_POWER_UPDATE", "MANA")
ok("3 full mana ends the spark", not overlay().shown)

-- 4. Rage as the main bar: nothing.
powerType = 1
spend(10)
ok("4 no spark when the main bar is not mana", not overlay().shown)
powerType = 0

-- 5. Readable mana: a cast alone starts nothing (the drop does that).
fire("UNIT_SPELLCAST_SUCCEEDED", "cast", 1)
ok("5 cast ignored while mana is readable", not overlay().shown)

-- 6. Secret mana: the spell's cost decides.
secretPower = true
fire("UNIT_POWER_UPDATE", "MANA")
ok("6 a secret number starts nothing by itself", not overlay().shown)
fire("UNIT_SPELLCAST_SUCCEEDED", "cast", 2)
ok("6 a rage spell starts nothing", not overlay().shown)
fire("UNIT_SPELLCAST_SUCCEEDED", "cast", 1)
wait(0.1)
ok("6 a mana spell starts the spark", overlay().shown)
wait(6)
ok("6 and it ends", not overlay().shown)
fire("UNIT_SPELLCAST_SUCCEEDED", "cast", 3)
wait(0.1)
ok("6 a cost that cannot be read counts as a spend", overlay().shown)
wait(6)
secretPower = false

-- 7. Turned off: nothing, and a running spark is taken down.
spend(10)
wait(0.1)
ok("7 running before the toggle", overlay().shown and prd().shown)
UlRemedy.enabled.manaregen = false
UlRemedy.RefreshManaRegen()
ok("7 taken down when turned off", not overlay().shown and not prd().shown)
spend(10)
ok("7 no spark while off", not overlay().shown)
UlRemedy.enabled.manaregen = true

-- 8. The diagnostics run.
local quiet = print
print = function() end
local ran, err = pcall(UlRemedy.ManaRegenDebug)
print = quiet
ok("8 /ur mana runs", ran, err)

if failed == 0 then print("mana_regen_check: all checks passed") else print(failed .. " check(s) failed") os.exit(1) end
