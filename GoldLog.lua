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

local function Record(key)
    DB.chars[key] = DB.chars[key] or { days = {} }
    return DB.chars[key]
end

-- The character being played, now.
local function Note()
    if not (DB and Enabled()) then return end
    local key = UlRemedy.Inventory.MyKey()
    if not key then return end
    Record(key).days[DayOf(time())] = GetMoney() or 0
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
    local keys = {}
    if key == ALL then
        for _, rec in ipairs(GoldLog.Chars()) do keys[#keys + 1] = rec.key end
    else
        keys[1] = key
    end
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

function GoldLog.Debug()
    local say = function(text) print("  " .. text) end
    print(UlRemedy.name .. ": gold history " .. (Enabled() and "on" or "off (needs Gold History and Inventory Tracker)"))
    if not DB then return end
    local chars, points = 0, 0
    for _, rec in pairs(DB.chars) do
        chars = chars + 1
        for _ in pairs(rec.days) do points = points + 1 end
    end
    say(chars .. " characters, " .. points .. " day points, today is day " .. DayOf(time()) .. " (" .. GoldLog.DayText(DayOf(time())) .. ")")
    local s = GoldLog.Series(ALL)
    if s then say("total: " .. #s.values .. " days from " .. GoldLog.DayText(s.first) .. ", now " .. UlRemedy.MoneyText(s.values[#s.values])) end
end

local frame = CreateFrame("Frame", "UlRemedyGoldLogFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_MONEY")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= UlRemedy.name then return end
        UlRemedyForeverGoldDB = UlRemedyForeverGoldDB or {}
        DB = UlRemedyForeverGoldDB
        DB.chars = DB.chars or {}
    elseif event == "PLAYER_LOGIN" then
        -- After the tracker has filed the character and read its ruleset.
        C_Timer.After(3, function()
            local ok, err = pcall(function() Seed() Note() end)
            if not ok then print(UlRemedy.name .. ": gold history: " .. tostring(err)) end
        end)
    else
        pcall(Note)
    end
end)

function UlRemedy.RefreshGoldHistory()
    if DB and Enabled() then pcall(function() Seed() Note() end) end
    if UlRemedy.RefreshGoldWindow then UlRemedy.RefreshGoldWindow() end
end
