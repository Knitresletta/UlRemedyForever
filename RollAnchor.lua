-- Loot Roll Anchor: put Blizzard's Need/Greed frames where you want them.
--
-- The frames that ask for Need, Greed or Pass live in GroupLootContainer,
-- which Blizzard places itself and offers no way to move. While Edit Mode
-- is open this module shows a box labeled "Loot Rolls"; drag it and the
-- roll frames appear there from then on, stacking upward from the box
-- like they always do.
--
-- How: the box's bottom centre is saved, and a post-hook on the
-- container's SetPoint puts the container back on that spot every time
-- Blizzard places it. Blizzard's own points are remembered the first time
-- so a reset can hand the container back.
--
-- This is not a real Edit Mode system. Addons cannot register one without
-- tainting Edit Mode, so the box is the module's own and only borrows the
-- moment Edit Mode is open. The position lives in UlRemedyForeverRollDB
-- (account-wide), not in the Edit Mode layouts.
--
-- Never moved means never touched: without a saved position the module
-- does nothing to the container. Left alone on purpose: the loot window,
-- the loot toasts and this addon's own Loot Rolls window.
--
-- /ur rollanchor move shows the box outside Edit Mode, reset hands the
-- frames back to Blizzard, info prints diagnostics.

local BOX_W, BOX_H = 256, 80       -- fallback size, a roll frame's when one exists

local db
local box
local blizzardPoints               -- the container's points before the first move
local applying = false
local hookedContainer, hookedEditMode = false, false
local forcedOpen = false           -- box shown by /ur rollanchor move
local applied = 0                  -- times the container was put back

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.rollanchor
end

local function InitDB()
    if not UlRemedyForeverRollDB then UlRemedyForeverRollDB = {} end
    db = UlRemedyForeverRollDB
end

local function Container()
    return GroupLootContainer
end

local function RememberBlizzardPoints(container)
    if blizzardPoints then return end
    blizzardPoints = {}
    for i = 1, container:GetNumPoints() do
        blizzardPoints[i] = { container:GetPoint(i) }
    end
end

-- Put the container's bottom centre on the saved spot.
local function Apply()
    local container = Container()
    if applying or not container or not db or not db.anchor or not Enabled() then return end
    applying = true
    RememberBlizzardPoints(container)
    local scale = container:GetEffectiveScale() / UIParent:GetEffectiveScale()
    if not scale or scale <= 0 then scale = 1 end
    container:ClearAllPoints()
    container:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", db.anchor.x / scale, db.anchor.y / scale)
    applied = applied + 1
    applying = false
end

-- Hand the container back to Blizzard's own points.
local function Release()
    local container = Container()
    if not container or not blizzardPoints or #blizzardPoints == 0 then return end
    applying = true
    container:ClearAllPoints()
    for _, p in ipairs(blizzardPoints) do
        container:SetPoint(p[1], p[2], p[3], p[4], p[5])
    end
    applying = false
end

local function HookContainer()
    local container = Container()
    if hookedContainer or not container then return end
    hookedContainer = true
    hooksecurefunc(container, "SetPoint", function()
        if applying then return end
        -- Blizzard has just placed it: that is the position to hand back on reset.
        blizzardPoints = nil
        Apply()
    end)
end

------------------------------------------------------------------------
-- The box
------------------------------------------------------------------------

local function BoxSize()
    local rollFrame = GroupLootFrame1
    if rollFrame and rollFrame.GetSize then
        local w, h = rollFrame:GetSize()
        if w and h and w > 50 and h > 20 then return w, h end
    end
    return BOX_W, BOX_H
end

local function PlaceBox()
    box:ClearAllPoints()
    if db.anchor then
        box:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", db.anchor.x, db.anchor.y)
        return
    end
    -- Not moved yet: sit where Blizzard has the container, if it says.
    local container = Container()
    local x, bottom = container and container:GetCenter(), container and container:GetBottom()
    if x and bottom then
        local scale = container:GetEffectiveScale() / UIParent:GetEffectiveScale()
        box:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x * scale, bottom * scale)
    else
        box:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 220)
    end
end

local function CreateBox()
    local f = CreateFrame("Frame", "UlRemedyRollAnchorBox", UIParent)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:Hide()

    local fill = f:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(0.1, 0.55, 0.9, 0.35)
    local function Edge(p1, p2, w, h)
        local t = f:CreateTexture(nil, "BORDER")
        t:SetColorTexture(0.35, 0.8, 1, 0.9)
        t:SetPoint(p1)
        t:SetPoint(p2)
        if w then t:SetWidth(w) end
        if h then t:SetHeight(h) end
    end
    Edge("TOPLEFT", "TOPRIGHT", nil, 2)
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 2)
    Edge("TOPLEFT", "BOTTOMLEFT", 2, nil)
    Edge("TOPRIGHT", "BOTTOMRIGHT", 2, nil)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    title:SetPoint("CENTER", 0, 8)
    title:SetText("Loot Rolls")
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("TOP", title, "BOTTOM", 0, -4)
    hint:SetText("Need and Greed frames stack upward from here")

    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local x, bottom = self:GetCenter(), self:GetBottom()
        if not (x and bottom) then return end
        db.anchor = { x = x, y = bottom }
        PlaceBox()
        Apply()
    end)
    return f
end

local function EditModeOpen()
    return EditModeManagerFrame and EditModeManagerFrame:IsShown()
end

local function UpdateBox()
    if not db then return end
    local show = Enabled() and (forcedOpen or EditModeOpen())
    if not show then
        if box then box:Hide() end
        return
    end
    if not box then box = CreateBox() end
    box:SetSize(BoxSize())
    PlaceBox()
    box:Show()
end

local function HookEditMode()
    if hookedEditMode or not EditModeManagerFrame then return end
    hookedEditMode = true
    EditModeManagerFrame:HookScript("OnShow", UpdateBox)
    EditModeManagerFrame:HookScript("OnHide", function()
        forcedOpen = false
        UpdateBox()
    end)
end

------------------------------------------------------------------------
-- Events and commands
------------------------------------------------------------------------

function UlRemedy.RefreshRollAnchor()
    if not db then return end
    if Enabled() then Apply() else Release() end
    UpdateBox()
end

local frame = CreateFrame("Frame", "UlRemedyRollAnchorFrame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("START_LOOT_ROLL")
frame:SetScript("OnEvent", function(self, event)
    if not db then InitDB() end
    HookContainer()
    HookEditMode()
    if event == "START_LOOT_ROLL" then
        -- After Blizzard has opened and placed the roll frame.
        C_Timer.After(0, Apply)
    elseif event ~= "ADDON_LOADED" then
        Apply()
    end
end)

function UlRemedy.RollAnchorCommand(arg)
    if not db then InitDB() end
    local p = "|cffffcc00Loot Roll Anchor|r: "
    if arg == "move" then
        forcedOpen = not forcedOpen
        UpdateBox()
        if not Enabled() then
            print(p .. "the feature is off; /ur rollanchor turns it on.")
        else
            print(p .. (forcedOpen and "drag the box, then /ur rollanchor move again to hide it." or "box hidden."))
        end
        return
    end
    if arg == "reset" then
        db.anchor = nil
        Release()
        UpdateBox()
        print(p .. "the roll frames are back where Blizzard puts them.")
        return
    end
    local container = Container()
    print(p .. (Enabled() and "on" or "off")
        .. ", container " .. (container and "found" or "missing")
        .. ", hooked " .. tostring(hookedContainer)
        .. ", Edit Mode " .. (EditModeManagerFrame and (hookedEditMode and "hooked" or "not hooked") or "missing")
        .. ", put back " .. applied .. " times.")
    print(p .. "saved position " .. (db.anchor and string.format("%d, %d", db.anchor.x, db.anchor.y) or "none (Blizzard's place)") .. ".")
    if container then
        local parent = container:GetParent()
        print(p .. "container parent " .. tostring(parent and parent.GetName and parent:GetName())
            .. ", " .. string.format("%dx%d", container:GetWidth(), container:GetHeight())
            .. ", scale " .. string.format("%.2f", container:GetScale())
            .. ", " .. (container:IsShown() and "shown" or "hidden") .. ".")
        for i = 1, container:GetNumPoints() do
            local point, rel, relPoint, x, y = container:GetPoint(i)
            print(p .. "point " .. i .. ": " .. tostring(point) .. " > "
                .. tostring(rel and rel.GetName and rel:GetName()) .. "." .. tostring(relPoint)
                .. string.format(" %d, %d", x or 0, y or 0))
        end
    end
    print(p .. "/ur rollanchor move shows the box outside Edit Mode, /ur rollanchor reset gives the frames back to Blizzard.")
end
