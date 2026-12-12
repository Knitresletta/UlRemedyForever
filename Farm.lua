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
-- tick. After a longer break a new one starts and the old one is kept.
-- All of it lives in its own saved variable, UlRemedyForeverFarmDB.
--
-- Kills, gathers and XP are counted beside the loot, for rates of their
-- own. A kill is counted from PARTY_KILL out in the world (so a mob that
-- drops nothing counts, and in a group the group's kills do), and from the
-- first loot window of a corpse whose death was not seen (inside
-- instances the event is hidden). A gather is one herb or ore node (not
-- one per strike), one fishing catch or one skinned corpse; chests are not
-- gathers. The loot windows come from SourceCollector.lua, which reads
-- them for this while Farm is on, whether or not Sources is. With the
-- standalone UlSource addon in charge that file stands down, and gathers
-- are not counted. XP is the change in the XP bar while the clock runs,
-- quests included. A kill or a gather starts a waiting clock, XP does not.
--
-- Every receipt is also booked on where it came from. A loot line belongs
-- to the loot window that is open, or closed less than two seconds ago
-- (the money line lags), when that window showed the item; otherwise to a
-- window of the last three minutes that showed it (a roll you won), and
-- failing that to "Group" when you are in one and to "Other" when not.
-- So each mob, node and chest has its own kills, coin and items in the
-- session, and from them a value per kill and per hour. In a group the
-- kills are the group's and the loot is yours, so value per kill reads
-- low there. Names come with the window, and from the target and the
-- mouseover for a mob that was killed and never looted.
--
-- Everything is booked on the zone as well: the time the clock ran there,
-- the coin, the items, the kills and gathers, and the sources seen there.
-- The zone is where the player stands when it happens; a cave's or a
-- building's own map counts as its zone. A session is not split by zone
-- (crossing a border, flying over three zones or hearthing to sell would
-- leave a trail of two-minute sessions): the zone is a division inside
-- it, and coming back to a zone carries on where it left off. An instance
-- is a zone of its own, named by the instance and not by the map it lies
-- under, and each stay in it is a run with its own time and loot, so a
-- dungeon has a value per run. Walking back in as a ghost continues the
-- run; a /reload inside does too.
--
-- The session also keeps a log of its last receipts, and a finished
-- session is kept (the newest thirty per character, without the log, with
-- its value frozen at the prices of the moment it ended).

local TICK_SECONDS = 1
local CONTINUE_SECONDS = 10 * 60     -- a login this soon after the last tick continues the session
local AFK_ROLLBACK_SECONDS = 5 * 60  -- the client flags AFK after about five idle minutes
local WARMUP_SECONDS = 10 * 60       -- below this the rate divides by this
local AH_CUT = 0.95
local AH_MAX_AGE = 7 * 24 * 60 * 60
local VALUE_CACHE_SECONDS = 1
local SEEN_SECONDS = 60 * 60         -- a corpse or node is remembered this long, so it counts once
local SEEN_PRUNE_SECONDS = 60
local RATE_MIN_SECONDS = 30          -- no kills/h or XP/h before this
local FALLBACK_MAX_LEVEL = 60
local CLOSE_GRACE_SECONDS = 2        -- a closed window still owns receipts this long
local ROLL_SECONDS = 3 * 60          -- a roll win is booked on a window this recent that showed the item
local RECENT_WINDOWS = 20
local LOG_MAX = 200
local SESSIONS_MAX = 30
local KEEP_MIN_SECONDS = 60          -- a shorter session with nothing in it is not kept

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
local stats = { loot = 0, money = 0, unparsed = 0, partyKills = 0, corpseKills = 0, windows = 0, xpEvents = 0 }
local seen = {}          -- [prefix .. guid] = GetTime(), memory only
local seenPrunedAt = 0
local lastXP             -- { level, xp, max } at the last XP event
local windows = {}       -- newest first: { at, closedAt, sources = { { key, items } } }
local zoneKey            -- where the player is: "m:<uiMapID>" or "i:<instanceID>"
local needRun = false    -- the instance was entered anew: its next booking opens a run
local leftAsGhost        -- the instance key that was left dead, to tell a corpse run from a new run
local lootPatterns, moneyPatterns, coinPatterns
local cachedTotals, cachedAt

local ItemSource, CoinSource   -- defined under "Where a receipt came from"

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

-- tick: only the clock moved. Anything else bumps the revision, which is
-- what the session window rebuilds its list on.
local revision = 0
function Farm.Revision() return revision end

local function Changed(tick)
    cachedTotals = nil
    if not tick then revision = revision + 1 end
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
    return { started = false, paused = false, seconds = 0, coin = 0, items = {}, sources = {}, log = {},
        zones = {}, lastActive = time() }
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

------------------------------------------------------------------------
-- Zones
------------------------------------------------------------------------

local function NewBucket()
    return { seconds = 0, coin = 0, items = {}, kills = 0, gathers = 0 }
end

-- Where the player is: key, name, whether it is an instance. nil while
-- the client has no answer (loading screens).
local function ReadZone()
    if IsInInstance and GetInstanceInfo then
        local inside, kind = IsInInstance()
        if not Secret(inside) and inside and kind ~= "none" then
            local name, _, _, _, _, _, _, instanceID = GetInstanceInfo()
            if type(instanceID) == "number" and not Secret(instanceID) then
                return "i:" .. instanceID, (type(name) == "string" and not Secret(name)) and name or nil, true
            end
        end
    end
    if not C_Map or not C_Map.GetBestMapForUnit then return nil end
    local mapID = C_Map.GetBestMapForUnit("player")
    if type(mapID) ~= "number" or Secret(mapID) then return nil end
    local info = C_Map.GetMapInfo(mapID)
    local micro = Enum and Enum.UIMapType and Enum.UIMapType.Micro
    while info and micro and info.mapType == micro and info.parentMapID and info.parentMapID > 0 do
        mapID = info.parentMapID
        info = C_Map.GetMapInfo(mapID)
    end
    return "m:" .. mapID, info and info.name or nil, false
end

-- Follow the player. Entering an instance from somewhere else asks for a
-- new run, unless it was left as a ghost just before.
local function UpdateZone()
    local key, name, instance = ReadZone()
    if not key then return end
    if name and db then
        if type(db.zoneNames) ~= "table" then db.zoneNames = {} end
        db.zoneNames[key] = name
    end
    if key == zoneKey then return end
    local old = zoneKey
    zoneKey = key
    if old and old:sub(1, 2) == "i:" then
        local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")
        leftAsGhost = (not Secret(dead) and dead) and old or nil
    end
    if instance then
        needRun = old ~= nil and leftAsGhost ~= key
        leftAsGhost = nil
    end
    cachedTotals = nil
end

-- The current zone's table in a session, made on first use. An instance
-- zone has runs; the last one is the run in progress.
local function ZoneOf(live)
    if not zoneKey then return nil end
    if type(live.zones) ~= "table" then live.zones = {} end
    local z = live.zones[zoneKey]
    if not z then
        z = NewBucket()
        z.sources = {}
        live.zones[zoneKey] = z
    end
    if zoneKey:sub(1, 2) == "i:" then
        if type(z.runs) ~= "table" then z.runs = {} end
        if needRun or #z.runs == 0 then
            local run = NewBucket()
            run.t = time()
            z.runs[#z.runs + 1] = run
        end
        needRun = false
    end
    return z
end

-- Zone and run of the moment, for a tick or a booking.
local function Here(live)
    local z = ZoneOf(live)
    return z, z and z.runs and z.runs[#z.runs] or nil
end

local function AddTime(dt, z, run)
    local live = Live()
    live.seconds = math.max(0, live.seconds + dt)
    if z then z.seconds = math.max(0, (z.seconds or 0) + dt) end
    if run then run.seconds = math.max(0, (run.seconds or 0) + dt) end
end

-- Take back the ticks after `since`.
local function RollBack(since)
    local removed = 0
    for i = #recentTicks, 1, -1 do
        local tick = recentTicks[i]
        if tick.at <= since then break end
        AddTime(-tick.dt, tick.z, tick.run)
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
    UpdateZone()
    CheckAFK()
    if dt <= 0 or Farm.State() then return end
    local z, run = Here(live)
    AddTime(dt, z, run)
    recentTicks[#recentTicks + 1] = { at = now, dt = dt, z = z, run = run }
    while recentTicks[1] and now - recentTicks[1].at > AFK_ROLLBACK_SECONDS + 10 do
        table.remove(recentTicks, 1)
    end
    Changed(true)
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

local Archive

function Farm.NewSession()
    if not char then return end
    Archive(char, char.live)
    char.live = NewSession()
    windows = {}
    recentTicks = {}
    lastTick = GetTime()
    Changed()
end

------------------------------------------------------------------------
-- Where a receipt came from
------------------------------------------------------------------------

local function Source(live, key)
    if type(live.sources) ~= "table" then live.sources = {} end
    local src = live.sources[key]
    if not src then
        src = { kills = 0, gathers = 0, coin = 0, items = {} }
        live.sources[key] = src
    end
    return src
end

-- Everything a receipt from this source is added to: the source in the
-- session, the zone, the source within the zone, and the run in progress.
local function Buckets(live, key)
    local list = { Source(live, key) }
    UpdateZone()
    local z, run = Here(live)
    if z then
        local zsrc = z.sources[key]
        if not zsrc then
            zsrc = { kills = 0, gathers = 0, coin = 0, items = {} }
            z.sources[key] = zsrc
        end
        list[#list + 1] = z
        list[#list + 1] = zsrc
        if run then list[#list + 1] = run end
    end
    return list
end

local function Log(live, entry)
    if type(live.log) ~= "table" then live.log = {} end
    local log = live.log
    log[#log + 1] = entry
    while #log > LOG_MAX do table.remove(log, 1) end
end

local function Fallback()
    return (IsInGroup and IsInGroup()) and "group" or "other"
end

-- The window that owns a receipt arriving now, or nil.
local function OwningWindow()
    local w = windows[1]
    if w and (not w.closedAt or GetTime() - w.closedAt <= CLOSE_GRACE_SECONDS) then return w end
end

function ItemSource(itemID)
    local now = GetTime()
    local owning = OwningWindow()
    for i, w in ipairs(windows) do
        if w == owning or now - w.at <= ROLL_SECONDS then
            for _, src in ipairs(w.sources) do
                if src.items[itemID] then return src.key end
            end
        end
    end
    return Fallback()
end

function CoinSource()
    local w = OwningWindow()
    local src = w and w.sources[1]
    return src and src.key or Fallback()
end

local function OnLootClosed()
    local w = windows[1]
    if w and not w.closedAt then w.closedAt = GetTime() end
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
    local count = tonumber(args[2]) or 1
    local key = ItemSource(itemID)
    live.items[itemID] = (live.items[itemID] or 0) + count
    for _, b in ipairs(Buckets(live, key)) do
        b.items[itemID] = (b.items[itemID] or 0) + count
    end
    Log(live, { t = time(), key = key, item = itemID, n = count })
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
    local key = CoinSource()
    live.coin = live.coin + copper
    for _, b in ipairs(Buckets(live, key)) do
        b.coin = (b.coin or 0) + copper
    end
    Log(live, { t = time(), key = key, coin = copper })
    stats.money = stats.money + 1
    Changed()
end

------------------------------------------------------------------------
-- Kills, gathers, XP
------------------------------------------------------------------------

-- true the first time a key is seen within the hour.
local function FirstTime(key)
    local now = GetTime()
    local at = seen[key]
    seen[key] = now
    if now - seenPrunedAt >= SEEN_PRUNE_SECONDS then
        seenPrunedAt = now
        for k, t in pairs(seen) do
            if now - t > SEEN_SECONDS then seen[k] = nil end
        end
    end
    return at == nil or now - at > SEEN_SECONDS
end

local function Count(field, key)
    local live = Receive()
    if not live then return end
    live[field] = (live[field] or 0) + 1
    for _, b in ipairs(Buckets(live, key)) do
        b[field] = (b[field] or 0) + 1
    end
    Changed()
end

local function LearnName(key, name)
    if not db or type(name) ~= "string" or name == "" or name == "<secret>" then return end
    if type(db.names) ~= "table" then db.names = {} end
    db.names[key] = name
end

-- "Creature-0-1-2-3-299-0000A" -> 299, nil for anything that is not a creature.
local function NpcID(guid)
    if type(guid) ~= "string" or Secret(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

-- The target or the mouseover names a mob of this session that has none.
local function LearnUnit(unit)
    local live = Live()
    if not live or type(live.sources) ~= "table" or not UnitExists or not UnitExists(unit) then return end
    local id = NpcID(UnitGUID(unit))
    local key = id and ("c:" .. id)
    if not key or not live.sources[key] or (db.names and db.names[key]) then return end
    local name = UnitName(unit)
    if type(name) == "string" and not Secret(name) then LearnName(key, name) end
end

-- PARTY_KILL: killer GUID, dead GUID. Creatures only.
local function OnPartyKill(_, deadGUID)
    if type(deadGUID) ~= "string" or Secret(deadGUID) then return end
    local id = NpcID(deadGUID)
    if not id then return end
    if not FirstTime("k" .. deadGUID) then return end
    stats.partyKills = stats.partyKills + 1
    Count("kills", "c:" .. id)
end

-- From SourceCollector.lua, once per loot window:
-- { { kind = "c"|"s"|"o", guid, id, name?, items = { [itemID] = true }, fishing?, gather? } }.
-- The window is remembered so the receipts that follow can be booked on
-- its sources; creatures first, so coin goes to the mob.
function Farm.OnWindow(list)
    if not Enabled() or not char then return end
    stats.windows = stats.windows + 1
    local window = { at = GetTime(), sources = {} }
    for _, src in ipairs(list) do
        if type(src.guid) == "string" and src.id then
            local key
            if src.kind == "o" then
                key = src.fishing and "fishing" or ("o:" .. src.id)
            else
                key = "c:" .. src.id
            end
            if key ~= "fishing" then LearnName(key, src.name) end
            local entry = { key = key, items = type(src.items) == "table" and src.items or {} }
            if src.kind == "o" then
                window.sources[#window.sources + 1] = entry
            else
                table.insert(window.sources, 1, entry)
            end
            if src.kind == "c" then
                if FirstTime("k" .. src.guid) then
                    stats.corpseKills = stats.corpseKills + 1
                    Count("kills", key)
                end
            elseif src.kind == "s" then
                if FirstTime("s" .. src.guid) then Count("gathers", key) end
            elseif src.fishing or src.gather then
                if FirstTime("o" .. src.guid) then Count("gathers", key) end
            end
        end
    end
    if #window.sources == 0 then return end
    table.insert(windows, 1, window)
    windows[RECENT_WINDOWS + 1] = nil
end

local function XPSnapshot()
    if not UnitXP or not UnitXPMax or not UnitLevel then return nil end
    local level, xp, max = UnitLevel("player"), UnitXP("player"), UnitXPMax("player")
    if Secret(level) or Secret(xp) or Secret(max) then return nil end
    if type(level) ~= "number" or type(xp) ~= "number" or type(max) ~= "number" then return nil end
    return { level = level, xp = xp, max = max }
end

-- A level-up resets the bar, and the level can still read the old one
-- when the event fires, so less XP than before is a level-up too.
local function OnXPUpdate()
    local now, last = XPSnapshot(), lastXP
    lastXP = now
    if not now or not last then return end
    local gained
    if now.level > last.level or now.xp < last.xp then
        gained = math.max(0, last.max - last.xp) + now.xp
    else
        gained = now.xp - last.xp
    end
    stats.xpEvents = stats.xpEvents + 1
    local live = Live()
    if gained <= 0 or not live or Farm.State() then return end
    live.xp = (live.xp or 0) + gained
    Changed()
end

-- Amount per hour without the warm-up, nil before there is enough time.
function Farm.Rate(amount, seconds)
    if not seconds or seconds < RATE_MIN_SECONDS then return nil end
    return amount / seconds * 3600
end

-- { rate, seconds, nextLevel }: XP per hour and the time to the next level
-- at that rate (either may be nil). nil at the level cap or with XP off.
function Farm.XPInfo()
    local snap = XPSnapshot()
    if not snap then return nil end
    local cap = GetMaxPlayerLevel and GetMaxPlayerLevel()
    if type(cap) ~= "number" or Secret(cap) or cap <= 0 then cap = FALLBACK_MAX_LEVEL end
    if snap.level >= cap then return nil end
    if IsXPUserDisabled and IsXPUserDisabled() then return nil end
    local live = Live()
    local rate = live and Farm.Rate(live.xp or 0, live.seconds)
    local remaining = snap.max - snap.xp
    return {
        rate = rate,
        seconds = rate and rate > 0 and remaining > 0 and remaining * 3600 / rate or nil,
        nextLevel = snap.level + 1,
    }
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

local function Market()
    if not UlRemedy.AuctionMarket then return nil end
    local ok, m = pcall(UlRemedy.AuctionMarket)
    return ok and type(m) == "table" and m.items or nil
end

-- Copper per unit at today's prices, for the log and the item lists.
function Farm.ItemValue(itemID)
    return (UnitValue(itemID, Market(), time()))
end

-- { seconds, coin, ah, vendor, value, count, kinds, unknown, kills, gathers, xp }
-- for the live session, or for a session passed in (a kept one). A kept
-- session's value is the one frozen when it ended.
function Farm.Totals(session)
    local now = GetTime()
    if not session and cachedTotals and now - cachedAt < VALUE_CACHE_SECONDS then return cachedTotals end
    local t = { seconds = 0, coin = 0, ah = 0, vendor = 0, value = 0, count = 0, kinds = 0, unknown = 0,
        kills = 0, gathers = 0, xp = 0 }
    local live = session or Live()
    if live then
        local market = Market()
        local stamp = time()
        t.seconds, t.coin = live.seconds, live.coin
        t.kills, t.gathers, t.xp = live.kills or 0, live.gathers or 0, live.xp or 0
        for itemID, count in pairs(live.items) do
            local each, from = UnitValue(itemID, market, stamp)
            t.count, t.kinds = t.count + count, t.kinds + 1
            if from == "ah" then t.ah = t.ah + each * count
            elseif from == "vendor" then t.vendor = t.vendor + each * count
            else t.unknown = t.unknown + 1 end
        end
        t.value = live.value or (t.coin + t.ah + t.vendor)
    end
    if not session then cachedTotals, cachedAt = t, now end
    return t
end

local PSEUDO_NAMES = { fishing = "Fishing", group = "Group (rolls and coin share)", other = "Other" }

function Farm.SourceName(key)
    if PSEUDO_NAMES[key] then return PSEUDO_NAMES[key] end
    local name = db and type(db.names) == "table" and db.names[key]
    if name then return name end
    local prefix, id = key:match("^(%a):(%d+)$")
    if prefix == "c" then return "Mob #" .. id end
    if prefix == "o" then return "Object #" .. id end
    return key
end

local function BuildRow(key, src, seconds, market, stamp)
    local row = { key = key, name = Farm.SourceName(key), kills = src.kills or 0, gathers = src.gathers or 0,
        coin = src.coin or 0, value = src.coin or 0, items = {} }
    for itemID, n in pairs(src.items or {}) do
        local each = UnitValue(itemID, market, stamp)
        row.items[#row.items + 1] = { id = itemID, n = n, value = each * n }
        row.value = row.value + each * n
    end
    table.sort(row.items, function(a, b) return a.value > b.value end)
    row.perKill = row.kills > 0 and row.value / row.kills or nil
    row.perHour = Farm.PerHour(row.value, seconds)   -- with the warm-up, so rows add up to the total
    return row
end

-- The live session's row for one source key ("c:299"), or nil when the
-- session has nothing on it. For the mob tooltip (FarmTooltip.lua).
function Farm.SourceRow(key)
    local live = Live()
    local src = live and type(live.sources) == "table" and live.sources[key]
    if not src then return nil end
    return BuildRow(key, src, live.seconds, Market(), time())
end

function Farm.ZoneName(key)
    local name = db and type(db.zoneNames) == "table" and db.zoneNames[key]
    if name then return name end
    local prefix, id = tostring(key):match("^(%a):(%d+)$")
    return (prefix == "i" and "Instance #" or "Zone #") .. tostring(id or key)
end

local function BucketValue(b, market, stamp)
    local value = b.coin or 0
    for itemID, n in pairs(b.items or {}) do
        value = value + UnitValue(itemID, market, stamp) * n
    end
    return value
end

-- Sum bucket `from` into `into` (seconds, coin, items, kills, gathers).
local function Merge(into, from)
    into.seconds = into.seconds + (from.seconds or 0)
    into.coin = into.coin + (from.coin or 0)
    into.kills = into.kills + (from.kills or 0)
    into.gathers = into.gathers + (from.gathers or 0)
    for itemID, n in pairs(from.items or {}) do into.items[itemID] = (into.items[itemID] or 0) + n end
end

-- One row per zone, most valuable first:
-- { key, name, instance, seconds, value, perHour, kills, gathers, runs, perRun, secondsPerRun }.
-- scope: nil for the live session, a kept session, or "all" for every
-- kept session of this character and the live one together. runs,
-- perRun and secondsPerRun are nil for a zone that is not an instance.
function Farm.Zones(scope)
    local sessions
    if scope == "all" then
        sessions = { Live() }
        for _, s in ipairs(Farm.Sessions()) do sessions[#sessions + 1] = s end
    else
        sessions = { scope or Live() }
    end
    local sums = {}
    for _, s in ipairs(sessions) do
        for key, z in pairs(type(s.zones) == "table" and s.zones or {}) do
            local sum = sums[key]
            if not sum then
                sum = NewBucket()
                sum.runs = 0
                sums[key] = sum
            end
            Merge(sum, z)
            sum.runs = sum.runs + (type(z.runs) == "table" and #z.runs or 0)
        end
    end
    local rows = {}
    local market, stamp = Market(), time()
    for key, sum in pairs(sums) do
        local instance = key:sub(1, 2) == "i:"
        local row = { key = key, name = Farm.ZoneName(key), instance = instance, seconds = sum.seconds,
            kills = sum.kills, gathers = sum.gathers, value = BucketValue(sum, market, stamp) }
        row.perHour = Farm.PerHour(row.value, row.seconds)
        if instance and sum.runs > 0 then
            row.runs = sum.runs
            row.perRun = row.value / sum.runs
            row.secondsPerRun = row.seconds / sum.runs
        end
        rows[#rows + 1] = row
    end
    table.sort(rows, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.key < b.key
    end)
    return rows
end

-- The zone the player is in, for the bar: key, name, and its row in the
-- live session ({ seconds, value, ... }), or nil for the row when the
-- session has nothing there yet.
function Farm.ZoneNow()
    UpdateZone()
    if not zoneKey then return nil end
    local live = Live()
    local z = live and type(live.zones) == "table" and live.zones[zoneKey]
    local row
    if z then
        row = { seconds = z.seconds or 0, kills = z.kills or 0, gathers = z.gathers or 0,
            value = BucketValue(z, Market(), time()) }
        row.runs = type(z.runs) == "table" and #z.runs or nil
    end
    return zoneKey, Farm.ZoneName(zoneKey), row
end

-- One row per source of a session, most valuable first:
-- { key, name, kills, gathers, coin, value, perKill, perHour, items = { { id, n, value } } }.
-- perKill is nil without kills, perHour nil before the clock has run.
-- zone: only what came from that zone ("m:1446", "i:36"), per hour of the
-- time spent there.
function Farm.Sources(session, zone)
    local live = session or Live()
    local rows = {}
    if not live then return rows end
    local sources, seconds = live.sources, live.seconds
    if zone then
        local z = type(live.zones) == "table" and live.zones[zone]
        sources, seconds = z and z.sources, z and z.seconds
    end
    if type(sources) ~= "table" then return rows end
    local market, stamp = Market(), time()
    for key, src in pairs(sources) do
        rows[#rows + 1] = BuildRow(key, src, seconds, market, stamp)
    end
    table.sort(rows, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.key < b.key
    end)
    return rows
end

-- The live session's receipts, oldest first: { t, key, item?, n?, coin? }.
function Farm.Log()
    local live = Live()
    return live and type(live.log) == "table" and live.log or {}
end

-- Kept sessions of this character, newest first.
function Farm.Sessions()
    return char and type(char.sessions) == "table" and char.sessions or {}
end

function Farm.DeleteSession(index)
    local list = Farm.Sessions()
    if list[index] then
        table.remove(list, index)
        Changed()
    end
end

-- Keep a finished session: without its log, with its value frozen.
Archive = function(c, live)
    if type(live) ~= "table" or not live.started then return end
    if (live.seconds or 0) < KEEP_MIN_SECONDS and (live.coin or 0) == 0 and next(live.items or {}) == nil then return end
    local t = Farm.Totals(live)
    live.value = t.value
    live.endTime = live.lastActive or time()
    live.log, live.paused = nil, nil
    if type(c.sessions) ~= "table" then c.sessions = {} end
    table.insert(c.sessions, 1, live)
    while #c.sessions > SESSIONS_MAX do table.remove(c.sessions) end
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
    if type(db.names) ~= "table" then db.names = {} end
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
    if type(c.sessions) ~= "table" then c.sessions = {} end
    local live = c.live
    if type(live) ~= "table" or type(live.items) ~= "table" then
        c.live = NewSession()
    elseif isInitialLogin and time() - (live.lastActive or 0) >= CONTINUE_SECONDS then
        Archive(c, live)
        c.live = NewSession()
    end
    if type(c.live.sources) ~= "table" then c.live.sources = {} end   -- a session from before 1.38.0
    if type(c.live.log) ~= "table" then c.live.log = {} end
    if type(c.live.zones) ~= "table" then c.live.zones = {} end       -- a session from before 1.41.0
    char = c
    lastXP = XPSnapshot()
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
    say(t.kills .. " kills, " .. t.gathers .. " gathers, " .. t.xp .. " XP in the session")
    say("this login: " .. stats.partyKills .. " kills from PARTY_KILL, " .. stats.corpseKills .. " from looted corpses, "
        .. stats.windows .. " loot windows from the collector, " .. stats.xpEvents .. " XP events")
    local flag = UnitIsAFK and UnitIsAFK("player")
    say("AFK flag: " .. (Secret(flag) and "hidden by the client here" or tostring(flag and true or false)))
end

local frame = CreateFrame("Frame", "UlRemedyFarmFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_LOOT")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_MONEY")
pcall(frame.RegisterEvent, frame, "PARTY_KILL")
pcall(frame.RegisterEvent, frame, "PLAYER_XP_UPDATE")
pcall(frame.RegisterEvent, frame, "LOOT_CLOSED")
pcall(frame.RegisterEvent, frame, "PLAYER_TARGET_CHANGED")
pcall(frame.RegisterEvent, frame, "UPDATE_MOUSEOVER_UNIT")
frame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == UlRemedy.name then InitDB() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        if not db then InitDB() end
        local ok, err = pcall(InitChar, arg1)
        if not ok then Report("start", err) end
        Apply()
    elseif Enabled() and char then
        local ok, err
        if event == "CHAT_MSG_LOOT" then ok, err = pcall(OnChatLoot, arg1)
        elseif event == "CHAT_MSG_MONEY" then ok, err = pcall(OnChatMoney, arg1)
        elseif event == "PARTY_KILL" then ok, err = pcall(OnPartyKill, arg1, arg2)
        elseif event == "LOOT_CLOSED" then ok, err = pcall(OnLootClosed)
        elseif event == "PLAYER_TARGET_CHANGED" then ok, err = pcall(LearnUnit, "target")
        elseif event == "UPDATE_MOUSEOVER_UNIT" then ok, err = pcall(LearnUnit, "mouseover")
        else ok, err = pcall(OnXPUpdate) end
        if not ok then Report(event, err) end
    end
end)
