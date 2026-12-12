-- Farm bar: the small strip that shows the farming session counted in
-- Farm.lua. The numbers on the bar are for the zone you are standing in
-- (what is this place worth): value per hour, value and time there. The
-- whole session is in the tooltip. With a
-- pause button and a button for a new session (Shift-click, so a slip of
-- the mouse does not throw a session away). Hovering splits the value
-- into coin, auction value and vendor value, and adds kills, gathers and
-- XP per hour with the time to the next level.
--
-- Clicking the bar opens the session window (FarmWindow.lua).
--
-- The bar reads from Farm.lua and calls its pause and new-session
-- functions; it counts nothing itself. Drag it anywhere, the spot is
-- remembered across characters. Farm in the minimap menu hides and shows
-- it; counting goes on while it is hidden, as long as the feature is on.
-- The frame is our own and unprotected, so it may show and hide in combat.

local Farm = UlRemedy.Farm

local BAR_W, BAR_H = 300, 24
local BUTTON = 18
local DEFAULT_Y = -160

local bar

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.farm
end

local function Settings()
    local db = Farm.DB()
    return db and db.bar
end

local STATE_TEXT = {
    waiting = "|cff999999waiting for the first loot|r",
    paused = "|cffffd100paused|r",
    afk = "|cffffd100AFK|r",
}

local function Money(amount)
    return UlRemedy.MoneyText(math.floor(amount + 0.5))
end

-- 850, 12.3k, 240k
local function Short(n)
    if n >= 100000 then return string.format("%.0fk", n / 1000) end
    if n >= 1000 then return string.format("%.1fk", n / 1000) end
    return string.format("%d", math.floor(n + 0.5))
end

-- " (310/h)", or nothing while the session is too short for a rate.
local function PerHourText(count, seconds)
    local rate = Farm.Rate(count, seconds)
    return rate and (" (" .. Short(rate) .. "/h)") or ""
end

------------------------------------------------------------------------
-- Text
------------------------------------------------------------------------

local function Refresh()
    if not bar then return end
    local st = Settings()
    local show = Enabled() and st and not st.hidden and Farm.State() ~= "off"
    bar:SetShown(show and true or false)
    if not show then return end

    local state = Farm.State()
    if state == "waiting" then
        bar.text:SetText("Farm: " .. STATE_TEXT.waiting)
    else
        -- The zone's numbers; a zone the session has nothing in yet reads zero.
        local _, _, zone = Farm.ZoneNow()
        local value, seconds = zone and zone.value or 0, zone and zone.seconds or 0
        local rate = Farm.PerHour(value, seconds)
        local text = (rate and Money(rate) or "-") .. "/h   " .. Money(value) .. "   " .. Farm.Duration(seconds)
        if STATE_TEXT[state] then text = text .. "  " .. STATE_TEXT[state] end
        bar.text:SetText(text)
    end
    bar.pause:SetText(state == "paused" and ">" or "II")
end

local function ShowTooltip(self)
    local t = Farm.Totals()
    local rate, warming = Farm.PerHour(t.value, t.seconds)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM", 0, -4)
    GameTooltip:SetText("Farm")
    local _, zoneName, zone = Farm.ZoneNow()
    if zoneName then
        local value, seconds = zone and zone.value or 0, zone and zone.seconds or 0
        local zoneRate = Farm.PerHour(value, seconds)
        GameTooltip:AddDoubleLine(zoneName, Farm.Duration(seconds), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine("  Value here", Money(value), 0.8, 0.8, 0.8, 1, 1, 1)
        if zoneRate then GameTooltip:AddDoubleLine("  Per hour here", Money(zoneRate), 0.8, 0.8, 0.8, 1, 0.82, 0) end
        if zone and zone.runs and zone.runs > 0 then
            GameTooltip:AddDoubleLine("  Runs", zone.runs .. ", " .. Money(value / zone.runs) .. " each", 0.8, 0.8, 0.8, 1, 1, 1)
        end
        GameTooltip:AddLine(" ")
    end
    GameTooltip:AddDoubleLine("Whole session", Farm.Duration(t.seconds), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("Coin", Money(t.coin), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Items at auction price", Money(t.ah), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Items at vendor price", Money(t.vendor), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Items", t.count .. " (" .. t.kinds .. " kinds)", 0.8, 0.8, 0.8, 1, 1, 1)
    if rate then
        GameTooltip:AddDoubleLine("Per hour", Money(rate), 0.8, 0.8, 0.8, 1, 0.82, 0)
    end
    if t.kills > 0 then
        GameTooltip:AddDoubleLine("Kills", t.kills .. PerHourText(t.kills, t.seconds), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if t.gathers > 0 then
        GameTooltip:AddDoubleLine("Gathers", t.gathers .. PerHourText(t.gathers, t.seconds), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    local xp = Farm.XPInfo()
    if xp and t.xp > 0 then
        local text = xp.rate and (Short(xp.rate) .. "/h") or Short(t.xp)
        if xp.seconds then text = text .. ", " .. Farm.Duration(xp.seconds) .. " to level " .. xp.nextLevel end
        GameTooltip:AddDoubleLine("XP", text, 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if warming then
        GameTooltip:AddLine("The first ten minutes count as ten minutes, so an early drop does not inflate the rate.", 0.6, 0.6, 0.6, true)
    end
    if t.unknown > 0 then
        GameTooltip:AddLine(t.unknown .. " kinds are not priced yet: the client has not loaded them.", 0.6, 0.6, 0.6, true)
    end
    GameTooltip:AddLine("Auction prices are after the 5% cut and at most a week old. Click for the session window, drag to move.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

------------------------------------------------------------------------
-- Frame
------------------------------------------------------------------------

local function Place()
    local st = Settings()
    local pos = st and st.pos
    bar:ClearAllPoints()
    if type(pos) == "table" and pos[1] and pos[2] then
        bar:SetPoint(pos[1], UIParent, pos[2], pos[3] or 0, pos[4] or 0)
    else
        bar:SetPoint("TOP", UIParent, "TOP", 0, DEFAULT_Y)
    end
end

local function SavePosition()
    local st = Settings()
    if not st then return end
    local point, _, relPoint, x, y = bar:GetPoint(1)
    if point then st.pos = { point, relPoint, x, y } end
end

local function SmallButton(parent, label, title, hint, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(BUTTON + 4, BUTTON)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM", 0, -4)
        GameTooltip:SetText(title)
        GameTooltip:AddLine(hint, 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function Create()
    local f = CreateFrame("Frame", "UlRemedyFarmBar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(BAR_W, BAR_H)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self)
        self.dragged = true
        self:StartMoving()
    end)
    -- A click that was not a drag opens the session window (FarmWindow.lua).
    f:SetScript("OnMouseUp", function(self, button)
        if self.dragged then
            self.dragged = false
        elseif button == "LeftButton" and UlRemedy.ToggleFarmWindow then
            UlRemedy.ToggleFarmWindow()
        end
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition()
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

    f.reset = SmallButton(f, "N", "New session", "Shift-click to end this session and wait for the next kill or loot. The finished session is kept.",
        function()
            if IsShiftKeyDown and IsShiftKeyDown() then Farm.NewSession() end
        end)
    f.reset:SetPoint("RIGHT", -3, 0)
    f.pause = SmallButton(f, "II", "Pause", "Stops the clock and the counting until you press it again.",
        function() Farm.TogglePause() end)
    f.pause:SetPoint("RIGHT", f.reset, "LEFT", -2, 0)

    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.text:SetPoint("LEFT", 8, 0)
    f.text:SetPoint("RIGHT", f.pause, "LEFT", -6, 0)
    f.text:SetJustifyH("LEFT")
    f.text:SetWordWrap(false)

    bar = f
    Place()
end

local function Ensure()
    if bar or not Settings() then return end
    local ok, err = pcall(Create)
    if not ok then print(UlRemedy.name .. ": Farm bar could not be built: " .. tostring(err)) end
end

------------------------------------------------------------------------
-- Hooks
------------------------------------------------------------------------

Farm.OnChange = function()
    if Enabled() then Ensure() end
    Refresh()
end

-- The minimap menu row: hide or show the bar. Counting is not touched.
function UlRemedy.ToggleFarmBar()
    local st = Settings()
    if not st then return end
    st.hidden = not st.hidden
    Farm.OnChange()
end

if UlRemedy.Register then
    UlRemedy.Register({
        id = UlRemedy.name .. ".farm",
        title = "Farm",
        icon = "Interface\\Icons\\INV_Misc_Coin_02",
        open = function() UlRemedy.ToggleFarmBar() end,
        hidden = function() return not Enabled() end,
    })
end
