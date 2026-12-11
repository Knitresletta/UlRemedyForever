-- Farm: what a farming session is worth. One session per character with a
-- clock, the coin and the items that landed in the bags, and their value
-- per hour. This file is the counting; FarmBar.lua is the bar that shows it.
--
-- What is counted comes from the chat, not from the loot window: the
-- client's own "You receive loot" and "You loot 3 Silver" lines are the
-- receipt that something really arrived. So a full bag, an item left on
-- the corpse and what a groupmate won are never counted, and your share
-- of group coin and a roll you won are. Quest rewards, vendor purchases
-- and crafted items have lines of their own and are left out. The lines
-- are matched with patterns built from the client's format strings
-- (LOOT_ITEM_SELF, YOU_LOOT_MONEY, GOLD_AMOUNT and their relatives), so
-- nothing is tied to English.
--
-- Value: items are stored by ID and count, and priced when shown. An item
-- is worth its auction price less the 5% cut when Auction Prices has one
-- that is at most a week old and higher than the vendor price, and its
-- vendor price otherwise. Without auction prices everything is vendor
-- price. An item the client has not cached yet counts as 0 until it has.
--
-- Clock: a session waits until the first loot, then ticks once a second.
-- It stops while the client flags you AFK and takes back the idle time
-- before the flag (at most five minutes, never past the last loot). Where
-- the client hides the AFK flag the last answer is kept. For the first
-- ten minutes the rate divides by ten minutes, so one lucky drop in
-- minute two is not a fortune per hour.
--
-- A session survives /reload, and a login within ten minutes of the last
-- tick. After a longer break a new one starts; the old one is gone (no
-- history yet). Kept in its own saved variable, UlRemedyForeverFarmDB.
--
-- Not here yet: kills, gathers, XP, value per source, past sessions.

local TICK_SECONDS = 1
local CONTINUE_SECONDS = 10 * 60     -- a login this soon after the last tick continues the session
local AFK_ROLLBACK_SECONDS = 5 * 60  -- the client flags AFK after about five idle minutes
local WARMUP_SECONDS = 10 * 60       -- below this the rate divides by this
local AH_CUT = 0.95
local AH_MAX_AGE = 7 * 24 * 60 * 60
local VALUE_CACHE_SECONDS = 1

local Farm = {}
UlRemedy.Farm = Farm

local db                 -- UlRemedyForeverFarmDB
local char               -- db.chars[guid]
local ticker
local lastTick           -- GetTime() of the last tick
local lastActivity       -- GetTime() of the last receipt
local afk = false
local recentTicks = {}   -- { at, dt }, for the AFK rollback
local lastError
local stats = { loot = 0, money = 0, unparsed = 0 }
local lootPatterns, moneyPatterns, coinPatterns
local cachedTotals, cachedAt

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.farm
end

local function Secret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function Report(what, err)
    err = tostring(err)
    if err == lastError then return end
    lastError = err
    print(UlRemedy.name .. ": Farm " .. what .. ": " .. err)
end

local function Changed()
    cachedTotals = nil
    if Farm.OnChange then pcall(Farm.OnChange) end
end

------------------------------------------------------------------------
-- Patterns from the client's format strings
------------------------------------------------------------------------

-- "You receive loot: %sx%d." -> "^You receive loot: (.+)x(%d+)%.$" and the
-- argument number of each capture ("%2$s" in some languages).
local function ToPattern(fmt, anchored)
    local order = {}
    for pos in fmt:gmatch("%%(%d*)%$?[sd]") do order[#order + 1] = tonumber(pos) or (#order + 1) end
    local p = fmt:gsub("%%%d+%$", "%%")
    p = p:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    p = p:gsub("%%s", "(.+)")
    p = p:gsub("%%d", "(%%d+)")
    return anchored and ("^" .. p .. "$") or p, order
end

-- The longer form first: "...: %sx%d." must be tried before "...: %s.".
local LOOT_STRINGS = { "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF" }
local MONEY_STRINGS = { "LOOT_MONEY_SPLIT_GUILD", "LOOT_MONEY_SPLIT", "YOU_LOOT_MONEY_GUILD", "YOU_LOOT_MONEY" }
local COIN_STRINGS = { { "GOLD_AMOUNT", 10000 }, { "SILVER_AMOUNT", 100 }, { "COPPER_AMOUNT", 1 } }

local function Build(names, anchored)
    local built = {}
    for _, name in ipairs(names) do
        local fmt = _G[name]
        if type(fmt) == "string" and not Secret(fmt) then
            local pattern, order = ToPattern(fmt, anchored)
            built[#built + 1] = { pattern = pattern, order = order, name = name }
        end
    end
    return built
end

local function BuildPatterns()
    lootPatterns = Build(LOOT_STRINGS, true)
    moneyPatterns = Build(MONEY_STRINGS, true)
    coinPatterns = {}
    for _, def in ipairs(COIN_STRINGS) do
        local fmt = _G[def[1]]
        if type(fmt) == "string" and not Secret(fmt) then
            coinPatterns[#coinPatterns + 1] = { pattern = (ToPattern(fmt, false)), mult = def[2] }
        end
    end
end

-- The format arguments of the first pattern that matches, in argument order.
local function Match(patterns, text)
    for _, p in ipairs(patterns) do
        local caps = { text:match(p.pattern) }
        if caps[1] then
            local args = {}
            for k, v in ipairs(caps) do args[p.order[k] or k] = v end
            return args
        end
    end
end

-- "1 Gold, 2 Silver, 3 Copper" -> 10203, nil when no coin word was found.
local function ParseCoin(text)
    local copper, found = 0, false
    for _, p in ipairs(coinPatterns) do
        local n = text:match(p.pattern)
        if n then
            copper = copper + tonumber(n) * p.mult
            found = true
        end
    end
    return found and copper or nil
end

------------------------------------------------------------------------
-- Session
------------------------------------------------------------------------

local function NewSession()
    return { started = false, paused = false, seconds = 0, coin = 0, items = {}, lastActive = time() }
end

local function Live()
    return char and char.live
end

-- "off", "waiting", "paused", "afk", or nil while the clock runs.
function Farm.State()
    local live = Live()
    if not Enabled() or not live then return "off" end
    if not live.started then return "waiting" end
    if live.paused then return "paused" end
    if afk then return "afk" end
    return nil
end

local function AddTime(dt)
    local live = Live()
    live.seconds = math.max(0, live.seconds + dt)
end

-- Take back the ticks after `since`.
local function RollBack(since)
    local removed = 0
    for i = #recentTicks, 1, -1 do
        local tick = recentTicks[i]
        if tick.at <= since then break end
        AddTime(-tick.dt)
        removed = removed + tick.dt
        recentTicks[i] = nil
    end
    return removed
end

local function CheckAFK()
    if not UnitIsAFK then return end
    local flag = UnitIsAFK("player")
    if Secret(flag) then return end      -- hidden here: keep the last answer
    local now = flag and true or false
    if now == afk then return end
    afk = now
    if afk then
        if Farm.State() == "afk" then
            RollBack(math.max(lastActivity or 0, GetTime() - AFK_ROLLBACK_SECONDS))
        end
    else
        lastTick = GetTime()             -- the gap is not farming time
    end
    Changed()
end

local function Tick()
    local live = Live()
    if not live then return end
    local now = GetTime()
    local dt = now - (lastTick or now)
    lastTick = now
    live.lastActive = time()
    CheckAFK()
    if dt <= 0 or Farm.State() then return end
    AddTime(dt)
    recentTicks[#recentTicks + 1] = { at = now, dt = dt }
    while recentTicks[1] and now - recentTicks[1].at > AFK_ROLLBACK_SECONDS + 10 do
        table.remove(recentTicks, 1)
    end
    Changed()
end

-- A receipt arrived. Returns the session to book it in, or nil while
-- paused. The first one starts the clock; any one ends an AFK.
local function Receive()
    local live = Live()
    if not Enabled() or not live then return nil end
    local now = GetTime()
    lastActivity = now
    if live.paused then return nil end
    if not live.started then
        live.started = true
        live.startTime = time()
        lastTick = now
    end
    if afk then
        afk = false
        lastTick = now
    end
    return live
end

function Farm.TogglePause()
    local live = Live()
    if not live or not Enabled() then return end
    Tick()                               -- credit the time up to now, skip the gap after
    live.paused = not live.paused
    lastTick = GetTime()
    Changed()
end

function Farm.NewSession()
    if not char then return end
    char.live = NewSession()
    recentTicks = {}
    lastTick = GetTime()
    Changed()
end

------------------------------------------------------------------------
-- Receipts
------------------------------------------------------------------------

local function OnChatLoot(text)
    if type(text) ~= "string" or Secret(text) then return end
    if text:find("|HlootHistory:", 1, true) then return end   -- roll chatter, never a receipt
    local args = Match(lootPatterns, text)
    if not args then return end                               -- someone else's line, a reward, a purchase
    local itemID = type(args[1]) == "string" and tonumber(args[1]:match("item:(%d+)"))
    if not itemID then
        stats.unparsed = stats.unparsed + 1
        return
    end
    local live = Receive()
    if not live then return end
    live.items[itemID] = (live.items[itemID] or 0) + (tonumber(args[2]) or 1)
    stats.loot = stats.loot + 1
    Changed()
end

local function OnChatMoney(text)
    if type(text) ~= "string" or Secret(text) then return end
    local args = Match(moneyPatterns, text)
    if not args then return end
    local copper = type(args[1]) == "string" and ParseCoin(args[1])
    if not copper then
        stats.unparsed = stats.unparsed + 1
        return
    end
    local live = Receive()
    if not live then return end
    live.coin = live.coin + copper
    stats.money = stats.money + 1
    Changed()
end

------------------------------------------------------------------------
-- Value
------------------------------------------------------------------------

-- Copper per unit and where it came from: "ah", "vendor", or nil while the
-- client does not know the item yet.
local function UnitValue(itemID, market, now)
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getItemInfo then return 0, nil end
    local vendor = select(11, getItemInfo(itemID))
    if vendor == nil or Secret(vendor) then return 0, nil end
    local rec = market and market[itemID]
    if rec and type(rec.p) == "number" and type(rec.at) == "number" and now - rec.at <= AH_MAX_AGE then
        local ah = math.floor(rec.p * AH_CUT)
        if ah > vendor then return ah, "ah" end
    end
    return vendor, "vendor"
end

-- { seconds, coin, ah, vendor, value, count, kinds, unknown }
function Farm.Totals()
    local now = GetTime()
    if cachedTotals and now - cachedAt < VALUE_CACHE_SECONDS then return cachedTotals end
    local t = { seconds = 0, coin = 0, ah = 0, vendor = 0, value = 0, count = 0, kinds = 0, unknown = 0 }
    local live = Live()
    if live then
        local market
        if UlRemedy.AuctionMarket then
            local ok, m = pcall(UlRemedy.AuctionMarket)
            market = ok and type(m) == "table" and m.items or nil
        end
        local stamp = time()
        t.seconds, t.coin = live.seconds, live.coin
        for itemID, count in pairs(live.items) do
            local each, from = UnitValue(itemID, market, stamp)
            t.count, t.kinds = t.count + count, t.kinds + 1
            if from == "ah" then t.ah = t.ah + each * count
            elseif from == "vendor" then t.vendor = t.vendor + each * count
            else t.unknown = t.unknown + 1 end
        end
        t.value = t.coin + t.ah + t.vendor
    end
    cachedTotals, cachedAt = t, now
    return t
end

-- Copper per hour and whether the session is still in its first ten
-- minutes. nil before the clock has run.
function Farm.PerHour(amount, seconds)
    if not seconds or seconds < 1 then return nil end
    local warming = seconds < WARMUP_SECONDS
    return amount / (warming and WARMUP_SECONDS or seconds) * 3600, warming
end

function Farm.Duration(seconds)
    seconds = math.floor(seconds or 0)
    local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
    if h > 0 then return string.format("%dh %02dm", h, m) end
    return string.format("%dm %02ds", m, s)
end

------------------------------------------------------------------------
-- Start, stop, diagnostics
------------------------------------------------------------------------

function Farm.DB()
    return db
end

local function InitDB()
    if type(UlRemedyForeverFarmDB) ~= "table" then UlRemedyForeverFarmDB = {} end
    db = UlRemedyForeverFarmDB
    if type(db.chars) ~= "table" then db.chars = {} end
    if type(db.bar) ~= "table" then db.bar = {} end
end

-- The character is keyed by GUID. A login more than ten minutes after the
-- last tick starts a new session; a /reload never does.
local function InitChar(isInitialLogin)
    if char or not db then return end
    local guid = UnitGUID and UnitGUID("player")
    if type(guid) ~= "string" or Secret(guid) then return end
    local c = db.chars[guid]
    if type(c) ~= "table" then
        c = {}
        db.chars[guid] = c
    end
    local name = UnitName and UnitName("player")
    if type(name) == "string" and not Secret(name) then c.name = name end
    local live = c.live
    if type(live) ~= "table" or type(live.items) ~= "table"
        or (isInitialLogin and time() - (live.lastActive or 0) >= CONTINUE_SECONDS) then
        c.live = NewSession()
    end
    char = c
end

local function Apply()
    if Enabled() and char then
        if not lootPatterns then BuildPatterns() end
        if not ticker and C_Timer and C_Timer.NewTicker then
            lastTick = GetTime()
            ticker = C_Timer.NewTicker(TICK_SECONDS, function()
                local ok, err = pcall(Tick)
                if not ok then Report("clock", err) end
            end)
        end
    elseif ticker then
        ticker:Cancel()
        ticker = nil
    end
    Changed()
end

function UlRemedy.RefreshFarm()
    Apply()
end

function UlRemedy.FarmDebug()
    local say = function(text) print("|cffffcc00Farm:|r " .. text) end
    if not lootPatterns then BuildPatterns() end
    local t = Farm.Totals()
    say("feature " .. (Enabled() and "on" or "off") .. ", state " .. tostring(Farm.State() or "running")
        .. ", character " .. (char and tostring(char.name) or "not known yet"))
    say("session " .. Farm.Duration(t.seconds) .. ", coin " .. UlRemedy.MoneyText(t.coin)
        .. ", auction " .. UlRemedy.MoneyText(t.ah) .. ", vendor " .. UlRemedy.MoneyText(t.vendor))
    say(t.count .. " items of " .. t.kinds .. " kinds, " .. t.unknown .. " not priced yet (not in the client's cache)")
    say("patterns: " .. #lootPatterns .. "/" .. #LOOT_STRINGS .. " loot, " .. #moneyPatterns .. "/" .. #MONEY_STRINGS
        .. " money, " .. #coinPatterns .. "/" .. #COIN_STRINGS .. " coin")
    say("this login: " .. stats.loot .. " loot lines, " .. stats.money .. " money lines, "
        .. stats.unparsed .. " matched but not understood")
    local flag = UnitIsAFK and UnitIsAFK("player")
    say("AFK flag: " .. (Secret(flag) and "hidden by the client here" or tostring(flag and true or false)))
end

local frame = CreateFrame("Frame", "UlRemedyFarmFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_LOOT")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_MONEY")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == UlRemedy.name then InitDB() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        if not db then InitDB() end
        local ok, err = pcall(InitChar, arg1)
        if not ok then Report("start", err) end
        Apply()
    elseif Enabled() and char then
        local ok, err = pcall(event == "CHAT_MSG_LOOT" and OnChatLoot or OnChatMoney, arg1)
        if not ok then Report("receipt", err) end
    end
end)
