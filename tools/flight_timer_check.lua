-- Headless check of Flight Timer, run on the Mac with Homebrew Lua:
--
--     lua tools/flight_timer_check.lua .
--
-- Stubs the WoW API calls FlightTimer.lua touches and flies made-up
-- routes with a clock the test moves by hand: a first flight timed from
-- position, the speed and route time it leaves behind, the estimate and
-- the marks on a three-leg route, Request Stop, and a /reload in mid air.
-- The node IDs are real (Stormwind 2, Sentinel Hill 4, Lakeshire 5,
-- Darkshire 12), the speed is invented. Not shipped (tools/ is excluded).

local ROOT = arg[1] or "."
UlRemedy = { name = "UlRemedyForever", enabled = { flighttimer = true } }

local now, onTaxi, pos = 1000, false, { x = 0, y = 0 }
GetTime = function() return now end
GetServerTime = function() return 500000 + math.floor(now) end
UnitOnTaxi = function() return onTaxi end
UnitPosition = function() return pos.y, pos.x, 0, 0 end
UnitName = function() return "Tester" end
GetRealmName = function() return "Realm" end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
C_Timer = { After = function(_, fn) fn() end }
C_Map = { GetBestMapForUnit = function() return 1 end }
GetTaxiMapID = function() return 1 end
hooksecurefunc = function(name, hook)
    local orig = _G[name]
    _G[name] = function(...) orig(...) hook(...) end
end

-- A frame that accepts every call; scripts are kept so the test can run them.
local frames = {}
local function Widget()
    local w = { scripts = {}, shown = true, points = {} }
    return setmetatable(w, { __index = function(t, k)
        if k == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if k == "Show" then return function(self) self.shown = true end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "IsShown" then return function(self) return self.shown end end
        if k == "SetValue" then return function(self, v) self.value = v end end
        if k == "SetText" then return function(self, v) self.text = v end end
        if k == "SetPoint" then return function(self, ...) self.points[#self.points + 1] = { ... } end end
        if k == "ClearAllPoints" then return function(self) self.points = {} end end
        if k == "GetHeight" then return function() return 1000 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        if k == "CreateTexture" or k == "CreateFontString" then return function() return Widget() end end
        return function() end
    end })
end
CreateFrame = function(_, name)
    local w = Widget()
    if name then frames[name] = w end
    frames[#frames + 1] = w
    return w
end
UIParent = Widget()
GameTooltip = Widget()
GameTooltip.IsOwned = function() return false end

-- The flight map: slot 1 is where you stand (Stormwind).
local slots = {
    [1] = { nodeID = 2, name = "Stormwind", slotIndex = 1 },
    [2] = { nodeID = 4, name = "Sentinel Hill", slotIndex = 2 },
    [3] = { nodeID = 12, name = "Darkshire", slotIndex = 3 },
    [4] = { nodeID = 5, name = "Lakeshire", slotIndex = 4 },
}
local routes = {
    [2] = { { 1, 2 } },
    [4] = { { 1, 2 }, { 2, 3 }, { 3, 4 } },   -- Stormwind > Sentinel Hill > Darkshire > Lakeshire
}
C_TaxiMap = { GetAllTaxiNodes = function()
    local list = {}
    for _, n in pairs(slots) do list[#list + 1] = n end
    return list
end }
GetNumRoutes = function(slot) return routes[slot] and #routes[slot] or 0 end
TaxiGetNodeSlot = function(slot, i, source) return routes[slot][i][source and 1 or 2] end
TakeTaxiNode = function() end
TaxiRequestEarlyLanding = function() end

dofile(ROOT .. "/FlightRouteData.lua")
dofile(ROOT .. "/FlightTimer.lua")

local driver = frames.UlRemedyFlightTimerDriver
local events = frames[#frames]
events.scripts.OnEvent(events, "ADDON_LOADED", "UlRemedyForever")
local DB = UlRemedyForeverFlightTimeDB

local failed = 0
local function ok(what, cond, detail)
    if not cond then
        failed = failed + 1
        print("FAIL " .. what .. (detail and (": " .. tostring(detail)) or ""))
    end
end
local function near(what, got, want, tol)
    ok(what, type(got) == "number" and math.abs(got - want) <= tol, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- Moves the clock in steps of 0.1 s; while in the air the character
-- moves along x at the given speed.
local function fly(seconds, speed)
    for _ = 1, math.floor(seconds * 10 + 0.5) do
        now = now + 0.1
        if onTaxi and speed then pos.x = pos.x + speed * 0.1 end
        if driver.shown then driver.scripts.OnUpdate(driver, 0.1) end
    end
end
local function bar() return frames.UlRemedyFlightTimerBar end

local L = UlRemedy.FLIGHT_LEGS
local SPEED = 30
local leg = L[2][4]

-- 0. First flight ever is stopped early: the speed read from position
-- is kept as a stand-in, the route time is not.
TakeTaxiNode(4)
onTaxi = true
fly(6, SPEED)
TaxiRequestEarlyLanding()
fly(10, SPEED)
onTaxi = false
fly(0.2)
near("0 stand-in speed kept", DB.speed, SPEED, 0.2)
ok("0 no route time from a stopped flight", next(DB.routes) == nil)
ok("0 stand-in does not count as a sample", (DB.speedN or 0) == 0)
DB.speed = nil

-- 1. First flight ever, one leg: no time known, speed read from position.
TakeTaxiNode(2)
fly(0.5)
ok("1 no bar before takeoff", bar() == nil or not bar().shown)
onTaxi = true
fly(1, SPEED)
ok("1 bar shown in the air", bar() and bar().shown)
ok("1 counts up while nothing is known", bar().time.text and bar().time.text:find("flown"), bar().time.text)
fly(4, SPEED)
ok("1 estimate once the speed is read", bar().time.text and bar().time.text:sub(1, 1) == "~", bar().time.text)
fly(leg / SPEED - 5.1, SPEED)
onTaxi = false
fly(0.2)
ok("1 bar hidden after landing", not bar().shown)
near("1 route time remembered", DB.routes["2-4"], leg / SPEED, 0.3)
near("1 speed learned", DB.speed, SPEED, 0.2)
ok("1 nothing left as active", next(DB.active) == nil)

-- 2. Three legs: estimated from length, two marks, time counts down.
local total = L[2][4] + L[4][12] + L[12][5]
TakeTaxiNode(4)
onTaxi = true
fly(1, SPEED)
ok("2 label is the destination", bar().label.text == "Lakeshire", bar().label.text)
ok("2 two marks shown", bar().marks[1].shown and bar().marks[2].shown and bar().marks[3] == nil)
near("2 first mark where the first leg ends", bar().marks[1].points[1][4], L[2][4] / total * 278, 0.5)
near("2 fill follows the clock", bar().fill.value, 1.1 / (total / DB.speed), 0.01)

-- 3. Request Stop during the first leg: lands at Sentinel Hill.
TaxiRequestEarlyLanding()
fly(0.3, SPEED)
ok("3 label names the landing stop", bar().label.text == "Landing: Sentinel Hill", bar().label.text)
ok("3 the rest of the route is dimmed", bar().dim.shown)
local routesBefore = 0
for _ in pairs(DB.routes) do routesBefore = routesBefore + 1 end
fly(L[2][4] / SPEED - 1.3, SPEED)
onTaxi = false
fly(0.2)
local routesAfter = 0
for _ in pairs(DB.routes) do routesAfter = routesAfter + 1 end
ok("3 a stopped flight teaches nothing", routesAfter == routesBefore)
near("3 speed untouched", DB.speed, SPEED, 0.2)

-- 4. Request Stop on the last leg changes nothing on the bar.
TakeTaxiNode(4)
onTaxi = true
fly((L[2][4] + L[4][12]) / SPEED + 5, SPEED)
TaxiRequestEarlyLanding()
fly(0.3, SPEED)
ok("4 still flying to the destination", bar().label.text == "Lakeshire", bar().label.text)
ok("4 nothing dimmed", not bar().dim.shown)

-- 5. /reload in mid air: the saved flight comes back with the time gone.
local saved = DB.active["Tester-Realm"]
ok("5 flight saved at takeoff", saved ~= nil and #saved.stops == 4)
local elapsedBefore = now - (now - ((L[2][4] + L[4][12]) / SPEED + 5.3))
for k in pairs(frames) do frames[k] = nil end
dofile(ROOT .. "/FlightTimer.lua")
driver = frames.UlRemedyFlightTimerDriver
events = frames[#frames]
events.scripts.OnEvent(events, "ADDON_LOADED", "UlRemedyForever")
events.scripts.OnEvent(events, "PLAYER_ENTERING_WORLD")
ok("5 bar back after reload", bar() and bar().shown)
near("5 fill picks up where it was", bar().fill.value, elapsedBefore / (total / DB.speed), 0.02)
fly(3, SPEED)
onTaxi = false
fly(0.2)
ok("5 a restored flight teaches nothing", DB.routes["2-4-12-5"] == nil)
ok("5 active cleared on landing", DB.active["Tester-Realm"] == nil)

-- 6. A full three-leg flight is remembered, and used the next time.
TakeTaxiNode(4)
onTaxi = true
fly(100, SPEED)
onTaxi = false
fly(0.2)
near("6 route time remembered", DB.routes["2-4-12-5"], 100, 0.3)
near("6 several legs do not move a measured speed", DB.speed, SPEED, 0.2)
TakeTaxiNode(4)
onTaxi = true
fly(1, SPEED)
ok("6 measured time shown without the tilde", bar().time.text == "1:39", bar().time.text)
onTaxi = false
fly(0.2)

-- 7. Turned off: a click does nothing.
UlRemedy.enabled.flighttimer = false
UlRemedy.RefreshFlightTimer()
TakeTaxiNode(2)
onTaxi = true
fly(1, SPEED)
ok("7 no bar when the feature is off", not bar().shown)
onTaxi = false

-- 8. The diagnostics and the example bar run without error.
UlRemedy.enabled.flighttimer = true
local quiet = print
print = function() end
local ran, err = pcall(function()
    UlRemedy.FlightTimerCommand("")
    UlRemedy.FlightTimerCommand(" show")
    fly(1)
    UlRemedy.FlightTimerCommand("")
    UlRemedy.FlightTimerCommand("show")
    UlRemedy.FlightTimerCommand("reset")
end)
print = quiet
ok("8 commands run", ran, err)
ok("8 example bar hidden again", not bar().shown)

if failed == 0 then print("flight_timer_check: all checks passed") else print(failed .. " check(s) failed") os.exit(1) end
