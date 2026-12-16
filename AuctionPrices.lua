-- Auction Prices: adds the auction house price of an item to its tooltip,
-- per unit and for the whole stack, the same way the vendor sell price is
-- shown.
--
-- The game has no price database to ask; auction prices exist only inside
-- the auction house window while it is open. So the module reads whatever
-- the auction house shows while you are there and remembers it:
--   * everything you browse or search for, passively, and
--   * a full list when you press the Scan button the module adds to the
--     auction house window (the client allows that about every 15 minutes).
-- Stored per realm and faction, since prices differ between them:
-- itemID -> lowest buyout per unit seen in the latest results, and when.
--
-- The goblin auction house is a house of its own, with other auctions.
-- What is read there is kept in a table of its own and never shown in
-- tooltips, used in sums or shared: those are all about your faction's
-- house. Measured 16.12.2026: a Gadgetzan scan a minute after a Stormwind
-- scan had 5197 of 5319 prices different. No API names the house; the
-- auctioneer does: UnitFactionGroup("npc") is nil at the Gadgetzan one
-- and "Alliance" in Stormwind. Every auctioneer without a faction is
-- taken to be the same goblin house (only Gadgetzan has been seen). Its
-- cut is 15% in the client's AuctionHouse table ("Blackwater Auction
-- House", build 1.60.1.71427); not yet seen in a sale letter.
-- The tooltip shows that price with its age, so an old price is visibly
-- old. No average, no history: the last thing the auction house showed.
--
-- Data sources, each used when the client has it:
--   C_AuctionHouse browse results, commodity results, item results and the
--   replicate list (retail-style auction house), and the classic
--   GetAuctionItemInfo list as a fallback. /ur ah prints which of these the
--   client actually delivered, so the first visit to the auction house
--   tells us what the Forever client has.
--
-- Hooks: the item tooltip post-call on clients with TooltipDataProcessor,
-- OnTooltipSetItem otherwise. GameTooltip and ItemRefTooltip only. The
-- stack count comes from the tooltip's own source (bag slot or inventory
-- slot) on clients that expose it, else from SetBagItem and
-- SetInventoryItem hooks.

local SCAN_COOLDOWN = 15 * 60   -- what the client enforces for a full list

local DB
local home                      -- DB.realms[realmKey]: your faction's house, itemID -> { p, at, q }
local neutral                   -- DB.realms[realmKey .. "/neutral"]: the goblin house, same shape
local market                    -- the house last opened, home or neutral: what scans read into
local lastError
local stats = { browse = 0, commodity = 0, item = 0, replicate = 0, classic = 0, stored = 0 }
local scanAt = {}               -- house table -> GetTime() of the last full scan request there
local scanPending = false       -- a full scan was asked for and not yet read
local scanButton

local frame = CreateFrame("Frame", "UlRemedyAuctionPricesFrame")

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.auction
end

local function Report(err)
    err = tostring(err)
    if err == lastError then return end
    lastError = err
    print(UlRemedy.name .. ": auction prices error: " .. err)
end

-- A number that is safe to compute with: not nil, not a secret value.
local function PlainNumber(v)
    if type(v) ~= "number" then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function RealmKey()
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if not realm or realm == "" then
        realm = (GetRealmName() or ""):gsub("%s+", "")
    end
    local faction = UnitFactionGroup("player") or "Neutral"
    return realm .. "-" .. faction
end

local function InitDB()
    if not UlRemedyForeverAuctionDB then UlRemedyForeverAuctionDB = {} end
    DB = UlRemedyForeverAuctionDB
    DB.realms = DB.realms or {}
    DB.houseProbe = nil         -- the which-house probe of 1.51.1
end

local function InitRealm()
    if not DB then return end
    local key = RealmKey()
    DB.realms[key] = DB.realms[key] or { items = {}, scanned = nil }
    home = DB.realms[key]
    if not market or market ~= neutral then market = home end
end

-- Called when the auction house window opens: point the scans at the
-- house this auctioneer belongs to. It stays there after the window
-- closes, so a list still being stored lands in the right table; nothing
-- else reads through it. Without an auctioneer to ask (or a faction that
-- comes as a secret value) it is taken to be your faction's house.
local function EnterHouse()
    if not home then InitRealm() end
    if not home then return end
    local goblin = false
    if UnitExists and UnitExists("npc") then
        local faction = UnitFactionGroup("npc")
        if not (issecretvalue and issecretvalue(faction)) and faction == nil then goblin = true end
    end
    if goblin then
        local key = RealmKey() .. "/neutral"
        DB.realms[key] = DB.realms[key] or { items = {}, scanned = nil }
        neutral = DB.realms[key]
        market = neutral
    else
        market = home
    end
end

-- The cut the house last opened takes of a sale.
function UlRemedy.AuctionCut()
    if market and market == neutral then return 0.15 end
    return 0.05
end

------------------------------------------------------------------------
-- Recording prices
------------------------------------------------------------------------

-- One batch per results update: the lowest unit price per item in that
-- update, then written over whatever was stored, since the auction house
-- just showed us the current state for those items.
local function NewBatch() return {} end

local function Note(batch, itemID, unitPrice, quantity)
    itemID = PlainNumber(itemID)
    unitPrice = PlainNumber(unitPrice)
    if not itemID or itemID <= 0 or not unitPrice or unitPrice <= 0 then return end
    local cur = batch[itemID]
    if not cur then
        batch[itemID] = { p = unitPrice, q = PlainNumber(quantity) or 1 }
    elseif unitPrice < cur.p then
        cur.p = unitPrice
        cur.q = PlainNumber(quantity) or 1
    end
end

local function Commit(batch, source)
    if not market then InitRealm() end
    if not market then return 0 end
    local now = time()
    local n = 0
    for itemID, rec in pairs(batch) do
        market.items[itemID] = { p = rec.p, at = now, q = rec.q }
        n = n + 1
    end
    if n > 0 then
        stats[source] = (stats[source] or 0) + n
        stats.stored = stats.stored + n
    end
    return n
end

-- added: the results a "more results" answer brought, when the event
-- carries them; otherwise the whole list is read. Returns the batch.
local function ReadBrowseResults(added)
    if not (C_AuctionHouse and C_AuctionHouse.GetBrowseResults) then return end
    local results = type(added) == "table" and added or C_AuctionHouse.GetBrowseResults()
    if not results then return end
    local batch = NewBatch()
    for _, r in ipairs(results) do
        local key = r.itemKey
        Note(batch, key and key.itemID, r.minPrice, 1)
    end
    Commit(batch, "browse")
    return batch
end

local function ReadCommodityResults(itemID)
    if not (C_AuctionHouse and C_AuctionHouse.GetNumCommoditySearchResults) then return end
    itemID = PlainNumber(itemID)
    if not itemID then return end
    local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
    local batch = NewBatch()
    for i = 1, n do
        local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if r then Note(batch, r.itemID or itemID, r.unitPrice, r.quantity) end
    end
    Commit(batch, "commodity")
end

local function ReadItemResults(itemKey)
    if not (C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults) or not itemKey then return end
    local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
    local batch = NewBatch()
    for i = 1, n do
        local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if r then
            local buyout = PlainNumber(r.buyoutAmount)
            local qty = PlainNumber(r.quantity) or 1
            if buyout and buyout > 0 and qty > 0 then
                Note(batch, (r.itemKey and r.itemKey.itemID) or itemKey.itemID, buyout / qty, qty)
            end
        end
    end
    Commit(batch, "item")
end

-- The full list (Scan button). Both the retail replicate list and the
-- classic list return the same positional values.
--
-- A full list is big (73 000 auctions on the Forever beta, 389 000 a
-- month after launch) and the client stops an addon that runs too long
-- in one frame ("insecure scripts exceeded execution limit"), so the
-- list is read a slice per frame and written to the database when the
-- last slice is done. A slice is measured in time, not in auctions, so
-- the scan takes what the machine can spare and no more: a fixed count
-- per frame made the quiet scan take most of a minute on a big list.
-- The client also fires the list-updated event again after the first
-- time; only the one we asked for is read.
local SCAN_BUDGET = 10          -- milliseconds per frame when the button was pressed
local AUTO_BUDGET = 4           -- milliseconds per frame for the quiet scan on opening
local SCAN_STEP = 100           -- auctions between looks at the clock
local SCAN_MAX = 4000           -- auctions per frame at most, clock or no clock
local GONE_AFTER = 2000         -- this many auctions in a row with no item: the list is gone
local WAIT_FOR_LIST = 120       -- seconds before the button stops waiting for the list
local scanBudget = SCAN_BUDGET
local scanJob                   -- { getInfo, source, index, n, batch, empty }
local scanAskedAt               -- GetTime() of the request we are waiting on

-- What became of each request for a full list, newest last, kept with
-- the prices: when it was asked, how long the list took, how many
-- auctions, or why none came. /ur ah prints it. The server gives no
-- reason when it sends nothing, so this is how we find out what it does.
local scanEntry
local function ScanLog(auto)
    if not market then return nil end
    market.scanLog = market.scanLog or {}
    local log = market.scanLog
    while #log >= 12 do table.remove(log, 1) end
    scanEntry = { at = time(), auto = auto and true or nil }
    log[#log + 1] = scanEntry
    return scanEntry
end
local function ScanMark(key, value)
    if scanEntry and scanEntry[key] == nil then scanEntry[key] = value end
end

local function FinishScan(job)
    scanJob = nil
    frame:SetScript("OnUpdate", nil)
    local stored = Commit(job.batch, job.source)
    if scanEntry then ScanMark("read", time() - scanEntry.at) end
    if market then market.scanned = { at = time(), auctions = job.n, items = stored } end
    print(UlRemedy.name .. ": auction scan read " .. job.n .. " auctions, " .. stored .. " item prices stored.")
    if scanButton then scanButton:SetText("Scanned " .. stored) end
    if UlRemedy.OnAuctionScanDone and market == home then
        local ok, err = pcall(UlRemedy.OnAuctionScanDone, job.batch)
        if not ok then Report(err) end
    end
end

local function Clock()
    return debugprofilestop and debugprofilestop() or nil
end

local function StepScan()
    local job = scanJob
    if not job then
        frame:SetScript("OnUpdate", nil)
        return
    end
    local started = Clock()
    local limit = math.min(job.index + SCAN_MAX - 1, job.n)
    local last = job.index - 1
    local ok, err = pcall(function()
        while last < limit do
            local stop = math.min(last + SCAN_STEP, limit)
            for i = last + 1, stop do
                local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = job.getInfo(i)
                if PlainNumber(itemID) then job.empty = 0 else job.empty = job.empty + 1 end
                buyout = PlainNumber(buyout)
                count = PlainNumber(count) or 1
                if buyout and buyout > 0 and count > 0 then
                    Note(job.batch, itemID, buyout / count, count)
                end
            end
            last = stop
            -- No clock on this client: one step per frame, as slow as it is safe.
            if not started or Clock() - started >= scanBudget then break end
        end
    end)
    if not ok then
        Report(err)
        scanJob = nil
        frame:SetScript("OnUpdate", nil)
        if scanButton then scanButton:SetText("Scan failed") end
        return
    end
    -- The client drops the list (closing the window can do it); reading on
    -- would only store half a picture as if it were the whole one.
    if job.empty >= GONE_AFTER then
        scanJob = nil
        frame:SetScript("OnUpdate", nil)
        if scanButton then scanButton:SetText("Scan interrupted") end
        ScanMark("gone", math.floor(100 * last / job.n))
        print(UlRemedy.name .. ": auction scan interrupted at " .. math.floor(100 * last / job.n)
            .. "%: the list is no longer there. Nothing was stored; keep the auction house open while it reads.")
        return
    end
    job.index = last + 1
    if job.index > job.n then
        FinishScan(job)
    elseif scanButton then
        scanButton:SetText(("Reading %d%%"):format(math.floor(100 * last / job.n)))
    end
end

local function ReadFullList(getNum, getInfo, source)
    if scanJob then return end
    local n = getNum() or 0
    scanJob = { getInfo = getInfo, source = source, index = 1, n = n, batch = NewBatch(), empty = 0 }
    if n == 0 then
        FinishScan(scanJob)
        return
    end
    frame:SetScript("OnUpdate", StepScan)
end

------------------------------------------------------------------------
-- The Scan button on the auction house window
------------------------------------------------------------------------

-- The cooldown counts from the last scan this session and from the last
-- one saved for this realm, so a /reload does not start another.
------------------------------------------------------------------------
-- The scan, piece by piece
--
-- The server stopped sending the full list (three requests on 13.12.2026
-- got nothing, one with the window open for three minutes), so the scan
-- asks the way the window itself does and stores each answer as it
-- comes. Measured on Forever that day: a page of 500 items answers in
-- about 0.3 s and the auction house is ready again 0.5 s later, and 60
-- named items come back in one answer just as fast.
--   1. The oldest prices we hold, by name, oldest first (SearchForItemKeys).
--      An item that is not for sale gets no answer; it is marked as looked
--      for, so it does not stay first in line forever.
--   2. Everything, page by page (SendBrowseQuery, RequestMoreBrowseResults).
-- A scan cut short keeps what it stored, and the next one starts with
-- what is oldest then.
--
-- The cost: each request makes the auction house busy for a moment, and
-- the client switches the Post buttons off while it is. So the scan
-- stands still while a sell panel is shown. It also uses the same result
-- list as the Buy tab: it shows there, and your own search ends the scan.
------------------------------------------------------------------------
local WALK_OLDEST = 180         -- prices asked for by name before the pages
local WALK_BATCH = 60           -- items per request by name
local WALK_ANSWER = 12          -- seconds to wait for an answer
local WALK_QUIET_EVERY = 15 * 60  -- the quiet scan: this long after a finished one
local WALK_QUIET_RETRY = 120      -- ... and this long after one that was cut short
local walk                      -- { auto, oldest, batch, pages, sentAt, asking, browsing, ours, t0 }
local walker = CreateFrame("Frame")

local function WalkCapable()
    local ah = C_AuctionHouse
    return ah and ah.SendBrowseQuery and ah.RequestMoreBrowseResults and ah.HasFullBrowseResults
        and ah.IsThrottledMessageSystemReady and true or false
end

local function PriceSort()
    local order = Enum and Enum.AuctionHouseSortOrder
    if order and order.Price ~= nil then return { { sortOrder = order.Price, reverseSort = false } } end
    return {}
end

local function SellPanelShown()
    local ah = AuctionHouseFrame
    if not ah then return false end
    for _, key in ipairs({ "ItemSellFrame", "CommoditiesSellFrame" }) do
        local p = ah[key]
        if type(p) == "table" and p.IsShown and p:IsShown() then return true end
    end
    return false
end

-- Item IDs by how long since we last knew: the price's age, or when it
-- was last looked for and not found, whichever is later.
local function OldestItems(n)
    local list = {}
    if market then
        for itemID, rec in pairs(market.items) do
            if type(itemID) == "number" and type(rec) == "table" then
                local at = math.max(rec.at or 0, rec.c or 0)
                list[#list + 1] = { id = itemID, at = at }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.id < b.id
    end)
    local out = {}
    for i = 1, math.min(n, #list) do out[i] = list[i].id end
    return out
end

local function WalkCount(w)
    local n = 0
    for _ in pairs(w.batch) do n = n + 1 end
    return n
end

-- done: the last page came. Otherwise why is the reason it ended early.
local function WalkStop(why, done)
    local w = walk
    if not w then return end
    walk = nil
    walker:SetScript("OnUpdate", nil)
    local stored = WalkCount(w)
    local took = math.floor(GetTime() - w.t0 + 0.5)
    ScanMark("pages", w.pages)
    ScanMark("items", stored)
    ScanMark("took", took)
    if scanButton then scanButton:Enable() end
    if done then
        if market then market.scanned = { at = time(), items = stored, pages = w.pages } end
        if scanButton then scanButton:SetText("Scanned " .. stored) end
        if not w.auto then
            print(UlRemedy.name .. ": auction scan stored " .. stored .. " item prices in " .. took .. " seconds.")
        end
        if UlRemedy.OnAuctionScanDone and market == home then
            local ok, err = pcall(UlRemedy.OnAuctionScanDone, w.batch)
            if not ok then Report(err) end
        end
    else
        ScanMark("stop", why)
        if scanButton then scanButton:SetText("Scan prices") end
        if not w.auto then
            print(UlRemedy.name .. ": auction scan stopped (" .. tostring(why) .. "). The " .. stored
                .. " prices it had stored are kept; the next scan starts with the oldest.")
        end
    end
end

local WalkAnswer

local function WalkTick()
    local w = walk
    if not w then return end
    if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return WalkStop("the window was closed") end
    if w.sentAt then
        if GetTime() - w.sentAt > WALK_ANSWER then
            -- Named items that are all gone may get no answer at all;
            -- that is not a reason to give up on the pages.
            if w.asking then return WalkAnswer(nil) end
            WalkStop("no answer from the auction house")
        end
        return
    end
    if SellPanelShown() then
        if not w.paused then
            w.paused = true
            if scanButton then scanButton:SetText("Paused: selling") end
        end
        return
    end
    w.paused = nil
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
    w.ours = true
    local ok, err = pcall(function()
        if #w.oldest > 0 then
            local keys, ids = {}, {}
            for _ = 1, math.min(WALK_BATCH, #w.oldest) do
                local itemID = table.remove(w.oldest, 1)
                ids[#ids + 1] = itemID
                keys[#keys + 1] = C_AuctionHouse.MakeItemKey(itemID)
            end
            w.asking = ids
            C_AuctionHouse.SearchForItemKeys(keys, PriceSort())
        elseif not w.browsing then
            w.browsing = true
            C_AuctionHouse.SendBrowseQuery({ searchString = "", sorts = PriceSort(), minLevel = 0, maxLevel = 0, filters = {}, itemClassFilters = {} })
        elseif C_AuctionHouse.HasFullBrowseResults() then
            w.finished = true
        else
            C_AuctionHouse.RequestMoreBrowseResults()
        end
    end)
    w.ours = false
    if not ok then
        Report(err)
        return WalkStop("error")
    end
    if w.finished then return WalkStop(nil, true) end
    w.sentAt = GetTime()
end

-- An answer to one of our requests; batch is what it held.
function WalkAnswer(batch)
    local w = walk
    if not (w and w.sentAt) then return end
    w.sentAt = nil
    w.pages = w.pages + 1
    for itemID, rec in pairs(batch or {}) do
        local cur = w.batch[itemID]
        if not cur or rec.p < cur.p then w.batch[itemID] = rec end
    end
    if w.asking then
        local now = time()
        for _, itemID in ipairs(w.asking) do
            local rec = market and market.items[itemID]
            if rec then rec.c = now end
        end
        w.asking = nil
    end
    if scanButton then scanButton:SetText("Scanning " .. WalkCount(w)) end
    if w.browsing and C_AuctionHouse.HasFullBrowseResults() then WalkStop(nil, true) end
end

-- A list query that is not ours: you searched, or picked a category.
local function WalkForeignQuery()
    if walk and not walk.ours then WalkStop("your own search took over the list") end
end

local function StartWalk(auto)
    if walk or scanJob then return end
    if not market then InitRealm() end
    if not market then return end
    if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return end
    local now = time()
    if auto then
        if market.scanned and now - market.scanned.at < WALK_QUIET_EVERY then return end
        if market.asked and now - market.asked < WALK_QUIET_RETRY then return end
    end
    market.asked = now
    ScanLog(auto)
    scanEntry.walk = true
    local oldest = {}
    if C_AuctionHouse.SearchForItemKeys and C_AuctionHouse.MakeItemKey then oldest = OldestItems(WALK_OLDEST) end
    walk = { auto = auto, oldest = oldest, batch = NewBatch(), pages = 0, t0 = GetTime() }
    if scanButton then
        scanButton:SetText("Scanning...")
        scanButton:Disable()
    end
    walker:SetScript("OnUpdate", function()
        local ok, err = pcall(WalkTick)
        if not ok then
            Report(err)
            WalkStop("error")
        end
    end)
end

-- pressed: the Scan button. The quiet scan on opening also waits fifteen
-- minutes from the last request, answered or not, and that is remembered
-- across /reload: asking again sooner gets nothing from the server.
local function CanScan(pressed)
    local last = market and scanAt[market]
    if last and GetTime() - last < SCAN_COOLDOWN then return false end
    if market and market.scanned and time() - market.scanned.at < SCAN_COOLDOWN then return false end
    if not pressed and market and market.asked and time() - market.asked < SCAN_COOLDOWN then return false end
    if C_AuctionHouse and C_AuctionHouse.ReplicateItems then return true end
    if QueryAuctionItems and (not CanSendAuctionQuery or CanSendAuctionQuery()) then return true end
    return false
end

-- auto: started by opening the auction house rather than the button; the
-- list is then read in smaller chunks so it is not felt even on a weak
-- machine, at the cost of taking a few seconds longer.
local function RequestScan(auto)
    -- Forever: piece by piece. The full list below is for a client
    -- without the browse functions.
    if WalkCapable() then return StartWalk(auto) end
    if not CanScan(not auto) then return end
    if not market then InitRealm() end
    if not market then return end
    local house = market
    scanAt[house] = GetTime()
    scanPending = true
    market.asked = time()
    ScanLog(auto)
    scanBudget = auto and AUTO_BUDGET or SCAN_BUDGET
    local asked = scanAt[house]
    scanAskedAt = asked
    if scanButton then
        scanButton:SetText("Scanning...")
        scanButton:Disable()
        C_Timer.After(SCAN_COOLDOWN, function()
            if scanButton and scanAt[house] == asked then
                scanButton:SetText("Scan prices")
                scanButton:Enable()
            end
        end)
    end
    -- The list does not always come (the window was closed first, the
    -- request was dropped, the server's own cooldown). Without this the
    -- button said "Scanning..." for fifteen minutes. A list that does
    -- come late is still read: scanPending stays set.
    C_Timer.After(WAIT_FOR_LIST, function()
        if scanPending and scanAskedAt == asked and not scanJob then
            scanAt[house] = nil
            ScanMark("timeout", WAIT_FOR_LIST)
            if scanButton then
                scanButton:SetText("No list, try again")
                scanButton:Enable()
            end
            if not auto then
                print(UlRemedy.name .. ": the auction house sent no full list in " .. WAIT_FOR_LIST
                    .. " seconds. It allows one about every 15 minutes; press Scan to ask again.")
            end
        end
    end)
    local ok, err = pcall(function()
        if C_AuctionHouse and C_AuctionHouse.ReplicateItems then
            C_AuctionHouse.ReplicateItems()
        elseif QueryAuctionItems then
            QueryAuctionItems("", nil, nil, 0, 0, 0, 0, 0, 0, true)
        end
    end)
    if not ok then Report(err) end
end

local buttonTries = 0
local buttonNote = "not tried yet"

-- The auction house window lives in Blizzard_AuctionHouseUI, which is
-- loaded on demand, so at AUCTION_HOUSE_SHOW the frame may not exist yet.
-- Retry a few times over the next seconds, and again when that addon loads.
local function EnsureScanButton()
    if scanButton then
        scanButton:SetShown(Enabled())
        return
    end
    local parent = AuctionHouseFrame or AuctionFrame
    if not parent then
        buttonTries = buttonTries + 1
        buttonNote = "no auction frame yet (try " .. buttonTries .. ")"
        if buttonTries <= 10 then C_Timer.After(0.5, EnsureScanButton) end
        return
    end
    buttonNote = "created on " .. (parent:GetName() or "?")
    scanButton = CreateFrame("Button", "UlRemedyAuctionScanButton", parent, "UIPanelButtonTemplate")
    scanButton:SetSize(110, 22)
    -- Top right of the window, left of the close button.
    local close = parent.CloseButton or _G[parent:GetName() .. "CloseButton"]
    if close then
        scanButton:SetPoint("RIGHT", close, "LEFT", -4, 0)
    else
        scanButton:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -32, -4)
    end
    scanButton:SetText("Scan prices")
    -- The window's border art is drawn over children at nearby frame
    -- levels (the button took clicks but was invisible on 1.8.1), so lift
    -- it a whole stratum. Tooltips still sit above it.
    scanButton:SetFrameStrata("DIALOG")
    scanButton:SetFrameLevel(parent:GetFrameLevel() + 10)
    scanButton:SetScript("OnClick", function() RequestScan(false) end)
    scanButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("Scan auction prices")
        GameTooltip:AddLine("Goes through the auction house and remembers the lowest price per item, for the tooltips. It takes about a quarter of a minute, starts with the prices that are oldest, and stores as it goes. It shows in the Buy list while it runs; your own search ends it, and it stands still while you are selling. This also happens quietly when the auction house opens and the last scan is older than 15 minutes. Browsing and searching are remembered on their own.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    scanButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    scanButton:SetShown(Enabled())
end

------------------------------------------------------------------------
-- The tooltip lines
------------------------------------------------------------------------

local function AgeText(at)
    local s = time() - (at or 0)
    if s < 0 then s = 0 end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    if s < 86400 then return math.floor(s / 3600) .. " h ago" end
    return math.floor(s / 86400) .. " d ago"
end

-- Plain text with coin icons, not Blizzard's SetTooltipMoney: that one
-- lays out a money frame from font string widths, which are secret values
-- in some tooltips (the loot roll window's item, for one) and the
-- arithmetic on them errors when an addon triggered it. Text with |T coin
-- textures needs no layout and looks the same.
local function MoneyLine(tooltip, prefix, amount, suffix)
    tooltip:AddLine(prefix .. " " .. UlRemedy.MoneyText(amount) .. (suffix and (" " .. suffix) or ""), 1, 1, 1)
end

-- How many of the item the tooltip is about: the bag or inventory slot it
-- was built from, else what the SetBagItem/SetInventoryItem hooks saw.
local function StackCount(tooltip)
    if tooltip.GetPrimaryTooltipInfo then
        local ok, info = pcall(tooltip.GetPrimaryTooltipInfo, tooltip)
        if ok and info and info.getterName and info.getterArgs then
            local args = info.getterArgs
            if info.getterName == "GetBagItem" and C_Container and C_Container.GetContainerItemInfo then
                local ok2, itemInfo = pcall(C_Container.GetContainerItemInfo, args[1], args[2])
                local n = ok2 and itemInfo and PlainNumber(itemInfo.stackCount)
                if n and n > 0 then return n end
            elseif info.getterName == "GetInventoryItem" and GetInventoryItemCount then
                local ok2, n = pcall(GetInventoryItemCount, args[1], args[2])
                n = ok2 and PlainNumber(n)
                if n and n > 0 then return n end
            end
        end
    end
    local n = PlainNumber(tooltip.ulRemedyStack)
    if n and n > 0 then return n end
    return 1
end

local function AddLines(tooltip, itemID)
    if not Enabled() or not itemID or not home then return end
    if tooltip.ulRemedyAuctionID == itemID then return end
    local rec = home.items[itemID]
    local sales = UlRemedy.AuctionSalesLine and UlRemedy.AuctionSalesLine(itemID)
    if not (rec and rec.p) and not sales then return end
    tooltip.ulRemedyAuctionID = itemID
    if rec and rec.p then
        local count = StackCount(tooltip)
        MoneyLine(tooltip, "Auction:", rec.p, "(" .. AgeText(rec.at) .. (rec.s and ", shared" or "") .. ")")
        if count > 1 then
            MoneyLine(tooltip, "Auction x" .. count .. ":", rec.p * count)
        end
    end
    if sales then tooltip:AddLine(sales, 0.8, 0.8, 0.8) end
    tooltip:Show()
end

local function ItemIDFromTooltip(tooltip)
    if tooltip.GetItem then
        local _, link = tooltip:GetItem()
        if link then
            local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
            return getInstant and getInstant(link)
        end
    end
end

local function HookTooltips()
    local tooltips = { GameTooltip, ItemRefTooltip }
    for _, tt in ipairs(tooltips) do
        if tt and tt.HookScript then
            tt:HookScript("OnTooltipCleared", function(tooltip)
                tooltip.ulRemedyAuctionID = nil
                tooltip.ulRemedyStack = nil
            end)
        end
    end
    -- Stack count fallback for clients without GetPrimaryTooltipInfo.
    if GameTooltip.SetBagItem then
        hooksecurefunc(GameTooltip, "SetBagItem", function(self, bag, slot)
            if C_Container and C_Container.GetContainerItemInfo then
                local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
                self.ulRemedyStack = ok and info and PlainNumber(info.stackCount) or nil
            elseif GetContainerItemInfo then
                local _, n = GetContainerItemInfo(bag, slot)
                self.ulRemedyStack = PlainNumber(n)
            end
        end)
    end
    if GameTooltip.SetInventoryItem and GetInventoryItemCount then
        hooksecurefunc(GameTooltip, "SetInventoryItem", function(self, unit, slot)
            local ok, n = pcall(GetInventoryItemCount, unit, slot)
            self.ulRemedyStack = ok and PlainNumber(n) or nil
        end)
    end

    local function Safe(tooltip, itemID)
        local ok, err = pcall(AddLines, tooltip, itemID)
        if not ok then Report(err) end
    end
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
       and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
            Safe(tooltip, (data and data.id) or ItemIDFromTooltip(tooltip))
        end)
    else
        for _, tt in ipairs(tooltips) do
            if tt and tt.HookScript then
                tt:HookScript("OnTooltipSetItem", function(tooltip)
                    Safe(tooltip, ItemIDFromTooltip(tooltip))
                end)
            end
        end
    end
end

------------------------------------------------------------------------
-- Commands and events
------------------------------------------------------------------------

function UlRemedy.AuctionDebug()
    if not market then InitRealm() end
    local items = 0
    if home then for _ in pairs(home.items) do items = items + 1 end end
    print(UlRemedy.name .. ": auction prices for " .. RealmKey() .. ": " .. items .. " items known.")
    local goblin = DB and DB.realms[RealmKey() .. "/neutral"]
    if goblin then
        local n = 0
        for _ in pairs(goblin.items) do n = n + 1 end
        print("  the goblin auction house: " .. n .. " items known, kept apart and not shown in tooltips.")
    end
    print("  house last opened: " .. ((market and market == neutral) and "goblin (15% cut)" or "your faction's (5% cut)")
        .. "; the scan lines below are for that house.")
    if market and market.scanned then
        print("  last finished scan " .. AgeText(market.scanned.at) .. ": "
            .. (market.scanned.auctions and (market.scanned.auctions .. " auctions, ") or "")
            .. tostring(market.scanned.items) .. " item prices"
            .. (market.scanned.pages and (" in " .. market.scanned.pages .. " requests") or "") .. ".")
    else
        print("  no full scan yet. Press Scan prices in the auction house.")
    end
    print("  this session: browse " .. stats.browse .. ", commodity " .. stats.commodity
        .. ", item " .. stats.item .. ", replicate " .. stats.replicate .. ", classic " .. stats.classic)
    local api = {}
    api[#api + 1] = "C_AuctionHouse " .. (C_AuctionHouse and "yes" or "no")
    api[#api + 1] = "ReplicateItems " .. ((C_AuctionHouse and C_AuctionHouse.ReplicateItems) and "yes" or "no")
    api[#api + 1] = "GetBrowseResults " .. ((C_AuctionHouse and C_AuctionHouse.GetBrowseResults) and "yes" or "no")
    api[#api + 1] = "GetAuctionItemInfo " .. (GetAuctionItemInfo and "yes" or "no")
    api[#api + 1] = "GetPrimaryTooltipInfo " .. (GameTooltip.GetPrimaryTooltipInfo and "yes" or "no")
    print("  client: " .. table.concat(api, ", "))
    if market and market.scanLog and #market.scanLog > 0 then
        print("  requests for the full list, oldest first:")
        for _, e in ipairs(market.scanLog) do
            local parts = { date("%d.%m %H:%M", e.at), e.auto and "on opening" or "button" }
            if e.walk then
                parts[#parts + 1] = tostring(e.items or 0) .. " prices in " .. tostring(e.pages or 0) .. " requests"
                if e.took then parts[#parts + 1] = e.took .. " s" end
                parts[#parts + 1] = e.stop and ("stopped: " .. e.stop) or (e.took and "finished" or "running")
            end
            if e.wait then parts[#parts + 1] = "list after " .. e.wait .. " s, " .. tostring(e.n) .. " auctions" end
            if e.read then parts[#parts + 1] = "stored after " .. e.read .. " s" end
            if e.gone then parts[#parts + 1] = "list gone at " .. e.gone .. "%" end
            if e.err then parts[#parts + 1] = "error " .. tostring(e.err) end
            if e.closed then parts[#parts + 1] = "window closed after " .. e.closed .. " s" end
            if e.timeout and not e.wait then parts[#parts + 1] = "no list in " .. e.timeout .. " s" end
            if not (e.walk or e.wait or e.err or e.closed or e.timeout) then parts[#parts + 1] = "still waiting" end
            print("    " .. table.concat(parts, ", "))
        end
    end
    if walk then
        print("  scanning now: " .. WalkCount(walk) .. " prices in " .. walk.pages .. " requests"
            .. (walk.paused and ", standing still while a sell panel is shown" or "") .. ".")
    end
    if scanJob then
        print("  reading a full list: " .. (scanJob.index - 1) .. " of " .. scanJob.n .. " auctions so far.")
    end
    local shown = scanButton and (scanButton:IsShown() and "shown" or "hidden") or "none"
    print("  scan button: " .. buttonNote .. ", " .. shown
        .. ", auction frame " .. ((AuctionHouseFrame or AuctionFrame) and "exists" or "missing"))
    if lastError then print("  last error: " .. lastError) end
end

------------------------------------------------------------------------
-- For AuctionShare.lua
------------------------------------------------------------------------

-- The price table for this realm and faction: itemID -> { p, at, q, s }.
-- s is set on prices that came from another player.
function UlRemedy.AuctionMarket()
    if not home then InitRealm() end
    return home
end

-- Store a price heard from another player. Newer wins; a price we saw
-- ourselves within the last ten minutes is kept over a shared one.
function UlRemedy.AuctionMergeShared(itemID, price, at)
    if not home then InitRealm() end
    if not home then return false end
    local cur = home.items[itemID]
    if cur then
        if cur.at and cur.at >= at then return false end
        if not cur.s and cur.at and at - cur.at < 600 then return false end
    end
    home.items[itemID] = { p = price, at = at, q = 1, s = true }
    return true
end

function UlRemedy.ResetAuctionPrices()
    if not DB then return end
    DB.realms[RealmKey()] = nil
    DB.realms[RealmKey() .. "/neutral"] = nil
    home, neutral, market = nil, nil, nil
    InitRealm()
    print(UlRemedy.name .. ": forgot every auction price for " .. RealmKey() .. ".")
end

function UlRemedy.RefreshAuctionPrices()
    if scanButton then scanButton:SetShown(Enabled()) end
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
-- The retail and classic auction events do not all exist on one client,
-- and registering an unknown event is an error, so each is tried alone.
for _, event in ipairs({
    "AUCTION_HOUSE_SHOW",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED",
    "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
    "REPLICATE_ITEM_LIST_UPDATE", "AUCTION_ITEM_LIST_UPDATE",
    "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_BROWSE_FAILURE",
}) do
    pcall(frame.RegisterEvent, frame, event)
end

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == UlRemedy.name then
            InitDB()
        elseif arg1 == "Blizzard_AuctionHouseUI" or arg1 == "Blizzard_AuctionUI" then
            if Enabled() then EnsureScanButton() end
        end
        return
    elseif event == "PLAYER_LOGIN" then
        InitRealm()
        HookTooltips()
        if C_AuctionHouse and hooksecurefunc then
            for _, fn in ipairs({ "SendBrowseQuery", "SearchForItemKeys", "SearchForFavorites" }) do
                if type(C_AuctionHouse[fn]) == "function" then hooksecurefunc(C_AuctionHouse, fn, WalkForeignQuery) end
            end
        end
        self:UnregisterEvent("PLAYER_LOGIN")
        return
    end
    if not Enabled() then return end
    local ok, err = pcall(function()
        if event == "AUCTION_HOUSE_SHOW" then
            EnterHouse()
            EnsureScanButton()
            -- The quiet scan: a moment after opening, so the window is up
            -- first; skipped when the last scan is under 15 minutes old.
            C_Timer.After(2, function()
                if Enabled() and not scanJob and not walk then
                    local ok, err = pcall(RequestScan, true)
                    if not ok then Report(err) end
                end
            end)
        elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
            local batch = ReadBrowseResults(event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and arg1 or nil)
            WalkAnswer(batch)
        elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
            WalkStop("the auction house refused the request")
        elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
            ReadCommodityResults(arg1)
        elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
            ReadItemResults(arg1)
        elseif event == "AUCTION_HOUSE_CLOSED" then
            if scanPending and scanEntry then ScanMark("closed", time() - scanEntry.at) end
            WalkStop("the window was closed")
        elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
            if scanPending and scanEntry then ScanMark("err", PlainNumber(arg1) or "?") end
        elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
            if scanPending and C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems then
                scanPending = false
                if scanEntry then
                    ScanMark("wait", time() - scanEntry.at)
                    ScanMark("n", PlainNumber(C_AuctionHouse.GetNumReplicateItems()) or 0)
                end
                ReadFullList(C_AuctionHouse.GetNumReplicateItems, C_AuctionHouse.GetReplicateItemInfo, "replicate")
            end
        elseif event == "AUCTION_ITEM_LIST_UPDATE" then
            if scanPending and GetNumAuctionItems and GetAuctionItemInfo then
                scanPending = false
                ReadFullList(function() return GetNumAuctionItems("list") end,
                    function(i) return GetAuctionItemInfo("list", i) end, "classic")
            end
        end
    end)
    if not ok then Report(err) end
end)

------------------------------------------------------------------------
-- Post button log (/ur ahlog)
--
-- Posting sometimes needs a fast double click, mostly while a scan runs.
-- The cause is not known yet. This keeps a short log, in memory only, of
-- every time the client enables or disables a Post button, every click on
-- one and every throttle event, each with what the scan was doing then.
-- /ur ahlog saves it to UlRemedyForeverDB.probe.ahpost for reading.
-- It only listens; hooksecurefunc does not touch the buttons.
------------------------------------------------------------------------
local postLog, postHooked = {}, {}
local function ScanPhase()
    return walk and (walk.paused and "scan paused" or "scanning") or (scanJob and "reading") or (scanPending and "waiting") or "idle"
end
local function PostNote(what)
    if #postLog >= 400 then table.remove(postLog, 1) end
    postLog[#postLog + 1] = ("%.2f %s [%s]"):format(GetTime(), what, ScanPhase())
end
local function HookPostButtons()
    local ah = AuctionHouseFrame
    if not ah then return end
    for _, panel in ipairs({ "ItemSellFrame", "CommoditiesSellFrame" }) do
        local b = type(ah[panel]) == "table" and ah[panel].PostButton
        if type(b) == "table" and not postHooked[panel] then
            postHooked[panel] = true
            if b.SetEnabled then hooksecurefunc(b, "SetEnabled", function(_, on) PostNote(panel .. " SetEnabled " .. tostring(on and true or false)) end) end
            if b.HookScript then
                b:HookScript("OnMouseDown", function() PostNote(panel .. " mouse down") end)
                b:HookScript("OnMouseUp", function() PostNote(panel .. " mouse up") end)
                b:HookScript("OnClick", function() PostNote(panel .. " CLICK") end)
            end
        end
    end
end
local postWatch = CreateFrame("Frame")
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
    "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "REPLICATE_ITEM_LIST_UPDATE" }) do
    pcall(postWatch.RegisterEvent, postWatch, event)
end
postWatch:SetScript("OnEvent", function(_, event, arg1)
    if event == "AUCTION_HOUSE_SHOW" then
        pcall(HookPostButtons)
        C_Timer.After(1, function() pcall(HookPostButtons) end)
    end
    local detail = PlainNumber(arg1)
    PostNote(event .. (detail and (" " .. detail) or ""))
end)

function UlRemedy.AuctionPostLog()
    UlRemedyForeverDB = UlRemedyForeverDB or {}
    UlRemedyForeverDB.probe = UlRemedyForeverDB.probe or {}
    UlRemedyForeverDB.probe.ahpost = { at = date("%Y-%m-%d %H:%M:%S"), log = postLog }
    print(UlRemedy.name .. ": post button log saved, " .. #postLog .. " lines. /reload writes it to disk.")
end
