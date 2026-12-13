-- Trainer Preview: what your class trainer has for you, seen from anywhere.
--
-- Three sources, each for what it knows (since 1.48.0):
--   * Which ranks exist and at what level: ForeverChanges' spellbook for
--     the class (TrainerData.lua, generated).
--   * What this character has learned: its own spellbook, read live.
--   * What a rank costs: the trainer, remembered per class by name and
--     level from visits (UlRemedyForeverTrainerDB). A missing price is
--     shown as missing, nothing else depends on a visit.
-- Until 1.48.0 the tab was built from what trainers had listed and
-- "learned" came from the character's last visit; both went stale and
-- the tab showed learned ranks and ranks that cannot be learned.
--
-- What Forever's trainer API gives (checked 16.10.2026): a name and a
-- category per service, a level requirement and a cost. No rank text, and
-- no spell link, so no spell ID. Ranks of one spell therefore share a
-- name and differ only in level, and a service is keyed by name and
-- level. (Keying by spell ID, as before, had no ID to key by and fell
-- back to the bare name, so every rank of a spell overwrote the one
-- before it; the list ended up with one line per spell, at the top rank's
-- level, and the level-up line never found anything.) The rank shown is
-- derived: the ranks of a name, in level order. Where a client does give
-- rank text or a spell ID, they are used.
--
-- The trainer window's own filters are switched to show everything while
-- the list is read (the switch takes effect at once) and put back
-- afterwards; the TRAINER_UPDATEs that switching causes are ignored, or
-- the read would trigger itself forever. A read only ever adds to and
-- updates the remembered list, it never shrinks it. /ur tpreset forgets
-- the list when it needs rebuilding. Pet training (Beast Training) uses
-- the same frame and is skipped: those are the pet's abilities, see
-- UlRemedy.TrainerKind. A pet trainer NPC sells pet abilities for gold
-- through the same window too, so lines are filtered by name (a fixed
-- list, and the pet's own spellbook). Away from the trainer the list is compared with
-- the player's level to give "available now" and "coming up". A service
-- counts as known when the trainer listed it as already learned, or
-- listed a higher rank (higher level, same name) as learned, or, where
-- there is a spell ID, when the spellbook has it.
--
-- Two outputs. A tab in the spellbook: a button in Blizzard's tab style to
-- the right of its own tabs, owned by this addon, whose panel covers the
-- spellbook's content area. Blizzard's tab system is not touched: on this
-- client the spellbook (PlayerSpellsFrame) reads secret values when it
-- updates, and a tab added to its system would run that code tainted
-- (see MovableWindows). Clicking one of Blizzard's tabs hides the panel
-- again (SetTab post-hook). And a chat line on level up naming the
-- abilities that just became available and what they cost in total.
--
-- Blizzard_PlayerSpells is load-on-demand, so the tab is built when that
-- addon loads, or at login if it is already there.
--
-- A catalog sits beside the remembered list (TrainerData.lua, generated
-- from ForeverChanges' spellbook pages by tools/build_trainer_data.py):
-- the level of every rank of every spell a trainer teaches, per class.
-- It fills "coming up" before the first trainer visit, numbers the ranks
-- (the trainer's order alone miscounts when rank 1 comes from a talent or
-- is a starting spell), and tells a class spell from anything else the
-- trainer window holds: lines the catalog does not know are shown with a
-- marker, lines without a level requirement outside the learned category
-- are not class spells at all (recipes, items) and are not kept. The
-- catalog never says what is for sale or learned, or what it costs; the
-- trainer does (08.11.2026).

local ROW_H = 22
local DB_VERSION = 7 -- 2: keyed by name and level (1 keyed by spell ID, which Forever does not give); 3: no records at level 0; 4: learned marks redone; 5: pet abilities dropped; 6: level-0 lines outside "used" (recipes, items) dropped; 7: learned marks per character
local TOP_LEVEL = 60

-- What pet trainer NPCs sell, for gold, to teach a pet: not the player's
-- abilities, though they come through the same trainer window, and on
-- Forever possibly from the same NPC as the class spells. Filtered out
-- line by line. The pet's own spellbook is checked too, for anything
-- not on this list.
local PET_ABILITIES = {
    ["Growl"] = true, ["Cower"] = true, ["Bite"] = true, ["Claw"] = true,
    ["Great Stamina"] = true, ["Natural Armor"] = true,
    ["Arcane Resistance"] = true, ["Fire Resistance"] = true, ["Frost Resistance"] = true,
    ["Nature Resistance"] = true, ["Shadow Resistance"] = true,
}
local TAB_TEXT = "Trainer"
local CATEGORIES = { available = true, unavailable = true, used = true, header = true }
local FILTERS = { "available", "unavailable", "used" }

local db                 -- UlRemedyForeverTrainerDB
local panel, tab
local scanning = false
local scanQueued = false
local ignoreUpdatesUntil = 0 -- TRAINER_UPDATEs before this time are our own filter switching
local lastSkip               -- why the last trainer visit was not read, for /ur tp
local emptyRetries = 0       -- looks taken at an empty list this visit
local lastError

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.trainerpreview
end

local function Say(text)
    print(UlRemedy.name .. ": " .. text)
end

local function Report(what, err)
    if err == lastError then return end
    lastError = err
    Say("trainer preview " .. what .. ": " .. tostring(err))
end

------------------------------------------------------------------------
-- Data
------------------------------------------------------------------------

local function InitDB()
    if not UlRemedyForeverTrainerDB then UlRemedyForeverTrainerDB = {} end
    db = UlRemedyForeverTrainerDB
    if (db.version or 0) < 2 then
        -- Lists in the old shape have ranks folded into one line each;
        -- nothing in them can be trusted. Start over, once.
        db.classes = {}
        db.rebuilt = true
    elseif db.version < DB_VERSION then
        -- Version 2 filed learned lines, which come without a level, at
        -- level 0, one per name; they only confused the rank numbers.
        -- Version 3 marked the wrong records as learned from them. Drop
        -- the level-0 records and the marks; the next trainer visit sets
        -- the marks again, the right way. Version 4 filed a pet trainer's
        -- wares under the class; those go too. Version 5 kept recipes and
        -- items a class trainer listed (available, level 0): same rule.
        -- Up to version 6 the learned marks sat on the class list, so
        -- every character of a class shared one character's marks; they
        -- move to db.chars, filled by each character's next visit.
        for _, list in pairs(db.classes or {}) do
            for key, rec in pairs(list.spells or {}) do
                if (rec.level or 0) == 0 or PET_ABILITIES[rec.name] then
                    list.spells[key] = nil
                else
                    rec.usedSeen = nil
                end
            end
            list.learned = nil
        end
        db.rebuilt = true
    end
    db.version = DB_VERSION
    db.classes = db.classes or {}
    db.chars = db.chars or {}
end

local function ClassKey()
    local _, classFile = UnitClass("player")
    return classFile or "UNKNOWN"
end

local function ClassList(create)
    if not db then return nil end
    local key = ClassKey()
    if not db.classes[key] and create then db.classes[key] = { spells = {} } end
    return db.classes[key]
end

local function CharKey()
    local name = UnitName("player") or "?"
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if not realm or realm == "" then
        realm = (GetRealmName() or ""):gsub("%s+", "")
    end
    return name .. "-" .. realm
end

-- This character's learned marks, from its own trainer visits:
-- learned[name] is how many ranks of the name the trainer listed as
-- learned, learnedBelow[name] the level every remembered rank of the name
-- below it is learned at (the level of the lowest rank still unlearned,
-- or one past the trainer's reach when none was). Nil before the first
-- visit on this character.
local function CharData(create)
    if not db then return nil end
    local key = CharKey()
    if not db.chars[key] and create then db.chars[key] = { class = ClassKey(), learned = {}, learnedBelow = {} } end
    return db.chars[key]
end

-- ForeverChanges' spellbook for the class (TrainerData.lua): for each
-- spell name a list of levels, one per rank. Nil when the class is not in
-- it. Prices and learned state never come from here.
local function Catalog()
    local data = UlRemedy.TrainerData
    return data and data.classes and data.classes[ClassKey()] or nil
end

local function CatalogBuild()
    local data = UlRemedy.TrainerData
    return data and data.build or "?"
end

-- The highest rank of each spell the spellbook holds, by name. Forever's
-- spellbook keeps every learned rank with its "Rank n" text
-- (C_SpellBook.GetSpellBookItemName, checked 16.10.2026), which is the
-- one place a starting rank the trainer never sells is counted. Read
-- once and dropped when the spellbook changes.
local spellbookRanks
local function SpellbookRanks()
    if spellbookRanks then return spellbookRanks end
    local ranks = {}
    local get = C_SpellBook and C_SpellBook.GetSpellBookItemName
    if type(get) == "function" then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
        local misses = 0
        for i = 1, 1000 do
            local ok, name, sub = pcall(get, i, bank)
            if ok and type(name) == "string" then
                misses = 0
                local r = (type(sub) == "string" and tonumber(sub:match("(%d+)"))) or 1
                if (ranks[name] or 0) < r then ranks[name] = r end
            else
                misses = misses + 1
                if misses > 30 then break end
            end
        end
    end
    spellbookRanks = ranks
    return ranks
end

local function Label(rec)
    if (rec.rankOf or 1) > 1 then return rec.name .. " (Rank " .. (rec.rankNo or 1) .. ")" end
    return rec.name
end

-- The highest rank of a name this character holds. The spellbook is the
-- source: it is the character's own and always current. The trainer's
-- "learned" lines from this character's last visit are a second opinion
-- for what the spellbook does not hold (a rogue's poison recipes sit in
-- the profession window); a trainer never lists a rank 1 that is a
-- starting spell or comes from a talent, so that one is counted on top.
local function KnownRank(name, levels, spellbook, char)
    local fromBook = spellbook[name] or 0
    local listed = char and char.learned and char.learned[name] or 0
    if listed > 0 and (levels.starting or levels.talent) then listed = listed + 1 end
    return math.max(fromBook, listed)
end

-- What the tab shows, since 1.48.0: the catalog says which ranks exist
-- and at what level, the spellbook says which of them the character has.
-- Nothing depends on a trainer visit any more; a visit only adds the
-- price and the icon (remembered per class, by name and level). Before
-- 1.48.0 "learned" came from the last visit and the list from whatever a
-- trainer had shown any character of the class, and both went stale.
--
-- A talent spell is listed only when the spellbook holds it: without the
-- talent no rank of it can be learned.
--
-- Returns available (level reached, not known) and upcoming (level not
-- reached), both sorted by level then name, the class's remembered
-- trainer lines (nil before any visit) and this character's record.
local function Compute(level)
    local available, upcoming = {}, {}
    local list = ClassList(false)
    local char = CharData(false)
    local spells = list and list.spells or {}
    local catalog = Catalog()
    local spellbook = SpellbookRanks()
    for name, levels in pairs(catalog or {}) do
        local known = KnownRank(name, levels, spellbook, char)
        if not (levels.talent and known == 0) then
            for i, l in ipairs(levels) do
                if i > known then
                    local seen = spells[name .. "|" .. l]
                    local rec = { name = name, level = l, rankNo = i, rankOf = #levels,
                        cost = seen and seen.cost or nil, icon = seen and seen.icon or nil,
                        unseen = spellbook[name] == nil or nil }
                    if l <= level then
                        available[#available + 1] = rec
                    else
                        upcoming[#upcoming + 1] = rec
                    end
                end
            end
        end
    end
    local function byLevel(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
        return Label(a) < Label(b)
    end
    table.sort(available, byLevel)
    table.sort(upcoming, byLevel)
    return available, upcoming, list, char
end

------------------------------------------------------------------------
-- Learning at the trainer
------------------------------------------------------------------------

-- name, rank and category from GetTrainerServiceInfo, whichever slots
-- hold them (the category is second on some clients, third on others).
local function ServiceFields(index)
    local name, a, b = GetTrainerServiceInfo(index)
    if CATEGORIES[a] then
        return name, (type(b) == "string" and not CATEGORIES[b]) and b or nil, a
    elseif CATEGORIES[b] then
        return name, type(a) == "string" and a or nil, b
    end
    return name, nil, nil
end

local function SpellIDFromLink(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("[Hh]spell:(%d+)") or link:match("[Hh]enchant:(%d+)"))
end

-- Runs fn with every trainer filter on, then puts the filters back.
-- Switching a filter fires TRAINER_UPDATE, so updates for the next moment
-- are marked as ours and not answered with another read.
local function WithAllShown(fn)
    local saved, changed = {}, false
    local canFilter = type(GetTrainerServiceTypeFilter) == "function"
        and type(SetTrainerServiceTypeFilter) == "function"
    if canFilter then
        for _, f in ipairs(FILTERS) do
            saved[f] = GetTrainerServiceTypeFilter(f)
            if not saved[f] and pcall(SetTrainerServiceTypeFilter, f, true) then changed = true end
        end
    end
    if changed then ignoreUpdatesUntil = GetTime() + 2 end
    local ok, err = pcall(fn)
    if changed then
        for _, f in ipairs(FILTERS) do
            if not saved[f] then pcall(SetTrainerServiceTypeFilter, f, false) end
        end
        ignoreUpdatesUntil = GetTime() + 2
    end
    if not ok then error(err, 0) end
end

-- Names in the pet's spellbook, read once per trainer visit: a line
-- sharing a name with one of them is a pet ability.
local function PetSpellNames()
    local names = {}
    local get = C_SpellBook and C_SpellBook.GetSpellBookItemName
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    if type(get) ~= "function" or not bank then return names end
    local misses = 0
    for i = 1, 200 do
        local ok, name = pcall(get, i, bank)
        if ok and type(name) == "string" then
            misses = 0
            names[name] = true
        else
            misses = misses + 1
            if misses > 10 then break end
        end
    end
    return names
end

-- Reads the trainer's list into the class's record. Returns the number of
-- services seen, and "pet" or "unknown" instead of reading when the
-- window is not a class trainer's or has nothing in it yet.
local function ScanTrainerUnsafe()
    local seen, skip = 0, nil
    local petNames = PetSpellNames()
    WithAllShown(function()
        -- Only now, with every filter on, does the count mean anything:
        -- the player's own filters can hide the whole list (everything
        -- learned and "already learned" filtered out).
        local n = GetNumTrainerServices() or 0
        local kind = UlRemedy.TrainerKind and UlRemedy.TrainerKind() or "class"
        if kind ~= "class" then
            skip = kind
            return
        end
        local list = ClassList(true)
        local char = CharData(true)
        local learnedCount = {}    -- name -> learned lines listed (with or without a level)
        local learnedUpTo = {}     -- name -> highest level among learned lines listed with one
        local lowestUnlearned = {} -- name -> lowest level among the unlearned lines listed
        local reach = 0            -- highest level requirement the trainer listed at all
        for i = 1, n do
            local name, rank, category = ServiceFields(i)
            if name and category and category ~= "header" and not PET_ABILITIES[name] and not petNames[name] then
                local level = GetTrainerServiceLevelReq and GetTrainerServiceLevelReq(i) or 0
                local cost = GetTrainerServiceCost and GetTrainerServiceCost(i) or 0
                local spellID = GetTrainerServiceItemLink and SpellIDFromLink(GetTrainerServiceItemLink(i))
                local icon = GetTrainerServiceIcon and GetTrainerServiceIcon(i)
                seen = seen + 1
                if (level or 0) == 0 and category ~= "used" then
                    -- No level requirement and not learned: a recipe or an
                    -- item, not a class spell (every class spell has a
                    -- level). A class trainer lists those too on Forever
                    -- (Discolored Healing Potions at Loganaar, 08.11.2026).
                    -- Not kept.
                elseif category == "used" and (level or 0) == 0 then
                    -- A learned line without its level requirement cannot
                    -- be keyed (Forever lists learned services this way).
                    -- Counted per name and settled below.
                    learnedCount[name] = (learnedCount[name] or 0) + 1
                else
                    local l = level or 0
                    if l > reach then reach = l end
                    if category == "used" then
                        learnedCount[name] = (learnedCount[name] or 0) + 1
                        if (learnedUpTo[name] or 0) < l then learnedUpTo[name] = l end
                    elseif not lowestUnlearned[name] or l < lowestUnlearned[name] then
                        lowestUnlearned[name] = l
                    end
                    local key = name .. "|" .. l
                    local rec = list.spells[key] or {}
                    rec.name, rec.rank, rec.spellID, rec.level = name, rank, spellID, l
                    if icon then rec.icon = icon end
                    -- A learned service shows no cost; keep the one seen earlier.
                    if category ~= "used" or (cost or 0) > 0 then rec.cost = cost or 0 end
                    list.spells[key] = rec
                end
            end
        end
        if seen > 0 then
            -- Ranks are learned in order, so every remembered rank of a
            -- name below the lowest unlearned one has been learned. With
            -- learned lines and nothing unlearned, everything the trainer
            -- reaches is: a starter trainer lists low ranks only, so its
            -- reach, not the class's top, bounds that. Learning is never
            -- undone, so the marks only ever move up. The counts are kept
            -- for the rank numbers.
            local top = (reach > 0 and reach or TOP_LEVEL) + 1
            for name, count in pairs(learnedCount) do
                if (char.learned[name] or 0) < count then char.learned[name] = count end
                local below = lowestUnlearned[name] or math.max(top, (learnedUpTo[name] or 0) + 1)
                if (char.learnedBelow[name] or 0) < below then char.learnedBelow[name] = below end
            end
            for name, l in pairs(lowestUnlearned) do
                if not learnedCount[name] then
                    char.learned[name] = char.learned[name] or 0
                    if (char.learnedBelow[name] or 0) < l then char.learnedBelow[name] = l end
                end
            end
            list.lastVisit = date("%Y-%m-%d %H:%M")
            list.trainer = UnitName("npc")
            char.lastVisit, char.trainer = list.lastVisit, list.trainer
        end
    end)
    return seen, skip
end

local ScheduleScan

local function ScanTrainer()
    if scanning or not db then return end
    if type(GetNumTrainerServices) ~= "function" or type(GetTrainerServiceInfo) ~= "function" then return end
    if type(IsTradeskillTrainer) == "function" and IsTradeskillTrainer() then
        lastSkip = "tradeskill trainer"
        return
    end
    scanning = true
    local ok, seen, skip = pcall(ScanTrainerUnsafe)
    scanning = false
    if not ok then
        Report("could not read the trainer", seen)
        return
    end
    if skip == "pet" then
        lastSkip = "pet training"
    elseif skip == "unknown" or seen == 0 then
        -- Nothing listed yet. The list may arrive while our own filter
        -- switching has updates ignored, so look again after that window,
        -- a few times at most: some lists really are empty.
        lastSkip = "nothing listed yet"
        if emptyRetries < 3 then
            emptyRetries = emptyRetries + 1
            C_Timer.After(2.5, function()
                if ClassTrainerFrame and ClassTrainerFrame:IsShown() then ScheduleScan() end
            end)
        end
    else
        lastSkip = nil
    end
end

-- TRAINER_UPDATE fires several times while the list arrives; read it once
-- things have settled.
ScheduleScan = function()
    if scanQueued then return end
    scanQueued = true
    C_Timer.After(0.3, function()
        scanQueued = false
        if ClassTrainerFrame and ClassTrainerFrame:IsShown() then ScanTrainer() end
    end)
end

------------------------------------------------------------------------
-- Level-up chat line
------------------------------------------------------------------------

local function AnnounceLevelUp(level)
    if not Enabled() then return false end
    local available = Compute(level)
    local new, total, unpriced = {}, 0, 0
    for _, rec in ipairs(available) do
        if (rec.level or 0) == level then
            new[#new + 1] = Label(rec)
            total = total + (rec.cost or 0)
            if not rec.cost then unpriced = unpriced + 1 end
        end
    end
    if #new == 0 then return false end
    local price
    if unpriced == #new then
        price = "Prices show once a trainer has listed them"
    else
        price = UlRemedy.MoneyText(total) .. (unpriced > 0 and " or more" or "") .. " in total"
    end
    Say(string.format("%d new %s at your class trainer: %s. %s, you have %s.",
        #new, #new == 1 and "ability" or "abilities", table.concat(new, ", "),
        price, UlRemedy.MoneyText(GetMoney() or 0)))
    local older = #available - #new
    if older > 0 then
        print(string.format("  Plus %d from earlier levels still waiting. The Trainer tab in your spellbook has the list.", older))
    end
    return true
end

------------------------------------------------------------------------
-- Spellbook tab and panel
------------------------------------------------------------------------

local function InitRow(button, data)
    if not button.icon then
        button.icon = button:CreateTexture(nil, "ARTWORK")
        button.icon:SetSize(18, 18)
        button.icon:SetPoint("LEFT", 6, 0)
        button.name = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        button.name:SetPoint("LEFT", button.icon, "RIGHT", 6, 0)
        button.name:SetPoint("RIGHT", -170, 0)
        button.name:SetJustifyH("LEFT")
        button.level = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.level:SetPoint("RIGHT", -110, 0)
        button.level:SetWidth(56)
        button.level:SetJustifyH("RIGHT")
        button.cost = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.cost:SetPoint("RIGHT", -8, 0)
        button.cost:SetWidth(100)
        button.cost:SetJustifyH("RIGHT")
        local hl = button:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        button:SetScript("OnEnter", function(self)
            local rec = self.data and self.data.rec
            if not rec then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if rec.spellID and GameTooltip.SetSpellByID then
                GameTooltip:SetSpellByID(rec.spellID)
            else
                GameTooltip:SetText(Label(rec))
            end
            GameTooltip:AddLine("Level and rank from ForeverChanges (build " .. CatalogBuild() .. ")."
                .. (rec.cost and "" or " The price shows once a class trainer has listed it."), 0.6, 0.6, 0.6, true)
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    button.data = data
    if data.header then
        button.icon:Hide()
        button.name:SetText("|cffffd100" .. data.text .. "|r")
        button.level:SetText("")
        button.cost:SetText(data.right or "")
    elseif data.note then
        button.icon:Hide()
        button.name:SetText("|cff999999" .. data.text .. "|r")
        button.level:SetText("")
        button.cost:SetText("")
    else
        local rec = data.rec
        if rec.icon then
            button.icon:Show()
            button.icon:SetTexture(rec.icon)
        else
            button.icon:Hide() -- no icon until a trainer has shown the line
        end
        button.name:SetText(Label(rec))
        button.level:SetText(data.dim and ("|cff999999Level " .. (rec.level or 0) .. "|r") or ("|cff00ff00Level " .. (rec.level or 0) .. "|r"))
        button.cost:SetText(rec.cost and UlRemedy.MoneyText(rec.cost) or "")
    end
end

local function BuildRows()
    local level = UnitLevel("player") or 1
    local available, upcoming, list, char = Compute(level)
    local rows = {}
    if not Catalog() then
        rows[#rows + 1] = { note = true, text = "No spell list for this class." }
        return rows, nil, nil
    end
    local total, unpriced = 0, 0
    for _, rec in ipairs(available) do
        total = total + (rec.cost or 0)
        if not rec.cost then unpriced = unpriced + 1 end
    end
    local right = ""
    if #available > 0 and unpriced < #available then
        right = UlRemedy.MoneyText(total) .. (unpriced > 0 and " or more" or " in total")
    end
    rows[#rows + 1] = { header = true, text = "Available now (level " .. level .. ")", right = right }
    if #available == 0 then
        rows[#rows + 1] = { note = true, text = "Nothing waiting. Everything up to your level is learned." }
    end
    for _, rec in ipairs(available) do rows[#rows + 1] = { rec = rec } end
    rows[#rows + 1] = { header = true, text = "Coming up" }
    if #upcoming == 0 then
        rows[#rows + 1] = { note = true, text = "Nothing more to learn." }
    end
    for _, rec in ipairs(upcoming) do rows[#rows + 1] = { rec = rec, dim = true } end
    return rows, list, char
end

local function RefreshPanel()
    if not panel or not panel:IsShown() then return end
    local rows, list, char = BuildRows()
    local text = "What you have learned is read from your spellbook."
    if Catalog() then text = text .. " Levels and ranks from ForeverChanges, build " .. CatalogBuild() .. "." end
    text = text .. ((list and list.lastVisit) and " Prices from trainer visits." or " Prices show once you have visited a class trainer.")
    panel.sub:SetText(text)
    local provider = CreateDataProvider(rows)
    panel.box:SetDataProvider(provider, true) -- true: keep the scroll position
end

local function SetTabSelected(selected)
    if not tab then return end
    if selected then
        if PanelTemplates_SelectTab then pcall(PanelTemplates_SelectTab, tab) end
    else
        if PanelTemplates_DeselectTab then pcall(PanelTemplates_DeselectTab, tab) end
    end
end

local function HidePanel()
    if panel then panel:Hide() end
    SetTabSelected(false)
end

local function ShowPanel()
    if not panel then return end
    panel:Show()
    SetTabSelected(true)
    RefreshPanel()
end

local function TogglePanel()
    if panel and panel:IsShown() then HidePanel() else ShowPanel() end
end

local function CreatePanel(parent)
    local f = CreateFrame("Frame", "UlRemedyTrainerPreviewPanel", parent)
    f:SetPoint("TOPLEFT", parent, "TOPLEFT", 7, -26)
    f:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -7, 6)
    -- The spellbook's pages sit on child frames with high levels of their
    -- own; the panel has to be well above them to cover them. The
    -- maximize button lives in the title bar, which the panel does not
    -- reach, so nothing of Blizzard's that is clickable ends up beneath.
    f:SetFrameStrata(parent:GetFrameStrata())
    f:SetFrameLevel(parent:GetFrameLevel() + 5000)
    f:EnableMouse(true) -- keeps clicks from reaching the spellbook page underneath
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.07, 0.06, 0.05, 1)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.title:SetPoint("TOP", 0, -12)
    f.title:SetText("At your class trainer")
    f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.sub:SetPoint("TOP", f.title, "BOTTOM", 0, -4)
    f.sub:SetPoint("LEFT", 12, 0)
    f.sub:SetPoint("RIGHT", -12, 0)
    f.sub:SetJustifyH("CENTER")

    local box = CreateFrame("Frame", nil, f, "WowScrollBoxList")
    box:SetPoint("TOPLEFT", 8, -56)
    box:SetPoint("BOTTOMRIGHT", -30, 10)
    local bar = CreateFrame("EventFrame", nil, f, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 4, 0)
    bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 4, 0)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_H)
    view:SetElementInitializer("Button", InitRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
    f.box = box

    f:Hide()
    return f
end

-- Our tab goes right of the last of Blizzard's own tabs, which hang
-- below the frame's bottom-left corner. On Forever the tab system is
-- there but hidden (its buttons still answer IsShown, so IsVisible is the
-- test), and the tab then takes the first spot itself.
local function AnchorTab()
    if not tab then return end
    local parent = PlayerSpellsFrame
    local system = parent and (parent.TabSystem or parent.tabSystem)
    local last, lastRight
    if system then
        for _, child in ipairs({ system:GetChildren() }) do
            local right = child:IsVisible() and child.GetRight and child:GetRight()
            if right and (not lastRight or right > lastRight) then last, lastRight = child, right end
        end
    end
    tab:ClearAllPoints()
    if last then
        tab:SetPoint("LEFT", last, "RIGHT", 3, 0)
    else
        tab:SetPoint("TOPLEFT", parent, "BOTTOMLEFT", 22, 2)
    end
end

local function CreateTab(parent)
    local b = CreateFrame("Button", "UlRemedyTrainerPreviewTab", parent, "PanelTabButtonTemplate")
    if not b.Text then
        -- Template missing on this client: a plain button in its place.
        b = CreateFrame("Button", "UlRemedyTrainerPreviewTab", parent, "UIPanelButtonTemplate")
        b:SetSize(80, 22)
    end
    b:SetText(TAB_TEXT)
    if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 10) end
    b:SetScript("OnClick", TogglePanel)
    return b
end

local hooked = false

local function SetupSpellbookUnsafe()
    local parent = PlayerSpellsFrame
    if not parent or hooked then return end
    hooked = true
    panel = CreatePanel(parent)
    tab = CreateTab(parent)
    AnchorTab()
    SetTabSelected(false)
    -- A Blizzard tab taking over hides our panel. Post-hook only; the
    -- tab system itself is never called from here.
    if type(parent.SetTab) == "function" then
        hooksecurefunc(parent, "SetTab", HidePanel)
    end
    parent:HookScript("OnShow", function()
        HidePanel()
        -- Tabs can appear or vanish between shows (talents at level 10).
        C_Timer.After(0, AnchorTab)
    end)
end

local function SetupSpellbook()
    local ok, err = pcall(SetupSpellbookUnsafe)
    if not ok then Report("could not set up the spellbook tab", err) end
end

function UlRemedy.RefreshTrainerPreview()
    if not db then return end
    if Enabled() then
        if not hooked and PlayerSpellsFrame then SetupSpellbook() end
        if tab then tab:Show() end
    else
        HidePanel()
        if tab then tab:Hide() end
    end
end

------------------------------------------------------------------------
-- Commands
------------------------------------------------------------------------

-- /ur tp
function UlRemedy.TrainerPreviewDebug()
    local level = UnitLevel("player") or 1
    local available, upcoming, list, char = Compute(level)
    local count = 0
    if list then for _ in pairs(list.spells) do count = count + 1 end end
    Say(string.format("trainer preview for %s, level %d: %d available now, %d coming up.",
        ClassKey(), level, #available, #upcoming))
    local catalog, catalogCount = Catalog(), 0
    if catalog then for _ in pairs(catalog) do catalogCount = catalogCount + 1 end end
    print(string.format("  catalog (ForeverChanges build %s): %d spells for %s", CatalogBuild(), catalogCount, ClassKey()))
    local spellbook = SpellbookRanks()
    local names, ranked, matched = 0, 0, 0
    for name, r in pairs(spellbook) do
        names = names + 1
        if r > 1 then ranked = ranked + 1 end
        if catalog and catalog[name] then matched = matched + 1 end
    end
    print(string.format("  spellbook: %d names read, %d with a rank above 1, %d of them in the catalog", names, ranked, matched))
    print(string.format("  trainer visits: %d priced lines remembered for the class, last %s; this character (%s) last %s",
        count, tostring(list and list.lastVisit), CharKey(), tostring(char and char.lastVisit)))
    -- The lines to look at when the tab is wrong: listed as available
    -- although the spellbook does not hold the name at all. Either it
    -- really is unlearned, or the two sources spell it differently.
    local unseen = {}
    for _, rec in ipairs(available) do
        if rec.unseen then unseen[#unseen + 1] = Label(rec) .. " [" .. rec.level .. "]" end
    end
    print("  available, name not in the spellbook (" .. #unseen .. "): " .. (#unseen > 0 and table.concat(unseen, ", ") or "none"))
    local rest = {}
    for _, rec in ipairs(available) do
        if not rec.unseen then
            rest[#rest + 1] = Label(rec) .. " [" .. rec.level .. "], spellbook rank " .. tostring(spellbook[rec.name])
        end
    end
    print("  available, a higher rank of a known spell (" .. #rest .. "): " .. (#rest > 0 and table.concat(rest, "; ") or "none"))
    print("  spellbook tab: " .. (tab and "built" or "not built") .. ", last visit skipped: " .. tostring(lastSkip)
        .. ", last error: " .. tostring(lastError))
end

-- /ur tplevel [n]: what the level-up line would say at level n (the
-- current level when left out) and the catalog's ranks at that level.
function UlRemedy.TrainerPreviewLevelTest(arg)
    local level = tonumber(arg) or UnitLevel("player") or 1
    local available = Compute(level)
    local n = 0
    Say(string.format("ranks at level %d (preview enabled: %s):", level, tostring(Enabled())))
    for _, rec in ipairs(available) do
        if rec.level == level then
            n = n + 1
            print("  " .. Label(rec) .. ", " .. (rec.cost and UlRemedy.MoneyText(rec.cost) or "no price yet"))
        end
    end
    if n == 0 then print("  none that you have not learned.") end
    print("  the level-up line for " .. level .. ":")
    if not AnnounceLevelUp(level) then print("  (nothing, it would stay silent)") end
end

-- /ur tpreset
function UlRemedy.ResetTrainerPreview()
    if not db then return end
    db.classes[ClassKey()] = nil
    db.chars[CharKey()] = nil
    RefreshPanel()
    Say("trainer prices for " .. ClassKey() .. " and the trainer's learned marks for " .. CharKey() .. " forgotten. The tab itself reads your spellbook and is unaffected.")
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local frame = CreateFrame("Frame", "UlRemedyTrainerPreviewFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:RegisterEvent("TRAINER_SHOW")
frame:RegisterEvent("TRAINER_UPDATE")
frame:RegisterEvent("SPELLS_CHANGED")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == UlRemedy.name then
            InitDB()
        elseif arg1 == "Blizzard_PlayerSpells" and db then
            UlRemedy.RefreshTrainerPreview()
        end
    elseif event == "PLAYER_LOGIN" then
        UlRemedy.RefreshTrainerPreview()
        if db and db.rebuilt and Enabled() then
            db.rebuilt = nil
            Say("the trainer list is kept in a new shape. Prices fill in again at your class trainer.")
        end
    elseif event == "PLAYER_LEVEL_UP" then
        local level = tonumber(arg1)
        if level then
            -- The spellbook may not have caught up yet; give it a moment.
            C_Timer.After(1, function()
                spellbookRanks = nil
                AnnounceLevelUp(level)
            end)
        end
    elseif event == "TRAINER_SHOW" then
        if C_AddOns and C_AddOns.LoadAddOn then C_AddOns.LoadAddOn("Blizzard_TrainerUI") end
        emptyRetries = 0
        ScheduleScan()
    elseif event == "TRAINER_UPDATE" then
        -- Our own filter switching comes back as updates; reading again
        -- on those would switch the filters again, without end.
        if GetTime() >= ignoreUpdatesUntil then ScheduleScan() end
    elseif event == "SPELLS_CHANGED" then
        spellbookRanks = nil
        RefreshPanel()
    end
end)
