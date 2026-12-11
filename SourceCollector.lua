-- Collector: listens to the loot window and hands one record per window
-- to the store. It reads, it never changes how looting works.
--
-- The record is taken on LOOT_READY, before auto loot empties the window
-- (LOOT_OPENED comes after, with nothing left in it). LOOT_READY fires
-- twice per window on this client; the second one is told apart by its
-- content: same slots and sources within 1.5 seconds is the same window.
--
-- Every slot's source GUID comes from GetLootSourceInfo, which is readable
-- in combat and in instances (probe 0.1.x). The GUID gives the kind and
-- the ID; the kind becomes the key prefix: "c:" for a creature's drops,
-- "o:" for an object (node, chest), and "s:" for a creature looted right
-- after a Skinning cast, so skins and drops are counted apart. Slots whose
-- GUID is of another kind (an item opened from the bags, for example) are
-- counted as unattributed and skipped.
--
-- The name of a creature is taken from the current target when its GUID
-- is readable and equals the source GUID. Inside instances it is secret
-- and stays nil; the name learner (SourceNames.lua) covers it later. There is
-- no shipped name table (Forever sources only, and none has NPC names).
-- An object is named "Fishing pool" when the window follows a Fishing
-- cast. Otherwise it gets the name the client gave as the target of the
-- cast that opened it (UNIT_SPELLCAST_SENT: "Copper Vein", "Battered
-- Chest"). When no such cast was seen, a herb or ore node is named after
-- what it gave, but only while it has no name at all, so a guess never
-- replaces a real name. Nameless sources are counted but not shown.
--
-- A corpse is counted once. Opening it again (something was left behind)
-- shows the leftovers a second time; they were counted the first time, so
-- a corpse GUID seen within the last hour is skipped, for drops and for
-- skins apart. Objects are not skipped: an ore vein gives a new window
-- with new loot for every strike.
--
-- Farm (Farm.lua) counts kills and gathers from the same windows. While
-- that feature is on, the window is read even with Sources off and Farm is
-- told what was opened; nothing is stored unless Sources is on.

if UlRemedy.sourceStandalone then return end   -- the standalone UlSource addon is in charge, see SourceCore.lua

local SAME_WINDOW_SECONDS = 1.5
local SKIN_WINDOW_SECONDS = 2
local FISH_WINDOW_SECONDS = 3
local CAST_NAME_SECONDS = 10       -- the opening cast is sent a few seconds before its window
local SEEN_SECONDS = 60 * 60       -- how long a looted corpse is remembered
local SEEN_PRUNE_SECONDS = 60
local SLOT_ITEM = 1
local CLASS_TRADEGOODS = 7
local SUBCLASS_METAL_AND_STONE, SUBCLASS_HERB = 7, 9

local Plain = UlSource.Plain
local Store = UlSource.Store

local lastSignature, lastWindowAt = nil, 0
local lastSkinAt = 0
local lastFishAt = 0
local lastCastTarget, lastCastAt = nil, 0   -- target name of the newest cast sent
local seenCorpses = {}                      -- [kind .. guid] = GetTime(), memory only
local seenPrunedAt = 0
local lastError

local function Enabled()
    return UlSource.Enabled()
end

local function Report(what, err)
    err = tostring(err)
    if err == lastError then return end
    lastError = err
    UlSource.Say("collector " .. what .. ": " .. err)
end

------------------------------------------------------------------------
-- Context
------------------------------------------------------------------------

local function Position()
    if not C_Map or not C_Map.GetBestMapForUnit then return nil end
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID or (issecretvalue and issecretvalue(mapID)) then return nil end
    local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return nil end
    local x, y = pos:GetXY()
    x, y = Plain(x), Plain(y)
    if type(x) ~= "number" or type(y) ~= "number" then return nil end
    return x, y, mapID
end

local function Zone()
    local zone = GetRealZoneText and Plain(GetRealZoneText())
    if type(zone) ~= "string" or zone == "" then
        zone = GetZoneText and Plain(GetZoneText())
    end
    if type(zone) ~= "string" or zone == "" then return nil end
    return zone
end

-- The target's readable GUID and name, when it is a dead unit.
local function DeadTarget()
    if not UnitExists or not UnitExists("target") then return nil end
    local guid = Plain(UnitGUID("target"))
    local name = Plain(UnitName("target"))
    if type(guid) ~= "string" or guid == "<secret>" then return nil end
    if type(name) ~= "string" or name == "<secret>" then return guid, nil end
    return guid, name
end

------------------------------------------------------------------------
-- Reading the window
------------------------------------------------------------------------

local function KindFor(parsed)
    if parsed.kind == "Creature" or parsed.kind == "Vehicle" then
        if GetTime() - lastSkinAt <= SKIN_WINDOW_SECONDS then return "s" end
        return "c"
    elseif parsed.kind == "GameObject" then
        return "o"
    end
    return nil
end

-- Has this corpse been recorded already? Creature drops ("c") and skins
-- ("s") only; everything else is never held back.
local function SeenCorpse(src)
    if src.kind ~= "c" and src.kind ~= "s" then return false end
    local at = seenCorpses[src.kind .. src.guid]
    return at ~= nil and GetTime() - at <= SEEN_SECONDS
end

local function MarkCorpse(src)
    if src.kind ~= "c" and src.kind ~= "s" then return end
    local now = GetTime()
    seenCorpses[src.kind .. src.guid] = now
    if now - seenPrunedAt < SEEN_PRUNE_SECONDS then return end
    seenPrunedAt = now
    for k, at in pairs(seenCorpses) do
        if now - at > SEEN_SECONDS then seenCorpses[k] = nil end
    end
end

-- The name of what the newest cast was aimed at, when that cast can be
-- the one that opened this window: recent, and not aimed at the player or
-- at the unit still targeted (a spell cast in the fight just before).
local function CastName()
    if not lastCastTarget or GetTime() - lastCastAt > CAST_NAME_SECONDS then return nil end
    if lastCastTarget == Plain(UnitName("player")) then return nil end
    if UnitExists and UnitExists("target") and lastCastTarget == Plain(UnitName("target")) then return nil end
    return lastCastTarget
end

-- The name a gathering node goes by when no cast named it: the herb or ore it gave. nil for
-- anything else (a chest's contents say nothing about the chest).
local function NodeName(items)
    if not C_Item or not C_Item.GetItemInfoInstant then return nil end
    local best
    for itemID, it in pairs(items) do
        local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemID)
        if ok and classID == CLASS_TRADEGOODS and (subclassID == SUBCLASS_HERB or subclassID == SUBCLASS_METAL_AND_STONE)
           and it.name and (not best or itemID < best.id) then
            best = { id = itemID, name = it.name }
        end
    end
    return best and best.name or nil
end

-- Returns sources ({ [key] = { kind, id, guid, items } }) and a signature
-- string for the duplicate check, or nil when the window has no slots.
local function ReadWindow()
    local n = GetNumLootItems and tonumber(Plain(GetNumLootItems())) or 0
    if n == 0 then return nil end
    local sources = {}
    local sigParts = {}
    for slot = 1, n do
        local slotType = GetLootSlotType and Plain(GetLootSlotType(slot))
        local itemID, name, qty
        if slotType == SLOT_ITEM then
            local link = GetLootSlotLink and Plain(GetLootSlotLink(slot))
            itemID = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
            local _, lootName, lootQty = GetLootSlotInfo(slot)
            name = Plain(lootName)
            qty = tonumber(Plain(lootQty))
            if type(name) ~= "string" or name == "<secret>" then name = nil end
        end
        local res = { GetLootSourceInfo(slot) }
        if #res == 0 then
            Store.NoteUnattributed()
        end
        for i = 1, #res, 2 do
            local guid = Plain(res[i])
            local sourceQty = tonumber(Plain(res[i + 1]))
            local parsed = UlSource.ParseGUID(guid)
            local kind = parsed.id and KindFor(parsed)
            if kind then
                local key = Store.Key(kind, parsed.id)
                local src = sources[key]
                if not src then
                    src = { kind = kind, id = parsed.id, guid = guid, items = {} }
                    sources[key] = src
                end
                if itemID then
                    local it = src.items[itemID]
                    if not it then
                        it = { name = name, qty = 0 }
                        src.items[itemID] = it
                    end
                    it.qty = it.qty + (sourceQty or qty or 1)
                end
                sigParts[#sigParts + 1] = key .. "/" .. tostring(itemID or slotType)
            else
                Store.NoteUnattributed()
            end
        end
    end
    if next(sources) == nil then return nil end
    table.sort(sigParts)
    return sources, table.concat(sigParts, ",")
end

-- "herb" or "ore" when the window holds one, else nil.
local function GatherKind(items)
    if not C_Item or not C_Item.GetItemInfoInstant then return nil end
    local ore = false
    for itemID in pairs(items) do
        local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemID)
        if ok and classID == CLASS_TRADEGOODS then
            if subclassID == SUBCLASS_HERB then return "herb" end
            if subclassID == SUBCLASS_METAL_AND_STONE then ore = true end
        end
    end
    return ore and "ore" or nil
end

local function FarmWants()
    return UlRemedy.enabled and UlRemedy.enabled.farm and UlRemedy.Farm and UlRemedy.Farm.OnWindow
end

-- What Farm gets: { { kind = "c"|"s"|"o", guid, id, name?, items = { [itemID] = true }, fishing?, gather? } }.
local function TellFarm(sources, fishing)
    local list = {}
    for key, src in pairs(sources) do
        local rec = { kind = src.kind, guid = src.guid, id = src.id, items = {} }
        rec.name = src.name or Store.SourceName(key)
        for itemID in pairs(src.items) do rec.items[itemID] = true end
        if src.kind == "o" then
            rec.fishing = fishing or nil
            rec.gather = not fishing and GatherKind(src.items) or nil
        end
        list[#list + 1] = rec
    end
    local ok, err = pcall(UlRemedy.Farm.OnWindow, list)
    if not ok then Report("farm", err) end
end

local function OnLootReady()
    local farm = FarmWants()
    if not Enabled() and not farm then return end
    local sources, signature = ReadWindow()
    if not sources then return end
    local now = GetTime()
    if signature == lastSignature and now - lastWindowAt < SAME_WINDOW_SECONDS then
        return
    end
    lastSignature, lastWindowAt = signature, now

    local fishing = GetTime() - lastFishAt <= FISH_WINDOW_SECONDS
    local targetGUID, targetName = DeadTarget()
    if targetGUID and targetName then
        for _, src in pairs(sources) do
            if src.guid == targetGUID then src.name = targetName end
        end
    end
    for _, src in pairs(sources) do
        if src.kind == "o" then
            if fishing then
                src.fishing = true
                src.name = "Fishing pool"
            else
                src.name = CastName()
                if not src.name and not Store.SourceName(Store.Key("o", src.id)) then
                    src.name = NodeName(src.items)
                end
            end
        end
    end
    if farm then TellFarm(sources, fishing) end
    if not Enabled() then return end

    for key, src in pairs(sources) do
        if SeenCorpse(src) then sources[key] = nil end
    end
    if next(sources) == nil then return end

    local x, y, mapID = Position()
    Store.RecordWindow(sources, { zone = Zone(), mapID = mapID, x = x, y = y })
    for _, src in pairs(sources) do MarkCorpse(src) end
end

-- UNIT_SPELLCAST_SENT: unit, target name, cast GUID, spell ID. Every cast
-- overwrites the last one, so only the newest can name a window.
local function OnSpellcastSent(unit, target)
    if unit ~= "player" then return end
    target = Plain(target)
    if type(target) ~= "string" or target == "" or target == "<secret>" then
        lastCastTarget = nil
        return
    end
    lastCastTarget, lastCastAt = target, GetTime()
end

local function OnSpellcast(unit, _, spellID)
    if unit ~= "player" then return end
    local name
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spellID)
        name = info and Plain(info.name)
    end
    if name == "Skinning" then lastSkinAt = GetTime() end
    if name == "Fishing" then lastFishAt = GetTime() end
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local frame = CreateFrame("Frame", "UlSourceCollectorFrame")
frame:RegisterEvent("LOOT_READY")
if not pcall(frame.RegisterUnitEvent, frame, "UNIT_SPELLCAST_SUCCEEDED", "player") then
    frame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
end
pcall(frame.RegisterEvent, frame, "UNIT_SPELLCAST_SENT")
frame:SetScript("OnEvent", function(_, event, ...)
    if not UlSource.db then return end
    if event == "LOOT_READY" then
        local ok, err = pcall(OnLootReady)
        if not ok then Report("loot window", err) end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        pcall(OnSpellcast, ...)
    elseif event == "UNIT_SPELLCAST_SENT" then
        pcall(OnSpellcastSent, ...)
    end
end)
