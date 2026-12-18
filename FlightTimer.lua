-- Flight Timer: a bar with how long the flight has left, and a mark for
-- every flight master the route passes, which is where Request Stop sets
-- you down.
--
-- The client has no API for how long a flight takes, so the time is put
-- together from three things:
--
--   1. The route. When a destination is clicked, the taxi API says which
--      flight masters the route passes (GetNumRoutes and TaxiGetNodeSlot,
--      the calls Blizzard's own flight map draws its lines from).
--   2. The length of each leg, in yards, from the client's own path data
--      (FlightRouteData.lua, generated from DB2).
--   3. A flight speed measured on this account's own flights. Nothing is
--      assumed about it: the first flight is timed, and until a speed is
--      known it is read from how fast the character moves.
--
-- A route flown to the end is remembered with the time it really took,
-- and that time is used the next time instead of the estimate.
--
-- What it does not do: show times on the flight map before a destination
-- is picked, or time rides that do not start at a flight master's map
-- (quest rides), since their route is not known.

local LEGS = UlRemedy.FLIGHT_LEGS or {}

local BAR_W, BAR_H = 280, 20
local INSET = 1
local FROM_TOP = 0.05          -- default place: this far down the screen, centered
local PENDING_WINDOW = 15      -- seconds a clicked destination waits for takeoff
local SAMPLE_EVERY = 0.5       -- seconds between position samples
local SPEED_WINDOW = 3         -- seconds a speed sample spans
local SPEED_SAMPLES = 10       -- flights the remembered speed is averaged over
local MIN_SPEED, MAX_SPEED = 5, 150   -- yards per second; outside this a sample is noise
local TEXT_EVERY = 0.2

local DB                 -- UlRemedyForeverFlightTimeDB (account)
local bar                -- the frame, built on first use
local flight             -- the flight in the air, or nil
local pending            -- a clicked destination waiting for takeoff
local snapshot = {}      -- taxi slot -> stops, read when the flight map opens
local lastError
local positionSeen = false   -- the client has given a usable position in flight

local driver = CreateFrame("Frame", "UlRemedyFlightTimerDriver")
driver:Hide()

local function Enabled()
    return UlRemedy.enabled.flighttimer and DB ~= nil
end

local function CharKey()
    -- GetRealmName gave an empty string on Forever (seen 18.12.2026), so
    -- the normalized name goes first, as in the other modules.
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if not realm or realm == "" then
        realm = ((GetRealmName and GetRealmName()) or ""):gsub("%s+", "")
    end
    return (UnitName("player") or "?") .. "-" .. realm
end

local function FormatTime(seconds)
    seconds = math.floor(math.max(0, seconds) + 0.5)
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

------------------------------------------------------------------------
-- Route: which flight masters a destination is flown through
------------------------------------------------------------------------

local function NodesBySlot()
    local bySlot = {}
    if not C_TaxiMap or not C_TaxiMap.GetAllTaxiNodes then return bySlot end
    local mapID = (GetTaxiMapID and GetTaxiMapID()) or C_Map.GetBestMapForUnit("player")
    if not mapID then return bySlot end
    local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
    if ok and type(nodes) == "table" then
        for _, n in ipairs(nodes) do
            if n.slotIndex then bySlot[n.slotIndex] = n end
        end
    end
    return bySlot
end

-- The stops of the route to a slot, first the flight master you stand
-- at, last the destination: { { id =, name = }, ... }. Nil when the
-- client gives no route or its legs do not join up.
local function RouteForSlot(slot, bySlot)
    if not GetNumRoutes or not TaxiGetNodeSlot then return nil end
    local count = GetNumRoutes(slot)
    if type(count) ~= "number" or count < 1 or count > 50 then return nil end
    local legs = {}
    for i = 1, count do
        local from = bySlot[TaxiGetNodeSlot(slot, i, true)]
        local to = bySlot[TaxiGetNodeSlot(slot, i, false)]
        if not from or not to or not from.nodeID or not to.nodeID then return nil end
        legs[i] = { from = from, to = to }
    end
    local stops = { { id = legs[1].from.nodeID, name = legs[1].from.name } }
    for i, leg in ipairs(legs) do
        if leg.from.nodeID ~= stops[#stops].id then return nil end
        stops[#stops + 1] = { id = leg.to.nodeID, name = leg.to.name }
    end
    return stops
end

local function TakeSnapshot()
    snapshot = {}
    local bySlot = NodesBySlot()
    for slot in pairs(bySlot) do
        local ok, stops = pcall(RouteForSlot, slot, bySlot)
        if ok and stops then snapshot[slot] = stops end
    end
end

------------------------------------------------------------------------
-- A flight: lengths, marks and how long it takes
------------------------------------------------------------------------

-- cum[i] is how many yards have been flown on arrival at stop i. When a
-- leg's length is not in the data, the route has no total and no marks.
local function NewFlight(stops, name)
    local f = { stops = stops, name = name or stops[#stops].name or "?", landing = #stops }
    local ids, cum, total = {}, {}, 0
    for i, stop in ipairs(stops) do
        if not stop.id then ids = nil end
        if ids then ids[i] = stop.id end
        if i > 1 and total then
            local from = LEGS[stops[i - 1].id or 0]
            local len = from and from[stop.id or 0]
            if len then
                total = total + len
                cum[i] = total
            else
                total = nil
            end
        end
    end
    if ids and #ids > 1 then f.key = table.concat(ids, "-") end
    if total and total > 0 then
        f.total, f.cum = total, cum
    end
    return f
end

-- Measured time for this exact route first, else length over speed.
local function ResolveDuration(f)
    local measured = f.key and DB.routes[f.key]
    if measured then
        f.duration, f.source = measured, "measured"
    elseif f.total and DB.speed then
        f.duration, f.source = f.total / DB.speed, "estimate"
    end
end

-- Share of the route flown on arrival at stop i, or nil when unknown.
local function Fraction(f, i)
    if i == #f.stops then return 1 end
    return f.cum and f.cum[i] and f.cum[i] / f.total or nil
end

-- Where the bar ends: the destination, or the stop an early landing
-- was asked for.
local function EndFraction(f)
    return (f.early and f.landing and Fraction(f, f.landing)) or 1
end

local function SaveActive()
    if not DB or not flight or flight.demo then return end
    DB.active[CharKey()] = {
        stops = flight.stops, name = flight.name,
        started = GetServerTime() - math.floor(GetTime() - flight.start),
        early = flight.early, landing = flight.landing, requested = flight.requested,
    }
end

-- What a finished flight teaches. Only a flight flown to its end, timed
-- from takeoff and never asked to stop, counts.
local function Learn(f, seconds)
    if f.demo or f.restored or f.requested or not f.key or seconds < 5 then return end
    local old = DB.routes[f.key]
    DB.routes[f.key] = old and (old + seconds) / 2 or seconds

    if not f.total then return end
    local speed = f.total / seconds
    if speed < MIN_SPEED or speed > MAX_SPEED then return end
    if #f.stops == 2 then
        -- One leg: the length is exactly what was flown.
        local n = math.min((DB.speedN or 0) + 1, SPEED_SAMPLES)
        DB.speed = (DB.speed and n > 1) and (DB.speed + (speed - DB.speed) / n) or speed
        DB.speedN = n
    elseif (DB.speedN or 0) == 0 then
        -- Several legs may cut the corners at each stop, so this is only
        -- a stand-in until a single leg has been flown.
        DB.speed = speed
    end
end

------------------------------------------------------------------------
-- Speed from position, for the flights before any speed is known
------------------------------------------------------------------------

-- UnitPosition gives the position on the ground plane only. Distance
-- over the ground is never longer than the distance really flown, so the
-- fastest window seen is the closest to the true speed (level, straight).
local function SamplePosition(f, now)
    if not UnitPosition then return end
    local y, x = UnitPosition("player")
    if issecretvalue and (issecretvalue(x) or issecretvalue(y)) then return end
    if type(x) ~= "number" or type(y) ~= "number" then return end
    positionSeen = true
    DB.positionSeen = true   -- kept for /ur ft and for reading the saved file

    local samples = f.samples
    if not samples then
        samples = {}
        f.samples = samples
    end
    samples[#samples + 1] = { t = now, x = x, y = y }
    local oldest = samples[1]
    while #samples > 2 and now - samples[2].t >= SPEED_WINDOW do
        table.remove(samples, 1)
        oldest = samples[1]
    end
    local dt = now - oldest.t
    if dt < SPEED_WINDOW then return end
    local dx, dy = x - oldest.x, y - oldest.y
    local speed = math.sqrt(dx * dx + dy * dy) / dt
    if speed >= MIN_SPEED and speed <= MAX_SPEED and speed > (f.liveSpeed or 0) then
        f.liveSpeed = speed
        f.duration, f.source = f.total / speed, "estimate"
    end
end

------------------------------------------------------------------------
-- The bar
------------------------------------------------------------------------

local function Place()
    bar:ClearAllPoints()
    local pos = DB and DB.pos
    if pos then
        bar:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        bar:SetPoint("TOP", UIParent, "TOP", 0, -math.floor(UIParent:GetHeight() * FROM_TOP))
    end
end

local function ShowTooltip(self)
    local f = flight
    if not f then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM", 0, -4)
    GameTooltip:SetText("Flight to " .. f.name)
    local elapsed = GetTime() - f.start
    local stopsBetween = #f.stops - 2
    for i = 2, #f.stops do
        local stop = f.stops[i]
        local frac = Fraction(f, i)
        local left = (f.duration and frac) and (frac * f.duration - elapsed) or nil
        local when
        if left == nil then
            when = ""
        elseif left <= 0 and i < #f.stops then
            when = "passed"
        else
            when = FormatTime(left)
        end
        local landsHere = f.early and f.landing == i
        local r, g, b = 0.8, 0.8, 0.8
        if landsHere then r, g, b = 1, 0.82, 0 elseif when == "passed" then r, g, b = 0.5, 0.5, 0.5 end
        GameTooltip:AddDoubleLine((landsHere and "Landing: " or "") .. (stop.name or "?"), when, r, g, b, r, g, b)
    end
    if f.source == "measured" then
        GameTooltip:AddLine("Timed on an earlier flight of this route.", 0.6, 0.6, 0.6, true)
    elseif f.source == "estimate" then
        GameTooltip:AddLine("Estimated from the length of the route. This flight is being timed.", 0.6, 0.6, 0.6, true)
    else
        GameTooltip:AddLine("First time: this flight is being timed.", 0.6, 0.6, 0.6, true)
    end
    if stopsBetween > 0 and not f.early then
        GameTooltip:AddLine("Request Stop lands at the next mark.", 0.4, 0.8, 1, true)
    end
    GameTooltip:AddLine("Drag to move.", 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function Create()
    local f = CreateFrame("Frame", "UlRemedyFlightTimerBar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(BAR_W, BAR_H)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint(1)
        if point and DB then DB.pos = { point, relPoint, x, y } end
    end)
    f:SetScript("OnEnter", ShowTooltip)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        f:SetBackdropColor(0, 0, 0, 0.72)
        f:SetBackdropBorderColor(0.35, 0.35, 0.35, 0.9)
    end

    local fill = CreateFrame("StatusBar", nil, f)
    fill:SetPoint("TOPLEFT", INSET, -INSET)
    fill:SetPoint("BOTTOMRIGHT", -INSET, INSET)
    fill:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    fill:SetStatusBarColor(0.25, 0.55, 0.9)
    fill:SetMinMaxValues(0, 1)
    fill:SetValue(0)
    f.fill = fill

    -- Marks and text sit on a frame above the fill.
    local top = CreateFrame("Frame", nil, f)
    top:SetAllPoints(fill)
    top:SetFrameLevel(fill:GetFrameLevel() + 1)
    f.top = top
    f.marks = {}

    -- Darkens the part of the route that will not be flown after an
    -- early landing was asked for.
    f.dim = top:CreateTexture(nil, "ARTWORK")
    f.dim:SetColorTexture(0, 0, 0, 0.6)
    f.dim:Hide()

    f.time = top:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.time:SetPoint("RIGHT", -5, 0)
    f.time:SetJustifyH("RIGHT")
    f.label = top:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.label:SetPoint("LEFT", 5, 0)
    f.label:SetPoint("RIGHT", f.time, "LEFT", -6, 0)
    f.label:SetJustifyH("LEFT")
    f.label:SetWordWrap(false)

    bar = f
    Place()
end

local function Ensure()
    if bar then return true end
    local ok, err = pcall(Create)
    if not ok then
        lastError = err
        print(UlRemedy.name .. ": Flight Timer bar could not be built: " .. tostring(err))
    end
    return bar ~= nil
end

-- One mark per flight master passed on the way, and the dimmed stretch.
local function LayoutMarks()
    local f = flight
    local width = BAR_W - 2 * INSET
    local used = 0
    for i = 2, #f.stops - 1 do
        local frac = Fraction(f, i)
        if frac then
            used = used + 1
            local mark = bar.marks[used]
            if not mark then
                mark = bar.top:CreateTexture(nil, "OVERLAY")
                mark:SetWidth(2)
                bar.marks[used] = mark
            end
            local landsHere = f.early and f.landing == i
            if landsHere then
                mark:SetColorTexture(1, 0.82, 0, 1)
            else
                mark:SetColorTexture(1, 1, 1, 0.85)
            end
            mark:ClearAllPoints()
            mark:SetPoint("TOP", bar.top, "TOPLEFT", frac * width, 0)
            mark:SetPoint("BOTTOM", bar.top, "BOTTOMLEFT", frac * width, 0)
            mark:Show()
        end
    end
    for i = used + 1, #bar.marks do bar.marks[i]:Hide() end

    local endFrac = EndFraction(f)
    if endFrac < 1 then
        bar.dim:ClearAllPoints()
        bar.dim:SetPoint("TOPLEFT", bar.top, "TOPLEFT", endFrac * width + 1, 0)
        bar.dim:SetPoint("BOTTOMRIGHT", bar.top, "BOTTOMRIGHT", 0, 0)
        bar.dim:Show()
    else
        bar.dim:Hide()
    end
end

local function Render(now, withText)
    local f = flight
    local elapsed = now - f.start
    if f.duration then
        local endFrac = EndFraction(f)
        bar.fill:SetValue(math.min(elapsed / f.duration, endFrac))
        if withText then
            local left = endFrac * f.duration - elapsed
            bar.time:SetText((f.source == "estimate" and "~" or "") .. FormatTime(left))
        end
    else
        -- No time known yet: the bar stays empty and the clock counts up.
        bar.fill:SetValue(0)
        if withText then bar.time:SetText(FormatTime(elapsed) .. " flown") end
    end
    if withText then
        local label = f.name
        if f.early then
            local stop = f.landing and f.stops[f.landing]
            label = stop and ("Landing: " .. (stop.name or "?")) or "Landing at the next stop"
        end
        bar.label:SetText(label)
        if GameTooltip:IsOwned(bar) then ShowTooltip(bar) end
    end
end

------------------------------------------------------------------------
-- Takeoff, early landing, landing
------------------------------------------------------------------------

local function Stop()
    flight = nil
    if not pending then driver:Hide() end
    if bar then bar:Hide() end
    if DB then DB.active[CharKey()] = nil end
end

local function Begin(f, start)
    if not Ensure() then return end
    flight = f
    f.start = start or GetTime()
    f.nextSample, f.nextText = 0, 0
    if not f.duration then ResolveDuration(f) end
    LayoutMarks()
    bar:Show()
    Render(GetTime(), true)
    driver:Show()
    SaveActive()
end

local function Land()
    local f = flight
    if not f then return end
    local seconds = GetTime() - f.start
    Stop()
    -- A speed read from position is kept as a stand-in (speedN stays 0),
    -- so a first flight that was stopped early still leaves an estimate
    -- for the next one. The first flight flown to its end replaces it.
    if not DB.speed and f.liveSpeed and not f.demo then DB.speed = f.liveSpeed end
    Learn(f, seconds)
end

-- Request Stop sets you down at the next flight master on the route.
-- Which one that is follows from how far the flight has come, so right
-- at a mark the guess can be one stop off.
local function OnEarlyLanding()
    local f = flight
    if not f or f.demo or f.requested then return end
    f.requested = true
    if #f.stops > 2 then
        if f.duration and f.cum then
            local progress = (GetTime() - f.start) / f.duration
            for i = 2, #f.stops - 1 do
                if f.cum[i] / f.total > progress then
                    f.early, f.landing = true, i
                    break
                end
            end
        else
            f.early, f.landing = true, nil
        end
    end
    if f.early and bar then
        LayoutMarks()
        Render(GetTime(), true)
    end
    SaveActive()
end

local function OnTakeTaxiNode(slot)
    if not Enabled() or type(slot) ~= "number" then return end
    local bySlot = NodesBySlot()
    local ok, stops = pcall(RouteForSlot, slot, bySlot)
    if not ok or not stops then stops = snapshot[slot] end
    local name = (bySlot[slot] and bySlot[slot].name) or (TaxiNodeName and TaxiNodeName(slot)) or nil
    if not stops then
        -- The route is unknown: the bar still shows the destination and
        -- how long you have been in the air.
        stops = { {}, { name = name } }
    end
    pending = { flight = NewFlight(stops, name), deadline = GetTime() + PENDING_WINDOW }
    driver:Show()
end

local function Tick(now)
    if pending then
        if UnitOnTaxi("player") then
            local f = pending.flight
            pending = nil
            Begin(f)
        elseif now > pending.deadline then
            pending = nil
            if not flight then driver:Hide() end
        end
        return
    end

    local f = flight
    if not f then
        driver:Hide()
        return
    end
    if f.demo then
        if now - f.start >= f.duration then Stop() return end
    elseif not UnitOnTaxi("player") then
        Land()
        return
    end

    if not f.demo and f.total and not DB.speed and f.source ~= "measured" and now >= f.nextSample then
        f.nextSample = now + SAMPLE_EVERY
        SamplePosition(f, now)
    end
    local withText = now >= f.nextText
    if withText then f.nextText = now + TEXT_EVERY end
    Render(now, withText)
end

-- The client hides Lua errors by default, so catch our own, say so once
-- and take the bar down instead of erroring every frame.
driver:SetScript("OnUpdate", function()
    local ok, err = pcall(Tick, GetTime())
    if not ok then
        if err ~= lastError then
            lastError = err
            print(UlRemedy.name .. ": Flight Timer error: " .. tostring(err))
        end
        pending = nil
        pcall(Stop)
        driver:Hide()
    end
end)

-- After a /reload or a loading screen in mid air: pick the flight up
-- again from what was saved at takeoff. The server clock only counts
-- whole seconds, so such a flight is shown but not learned from.
local function Restore()
    if not DB then return end
    local key = CharKey()
    local saved = DB.active[key]
    if flight or not saved then return end
    if not Enabled() or not UnitOnTaxi("player") or type(saved.stops) ~= "table" or #saved.stops < 2 then
        DB.active[key] = nil
        return
    end
    local elapsed = GetServerTime() - (saved.started or 0)
    local f = NewFlight(saved.stops, saved.name)
    ResolveDuration(f)
    if elapsed < 0 or elapsed > (f.duration or 1800) + 120 then
        DB.active[key] = nil
        return
    end
    f.restored = true
    f.requested = saved.requested
    f.early = saved.early
    if saved.early then f.landing = saved.landing end
    Begin(f, GetTime() - elapsed)
end

------------------------------------------------------------------------
-- Toggle, chat commands
------------------------------------------------------------------------

function UlRemedy.RefreshFlightTimer()
    if not UlRemedy.enabled.flighttimer then
        pending = nil
        if flight then Stop() end
        driver:Hide()
    end
end

-- /ur ft show: a made-up flight of 40 seconds, to see the bar and drag
-- it into place without finding a flight master first.
local function Demo()
    if not DB then return end
    if flight and not flight.demo then
        print(UlRemedy.name .. ": you are in the air, the bar on screen is the real one.")
        return
    end
    if flight then Stop() return end
    local f = {
        demo = true, name = "Example destination", landing = 4,
        stops = { { name = "Here" }, { name = "First stop" }, { name = "Second stop" }, { name = "Example destination" } },
        total = 100, cum = { [2] = 30, [3] = 65, [4] = 100 },
        duration = 40, source = "estimate",
    }
    Begin(f)
    print(UlRemedy.name .. ": Flight Timer example bar for 40 seconds. Drag it where you want it; /ur ft show again hides it.")
end

function UlRemedy.FlightTimerCommand(arg)
    arg = strtrim(arg or ""):lower()
    if arg == "show" then
        Demo()
        return
    end
    if arg == "reset" then
        if DB then DB.pos = nil end
        if bar then Place() end
        print(UlRemedy.name .. ": Flight Timer bar is back at its default place.")
        return
    end
    if arg == "forget" then
        if DB then
            DB.routes, DB.speed, DB.speedN = {}, nil, nil
        end
        print(UlRemedy.name .. ": Flight Timer forgot its measured speed and route times.")
        return
    end

    local legs, routes = 0, 0
    for _, to in pairs(LEGS) do
        for _ in pairs(to) do legs = legs + 1 end
    end
    if DB then
        for _ in pairs(DB.routes) do routes = routes + 1 end
    end
    print(string.format("|cffffcc00%s|r Flight Timer: enabled %s, %d legs in the data, %d route(s) timed",
        UlRemedy.name, tostring(UlRemedy.enabled.flighttimer), legs, routes))
    print(string.format("  speed: %s yd/s from %d single-leg flight(s); position in flight seen: %s",
        DB and DB.speed and string.format("%.2f", DB.speed) or "not measured yet", DB and DB.speedN or 0, tostring(positionSeen)))
    print(string.format("  hooks: TakeTaxiNode %s, TaxiRequestEarlyLanding %s, GetNumRoutes %s, on taxi now: %s",
        tostring(TakeTaxiNode ~= nil), tostring(TaxiRequestEarlyLanding ~= nil), tostring(GetNumRoutes ~= nil),
        tostring(UnitOnTaxi("player"))))
    local f = flight or (pending and pending.flight)
    if f then
        local names = {}
        for i, stop in ipairs(f.stops) do
            names[i] = string.format("%s (%s)", stop.name or "?", tostring(stop.id))
        end
        print("  " .. (flight and "in the air" or "waiting for takeoff") .. ": " .. table.concat(names, " > "))
        print(string.format("  route %s, %s yd, time %s (%s), live speed %s, asked to stop: %s, restored: %s",
            tostring(f.key), tostring(f.total), f.duration and FormatTime(f.duration) or "unknown", tostring(f.source),
            f.liveSpeed and string.format("%.2f", f.liveSpeed) or "none", tostring(f.requested == true), tostring(f.restored == true)))
    else
        print("  no flight in progress")
    end
    print("  last error: " .. tostring(lastError))
    print("  /ur ft show: example bar to drag into place. /ur ft reset: default place. /ur ft forget: drop measured times.")
end

------------------------------------------------------------------------
-- Events and hooks
------------------------------------------------------------------------

-- Secure hooks: they run after Blizzard's own function and leave its
-- buttons untouched.
if TakeTaxiNode then hooksecurefunc("TakeTaxiNode", OnTakeTaxiNode) end
if TaxiRequestEarlyLanding then hooksecurefunc("TaxiRequestEarlyLanding", OnEarlyLanding) end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("TAXIMAP_OPENED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= UlRemedy.name then return end
        self:UnregisterEvent("ADDON_LOADED")
        if type(UlRemedyForeverFlightTimeDB) ~= "table" then UlRemedyForeverFlightTimeDB = {} end
        DB = UlRemedyForeverFlightTimeDB
        if type(DB.routes) ~= "table" then DB.routes = {} end
        if type(DB.active) ~= "table" then DB.active = {} end
        -- A flight saved by a character that never came back to it.
        for key, saved in pairs(DB.active) do
            if type(saved) ~= "table" or GetServerTime() - (saved.started or 0) > 3600 then DB.active[key] = nil end
        end
    elseif event == "TAXIMAP_OPENED" then
        if Enabled() then
            local ok, err = pcall(TakeSnapshot)
            if not ok then lastError = err end
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- UnitOnTaxi is not always settled the moment the world loads.
        C_Timer.After(1, function()
            local ok, err = pcall(Restore)
            if not ok then lastError = err end
        end)
    end
end)
