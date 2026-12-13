-- Gold History, the record: what each character held at the end of each
-- day it was played, so GoldWindow.lua can draw gold over time.
--
-- Scope: one number per character per day (the gold on the character
-- when it was last seen that day). It does not know where gold came
-- from or went; Farm does that. Gold in the mail or in auctions is not
-- on the character and is not counted.
--
-- Depends on Inventory Tracker for the character list, names and
-- rulesets (UlRemedy.Inventory); writes UlRemedyForeverGoldDB only.
--
-- A day without a login has no point: the series carries the last known
-- value forward, so the line is flat there. The total for a ruleset is
-- the sum of those carried values, which is why it dips for a while when
-- gold is mailed between characters: it has left the sender, and the
-- receiver's number is from its last login.
--
-- The last 48 hours are also kept by the hour (rec.hours), for the 48
-- hour view and "this session": what the hour opened with and what it
-- closed with. Hour points older than 48 hours are dropped at login;
-- the day points are kept for good.

local GoldLog = {}
UlRemedy.GoldLog = GoldLog

local DB
local ALL = "*all"
GoldLog.ALL = ALL

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.goldhistory and UlRemedy.enabled.inventory
        and UlRemedy.Inventory ~= nil
end
GoldLog.Enabled = Enabled

-- The local calendar day as a running number, so days can be counted
-- between. Noon is used so a daylight-saving shift cannot move it.
local function DayOf(stamp)
    local t = date("*t", stamp)
    return math.floor(time({ year = t.year, month = t.month, day = t.day, hour = 12 }) / 86400)
end
function GoldLog.Today() return DayOf(time()) end
-- The date of a day number, as text.
function GoldLog.DayText(day) return date("%d.%m.%Y", day * 86400 + 43200) end

local HOURS_KEPT = 48
-- A stretch without any point this long ends a session. Playing past
-- midnight does not: "this session" is the evening, not the date.
local SESSION_GAP = 6

local function HourOf(stamp) return math.floor(stamp / 3600) end

local function Record(key)
    DB.chars[key] = DB.chars[key] or { days = {} }
    local rec = DB.chars[key]
    rec.hours = rec.hours or {}
    return rec
end

local function Prune()
    local oldest = HourOf(time()) - HOURS_KEPT
    for _, rec in pairs(DB.chars) do
        for hour in pairs(rec.hours or {}) do
            if hour < oldest then rec.hours[hour] = nil end
        end
    end
end

-- The character being played, now.
local function Note()
    if not (DB and Enabled()) then return end
    local key = UlRemedy.Inventory.MyKey()
    if not key then return end
    local rec = Record(key)
    local money = GetMoney() or 0
    rec.days[DayOf(time())] = money
    local hour = HourOf(time())
    local point = rec.hours[hour]
    if point then point.c = money else rec.hours[hour] = { o = money, c = money } end
    if GoldLog.OnChange then GoldLog.OnChange() end
end

-- Every character the tracker knows gets today's point the first time,
-- from the gold it was last seen with, so the total is whole from the
-- start and not only the character that happened to log in.
local function Seed()
    if not (DB and Enabled()) then return end
    local today = DayOf(time())
    for _, rec in ipairs(UlRemedy.Inventory.Chars()) do
        if rec.key and not DB.chars[rec.key] then
            Record(rec.key).days[today] = rec.money or 0
        end
    end
end

local Keys

-- One time: put right the zeros that 1.49.0 and 1.50.0 wrote at logout.
-- A point of 0 on a character the tracker last saw with gold is one of
-- those; it gets the tracker's number, which never came from logout.
local function RepairLogoutZeros()
    if DB.repairedLogoutZeros then return end
    DB.repairedLogoutZeros = true
    if not Enabled() then return end
    for _, tracked in ipairs(UlRemedy.Inventory.Chars()) do
        local rec = tracked.key and DB.chars[tracked.key]
        local money = tracked.money or 0
        if rec and money > 0 then
            for day, value in pairs(rec.days) do
                if value == 0 then rec.days[day] = money end
            end
            for _, point in pairs(rec.hours or {}) do
                if point.c == 0 then point.c = point.o > 0 and point.o or money end
                if point.o == 0 then point.o = point.c end
            end
        end
    end
end

local function Sorted(days)
    local list = {}
    for day in pairs(days) do list[#list + 1] = day end
    table.sort(list)
    return list
end

-- Characters a total covers: the ruleset of the one being played, and
-- those whose ruleset has not been read yet (as the tracker's own total).
function GoldLog.Chars()
    local out = {}
    if not (DB and UlRemedy.Inventory) then return out end
    for _, rec in ipairs(UlRemedy.Inventory.Chars()) do
        if UlRemedy.Inventory.Standing(rec) ~= "other" then out[#out + 1] = rec end
    end
    return out
end

-- The value per day from the first day to the last, for a character key
-- or GoldLog.ALL. Returns { first = day, values = { ... } } with one
-- value per day, or nil when there is nothing. span limits it to the
-- last span days.
function GoldLog.Series(key, span)
    if not DB then return nil end
    local keys = Keys(key)
    local today = DayOf(time())
    local first
    local sources = {}
    for _, k in ipairs(keys) do
        local rec = DB.chars[k]
        if rec then
            local list = Sorted(rec.days)
            if #list > 0 then
                sources[#sources + 1] = { days = rec.days, list = list }
                if not first or list[1] < first then first = list[1] end
            end
        end
    end
    if not first then return nil end
    local from = first
    if span and today - span + 1 > from then from = today - span + 1 end
    local values = {}
    for day = from, today do values[day - from + 1] = 0 end
    for _, src in ipairs(sources) do
        local last, i = nil, 1
        -- the value held going into the window
        while src.list[i] and src.list[i] < from do
            last = src.days[src.list[i]]
            i = i + 1
        end
        for day = from, today do
            if src.days[day] ~= nil then last = src.days[day] end
            if last then values[day - from + 1] = values[day - from + 1] + last end
        end
    end
    return { first = from, values = values, since = first }
end

function Keys(key)
    local keys = {}
    if key == ALL then
        for _, rec in ipairs(GoldLog.Chars()) do keys[#keys + 1] = rec.key end
    else
        keys[1] = key
    end
    return keys
end

-- What a character held at the end of an hour: the last hour point up to
-- it; before its first hour point, what that point opened with; with no
-- hour points at all (not played in 48 hours), its last day point.
local function AtHour(rec, hour)
    local best, first
    for h in pairs(rec.hours or {}) do
        if h <= hour and (not best or h > best) then best = h end
        if not first or h < first then first = h end
    end
    if best then return rec.hours[best].c end
    if first then return rec.hours[first].o end
    local day
    for d in pairs(rec.days) do
        if not day or d > day then day = d end
    end
    return day and rec.days[day] or nil
end

-- The last 48 hours, one value per hour, for a character key or
-- GoldLog.ALL. Same shape as Series, with unit = "hour".
function GoldLog.HourSeries(key)
    if not DB then return nil end
    local now = HourOf(time())
    local from = now - HOURS_KEPT + 1
    local values, any = {}, false
    for hour = from, now do values[hour - from + 1] = 0 end
    for _, k in ipairs(Keys(key)) do
        local rec = DB.chars[k]
        if rec then
            for hour = from, now do
                local v = AtHour(rec, hour)
                if v then
                    any = true
                    values[hour - from + 1] = values[hour - from + 1] + v
                end
            end
        end
    end
    if not any then return nil end
    return { first = from, values = values, unit = "hour" }
end

-- What a point of a series is called: the date, or the hour.
function GoldLog.PointText(series, i)
    if series.unit == "hour" then return date("%d.%m %H:00", (series.first + i - 1) * 3600) end
    return GoldLog.DayText(series.first + i - 1)
end

-- The change over the session being played: back from now to the last
-- stretch of SESSION_GAP hours without a point, on any of the characters
-- the key covers. Returns the change and the hour it started, or nil
-- when the last point is older than that (nothing played lately).
function GoldLog.Session(key)
    if not DB then return nil end
    local keys = Keys(key)
    local hours, seen = {}, {}
    for _, k in ipairs(keys) do
        local rec = DB.chars[k]
        for h in pairs(rec and rec.hours or {}) do
            if not seen[h] then
                seen[h] = true
                hours[#hours + 1] = h
            end
        end
    end
    if #hours == 0 then return nil end
    table.sort(hours)
    local now = HourOf(time())
    local start = hours[#hours]
    if now - start >= SESSION_GAP then return nil end
    for i = #hours - 1, 1, -1 do
        if start - hours[i] >= SESSION_GAP then break end
        start = hours[i]
    end
    local before, after = 0, 0
    for _, k in ipairs(keys) do
        local rec = DB.chars[k]
        if rec then
            after = after + (AtHour(rec, now) or 0)
            -- What it held going into the session: the hour before it
            -- started, or what its first hour in the session opened with.
            local point = rec.hours and rec.hours[start]
            local held
            local earlier = false
            for h in pairs(rec.hours or {}) do if h < start then earlier = true end end
            if earlier then
                held = AtHour(rec, start - 1)
            elseif point then
                held = point.o
            else
                held = AtHour(rec, start)
            end
            before = before + (held or 0)
        end
    end
    return after - before, start
end

function GoldLog.Debug()
    local say = function(text) print("  " .. text) end
    print(UlRemedy.name .. ": gold history " .. (Enabled() and "on" or "off (needs Gold History and Inventory Tracker)"))
    if not DB then return end
    local chars, points, hourPoints = 0, 0, 0
    for _, rec in pairs(DB.chars) do
        chars = chars + 1
        for _ in pairs(rec.days) do points = points + 1 end
        for _ in pairs(rec.hours or {}) do hourPoints = hourPoints + 1 end
    end
    local change, start = GoldLog.Session(ALL)
    say(hourPoints .. " hour points (kept " .. HOURS_KEPT .. " hours); this session: "
        .. (change and (UlRemedy.MoneyText(math.abs(change)) .. (change < 0 and " down" or " up") .. " since " .. date("%d.%m %H:00", start * 3600)) or "none"))
    say(chars .. " characters, " .. points .. " day points, today is day " .. DayOf(time()) .. " (" .. GoldLog.DayText(DayOf(time())) .. ")")
    local s = GoldLog.Series(ALL)
    if s then say("total: " .. #s.values .. " days from " .. GoldLog.DayText(s.first) .. ", now " .. UlRemedy.MoneyText(s.values[#s.values])) end
end

local frame = CreateFrame("Frame", "UlRemedyGoldLogFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_MONEY")
-- Not PLAYER_LOGOUT: GetMoney() is already 0 then. 1.49.0 and 1.50.0
-- wrote a point at logout, which set every character played to 0 gold
-- the moment it logged out and broke the totals (14.12.2026). Every
-- change of gold is noted as it happens, so nothing is lost without it.
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= UlRemedy.name then return end
        UlRemedyForeverGoldDB = UlRemedyForeverGoldDB or {}
        DB = UlRemedyForeverGoldDB
        DB.chars = DB.chars or {}
    elseif event == "PLAYER_LOGIN" then
        -- After the tracker has filed the character and read its ruleset.
        C_Timer.After(3, function()
            local ok, err = pcall(function() RepairLogoutZeros() Prune() Seed() Note() end)
            if not ok then print(UlRemedy.name .. ": gold history: " .. tostring(err)) end
        end)
    elseif event == "PLAYER_MONEY" then
        pcall(Note)
    end
end)

function UlRemedy.RefreshGoldHistory()
    if DB and Enabled() then pcall(function() Seed() Note() end) end
    if UlRemedy.RefreshGoldWindow then UlRemedy.RefreshGoldWindow() end
end
