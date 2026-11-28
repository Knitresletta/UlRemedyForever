-- Auto Gossip: a flight master or banker with one line to offer gets
-- that line picked for you.
--
-- When a gossip window opens with exactly one line and no quests, and
-- the line carries the flight master's or the banker's icon, the module
-- selects it through the same function Blizzard's button calls
-- (C_GossipInfo.SelectOptionByIndex). The flight map or the bank opens
-- as if you had clicked.
--
-- The kind of NPC is read from the icon on the line, so there is no list
-- of NPCs to keep up to date.
--
-- Left alone on purpose: an NPC that also has a quest for you (the quest
-- would be hidden behind the flight map), every other kind of NPC
-- (vendors, trainers, innkeepers; Shift and Auto Quest cover those), and
-- any visit with Ctrl held, which is the way to see the window itself.
-- With Shift held and Auto Quest on, Auto Quest picks the line and this
-- module stands back, so it is never selected twice.

local RETRY_AFTER = 1          -- seconds; keeps a line the server bounces from looping

-- Icons of the lines the module picks. Numbers are the file IDs of
-- Interface\GossipFrame\TaxiGossipIcon and BankerGossipIcon; the names
-- cover a client that hands the icon out as a path instead.
local ICON_IDS = {
    [132057] = "flight master",
    [132050] = "banker",
}
local ICON_NAMES = {
    taxigossipicon   = "flight master",
    bankergossipicon = "banker",
}

local lastPick, lastNpc        -- GetTime() and NPC GUID of the last selection

-- "flight master", "banker" or nil for one icon value.
local function KindOfIcon(icon)
    if type(icon) == "number" then return ICON_IDS[icon] end
    if type(icon) == "string" then
        local lower = icon:lower()
        for name, kind in pairs(ICON_NAMES) do
            if lower:find(name, 1, true) then return kind end
        end
    end
    return nil
end

local function KindOfOption(opt)
    return KindOfIcon(opt.overrideIconID) or KindOfIcon(opt.icon)
end

local function HasQuests()
    return C_GossipInfo.GetNumAvailableQuests() > 0 or C_GossipInfo.GetNumActiveQuests() > 0
end

-- The line to pick, or nil and the reason nothing is picked.
local function Candidate()
    if HasQuests() then return nil, "the NPC has quests listed" end
    local options = C_GossipInfo.GetOptions() or {}
    if #options ~= 1 then return nil, #options .. " gossip lines, not one" end
    local opt = options[1]
    if not KindOfOption(opt) then return nil, "the line is not a flight master's or a banker's" end
    if opt.status and Enum.GossipOptionStatus and opt.status ~= Enum.GossipOptionStatus.Available then
        return nil, "the line is not available"
    end
    if opt.orderIndex == nil then return nil, "the line has no index" end
    -- Blizzard's GossipFrame picks this one itself.
    if opt.selectOptionWhenOnlyOption and not C_GossipInfo.ForceGossip() then
        return nil, "Blizzard picks this line itself"
    end
    return opt
end

local function OnGossipShow()
    if not (UlRemedy.enabled and UlRemedy.enabled.autogossip) then return end
    if IsControlKeyDown() then return end
    if IsShiftKeyDown() and UlRemedy.enabled.autoquest then return end
    local opt = Candidate()
    if not opt then return end
    local npc = UnitGUID("npc") or "?"
    local now = GetTime()
    if npc == lastNpc and lastPick and now - lastPick < RETRY_AFTER then return end
    lastNpc, lastPick = npc, now
    C_GossipInfo.SelectOptionByIndex(opt.orderIndex)
end

local frame = CreateFrame("Frame", "UlRemedyAutoGossipFrame")
frame:RegisterEvent("GOSSIP_SHOW")
frame:SetScript("OnEvent", OnGossipShow)

-- /ur gossip: what the NPC in front of you offers and what the module
-- makes of it. Hold Ctrl while talking to the NPC to keep the window up.
function UlRemedy.AutoGossipDebug()
    local p = "|cffffcc00Auto Gossip|r: "
    local on = UlRemedy.enabled and UlRemedy.enabled.autogossip
    print(p .. (on and "on" or "off") .. ". NPC: " .. tostring(UnitName("npc")) .. ".")
    if not UnitExists("npc") then
        print(p .. "no gossip window open. Hold Ctrl, talk to the NPC, then run this again.")
        return
    end
    print(p .. "quests available " .. C_GossipInfo.GetNumAvailableQuests()
        .. ", active " .. C_GossipInfo.GetNumActiveQuests()
        .. ", ForceGossip " .. tostring(C_GossipInfo.ForceGossip()) .. ".")
    for i, opt in ipairs(C_GossipInfo.GetOptions() or {}) do
        print(p .. i .. ": \"" .. tostring(opt.name) .. "\""
            .. " icon " .. tostring(opt.icon)
            .. " override " .. tostring(opt.overrideIconID)
            .. " index " .. tostring(opt.orderIndex)
            .. " status " .. tostring(opt.status)
            .. " onlyOption " .. tostring(opt.selectOptionWhenOnlyOption)
            .. " kind " .. tostring(KindOfOption(opt)))
    end
    local opt, why = Candidate()
    print(p .. (opt and "would pick the line." or ("would not pick: " .. tostring(why) .. ".")))
end
