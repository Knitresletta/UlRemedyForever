-- Auction Sales: how often what you post sells, and how often it expires.
--
-- The auction house tells you by letter. On Forever (probe 13.12.2026):
--   * sold: a letter with an invoice of type "seller" that names the item
--     and how many (GetInboxInvoiceInfo: type, item name, buyer, price,
--     ..., count as the 11th value). It carries the item's name only, no
--     ID and no attachment.
--   * expired: a letter whose subject is AUCTION_EXPIRED_MAIL_SUBJECT
--     ("Auction expired: %s") with the item attached. The subject comes
--     from the client's own string, so other languages work. The attached
--     item has not been seen yet; it is read the usual way and guarded.
-- "Sale Pending" letters (another invoice type) and cancelled auctions are
-- not counted.
--
-- Counted in items, not in auctions: 260 cloth sold in four lots and 40
-- expiring is 260 sold and 40 expired.
--
-- The inbox is read when the mailbox is open. A letter stays there for up
-- to 30 days, so each is remembered by what it says and when it runs out
-- (now plus the days it has left, which stays put), and counted once.
--
-- Stored with the prices, per realm and faction:
--   market.sales[itemID] = { s, e, xs, xe }: sold and expired, your own
--     and (xs, xe) what others shared.
--   market.saleNames[name] = itemID: learned at the sell panel.
--   market.saleSeen[key] = { expiry, ... }: letters already counted.
--
-- New counts are handed to AuctionShare.lua, which sends them to the
-- hidden channel when Price Sharing is on: item ID, how many sold, how
-- many expired. No prices, no buyer. Follows the Auction Prices switch.

local SAME_LETTER = 900          -- seconds two readings of one letter may differ
local MAX_UNITS = 100000         -- per shared entry; anything above is garbage

local stats = { letters = 0, counted = 0, unknown = {}, sharedIn = 0 }
local pending = false
local expiredPattern

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.auction
end

local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function Market()
    local m = UlRemedy.AuctionMarket and UlRemedy.AuctionMarket()
    if not m then return nil end
    m.sales = m.sales or {}
    m.saleNames = m.saleNames or {}
    m.saleSeen = m.saleSeen or {}
    return m
end

local function Tally(m, itemID)
    local t = m.sales[itemID]
    if not t then
        t = { s = 0, e = 0, xs = 0, xe = 0 }
        m.sales[itemID] = t
    end
    return t
end

function UlRemedy.AuctionSalesLearn(name, itemID)
    local m = Market()
    if m and type(name) == "string" and name ~= "" and type(itemID) == "number" then
        m.saleNames[name] = itemID
    end
end

-- The name on a sale letter, to an item ID: what the sell panel taught
-- us, then the names the Inventory Tracker has seen.
local inventoryNames
local function ItemForName(m, name)
    if m.saleNames[name] then return m.saleNames[name] end
    if not inventoryNames then
        inventoryNames = {}
        local items = type(UlRemedyForeverInventoryDB) == "table" and UlRemedyForeverInventoryDB.items
        if type(items) == "table" then
            for itemID, rec in pairs(items) do
                if type(rec) == "table" and type(rec.name) == "string" and type(itemID) == "number" then
                    -- Two items with one name: neither can be told apart.
                    inventoryNames[rec.name] = inventoryNames[rec.name] == nil and itemID or false
                end
            end
        end
    end
    return inventoryNames[name] or nil
end

local function ExpiredPattern()
    if expiredPattern == nil then
        expiredPattern = false
        if type(AUCTION_EXPIRED_MAIL_SUBJECT) == "string" and AUCTION_EXPIRED_MAIL_SUBJECT:find("%%s") then
            local escaped = AUCTION_EXPIRED_MAIL_SUBJECT:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
            expiredPattern = "^" .. escaped:gsub("%%s", "(.+)") .. "$"
        end
    end
    return expiredPattern
end

-- One letter: kind ("s" or "e"), itemID, units, and what tells it apart.
local function ReadLetter(m, i)
    local _, _, _, subject, money, _, daysLeft, itemCount = GetInboxHeaderInfo(i)
    subject, money, daysLeft = Plain(subject), Plain(money), Plain(daysLeft)
    if type(subject) ~= "string" or type(daysLeft) ~= "number" then return nil end
    if GetInboxInvoiceInfo then
        local kind, name, _, _, buyout, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
        kind, name = Plain(kind), Plain(name)
        if kind == "seller" and type(name) == "string" then
            local units = Plain(count)
            if type(units) ~= "number" or units < 1 then units = Plain(buyout) end
            if type(units) ~= "number" or units < 1 then units = 1 end
            local itemID = ItemForName(m, name)
            if not itemID then
                stats.unknown[name] = true
                return nil
            end
            return "s", itemID, units, subject .. "|" .. tostring(money or 0), daysLeft
        end
        if kind ~= nil then return nil end   -- another kind of invoice
    end
    local pattern = ExpiredPattern()
    if pattern and subject:match(pattern) and Plain(itemCount) and GetInboxItemLink then
        local link = Plain(GetInboxItemLink(i, 1))
        local itemID = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if not itemID then return nil end
        local _, _, _, count = GetInboxItem(i, 1)
        local units = Plain(count)
        if type(units) ~= "number" or units < 1 then units = 1 end
        return "e", itemID, units, subject, daysLeft
    end
end

local function ScanInbox()
    pending = false
    if not Enabled() then return end
    local m = Market()
    if not (m and GetInboxNumItems and GetInboxHeaderInfo) then return end
    local now = time()
    for key, list in pairs(m.saleSeen) do
        for j = #list, 1, -1 do
            if list[j] < now - SAME_LETTER then table.remove(list, j) end
        end
        if #list == 0 then m.saleSeen[key] = nil end
    end
    local matched = {}       -- key -> { index into saleSeen[key] = true }
    local fresh = {}         -- itemID -> { s, e }
    local n = Plain(GetInboxNumItems()) or 0
    stats.letters = 0
    for i = 1, n do
        local kind, itemID, units, what, daysLeft = ReadLetter(m, i)
        if kind then
            stats.letters = stats.letters + 1
            local key = kind .. "|" .. itemID .. "|" .. units .. "|" .. what
            local expiry = now + daysLeft * 86400
            local list = m.saleSeen[key]
            if not list then
                list = {}
                m.saleSeen[key] = list
            end
            matched[key] = matched[key] or {}
            local found
            for j, x in ipairs(list) do
                if not matched[key][j] and math.abs(x - expiry) <= SAME_LETTER then
                    found = j
                    break
                end
            end
            if found then
                matched[key][found] = true
            else
                list[#list + 1] = expiry
                matched[key][#list] = true
                local t = Tally(m, itemID)
                local f = fresh[itemID] or { s = 0, e = 0 }
                fresh[itemID] = f
                if kind == "s" then
                    t.s = t.s + units
                    f.s = f.s + units
                else
                    t.e = t.e + units
                    f.e = f.e + units
                end
                stats.counted = stats.counted + 1
            end
        end
    end
    if next(fresh) and UlRemedy.AuctionShareSales then
        local ok, err = pcall(UlRemedy.AuctionShareSales, fresh)
        if not ok then stats.error = err end
    end
end

-- Counts from another player, by way of AuctionShare.lua.
function UlRemedy.AuctionSalesMergeShared(itemID, sold, expired)
    if type(itemID) ~= "number" or type(sold) ~= "number" or type(expired) ~= "number" then return false end
    if sold < 0 or expired < 0 or sold + expired <= 0 or sold > MAX_UNITS or expired > MAX_UNITS then return false end
    local m = Market()
    if not m then return false end
    local t = Tally(m, itemID)
    t.xs = (t.xs or 0) + sold
    t.xe = (t.xe or 0) + expired
    stats.sharedIn = stats.sharedIn + 1
    return true
end

-- "Sold 260 of 300 posted (87%)", or nil when nothing is known.
function UlRemedy.AuctionSalesLine(itemID)
    if not Enabled() then return nil end
    local m = Market()
    local t = m and m.sales[itemID]
    if not t then return nil end
    local shared = (t.xs or 0) + (t.xe or 0)
    local sold = (t.s or 0) + (t.xs or 0)
    local total = sold + (t.e or 0) + (t.xe or 0)
    if total <= 0 then return nil end
    return ("Sold %d of %d posted (%d%%%s)"):format(sold, total, math.floor(100 * sold / total + 0.5),
        shared > 0 and ((t.s or 0) + (t.e or 0) > 0 and ", with shared" or ", shared") or "")
end

function UlRemedy.AuctionSalesDebug()
    local m = Market()
    local items, own, shared = 0, 0, 0
    if m then
        for _, t in pairs(m.sales) do
            items = items + 1
            own = own + (t.s or 0) + (t.e or 0)
            shared = shared + (t.xs or 0) + (t.xe or 0)
        end
    end
    local names = {}
    for name in pairs(stats.unknown) do names[#names + 1] = name end
    table.sort(names)
    print(UlRemedy.name .. ": auction sales: " .. items .. " items known, " .. own .. " of your own counted, "
        .. shared .. " shared; auction letters in the last inbox read: " .. stats.letters
        .. ", newly counted this session: " .. stats.counted .. ", shared entries received: " .. stats.sharedIn)
    if #names > 0 then
        print("  sale letters whose item name is not recognised yet (post the item once, or have it in your bags): " .. table.concat(names, ", "))
    end
    if stats.error then print("  last error: " .. tostring(stats.error)) end
end

local frame = CreateFrame("Frame", "UlRemedyAuctionSalesFrame")
frame:RegisterEvent("MAIL_SHOW")
frame:RegisterEvent("MAIL_INBOX_UPDATE")
frame:SetScript("OnEvent", function()
    if pending or not Enabled() then return end
    pending = true
    C_Timer.After(0.5, function()
        local ok, err = pcall(ScanInbox)
        if not ok then
            pending = false
            stats.error = err
        end
    end)
end)
