-- Farm tooltip: what a mob has given in the current farming session, in
-- the mob's own tooltip. One line with the kills and the value per kill,
-- then its most valuable drops, at most three.
--
-- The numbers are Farm.lua's row for that mob in the live session; this
-- file only shows them, and only while Farm is on. Finished sessions are
-- not added in. Players and mobs the session has nothing on get no line.
-- Inside instances the unit's GUID is a secret value, so the mob cannot be
-- told and the tooltip is left alone.
--
-- Hooked like the player notes (PlayerNotes.lua): the tooltip data
-- processor where the client has it, the OnTooltipSetUnit script hook
-- otherwise. GameTooltip only. Lines are plain AddLine text, like the
-- auction price lines: no money frames, no layout calls.

local Farm = UlRemedy.Farm

local MAX_ITEMS = 3
local CACHE_SECONDS = 1     -- the tooltip is rebuilt several times a second while hovering

local cacheKey, cacheAt, cacheRow
local lastError

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.farm
end

local function Secret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function Money(amount)
    return UlRemedy.MoneyText(math.floor((amount or 0) + 0.5))
end

local function ItemName(itemID)
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name = getItemInfo and getItemInfo(itemID)
    if type(name) == "string" and not Secret(name) then return name end
    return "item " .. itemID
end

local function Row(key)
    local now = GetTime()
    if key ~= cacheKey or now - (cacheAt or 0) > CACHE_SECONDS then
        cacheKey, cacheAt, cacheRow = key, now, Farm.SourceRow(key)
    end
    return cacheRow
end

local function AddLines(tooltip)
    if not Enabled() then return end
    local _, unit = tooltip:GetUnit()
    if not unit or Secret(unit) or not UnitExists(unit) then return end
    local guid = UnitGUID(unit)
    if type(guid) ~= "string" or Secret(guid) then return end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind ~= "Creature" and kind ~= "Vehicle" then return end
    local row = Row("c:" .. id)
    if not row or (row.kills == 0 and row.value == 0) then return end

    local head = "Farm: " .. row.kills .. (row.kills == 1 and " kill" or " kills")
    if row.perKill then head = head .. ", " .. Money(row.perKill) .. " each" end
    tooltip:AddLine(head, 1, 0.82, 0)
    for i = 1, math.min(MAX_ITEMS, #row.items) do
        local it = row.items[i]
        tooltip:AddLine("  " .. it.n .. "x " .. ItemName(it.id) .. "  " .. Money(it.value), 0.8, 0.8, 0.8)
    end
    tooltip:Show()
end

local function Safe(tooltip)
    local ok, err = pcall(AddLines, tooltip)
    if not ok and tostring(err) ~= lastError then
        lastError = tostring(err)
        print(UlRemedy.name .. ": Farm tooltip: " .. lastError)
    end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
   and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
        if tooltip ~= GameTooltip then return end
        Safe(tooltip)
    end)
elseif GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnTooltipSetUnit", Safe)
end
