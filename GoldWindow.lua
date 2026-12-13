-- Gold History, the window (/ur gold): one line graph of gold over time
-- for a character, or for all characters in the ruleset being played.
-- The numbers come from GoldLog.lua; this file only draws.
--
-- Characters to the left (the total first), the period above the graph
-- (the last 48 hours by the hour, 7 days, 30 days, everything), and
-- under it what the period and the session being played came to.
-- The pointer over the graph gives the day and the amount.

local GoldLog = UlRemedy.GoldLog
local window
local selected = GoldLog.ALL
local span = "hours"
local SPANS = { { "hours", "48 hours" }, { 7, "7 days" }, { 30, "30 days" }, { nil, "All" } }

local function Print(text) print(UlRemedy.name .. ": " .. text) end

local function Gold(copper)
    local g = copper / 10000
    if g >= 100 then return string.format("%dg", math.floor(g + 0.5)) end
    if g >= 1 then return string.format("%.1fg", g) end
    return string.format("%ds", math.floor(copper / 100))
end

local function AllLabel()
    local inv = UlRemedy.Inventory
    for _, rec in ipairs(inv.Chars()) do
        if rec.key == inv.MyKey() and rec.ruleset ~= nil then
            return "All characters (" .. inv.RulesetName(rec) .. ")"
        end
    end
    return "All characters"
end

local function Line(graph, i)
    graph.lines[i] = graph.lines[i] or graph:CreateLine(nil, "ARTWORK")
    return graph.lines[i]
end

local function Draw()
    local f = window
    local graph = f.graph
    local series
    if span == "hours" then
        series = GoldLog.HourSeries(selected)
    else
        series = GoldLog.Series(selected, span)
    end
    local hourly = series and series.unit == "hour"
    for _, line in ipairs(graph.lines) do line:Hide() end
    graph.dot:Hide()
    graph.series = series
    if not series then
        f.empty:SetText("No gold recorded for this character yet. It gets its first point when it logs in.")
        f.empty:Show()
        f.stats:SetText("")
        f.stats2:SetText("")
        f.top:SetText("") f.bottom:SetText("") f.from:SetText("") f.to:SetText("")
        return
    end
    local values = series.values
    local n = #values
    local lo, hi = values[1], values[1]
    for _, v in ipairs(values) do
        if v < lo then lo = v end
        if v > hi then hi = v end
    end
    -- Room above and below, so the line does not ride the frame; a flat
    -- line sits in the middle.
    local pad = (hi - lo) * 0.1
    if pad == 0 then pad = math.max(hi * 0.1, 100) end
    local bottom, top = math.max(0, lo - pad), hi + pad
    graph.bottomValue, graph.topValue = bottom, top
    local w, h = graph:GetWidth(), graph:GetHeight()
    local function X(i) return n == 1 and w / 2 or (i - 1) / (n - 1) * w end
    local function Y(v) return (v - bottom) / (top - bottom) * h end
    if n == 1 then
        graph.dot:ClearAllPoints()
        graph.dot:SetPoint("CENTER", graph, "BOTTOMLEFT", X(1), Y(values[1]))
        graph.dot:Show()
        f.empty:SetText("One day so far. The line grows as the days go by.")
        f.empty:Show()
    else
        f.empty:Hide()
        for i = 1, n - 1 do
            local line = Line(graph, i)
            line:SetColorTexture(1, 0.82, 0, 1)
            line:SetThickness(2)
            line:SetStartPoint("BOTTOMLEFT", graph, X(i), Y(values[i]))
            line:SetEndPoint("BOTTOMLEFT", graph, X(i + 1), Y(values[i + 1]))
            line:Show()
        end
    end
    f.top:SetText(Gold(top))
    f.bottom:SetText(Gold(bottom))
    f.from:SetText(GoldLog.PointText(series, 1))
    f.to:SetText(hourly and "now" or "today")
    local change = values[n] - values[1]
    local function Signed(amount)
        local color = amount > 0 and "|cff40ff40+" or (amount < 0 and "|cffff4040-" or "|cffffffff")
        return color .. UlRemedy.MoneyText(math.abs(amount)) .. "|r"
    end
    -- The session being played, whatever period is shown: playing past
    -- midnight does not reset it.
    local session = GoldLog.Session(selected)
    f.stats:SetText("Now " .. UlRemedy.MoneyText(values[n])
        .. (session and ("    This session " .. Signed(session)) or ""))
    f.stats2:SetText((hourly and "48 hours " or "Period ") .. Signed(change)
        .. "    Highest " .. UlRemedy.MoneyText(hi) .. "    Lowest " .. UlRemedy.MoneyText(lo)
        .. (hourly and "" or ("    " .. n .. (n == 1 and " day" or " days"))))
end

local function Refresh()
    if not (window and window:IsShown()) then return end
    local f = window
    local inv = UlRemedy.Inventory
    local rows = { { key = GoldLog.ALL, text = AllLabel() } }
    for _, rec in ipairs(GoldLog.Chars()) do
        rows[#rows + 1] = { key = rec.key, text = inv.ColoredName(rec) }
    end
    local found = false
    for _, row in ipairs(rows) do if row.key == selected then found = true end end
    if not found then selected = GoldLog.ALL end
    for i, row in ipairs(rows) do
        local b = f.rows[i]
        if not b then
            b = CreateFrame("Button", nil, f)
            b:SetSize(150, 20)
            b:SetPoint("TOPLEFT", 14, -62 - (i - 1) * 21)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            b.text:SetPoint("LEFT", 6, 0)
            b.text:SetPoint("RIGHT", -4, 0)
            b.text:SetJustifyH("LEFT")
            b.text:SetWordWrap(false)
            b.mark = b:CreateTexture(nil, "BACKGROUND")
            b.mark:SetAllPoints()
            b.mark:SetColorTexture(1, 0.82, 0, 0.18)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.08)
            b:SetScript("OnClick", function(self)
                selected = self.key
                Refresh()
            end)
            f.rows[i] = b
        end
        b.key = row.key
        b.text:SetText(row.text)
        b.mark:SetShown(row.key == selected)
        b:Show()
    end
    for i = #rows + 1, #f.rows do f.rows[i]:Hide() end
    for _, b in ipairs(f.spans) do
        if b.span == span then b:LockHighlight() else b:UnlockHighlight() end
    end
    Draw()
end

-- The day under the pointer: a marker line and a tooltip.
local function Hover(graph)
    local series = graph.series
    if not (series and graph:IsMouseOver()) then
        graph.cursor:Hide()
        if graph.tipShown then GameTooltip:Hide() graph.tipShown = nil end
        return
    end
    local n = #series.values
    local x = GetCursorPosition() / graph:GetEffectiveScale() - graph:GetLeft()
    local w = graph:GetWidth()
    local i = n == 1 and 1 or math.floor(x / w * (n - 1) + 0.5) + 1
    if i < 1 then i = 1 elseif i > n then i = n end
    local px = n == 1 and w / 2 or (i - 1) / (n - 1) * w
    graph.cursor:ClearAllPoints()
    graph.cursor:SetPoint("TOP", graph, "TOPLEFT", px, 0)
    graph.cursor:SetPoint("BOTTOM", graph, "BOTTOMLEFT", px, 0)
    graph.cursor:Show()
    if graph.tipIndex ~= i or not graph.tipShown then
        graph.tipIndex, graph.tipShown = i, true
        GameTooltip:SetOwner(graph, "ANCHOR_CURSOR_RIGHT")
        GameTooltip:SetText(GoldLog.PointText(series, i))
        GameTooltip:AddLine(UlRemedy.MoneyText(series.values[i]), 1, 1, 1)
        if i > 1 then
            local d = series.values[i] - series.values[i - 1]
            if d ~= 0 then
                GameTooltip:AddLine((d > 0 and "+" or "-") .. UlRemedy.MoneyText(math.abs(d)) .. (series.unit == "hour" and " since the hour before" or " since the day before"),
                    d > 0 and 0.25 or 1, d > 0 and 1 or 0.25, 0.25)
            end
        end
        GameTooltip:Show()
    end
end

local function CreateWindow()
    local f = CreateFrame("Frame", "UlRemedyGoldWindow", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(680, 400)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    tinsert(UISpecialFrames, "UlRemedyGoldWindow")
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    local title = f.TitleText or (f.TitleContainer and f.TitleContainer.TitleText)
    if title then title:SetText("Gold") end

    f.rows, f.spans = {}, {}
    local head = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    head:SetPoint("TOPLEFT", 20, -40)
    head:SetText("Character")

    for i, s in ipairs(SPANS) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(74, 20)
        b:SetPoint("TOPLEFT", 226 + (i - 1) * 78, -34)
        b:SetText(s[2])
        b.span = s[1]
        b:SetScript("OnClick", function(self)
            span = self.span
            Refresh()
        end)
        f.spans[i] = b
    end

    local graph = CreateFrame("Frame", nil, f)
    graph:SetPoint("TOPLEFT", 226, -62)
    graph:SetPoint("BOTTOMRIGHT", -18, 78)
    graph.lines = {}
    local bg = graph:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.35)
    graph.dot = graph:CreateTexture(nil, "OVERLAY")
    graph.dot:SetSize(6, 6)
    graph.dot:SetColorTexture(1, 0.82, 0, 1)
    graph.cursor = graph:CreateTexture(nil, "OVERLAY")
    graph.cursor:SetWidth(1)
    graph.cursor:SetColorTexture(1, 1, 1, 0.35)
    graph.cursor:Hide()
    graph:SetScript("OnUpdate", Hover)
    graph:SetScript("OnHide", function(self)
        if self.tipShown then GameTooltip:Hide() self.tipShown = nil end
    end)
    f.graph = graph

    f.top = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.top:SetPoint("TOPRIGHT", graph, "TOPLEFT", -4, 0)
    f.bottom = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.bottom:SetPoint("BOTTOMRIGHT", graph, "BOTTOMLEFT", -4, 0)
    f.from = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.from:SetPoint("TOPLEFT", graph, "BOTTOMLEFT", 0, -4)
    f.to = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.to:SetPoint("TOPRIGHT", graph, "BOTTOMRIGHT", 0, -4)
    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("TOP", graph, "TOP", 0, -12)
    f.empty:SetWidth(360)
    f.stats = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.stats:SetPoint("TOPLEFT", graph, "BOTTOMLEFT", 0, -24)
    f.stats:SetPoint("RIGHT", f, "RIGHT", -18, 0)
    f.stats:SetJustifyH("LEFT")
    -- Two one-line strings rather than one with line spacing: spacing
    -- lifts the coin icons off the baseline of the numbers.
    f.stats2 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.stats2:SetPoint("TOPLEFT", f.stats, "BOTTOMLEFT", 0, -6)
    f.stats2:SetPoint("RIGHT", f, "RIGHT", -18, 0)
    f.stats2:SetJustifyH("LEFT")
    -- The graph's width is not known until the frame has been laid out.
    graph:SetScript("OnSizeChanged", function() if window and window:IsShown() then Draw() end end)
    return f
end

function UlRemedy.ToggleGoldWindow()
    if not GoldLog.Enabled() then
        Print("the gold window needs both Gold History and Inventory Tracker switched on (/ur goldhistory, /ur inventory).")
        return
    end
    if not window then
        -- A new frame is shown from the start, so the first toggle must
        -- not flip it to hidden.
        window = CreateWindow()
        window:Show()
    else
        window:SetShown(not window:IsShown())
    end
    Refresh()
end

function UlRemedy.RefreshGoldWindow()
    if window and not GoldLog.Enabled() then window:Hide() end
    Refresh()
end

GoldLog.OnChange = function()
    local ok, err = pcall(Refresh)
    if not ok then Print("gold window: " .. tostring(err)) end
end

if UlRemedy.Register then
    UlRemedy.Register({
        id = UlRemedy.name .. ".gold",
        title = "Gold",
        icon = "Interface\\Icons\\INV_Misc_Coin_01",
        open = function() UlRemedy.ToggleGoldWindow() end,
        hidden = function() return not GoldLog.Enabled() end,
    })
end
