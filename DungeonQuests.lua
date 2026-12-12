-- Dungeon Quests: a marker on the zone map where a quest for a dungeon can
-- be picked up, so it is not run past. It points at the giver and says
-- which dungeon the quest is for. It does not plan, order or recommend.
--
-- The data is DungeonQuestData.lua, generated from ForeverChanges
-- (tools/build_dungeon_quests.py): Forever sources only, and only quests
-- the site has a giver position for. Quests started by an item or picked
-- up inside the instance are not in it, rather than guessed at.
--
-- Three kinds, told apart on the map:
--   dungeon quest  pink marker with a small dungeon badge: done in the
--                  dungeon.
--   lead-in        pink marker without the badge: a quest the dungeon
--                  quest's chain walks back through.
--   breadcrumb     smaller, light blue marker: an optional "speak with X"
--                  that only sends you to the giver of another quest.
--
-- A marker is shown when, by what the client itself knows, the quest can
-- be taken now: not done, not in the log, your side and class, your level
-- at least its minimum, not grey for your level (by the quest's own
-- level, so a low lead-in to a dungeon you still want is hidden too), and
-- the quest before it (when the data names one) done. A breadcrumb also goes away once the quest it leads to is
-- in the log or done. The quest before it is the one place the data is
-- trusted for more than a position: if the site has a chain wrong, a
-- marker shows too early or too late. /ur dquests says what was hidden
-- on the open map and why.
--
-- Zone maps only, and only on the map the site gave the position for.
-- Quests from the same giver share one marker and one tooltip. The marker
-- art is the game's own quest marker (atlas QuestNormal) and dungeon
-- badge (atlas Dungeon), both used on the Forever client before
-- (UlDungeonCompanion); the marker is desaturated and tinted, since a
-- vertex color only darkens the yellow atlas. Markers take no clicks.

local PIN_TEMPLATE = "UlRemedyDungeonQuestPinTemplate"
local MERGE = 1.2             -- percent of the map under which givers share a marker
local SCALE = 0.8
local CRUMB_SCALE = 0.62
local COLOR_DUNGEON = { 1.00, 0.76, 0.86 }
local COLOR_CRUMB = { 0.70, 0.86, 1.00 }
local KIND_RANK = { d = 3, l = 2, b = 1 }

local provider
local byMap                   -- [uiMapID] = { { id, q, name, x, y }, ... }
local lastError
local lastDebug = {}
local acquiredInCombat = false

local function Print(msg) print(UlRemedy.name .. ": " .. msg) end

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.dungeonquests
end

local function Secret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function Report(what, err)
    err = tostring(err)
    if err == lastError then return end
    lastError = err
    Print("dungeon quests " .. what .. ": " .. err)
end

------------------------------------------------------------------------
-- What the client knows
------------------------------------------------------------------------

local function Done(questID)
    if not C_QuestLog or not C_QuestLog.IsQuestFlaggedCompleted then return false end
    local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
    return ok and not Secret(done) and done and true or false
end

local function InLog(questID)
    if C_QuestLog and C_QuestLog.IsOnQuest then
        local ok, on = pcall(C_QuestLog.IsOnQuest, questID)
        if ok and not Secret(on) then return on and true or false end
    end
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
        local ok, index = pcall(C_QuestLog.GetLogIndexForQuestID, questID)
        if ok and not Secret(index) then return index ~= nil and index > 0 end
    end
    return false
end

-- The highest quest level that is grey (trivial) at a player level. The
-- client's own range is asked first; the classic formula is the fallback
-- (level 34: grey up to 26).
local function GreyLevel(level)
    local range
    if UnitQuestTrivialLevelRange then
        local ok, r = pcall(UnitQuestTrivialLevelRange, "player")
        if ok and type(r) == "number" and not Secret(r) then range = r end
    end
    if not range and GetQuestGreenRange then
        local ok, r = pcall(GetQuestGreenRange)
        if ok and type(r) == "number" and not Secret(r) then range = r end
    end
    if range then return level - range - 1 end
    if level <= 5 then return 0 end
    if level <= 39 then return level - math.floor(level / 10) - 5 end
    if level <= 59 then return level - math.floor(level / 5) - 1 end
    return level - 9
end

local function Player()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local _, _, classID = UnitClass("player")
    local level = UnitLevel("player")
    return {
        side = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil,
        classBit = type(classID) == "number" and 2 ^ (classID - 1) or 0,
        level = type(level) == "number" and level or 0,
        grey = GreyLevel(type(level) == "number" and level or 0),
    }
end

-- nil when the quest can be taken now, else the reason it is hidden.
local function Hidden(questID, q, me)
    if q.s and me.side and q.s ~= me.side then return "side" end
    if q.c and bit.band(q.c, me.classBit) == 0 then return "class" end
    if Done(questID) then return "done" end
    if InLog(questID) then return "in log" end
    if q.m and me.level < q.m then return "level" end
    if q.l and q.l <= me.grey then return "grey" end
    if q.p and not Done(q.p) then return "previous quest" end
    if q.b and (Done(q.b) or InLog(q.b)) then return "breadcrumb passed" end
    return nil
end

------------------------------------------------------------------------
-- Placement
------------------------------------------------------------------------

local function Index()
    byMap = {}
    local data = UlRemedy.DUNGEON_QUESTS
    if not data or type(data.quests) ~= "table" then return end
    for questID, q in pairs(data.quests) do
        for _, g in ipairs(q.g or {}) do
            local list = byMap[g[2]]
            if not list then
                list = {}
                byMap[g[2]] = list
            end
            list[#list + 1] = { id = questID, q = q, name = g[1], x = g[3], y = g[4] }
        end
    end
end

-- One entry per marker on this map: { x, y (0-1), giver, kind, quests = { { id, q }, ... } },
-- and a count of what was hidden, by reason.
local function Place(mapID)
    if not byMap then Index() end
    local entries, hidden = {}, {}
    local me = Player()
    for _, rec in ipairs(byMap[mapID] or {}) do
        local why = Hidden(rec.id, rec.q, me)
        if why then
            hidden[why] = (hidden[why] or 0) + 1
        else
            local entry
            for _, e in ipairs(entries) do
                if math.abs(e.px - rec.x) <= MERGE and math.abs(e.py - rec.y) <= MERGE then
                    entry = e
                    break
                end
            end
            if not entry then
                entry = { px = rec.x, py = rec.y, x = rec.x / 100, y = rec.y / 100, giver = rec.name,
                    kind = rec.q.k, quests = {} }
                entries[#entries + 1] = entry
            end
            if (KIND_RANK[rec.q.k] or 0) > (KIND_RANK[entry.kind] or 0) then entry.kind = rec.q.k end
            entry.quests[#entry.quests + 1] = { id = rec.id, q = rec.q }
        end
    end
    for _, e in ipairs(entries) do
        table.sort(e.quests, function(a, b)
            local ra, rb = KIND_RANK[a.q.k] or 0, KIND_RANK[b.q.k] or 0
            if ra ~= rb then return ra > rb end
            return a.id < b.id
        end)
    end
    return entries, hidden
end

------------------------------------------------------------------------
-- Pin
------------------------------------------------------------------------

UlRemedyDungeonQuestPinMixin = CreateFromMixins(MapCanvasPinMixin)

function UlRemedyDungeonQuestPinMixin:OnLoad()
    self:SetScalingLimits(1, 1.0, 1.2)
    if not pcall(self.UseFrameLevelType, self, "PIN_FRAME_LEVEL_QUEST_OFFER") then
        self:UseFrameLevelType("PIN_FRAME_LEVEL_FLIGHT_POINT")
    end
end

-- AcquirePin ends with CheckMouseButtonPassthrough, which calls the
-- protected SetPassThroughButtons; in combat the client refuses it from
-- an addon (as for the dungeon entrance pins). A pin taken in combat
-- keeps what it has, and the map is refreshed once combat ends.
function UlRemedyDungeonQuestPinMixin:CheckMouseButtonPassthrough(...)
    if InCombatLockdown() then
        acquiredInCombat = true
        return
    end
    MapCanvasPinMixin.CheckMouseButtonPassthrough(self, ...)
end

local function SizeToAtlas(texture, atlas, scale)
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
    if info and info.width and info.height then
        texture:SetSize(info.width * scale, info.height * scale)
    else
        texture:SetSize(21 * scale, 21 * scale)
    end
end

function UlRemedyDungeonQuestPinMixin:OnAcquired(entry)
    self.entry = entry
    local ok, err = pcall(function()
        local crumb = entry.kind == "b"
        local scale = crumb and CRUMB_SCALE or SCALE
        local color = crumb and COLOR_CRUMB or COLOR_DUNGEON
        SizeToAtlas(self.Texture, "QuestNormal", scale)
        SizeToAtlas(self.Highlight, "QuestNormal", scale)
        self.Texture:SetDesaturated(true)
        self.Texture:SetVertexColor(color[1], color[2], color[3])
        self.Highlight:SetDesaturated(true)
        self.Highlight:SetVertexColor(color[1], color[2], color[3])
        self.Badge:SetSize(14 * SCALE, 14 * SCALE)
        self.Badge:SetPoint("BOTTOMRIGHT", 5 * SCALE, -4 * SCALE)
        self.Badge:SetShown(entry.kind == "d")
    end)
    if not ok then Report("pin", err) end
    self:SetPosition(entry.x, entry.y)
end

local KIND_TEXT = {
    d = "Dungeon quest: ",
    l = "Leads to a quest in ",
    b = "Breadcrumb (optional), toward ",
}

function UlRemedyDungeonQuestPinMixin:OnMouseEnter()
    local entry = self.entry
    if not entry then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(entry.giver or "Quest giver", 1, 0.82, 0)
    for _, rec in ipairs(entry.quests) do
        local q = rec.q
        GameTooltip:AddLine(q.t .. "  [" .. (q.l or "?") .. "]", 1, 1, 1)
        local c = q.k == "b" and COLOR_CRUMB or COLOR_DUNGEON
        GameTooltip:AddLine("  " .. (KIND_TEXT[q.k] or "") .. (q.d or "?"), c[1], c[2], c[3])
    end
    local read = UlRemedy.DUNGEON_QUESTS and UlRemedy.DUNGEON_QUESTS.read
    GameTooltip:AddLine("ForeverChanges, read " .. tostring(read or "?"), 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

function UlRemedyDungeonQuestPinMixin:OnMouseLeave()
    GameTooltip:Hide()
end

------------------------------------------------------------------------
-- Data provider
------------------------------------------------------------------------

local ProviderMixin = CreateFromMixins(MapCanvasDataProviderMixin)

function ProviderMixin:RemoveAllData()
    self:GetMap():RemoveAllPinsByTemplate(PIN_TEMPLATE)
end

function ProviderMixin:RefreshAllData()
    self:RemoveAllData()
    if not Enabled() then return end
    local map = self:GetMap()
    local mapID = map:GetMapID()
    if not mapID then return end
    local ok, entries, hidden = pcall(Place, mapID)
    if not ok then
        Report("placement", entries)
        return
    end
    for _, entry in ipairs(entries) do
        map:AcquirePin(PIN_TEMPLATE, entry)
    end
    lastDebug = { mapID = mapID, placed = #entries, hidden = hidden }
end

function UlRemedy.RefreshDungeonQuests()
    if provider and WorldMapFrame and WorldMapFrame:IsShown() then
        provider:RefreshAllData()
    end
end

local function InstallProvider()
    if provider or not WorldMapFrame or not WorldMapFrame.AddDataProvider then return end
    provider = CreateFromMixins(ProviderMixin)
    WorldMapFrame:AddDataProvider(provider)
end

------------------------------------------------------------------------
-- /ur dquests
------------------------------------------------------------------------

function UlRemedy.DungeonQuestsDebug()
    local data = UlRemedy.DUNGEON_QUESTS
    if not data or type(data.quests) ~= "table" then
        Print("dungeon quests: no data loaded.")
        return
    end
    local n = { d = 0, l = 0, b = 0 }
    for _, q in pairs(data.quests) do n[q.k] = (n[q.k] or 0) + 1 end
    Print(string.format("dungeon quests %s, data read %s from ForeverChanges: %d dungeon quests, %d lead-ins, %d breadcrumbs",
        Enabled() and "on" or "off", tostring(data.read), n.d, n.l, n.b))
    local mapOpen = WorldMapFrame and WorldMapFrame:IsShown()
    local mapID = (mapOpen and WorldMapFrame:GetMapID()) or (C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
    if not mapID or Secret(mapID) then
        print("  no map to inspect.")
        return
    end
    local info = C_Map.GetMapInfo(mapID)
    local ok, entries, hidden = pcall(Place, mapID)
    if not ok then
        print("  map " .. mapID .. ": error " .. tostring(entries))
        return
    end
    print(string.format("  map %d (%s): %d markers", mapID, info and info.name or "?", #entries))
    for _, e in ipairs(entries) do
        local titles = {}
        for _, rec in ipairs(e.quests) do titles[#titles + 1] = rec.q.t .. " (" .. rec.q.k .. ", " .. rec.id .. ")" end
        print(string.format("    %s at %.1f, %.1f: %s", tostring(e.giver), e.px, e.py, table.concat(titles, "; ")))
    end
    local reasons = {}
    for why, count in pairs(hidden) do reasons[#reasons + 1] = count .. " " .. why end
    table.sort(reasons)
    print("  hidden here: " .. (#reasons > 0 and table.concat(reasons, ", ") or "nothing"))
    print("  provider installed: " .. tostring(provider ~= nil) .. ", last error: " .. tostring(lastError))
end

-- /ur dqlist: every quest that has a marker for this character right
-- now, zone by zone, so there is somewhere to go and look.
function UlRemedy.DungeonQuestsList()
    local data = UlRemedy.DUNGEON_QUESTS
    if not data or type(data.quests) ~= "table" then
        Print("dungeon quests: no data loaded.")
        return
    end
    if not byMap then Index() end
    local me = Player()
    local zones, hidden, total = {}, {}, 0
    for mapID, list in pairs(byMap) do
        for _, rec in ipairs(list) do
            local why = Hidden(rec.id, rec.q, me)
            if why then
                hidden[why] = (hidden[why] or 0) + 1
            else
                local info = C_Map.GetMapInfo(mapID)
                local zone = info and info.name or ("map " .. mapID)
                zones[zone] = zones[zone] or {}
                table.insert(zones[zone], string.format("%s [%s] %s, %s at %.1f, %.1f", rec.q.t, tostring(rec.q.l),
                    rec.q.k == "d" and "dungeon" or rec.q.k == "l" and "lead-in" or "breadcrumb", rec.name, rec.x, rec.y))
                total = total + 1
            end
        end
    end
    Print("dungeon quests you can pick up now: " .. total .. (Enabled() and "" or " (the feature is off: /ur dungeonquests)"))
    local names = {}
    for zone in pairs(zones) do names[#names + 1] = zone end
    table.sort(names)
    for _, zone in ipairs(names) do
        table.sort(zones[zone])
        print("  |cffffd100" .. zone .. "|r")
        for _, line in ipairs(zones[zone]) do print("    " .. line) end
    end
    local reasons = {}
    for why, count in pairs(hidden) do reasons[#reasons + 1] = count .. " " .. why end
    table.sort(reasons)
    print("  not shown: " .. (#reasons > 0 and table.concat(reasons, ", ") or "nothing"))
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local frame = CreateFrame("Frame", "UlRemedyDungeonQuestsFrame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
pcall(frame.RegisterEvent, frame, "QUEST_ACCEPTED")
pcall(frame.RegisterEvent, frame, "QUEST_TURNED_IN")
pcall(frame.RegisterEvent, frame, "QUEST_REMOVED")
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        InstallProvider()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if acquiredInCombat then
            acquiredInCombat = false
            UlRemedy.RefreshDungeonQuests()
        end
    else
        -- What can be taken has changed; redraw if the map is open.
        UlRemedy.RefreshDungeonQuests()
    end
end)
