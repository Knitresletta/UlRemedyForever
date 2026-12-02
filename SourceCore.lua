-- Sources: where your materials come from. This was the separate addon
-- UlSource until 1.34.0 and keeps its table (UlSource), its saved variable
-- (UlSourceDB) and its slash command (/us), so the data and the habits
-- carry over. This file holds the settings and the slash command; the
-- modules (SourceStore, SourceCollector, SourceNames, SourceTooltip,
-- SourceWindow, SourceNearby, SourceMapPins) hang off the UlSource table,
-- and load order is the TOC's.
--
-- On or off is one of UlRemedyForever's features, "source" (/ur source, a
-- row in the options window, the Recording box in the browser). Off by
-- default; on for an account that already has UlSource data (Core.lua).
--
-- The standalone UlSource addon: while it is still installed and enabled,
-- none of the Source files here run. It loads after this addon, defines
-- the same globals and would record every loot window a second time. Both
-- addons declare UlSourceDB, so one session with both installed writes the
-- standalone addon's data into this addon's saved variables file, and the
-- standalone addon can be removed after that.
--
-- Everything that could be a secret value on this client (retail 12.x UI
-- with Midnight restrictions) is passed through UlSource.Plain before it
-- is stored or printed.

local STANDALONE = "UlSource"

-- Is the standalone addon going to load for this character? It has not
-- loaded yet when this file runs (it lists this addon as an optional
-- dependency), so the question is whether it is enabled. What was asked
-- and what came back is kept for /ur hub.
local function StandaloneEnabled()
    local seen = {}
    UlRemedy.sourceStandaloneCheck = seen
    local player = UnitName and UnitName("player")
    seen.player = player and "known" or "unknown"
    if C_AddOns and C_AddOns.GetAddOnEnableState then
        local ok, state = pcall(C_AddOns.GetAddOnEnableState, STANDALONE, player)
        seen.api, seen.result = "C_AddOns.GetAddOnEnableState", tostring(state)
        if ok and type(state) == "number" then return state > 0 end
    end
    if GetAddOnEnableState then
        local ok, state = pcall(GetAddOnEnableState, player, STANDALONE)
        seen.api, seen.result = "GetAddOnEnableState", tostring(state)
        if ok and type(state) == "number" then return state > 0 end
    end
    seen.api = seen.api or "none"
    return false
end

if StandaloneEnabled() then
    UlRemedy.sourceStandalone = true
    -- The standalone addon is in use, so this account wants the feature:
    -- have it on when the standalone addon is removed, unless it was
    -- switched off there.
    local handover = CreateFrame("Frame")
    handover:RegisterEvent("PLAYER_LOGIN")
    handover:SetScript("OnEvent", function(self)
        local st = type(UlSourceDB) == "table" and UlSourceDB.settings
        if UlRemedyForeverDB and type(st) == "table" and st.enabled ~= false then
            UlRemedyForeverDB.source = true
        end
        self:UnregisterEvent("PLAYER_LOGIN")
    end)
    return
end

UlSource = { name = "UlSource", db = nil }

local DEFAULTS = {
    lines   = 3,      -- sources per tooltip
    showIDs = false,  -- append the NPC or object ID to known names
    mapPins = true,   -- icons on the zone map where objects were looted
    pinsAll = false,  -- also nodes for professions this character does not have
    nearbyPins = true, -- class trainers and reagent vendors on the map (SourceNearby.lua)
}

-- Called by Core.lua on ADDON_LOADED, after its own saved variables are
-- set up. Settings the standalone addon had and this one does not
-- (enabled, probe, quiet) are dropped, and so are its error log and probe
-- records: the error log is /ur errors now, the probe stayed behind.
function UlSource.Init()
    if not UlSourceDB then UlSourceDB = {} end
    UlSourceDB.settings = UlSourceDB.settings or {}
    for k, v in pairs(DEFAULTS) do
        if UlSourceDB.settings[k] == nil then UlSourceDB.settings[k] = v end
    end
    for k in pairs(UlSourceDB.settings) do
        if DEFAULTS[k] == nil then UlSourceDB.settings[k] = nil end
    end
    UlSourceDB.errors = nil
    UlSourceDB.probe = nil
    UlSource.db = UlSourceDB
    UlSource.Store.Init()
end

-- Record loot, learn names and visits, show tooltip lines and map pins.
function UlSource.Enabled()
    return UlSource.db ~= nil and UlRemedy.enabled ~= nil and UlRemedy.enabled.source == true
end

-- Called by Core.lua when a feature changes state.
function UlSource.OnFeatureChanged()
    if UlSource.RefreshMapPins then UlSource.RefreshMapPins() end
    if UlSource.OnDataChanged then UlSource.OnDataChanged() end
end

function UlSource.Version()
    return UlRemedy.Version()
end

function UlSource.Say(text)
    print("|cffffcc00" .. UlSource.name .. "|r: " .. tostring(text))
end

-- A value that is safe to store in saved variables and to concatenate.
-- Secret values become the string "<secret>", so the saved file shows
-- exactly which fields the client hides. Tables are not descended.
function UlSource.Plain(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then return "<secret>" end
    local t = type(v)
    if t == "string" or t == "number" or t == "boolean" then return v end
    return tostring(v)
end

-- "Creature-0-4379-0-123-299-0000A4B6C1" -> { kind = "Creature", id = 299 }.
-- GameObject, Vehicle and Pet GUIDs carry their ID in the same position.
-- Other kinds (Player, Item) get only the kind.
function UlSource.ParseGUID(guid)
    guid = UlSource.Plain(guid)
    if type(guid) ~= "string" then return { raw = guid } end
    local parts = {}
    for part in guid:gmatch("[^-]+") do parts[#parts + 1] = part end
    local kind = parts[1]
    local rec = { raw = guid, kind = kind }
    if kind == "Creature" or kind == "Vehicle" or kind == "GameObject" or kind == "Pet" then
        rec.id = tonumber(parts[6])
    end
    return rec
end

------------------------------------------------------------------------
-- Slash commands
------------------------------------------------------------------------

local function OnOff(v) return v and "|cff00ff00on|r" or "|cffff4444off|r" end

local function PrintHelp()
    local st = UlSource.db.settings
    UlSource.Say("part of " .. UlRemedy.name .. " " .. UlSource.Version() .. ". Recording " .. OnOff(UlSource.Enabled()) .. ". Commands:")
    print("  /us: open or close the browser window (also in the Ul minimap button's menu)")
    print("  /us <item link or ID>: everything known about an item")
    print("  /us stats: how much is known (sources, items, names)")
    print("  /us trainer: the nearest class trainer from where you stand")
    print("  /us reagents: the nearest vendor with your class reagents (hunters: ammo for your weapon)")
    print("  /us nearby: a small window with both, refreshed as you move (also in the Ul minimap menu)")
    print("  /us nearbypins: trainers and reagent vendors for this character on the map (now " .. OnOff(st.nearbyPins) .. ")")
    print("  /us nearbyreset: forget the trainers and vendors learned from visits (the shipped table stays)")
    print("  /us nearbyforget: forget what was learned about the targeted NPC")
    print("  /us toggle: recording, tooltip lines and map pins on or off (the same switch as /ur source)")
    print("  /us lines <1-10>: sources per tooltip (now " .. tostring(st.lines) .. ")")
    print("  /us ids: show NPC and object IDs next to known names (now " .. OnOff(st.showIDs) .. ")")
    print("  /us pins: icons on the zone map where herbs, ore, chests and fish were looted (now " .. OnOff(st.mapPins) .. ")")
    print("  /us pinsall: also show nodes for professions this character does not have (now " .. OnOff(st.pinsAll) .. ")")
    print("  /us clear <item link or ID>: forget everything about one item")
    print("  /us clearall yes: forget everything")
end

local function ItemIDFrom(text)
    local id = text:match("item:(%d+)") or text:match("^(%d+)$")
    return id and tonumber(id)
end

local function PrintItem(itemID)
    local list, name = UlSource.Store.ItemSources(itemID)
    if not list then
        UlSource.Say("nothing recorded for item " .. itemID .. ".")
        return
    end
    UlSource.Say((name or ("item " .. itemID)) .. ", " .. #list .. " source(s):")
    for _, src in ipairs(list) do
        print("  " .. UlSource.SourceLine(src) .. "  [" .. src.key .. ", " .. src.qty .. " total]")
    end
end

local function PrintStats()
    local st = UlSource.Store.Stats()
    if not st then return end
    UlSource.Say(st.sources .. " sources (" .. st.named .. " with a name), " .. st.items .. " items, "
        .. st.pairs .. " item-source pairs, " .. st.learned .. " names learned in play, "
        .. st.unattributed .. " slots without a usable source.")
end

SLASH_ULSOURCE1 = "/us"
SLASH_ULSOURCE2 = "/ulsource"
SlashCmdList["ULSOURCE"] = function(msg)
    msg = strtrim(msg or "")
    local cmd, rest = msg:match("^(%S+)%s*(.-)$")
    cmd = (cmd or ""):lower()
    if not UlSource.db then
        UlSource.Say("not loaded yet.")
        return
    end
    local st = UlSource.db.settings
    if cmd == "" or cmd == "show" or cmd == "window" then
        if UlSource.ToggleWindow then UlSource.ToggleWindow() else PrintHelp() end
    elseif cmd == "help" then
        PrintHelp()
    elseif cmd == "stats" then
        PrintStats()
    elseif cmd == "trainer" then
        local ok, err = pcall(UlSource.NearestTrainer)
        if not ok then UlSource.Say("trainer: " .. tostring(err)) end
    elseif cmd == "nearby" then
        if UlSource.ToggleNearbyWindow then UlSource.ToggleNearbyWindow() end
    elseif cmd == "nearbyforget" then
        local parsed = UlSource.ParseGUID(UnitGUID and UnitGUID("target"))
        if not parsed.id then
            UlSource.Say("target the NPC first.")
        else
            local n = UlSource.Store.ForgetNearbyWhere(function(id) return id == parsed.id end)
            UlSource.Say(n > 0 and ("forgot what was learned about NPC " .. parsed.id .. ".") or ("nothing learned about NPC " .. parsed.id .. "."))
        end
    elseif cmd == "nearbypins" then
        st.nearbyPins = not st.nearbyPins
        if UlSource.RefreshMapPins then UlSource.RefreshMapPins() end
        UlSource.Say("trainer and vendor pins " .. OnOff(st.nearbyPins) .. ".")
    elseif cmd == "nearbyreset" then
        local n = UlSource.Store.ClearNearby()
        UlSource.Say("forgot " .. n .. " visited trainer(s) and vendor(s); the shipped positions remain.")
    elseif cmd == "reagents" or cmd == "ammo" or cmd == "vendor" then
        local ok, err = pcall(UlSource.NearestReagentVendor)
        if not ok then UlSource.Say("reagents: " .. tostring(err)) end
    elseif cmd == "toggle" then
        UlRemedy.SetFeature("source", not UlSource.Enabled())
    elseif cmd == "lines" then
        local n = tonumber(rest)
        if n and n >= 1 and n <= 10 then
            st.lines = math.floor(n)
            UlSource.Say("showing up to " .. st.lines .. " sources per tooltip.")
        else
            UlSource.Say("/us lines <1-10>")
        end
    elseif cmd == "ids" then
        st.showIDs = not st.showIDs
        UlSource.Say("IDs next to names " .. OnOff(st.showIDs) .. ".")
    elseif cmd == "pinsall" then
        st.pinsAll = not st.pinsAll
        if UlSource.RefreshMapPins then UlSource.RefreshMapPins() end
        UlSource.Say("nodes for professions this character does not have " .. OnOff(st.pinsAll) .. ".")
    elseif cmd == "pins" then
        st.mapPins = not st.mapPins
        if UlSource.RefreshMapPins then UlSource.RefreshMapPins() end
        UlSource.Say("map pins " .. OnOff(st.mapPins) .. ".")
    elseif cmd == "clear" then
        local id = ItemIDFrom(rest)
        if not id then
            UlSource.Say("/us clear <item link or ID>")
        elseif UlSource.Store.ClearItem(id) then
            UlSource.Say("forgot item " .. id .. ".")
        else
            UlSource.Say("nothing recorded for item " .. id .. ".")
        end
    elseif cmd == "clearall" then
        if rest:lower() == "yes" then
            UlSource.Store.ClearAll()
            UlSource.Say("forgot everything.")
        else
            UlSource.Say("this forgets every source, item and learned name. Type /us clearall yes to do it.")
        end
    else
        local id = ItemIDFrom(msg)
        if id then PrintItem(id) else PrintHelp() end
    end
end
