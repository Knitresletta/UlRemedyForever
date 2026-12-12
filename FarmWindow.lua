-- Farm window: the farming session in detail. Four tabs over one list.
--
--   Zones    one row per zone and instance: time there, value, value per
--            hour, and for an instance the runs and the value per run.
--            Click a row to see only that zone in the Sources tab. "All
--            sessions" adds up every kept session and the live one.
--   Sources  one row per mob, node, chest and the pseudo sources (Fishing,
--            Group, Other): how many, what it gave, value per kill and per
--            hour. Hover a row for its items.
--   Log      the live session's receipts, newest first.
--   History  the finished sessions of this character, newest first. Click
--            one to see it in the Sources tab, Shift-right-click deletes.
--
-- A kept session shows its total at the prices of the moment it ended;
-- its per-source rows are priced now, since a session stores items and
-- not prices, so the rows may not add up to the total exactly.
--
-- It reads from Farm.lua and writes nothing, except deleting a kept
-- session through Farm.DeleteSession. Opened by clicking the bar, by Farm
-- session in the minimap menu and by /ur farmwin. Built from
-- BasicFrameTemplateWithInset, WowScrollBoxList with MinimalScrollBar and
-- UIPanelButtonTemplate, like the Sources window.

local Farm = UlRemedy.Farm

local WIDTH, HEIGHT = 580, 420
local ROW_H = 18
local LIST_REFRESH_SECONDS = 2      -- new data is shown within this
local RATE_REFRESH_SECONDS = 15     -- with no new data, the per-hour column is refreshed this often
local MAX_TOOLTIP_ITEMS = 12
local MAX_COLUMNS = 6

local TABS = { "sources", "zones", "log", "history" }
local TAB_TITLES = { sources = "Sources", zones = "Zones", log = "Log", history = "History" }

-- { title, width, justify }; widths add up to the list's inner width.
local LAYOUTS = {
    sources = {
        { "Source", 196, "LEFT" }, { "Count", 50, "RIGHT" }, { "Value", 92, "RIGHT" },
        { "Per kill", 92, "RIGHT" }, { "Per hour", 92, "RIGHT" },
    },
    zones = {
        { "Zone", 170, "LEFT" }, { "Time", 72, "RIGHT" }, { "Value", 92, "RIGHT" }, { "Per hour", 92, "RIGHT" },
        { "Per run", 96, "RIGHT" },
    },
    log = {
        { "Time", 48, "LEFT" }, { "What", 204, "LEFT" }, { "Value", 92, "RIGHT" }, { "", 12, "LEFT" },
        { "From", 166, "LEFT" },
    },
    history = {
        { "Ended", 104, "LEFT" }, { "Time", 76, "RIGHT" }, { "Value", 100, "RIGHT" }, { "Per hour", 100, "RIGHT" },
        { "Kills", 66, "RIGHT" }, { "Gathers", 76, "RIGHT" },
    },
}

local window
local tab = "sources"
local viewing            -- a kept session shown in the Sources tab, nil for the live one
local zoneFilter         -- a zone key: the Sources tab shows only that zone
local allSessions = false -- the Zones tab adds up every session
local listPending = false
local lastListAt = 0
local lastRevision = -1

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.farm
end

local function Money(amount)
    return UlRemedy.MoneyText(math.floor((amount or 0) + 0.5))
end

local function ItemName(itemID)
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name = getItemInfo and getItemInfo(itemID)
    if type(name) == "string" and not (issecretvalue and issecretvalue(name)) then return name end
    return "item " .. itemID
end

local function Stamp(fmt, t)
    return (date and t) and date(fmt, t) or "?"
end

------------------------------------------------------------------------
-- Rows
------------------------------------------------------------------------

local Refresh   -- defined below

local function RowTooltip(self)
    local data = self.data
    if not data then return end
    if data.itemID then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetItemByID then GameTooltip:SetItemByID(data.itemID) end
        GameTooltip:Show()
    elseif data.source then
        local row = data.source
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(row.name)
        if row.coin > 0 then GameTooltip:AddDoubleLine("Coin", Money(row.coin), 0.8, 0.8, 0.8, 1, 1, 1) end
        for i, it in ipairs(row.items) do
            if i > MAX_TOOLTIP_ITEMS then
                GameTooltip:AddLine("and " .. (#row.items - MAX_TOOLTIP_ITEMS) .. " more", 0.6, 0.6, 0.6)
                break
            end
            GameTooltip:AddDoubleLine(it.n .. "x " .. ItemName(it.id), Money(it.value), 0.8, 0.8, 0.8, 1, 1, 1)
        end
        if row.coin == 0 and #row.items == 0 then GameTooltip:AddLine("Nothing looted from it.", 0.6, 0.6, 0.6) end
        GameTooltip:Show()
    elseif data.zone then
        local row = data.zone
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(row.name)
        GameTooltip:AddDoubleLine("Kills", tostring(row.kills), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Gathers", tostring(row.gathers), 0.8, 0.8, 0.8, 1, 1, 1)
        if row.runs then
            GameTooltip:AddDoubleLine("Runs", row.runs .. ", " .. Farm.Duration(row.secondsPerRun) .. " each", 0.8, 0.8, 0.8, 1, 1, 1)
        end
        if not allSessions then GameTooltip:AddLine("Click to see only this zone's sources.", 0.7, 0.7, 0.7, true) end
        GameTooltip:Show()
    elseif data.sessionIndex then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Finished session")
        GameTooltip:AddLine("Click to see its sources. Shift-right-click deletes it.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end
end

local function RowClick(self, button)
    local data = self.data
    if data and data.zone then
        if button == "LeftButton" and not allSessions then
            zoneFilter = data.zone.key
            tab = "sources"
            Refresh(true)
        end
        return
    end
    if not data or not data.sessionIndex then return end
    if button == "RightButton" then
        if IsShiftKeyDown and IsShiftKeyDown() then
            if viewing == Farm.Sessions()[data.sessionIndex] then viewing = nil end
            Farm.DeleteSession(data.sessionIndex)
            Refresh(true)
        end
        return
    end
    viewing = Farm.Sessions()[data.sessionIndex]
    zoneFilter = nil
    tab = "sources"
    Refresh(true)
end

local function InitRow(button, data)
    if not button.cols then
        button.cols = {}
        for i = 1, MAX_COLUMNS do
            local fs = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetWordWrap(false)
            button.cols[i] = fs
        end
        local hl = button:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.06)
        button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        button:SetScript("OnEnter", RowTooltip)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
        button:SetScript("OnClick", RowClick)
    end
    button.data = data
    local layout = LAYOUTS[data.layout]
    local x = 4
    for i = 1, MAX_COLUMNS do
        local fs, col = button.cols[i], layout[i]
        if col then
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", x, 0)
            fs:SetWidth(col[2] - 4)
            fs:SetJustifyH(col[3])
            fs:SetText(data.text[i] or "")
            if i == 1 and data.dim then fs:SetTextColor(0.6, 0.6, 0.6) else fs:SetTextColor(1, 1, 1) end
            fs:Show()
            x = x + col[2]
        else
            fs:Hide()
        end
    end
end

------------------------------------------------------------------------
-- Data
------------------------------------------------------------------------

local function SourceRows(dp)
    for _, row in ipairs(Farm.Sources(viewing, zoneFilter)) do
        local count = row.kills + row.gathers
        local pseudo = not row.key:find(":", 1, true)
        dp:Insert({
            layout = "sources", source = row, dim = pseudo,
            text = {
                row.name,
                count > 0 and tostring(count) or "-",
                Money(row.value),
                row.perKill and Money(row.perKill) or "-",
                row.perHour and Money(row.perHour) or "-",
            },
        })
    end
end

local function ZoneRows(dp)
    for _, row in ipairs(Farm.Zones(allSessions and "all" or viewing)) do
        dp:Insert({
            layout = "zones", zone = row,
            text = {
                row.name,
                Farm.Duration(row.seconds),
                Money(row.value),
                row.perHour and Money(row.perHour) or "-",
                row.runs and (Money(row.perRun) .. " x" .. row.runs) or "",
            },
        })
    end
end

local function LogRows(dp)
    local log = Farm.Log()
    for i = #log, 1, -1 do
        local e = log[i]
        local what, value
        if e.item then
            what = ItemName(e.item) .. ((e.n or 1) > 1 and (" x" .. e.n) or "")
            value = Farm.ItemValue(e.item) * (e.n or 1)
        else
            what, value = "Coin", e.coin or 0
        end
        dp:Insert({
            layout = "log", itemID = e.item,
            text = { Stamp("%H:%M", e.t), what, Money(value), "", Farm.SourceName(e.key) },
        })
    end
end

local function HistoryRows(dp)
    for i, s in ipairs(Farm.Sessions()) do
        local t = Farm.Totals(s)
        local rate = Farm.PerHour(t.value, t.seconds)
        dp:Insert({
            layout = "history", sessionIndex = i,
            text = {
                Stamp("%d.%m %H:%M", s.endTime), Farm.Duration(t.seconds), Money(t.value),
                rate and Money(rate) or "-", tostring(t.kills), tostring(t.gathers),
            },
        })
    end
end

local EMPTY_TEXT = {
    sources = "Nothing yet. The first kill, gather or loot starts the session.",
    zones = "Nothing yet. Sessions from before version 1.41.0 have no zones.",
    log = "Nothing looted in this session yet.",
    history = "No finished sessions. Shift-click N on the bar ends one, and so does a break of ten minutes.",
}

local function Summary()
    local t = Farm.Totals(viewing)
    local rate = Farm.PerHour(t.value, t.seconds)
    local text = (rate and Money(rate) or "-") .. "/h    " .. Money(t.value) .. "    " .. Farm.Duration(t.seconds)
        .. "    " .. t.kills .. " kills    " .. t.gathers .. " gathers"
    if tab == "sources" and zoneFilter then
        text = "|cffffd100Only " .. Farm.ZoneName(zoneFilter) .. "|r    " .. text
    end
    if viewing then
        return "|cffffd100Session ended " .. Stamp("%d.%m %H:%M", viewing.endTime) .. "|r    " .. text
    end
    local state = Farm.State()
    if state == "waiting" then return "Waiting for the first kill, gather or loot." end
    if state == "paused" then text = text .. "    |cffffd100paused|r" end
    if state == "afk" then text = text .. "    |cffffd100AFK|r" end
    return text
end

local function RefreshList()
    lastListAt = GetTime()
    lastRevision = Farm.Revision()
    local dp = CreateDataProvider()
    if tab == "sources" then SourceRows(dp)
    elseif tab == "zones" then ZoneRows(dp)
    elseif tab == "log" then LogRows(dp)
    else HistoryRows(dp) end
    window.box:SetDataProvider(dp, true)

    local layout = LAYOUTS[tab]
    local x = 4
    for i = 1, MAX_COLUMNS do
        local fs, col = window.headers[i], layout[i]
        if col then
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", window.headerRow, "LEFT", x, 0)
            fs:SetWidth(col[2] - 4)
            fs:SetJustifyH(col[3])
            fs:SetText(col[1])
            fs:Show()
            x = x + col[2]
        else
            fs:Hide()
        end
    end
    window.empty:SetText(EMPTY_TEXT[tab])
    window.empty:SetShown(dp:GetSize() == 0)
    for _, name in ipairs(TABS) do
        local b = window.tabs[name]
        if name == tab then b:LockHighlight() else b:UnlockHighlight() end
    end
    window.back:SetShown(viewing ~= nil or zoneFilter ~= nil)
    window.back:SetText(zoneFilter and "All zones" or "Back to live")
    window.scope:SetShown(tab == "zones")
    window.scope:SetText(allSessions and "This session" or "All sessions")
end

-- now: rebuild the list at once (a click). Otherwise the summary line is
-- updated every second with the clock, and the list is rebuilt only when
-- something was counted (at most every two seconds), or every fifteen
-- seconds for the per-hour column. Rebuilding it on every tick made a
-- few hundred item lookups and as many small tables every other second.
Refresh = function(now)
    if not window or not window:IsShown() then return end
    window.summary:SetText(Summary())
    local age = GetTime() - lastListAt
    if now then
        RefreshList()
    elseif Farm.Revision() == lastRevision then
        if (tab == "sources" or tab == "zones") and not viewing and age >= RATE_REFRESH_SECONDS then RefreshList() end
    elseif age >= LIST_REFRESH_SECONDS then
        RefreshList()
    elseif not listPending and C_Timer and C_Timer.After then
        listPending = true
        C_Timer.After(LIST_REFRESH_SECONDS, function()
            listPending = false
            if window and window:IsShown() then pcall(RefreshList) end
        end)
    end
end

------------------------------------------------------------------------
-- Frame
------------------------------------------------------------------------

local function CreateWindow()
    local f = CreateFrame("Frame", "UlRemedyFarmWindow", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(WIDTH, HEIGHT)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    tinsert(UISpecialFrames, "UlRemedyFarmWindow")
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    local title = f.TitleText or (f.TitleContainer and f.TitleContainer.TitleText)
    if title then title:SetText("Farm") end

    f.summary = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.summary:SetPoint("TOPLEFT", 16, -34)
    f.summary:SetPoint("RIGHT", -16, 0)
    f.summary:SetJustifyH("LEFT")
    f.summary:SetWordWrap(false)

    f.tabs = {}
    local prev
    for _, name in ipairs(TABS) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(72, 22)
        b:SetText(TAB_TITLES[name])
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 14, -56) end
        b:SetScript("OnClick", function()
            tab = name
            Refresh(true)
        end)
        f.tabs[name] = b
        prev = b
    end

    f.back = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.back:SetSize(120, 22)
    f.back:SetPoint("TOPRIGHT", -14, -56)
    f.back:SetText("Back to live")
    -- One step back at a time: the zone filter first, then the kept session.
    f.back:SetScript("OnClick", function()
        if zoneFilter then zoneFilter = nil else viewing = nil end
        Refresh(true)
    end)

    f.scope = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.scope:SetSize(110, 22)
    f.scope:SetPoint("RIGHT", f.back, "LEFT", -4, 0)
    f.scope:SetScript("OnClick", function()
        allSessions = not allSessions
        Refresh(true)
    end)

    f.headerRow = CreateFrame("Frame", nil, f)
    f.headerRow:SetPoint("TOPLEFT", 14, -84)
    f.headerRow:SetPoint("RIGHT", -34, 0)
    f.headerRow:SetHeight(16)
    f.headers = {}
    for i = 1, MAX_COLUMNS do
        local fs = f.headerRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetWordWrap(false)
        f.headers[i] = fs
    end

    local box = CreateFrame("Frame", nil, f, "WowScrollBoxList")
    local bar = CreateFrame("EventFrame", nil, f, "MinimalScrollBar")
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_H)
    view:SetElementInitializer("Button", InitRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
    box:SetPoint("TOPLEFT", f.headerRow, "BOTTOMLEFT", 0, -4)
    box:SetPoint("BOTTOMRIGHT", -34, 14)
    bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 4, 0)
    bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 4, 0)
    f.box = box

    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.empty:SetPoint("TOPLEFT", box, "TOPLEFT", 6, -8)
    f.empty:SetPoint("RIGHT", box, "RIGHT", -6, 0)
    f.empty:SetJustifyH("LEFT")

    f:SetScript("OnShow", function() Refresh(true) end)
    -- A new frame is shown by default; hidden here so the first toggle shows it.
    f:Hide()
    return f
end

------------------------------------------------------------------------
-- Hooks
------------------------------------------------------------------------

function UlRemedy.ToggleFarmWindow()
    if not Enabled() or not Farm.DB() then
        print(UlRemedy.name .. ": Farm is off. /ur farm turns it on.")
        return
    end
    if not window then
        local ok, got = pcall(CreateWindow)
        if not ok then
            print(UlRemedy.name .. ": Farm window could not be built: " .. tostring(got))
            return
        end
        window = got
    end
    if window:IsShown() then window:Hide() else window:Show() end
end

-- The bar listens first (FarmBar.lua loads before this file); the window
-- joins the same notification.
local barOnChange = Farm.OnChange
Farm.OnChange = function()
    if barOnChange then barOnChange() end
    if window and window:IsShown() then
        if not Enabled() then window:Hide() return end
        local ok, err = pcall(Refresh)
        if not ok then print(UlRemedy.name .. ": Farm window: " .. tostring(err)) end
    end
end

if UlRemedy.Register then
    UlRemedy.Register({
        id = UlRemedy.name .. ".farmwindow",
        title = "Farm session",
        icon = "Interface\\Icons\\INV_Misc_Coin_17",
        open = function() UlRemedy.ToggleFarmWindow() end,
        hidden = function() return not Enabled() end,
    })
end
