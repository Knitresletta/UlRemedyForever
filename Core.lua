UlRemedy = { name = "UlRemedyForever", enabled = {} }

local DEFAULTS = {
    repair      = true,
    junk        = true,
    junkdelete  = false,
    vendor      = true,
    vendorbags  = true,
    groupinvite = false,
    autoquest   = true,
    autogossip  = true,
    trainer     = true,
    trainerpreview = true,
    cursor      = false,
    windows     = false,
    bagsort     = true,
    inventory   = true,
    bankwide    = true,
    playtime    = true,
    reagents    = true,
    auction     = true,
    auctionshare = true,
    craftprofit = true,
    flightpaths = true,
    flighttimer = true,
    manaregen   = true,
    transports  = true,
    zonelevels  = true,
    dungeons    = true,
    dungeonquests = false,
    rolls       = true,
    rollanchor  = true,
    minimap     = true,
    chatcopy    = true,
    darkmode    = false,
    macros      = true,
    fishing     = true,
    fishsound   = false,
    autopet     = true,
    notes       = true,
    reminders   = true,
    source      = false,
    poisonreminder = true,
    poisonbar = true,
    farm        = false,
    wishlist    = false,
    goldhistory = true,
}

local function InitDB()
    if not UlRemedyForeverDB then UlRemedyForeverDB = {} end
    -- Sources is off by default, but an account that arrives with data from
    -- the standalone UlSource addon keeps it on, unless it was off there.
    if UlRemedyForeverDB.source == nil and type(UlSourceDB) == "table"
        and type(UlSourceDB.sources) == "table" and next(UlSourceDB.sources) then
        local st = UlSourceDB.settings
        UlRemedyForeverDB.source = not (type(st) == "table" and st.enabled == false)
    end
    for k, v in pairs(DEFAULTS) do
        if UlRemedyForeverDB[k] == nil then UlRemedyForeverDB[k] = v end
    end
    for k in pairs(UlRemedyForeverDB) do
        if DEFAULTS[k] == nil and k ~= "errors" and k ~= "probe" and k ~= "minimapAngle" and k ~= "shade" and k ~= "macroTargets" and k ~= "junkdeleteRoutes" and k ~= "fishingSaved" then UlRemedyForeverDB[k] = nil end
    end
    UlRemedy.enabled = UlRemedyForeverDB
end

function UlRemedy.Version()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local v = get and get(UlRemedy.name, "Version")
    return v and ("v" .. v) or "(unknown version)"
end

function UlRemedy.MoneyText(amount)
    local coinText = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
    if coinText then
        return coinText(amount)
    end
    return tostring(amount) .. " copper"
end

-- Forever exposes the item APIs under C_Item rather than as globals. Resolve at
-- call time and keep the global path for clients that still have it. Returns
-- nil when the item is not in the local cache yet, which callers must handle.
function UlRemedy.ItemVendorPrice(itemLink)
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getItemInfo then return nil end
    return (select(11, getItemInfo(itemLink)))
end

------------------------------------------------------------------------
-- Lua error log
------------------------------------------------------------------------
-- The client keeps every Lua error and warning of the session in
-- ScriptErrorsFrame.errorData (message, count, time, stack, locals; see
-- Blizzard_ScriptErrorsFrame.lua) and forgets them on reload. Warnings
-- such as "exceeded execution limit" never pass through seterrorhandler,
-- so reading that table is the only way to see everything. It is copied
-- into the saved variables at logout and reload, and on /ur errors, so the
-- log can be read from the saved variables file afterwards. Strings that
-- are secret values are replaced with a marker rather than touched.
local MAX_LOGGED_ERRORS = 40

local function PlainString(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then return "<secret>" end
    if type(v) ~= "string" then return tostring(v) end
    return v
end

local function Clip(text, n)
    text = PlainString(text)
    if not text then return nil end
    text = text:gsub("Interface[/\\]AddOns[/\\]", "")
    if #text > n then text = text:sub(1, n) .. "..." end
    return text
end

-- Blocked actions are a separate thing from Lua errors: the client refuses
-- a protected call made from tainted code, fires ADDON_ACTION_BLOCKED (or
-- _FORBIDDEN) with the addon and function name, and the AddOns list shows
-- an alert icon with the count. Nothing reaches the error frame. Keep a
-- count per addon and function and the stack of the first time each was
-- seen; the event fires inside the refused call, so the stack names the
-- call site. Every addon is logged (since 1.22.6), so a sibling addon's
-- blocked actions land in this log too.
local blocked = {}        -- "addon: function" -> { addon, func, count, kind, stack, last }

local function NoteBlocked(kind, addonName, functionName)
    local addon = tostring(addonName or "?")
    local key = addon .. ": " .. tostring(functionName or "?")
    local rec = blocked[key]
    if not rec then
        rec = { addon = addon, count = 0, kind = kind, stack = Clip(debugstack(3, 12, 0), 1200) }
        blocked[key] = rec
    end
    rec.count = rec.count + 1
    rec.last = date("%H:%M:%S")
end

function UlRemedy.DumpErrors(announce)
    local frameData = ScriptErrorsFrame and ScriptErrorsFrame.errorData
    local list = {}
    if type(frameData) == "table" then
        local n = #frameData
        for i = math.max(1, n - MAX_LOGGED_ERRORS + 1), n do
            local e = frameData[i]
            local ok, rec = pcall(function()
                return {
                    kind = e.messageType == 1 and "warning" or "error",
                    count = tonumber(PlainString(e.count)) or 0,
                    time = PlainString(e.time),
                    message = Clip(e.message, 400),
                    stack = Clip(e.stack, 1200),
                }
            end)
            list[#list + 1] = ok and rec or { kind = "unreadable", message = tostring(rec) }
        end
    end
    local blockedList, blockedTotal = {}, 0
    for fn, rec in pairs(blocked) do
        blockedList[#blockedList + 1] = { func = fn, addon = rec.addon, count = rec.count, kind = rec.kind, last = rec.last, stack = rec.stack }
        blockedTotal = blockedTotal + rec.count
    end
    table.sort(blockedList, function(a, b) return a.count > b.count end)
    UlRemedyForeverDB.errors = {
        at = date("%Y-%m-%d %H:%M:%S"),
        version = UlRemedy.Version(),
        total = type(frameData) == "table" and #frameData or 0,
        blocked = blockedList,
        blockedTotal = blockedTotal,
        -- Tells a missing frame apart from a clean session.
        source = ScriptErrorsFrame and (type(frameData) == "table" and "ScriptErrorsFrame.errorData" or "frame without errorData") or "no ScriptErrorsFrame",
        list = list,
    }
    if announce then
        print(UlRemedy.name .. ": saved " .. #list .. " of " .. UlRemedyForeverDB.errors.total
            .. " Lua errors and warnings from this session (" .. UlRemedyForeverDB.errors.source
            .. ") to the saved variables, written on reload or logout.")
        for i = math.max(1, #list - 4), #list do
            local e = list[i]
            print("  " .. (e.count or 0) .. "x " .. (e.kind or "?") .. ": " .. (e.message or "?"))
        end
        print("  blocked actions this session: " .. blockedTotal .. (blockedTotal > 0 and ":" or "."))
        for i = 1, math.min(5, #blockedList) do
            local b = blockedList[i]
            print("    " .. b.count .. "x " .. b.func .. " (" .. b.kind .. ", last " .. (b.last or "?") .. ")")
        end
    end
end

-- Every toggleable feature. Options.lua draws one checkbox per entry;
-- /ur <key> toggles it from chat. desc is the one-line explanation shown
-- next to the checkbox and in /ur help.
local FEATURES = {
    { key = "repair",      group = "Vendor",    label = "Auto Repair",       desc = "Repairs your gear at vendors, guild funds first when they cover it." },
    { key = "junk",        group = "Vendor",    label = "Junk Seller",       desc = "Sells all grey items when a vendor opens." },
    { key = "junkdelete",  group = "Vendor",    label = "Junk Deleter",      desc = "Deletes the cheapest grey item when your bags are full. Off by default." },
    { key = "vendor",      group = "Vendor",    label = "Vendor Window",     desc = "Bigger merchant window: scrollable grid, search, filters, sorting." },
    { key = "vendorbags",  group = "Vendor",    label = "Vendor Bags",       desc = "Bag panel docked to the vendor; one click sells an item." },
    { key = "groupinvite", group = "Group",     label = "Group Invite",      desc = "Auto-accepts group invites from friends and guildmates." },
    { key = "autoquest",   group = "Quests",    label = "Auto Quest",        desc = "Hold Shift while talking to an NPC: quests are accepted and handed in, a lone gossip line is chosen. A choice between rewards is left to you." },
    { key = "autogossip",  group = "Quests",    label = "Auto Gossip",       desc = "A flight master or banker with a single gossip line gets it picked for you. Hold Ctrl to see the window instead." },
    { key = "rolls",       group = "Group",     label = "Loot Rolls",        desc = "Shows who chose Need, Greed or Pass on each loot roll, by the party frames." },
    { key = "rollanchor",  group = "Group",     label = "Loot Roll Anchor",  desc = "A Loot Rolls box in Edit Mode: drag it and Blizzard's Need and Greed frames appear there." },
    { key = "notes",       group = "Group",     label = "Player Notes",      desc = "Right-click a player for Add note; your note shows in their tooltip. Kept across your characters." },
    { key = "trainer",     group = "Interface", label = "Enhanced Trainer",  desc = "Adds a Train All button to trainers." },
    { key = "trainerpreview", group = "Interface", label = "Trainer Preview",  desc = "A Trainer tab in the spellbook with what your class trainer has for you, levels from ForeverChanges, and a note on level up." },
    { key = "cursor",      group = "Interface", label = "Cursor Ring",       desc = "A purple ring that follows your mouse cursor." },
    { key = "windows",     group = "Interface", label = "Movable Windows",   desc = "Drag Blizzard windows and bags anywhere, positions remembered. Off needs /reload." },
    { key = "bagsort",     group = "Interface", label = "Bag Sort Button",   desc = "Blizzard's sort button on the combined bag, where the slot counter hides it." },
    { key = "minimap",     group = "Interface", label = "Minimap Button",    desc = "Left-click lists the inventory browser, the playtime window and the other Ul addons, right-click opens the options." },
    { key = "autopet",     group = "Interface", label = "Auto Pet",          desc = "Summons one of your favorite companion pets when none is out: after login, death, flights and zone changes." },
    { key = "chatcopy",    group = "Interface", label = "Chat Copy",         desc = "A Copy button at the chat frame's corner opens the chat log in a window where the text can be selected and copied." },
    { key = "poisonbar", group = "Interface", label = "Weapon Buffs", desc = "A strip under the weapon slots in the character window with what you carry that coats a weapon: poisons, sharpening stones, weightstones, oils, Firestones and Spellstones, Scrolls of Imbue. Left-click for the main hand, right-click for the off hand. Hidden in combat." },
    { key = "poisonreminder", group = "Interface", label = "Poison Reminder", desc = "Rogues: an icon above the middle of the screen when a weapon has no poison, or under a minute or 5 charges left. Hidden in rested areas." },
    { key = "manaregen",   group = "Interface", label = "Mana Regen",        desc = "A spark crosses your mana bar after you spend mana on a spell. When it reaches the end, 5 seconds later, Spirit regenerates mana in full again." },
    { key = "reminders",   group = "Interface", label = "Reminders",         desc = "A message to yourself at the top of the screen, there until you tick it off. Reminders in the minimap menu opens the window." },
    { key = "darkmode",    group = "Interface", label = "Dark Mode",         desc = "Turns Blizzard's frame borders dark grey; backgrounds, icons, portraits and bars are left alone. /ur shade sets how dark." },
    { key = "macros",      group = "Items",     label = "Auto Macro",        desc = "UR Heal chains your self-heals, Healthstone and best healing potion; UR Mana, Food, Drink, Bandage, Dynamite and Bomb use the best in your bags." },
    { key = "inventory",   group = "Items",     label = "Inventory Tracker", desc = "Remembers gold, bags and bank for all your characters, with a browser." },
    { key = "wishlist",    group = "Items",     label = "Wishlist",          desc = "A hand-made list per character of the materials it uses. Alt-click an item to put it on a character's list. Tooltips say who uses an item, the bank marks and, on a click, takes out what your other characters use, and the mailbox addresses a mail and attaches what you carry for them. Needs Inventory Tracker. Off by default." },
    { key = "farm",        group = "Items",     label = "Farm",              desc = "A bar with what your farming is worth per hour: the coin and items that landed in your bags, at auction or vendor price. Off by default." },
    { key = "bankwide",    group = "Items",     label = "Wide Bank",         desc = "The bank shows every slot at once: the slots of the extra pages sit in more columns to the right, and the page tabs are gone." },
    { key = "goldhistory", group = "Items",     label = "Gold History",      desc = "Remembers each character's gold day by day, and hour by hour for the last 48 hours; /ur gold opens a graph of gold over time, per character or for all characters in your ruleset, with what this session brought in. Needs Inventory Tracker." },
    { key = "playtime",    group = "Items",     label = "Playtime",          desc = "Remembers /played for every character; /ur played opens a window with a bar per character and the total." },
    { key = "reagents",    group = "Items",     label = "Reagent Tooltip",   desc = "Shows which professions use an item, learned from your profession windows." },
    { key = "auction",     group = "Items",     label = "Auction Prices",    desc = "Remembers prices seen at the auction house and shows them in tooltips, with how often your auctions of the item sold or expired. Warns at the sell panel when a vendor pays more." },
    { key = "auctionshare", group = "Items",    label = "Price Sharing",     desc = "Swaps auction prices, and how often auctions sold or expired, with other UlRemedyForever users on your realm over a hidden chat channel." },
    { key = "craftprofit", group = "Items",     label = "Craft Profit",      desc = "In the profession window, each recipe shows what crafting it earns or loses: the auction price of what it makes, less the 5% cut, minus the materials at auction price, or at vendor price for what vendors sell. Needs Auction Prices." },
    { key = "source",      group = "Items",     label = "Sources",           desc = "Remembers where your loot came from (mobs, herbs, ore, chests, fish) and shows it in item tooltips and on the map. /us opens the browser. Off by default." },
    { key = "fishing",     group = "Fishing",   label = "Fishing Key",       desc = "One key equips the best fishing pole in your bags, casts the line and, while your bobber is the soft target, hooks the catch. Set the key under Keybindings > AddOns." },
    { key = "fishsound",   group = "Fishing",   label = "Fishing Sound",     desc = "While the line is out, music and ambience are muted and effects turned up so the splash stands out. Off by default." },
    { key = "flightpaths", group = "Map",       label = "Flight Paths",      desc = "Every flight master on the world map, undiscovered ones in red." },
    { key = "flighttimer", group = "Map",       label = "Flight Timer",      desc = "A bar with how long your flight has left, and a mark for each flight master on the way, where Request Stop lands you. Times are measured on your own flights. /ur ft show to place it." },
    { key = "transports",  group = "Map",       label = "Transports",        desc = "Boats, zeppelins, the tram and portals on the world map." },
    { key = "zonelevels",  group = "Map",       label = "Zone Levels",       desc = "Level range and territory under the zone name on continent maps." },
    { key = "dungeonquests", group = "Map",     label = "Dungeon Quests",    desc = "A marker on the zone map where a quest for a dungeon can be picked up now. Givers and positions from ForeverChanges. Off by default." },
    { key = "dungeons",    group = "Map",       label = "Dungeon Entrances", desc = "Every dungeon and raid entrance on the world map, with Forever's level range in the tooltip colored for your level." },
}
UlRemedy.FEATURE_GROUPS = { "Vendor", "Group", "Quests", "Interface", "Items", "Fishing", "Map" }
UlRemedy.FEATURES = FEATURES

local function PrintHelp()
    print("|cffffcc00" .. UlRemedy.name .. "|r: /ur opens the options window. Chat commands:")
    for _, f in ipairs(FEATURES) do
        local state = UlRemedy.enabled[f.key] and "|cff00ff00on|r" or "|cffff4444off|r"
        print("  /ur " .. f.key .. ": " .. f.label .. " (" .. state .. "): " .. f.desc)
    end
    print("  /ur inv: open the inventory browser (all characters, gold and items)")
    print("  /ur played: open the playtime window (a bar per character, total across them)")
    print("  /ur chat: open the chat log in a window the text can be copied from")
    print("  /ur shade <0.2-1>: how dark Dark Mode shades the frame art (lower is darker)")
    print("  /ur darkprobe [frame|mouse]: what Dark Mode found, every texture in one frame, or the frame under the mouse")
    print("  /ur pt: print playtime diagnostics")
    print("  /ur mana: print mana regen diagnostics (how a spend was noticed, when mana came back after it)")
    print("  /ur fp: print flight path map diagnostics for the current map")
    print("  /ur fpreset: forget this character's known flight paths and sync again")
    print("  /ur ft: print flight timer diagnostics; /ur ft show puts an example bar on screen to drag into place, /ur ft reset moves it back")
    print("  /ur zones: print the zone level ranges, colored for your level, and the zone maps the data does not know")
    print("  /ur dqlist: list every dungeon quest that has a marker for this character now, zone by zone")
    print("  /ur dquests: print dungeon quest diagnostics (the markers on the open map, what was hidden and why)")
    print("  /ur dungeons: print every dungeon and raid with its Forever level range, colored for your level")
    print("  /ur dpins: print dungeon entrance pin diagnostics for the current map")
    print("  /ur jd: print junk deleter diagnostics")
    print("  /ur fish: print fishing diagnostics (key, soft target, settings to restore)")
    print("  /ur macrolist: print what each auto macro uses and why")
    print("  /ur vendorreset: reset the vendor window to its default size")
    print("  /ur rs: print what the reagent tooltip has learned from profession windows")
    print("  /ur rsreset: forget what the reagent tooltip learned in play")
    print("  /ur ah: print auction price diagnostics (items known, last scan, what the client offers)")
    print("  /ur cp: print craft profit diagnostics (vendor materials known, what the recipe list looks like)")
    print("  /ur ahsales: print what is known about your sold and expired auctions (letters read, names not recognised)")
    print("  /ur ahlog: save the log of the auction house Post button for troubleshooting")
    print("  /ur ahreset: forget every auction price for this realm and faction")
    print("  /ur ahshare: print price sharing diagnostics (channel, sent, received, peers)")
    print("  /ur rollside: cycle where the loot roll window sits (party frames, chat, free)")
    print("  /ur rollanchor move|reset|info: show the Loot Rolls box outside Edit Mode, give the roll frames back to Blizzard, or print diagnostics")
    print("  /ur rolltest: show a test loot roll so the window can be placed")
    print("  /ur winreset: forget saved window positions")
    print("  /ur errors: save this session's Lua errors and warnings to the saved variables, print the last five")
    print("  /ur win: print movable windows diagnostics (hover a window first to see its name)")
    print("  /ur tp: print trainer preview diagnostics (what is remembered, what is available)")
    print("  /ur tpreset: forget the remembered trainer list for this class")
    print("  /ur tplevel [n]: what the level-up line would say at level n, and why")
    print("  /ur hub: print minimap button diagnostics and the Ul addons registered in its menu")
    print("  /us: open the Sources browser; /us help lists the Sources commands (trainer, reagents, pins, lines, clear)")
    print("  /ur bank: print what Wide Bank saw and did the last time it laid out the bank")
    print("  /ur gossip: print the gossip lines of the NPC you are talking to and what Auto Gossip makes of them")
    print("  /ur poison: print poison reminder diagnostics (what each hand holds, what the client said, why the icon is or is not shown)")
    print("  /ur wish: open the wishlist window (the materials each character uses)")
    print("  /ur gold: open the gold window (gold over time, per character or in total)")
    print("  /ur farmwin: open the farm session window (sources, log, history)")
    print("  /ur farminfo: print farm diagnostics (session, values, which chat lines were understood)")
    print("  /ur pet: print auto pet diagnostics (journal, favorites, what the last attempt saw)")
    print("  /ur note <name> [text]: set a note on a player, or show it; /ur unnote <name> removes it")
    print("  /ur notes: list every player note and whether the right-click menu hook was found")
    print("  /ur remind: open the reminders window (also Reminders in the minimap menu)")
end

-- Modules that need a nudge when a feature changes state.
local function NotifyModules()
    if UlRemedy.UpdateCursorRing then UlRemedy.UpdateCursorRing() end
    if UlRemedy.RefreshMovableWindows then UlRemedy.RefreshMovableWindows() end
    if UlRemedy.RefreshBagSort then UlRemedy.RefreshBagSort() end
    if UlRemedy.RefreshMinimapButton then UlRemedy.RefreshMinimapButton() end
    if UlRemedy.RefreshTrainerPreview then UlRemedy.RefreshTrainerPreview() end
    if UlRemedy.RescanInventory then UlRemedy.RescanInventory() end
    if UlRemedy.RefreshBankWide then UlRemedy.RefreshBankWide() end
    if UlRemedy.RefreshPlaytime then UlRemedy.RefreshPlaytime() end
    if UlRemedy.RefreshChatCopy then UlRemedy.RefreshChatCopy() end
    if UlRemedy.RefreshDarkMode then UlRemedy.RefreshDarkMode() end
    if UlRemedy.RefreshFlightPaths then UlRemedy.RefreshFlightPaths() end
    if UlRemedy.RefreshFlightTimer then UlRemedy.RefreshFlightTimer() end
    if UlRemedy.RefreshManaRegen then UlRemedy.RefreshManaRegen() end
    if UlRemedy.RefreshTransports then UlRemedy.RefreshTransports() end
    if UlRemedy.RefreshZoneLevels then UlRemedy.RefreshZoneLevels() end
    if UlRemedy.RefreshDungeonEntrances then UlRemedy.RefreshDungeonEntrances() end
    if UlRemedy.RefreshDungeonQuests then UlRemedy.RefreshDungeonQuests() end
    if UlRemedy.CheckJunkDeleter then UlRemedy.CheckJunkDeleter() end
    if UlRemedy.RefreshVendor then UlRemedy.RefreshVendor() end
    if UlRemedy.RefreshLootRolls then UlRemedy.RefreshLootRolls() end
    if UlRemedy.RefreshRollAnchor then UlRemedy.RefreshRollAnchor() end
    if UlRemedy.RefreshAuctionPrices then UlRemedy.RefreshAuctionPrices() end
    if UlRemedy.RefreshAuctionShare then UlRemedy.RefreshAuctionShare() end
    if UlRemedy.RefreshCraftProfit then UlRemedy.RefreshCraftProfit() end
    if UlRemedy.RefreshAutoMacro then UlRemedy.RefreshAutoMacro() end
    if UlRemedy.RefreshFishing then UlRemedy.RefreshFishing() end
    if UlRemedy.RefreshAutoPet then UlRemedy.RefreshAutoPet() end
    if UlRemedy.RefreshReminders then UlRemedy.RefreshReminders() end
    if UlRemedy.RefreshPoisonReminder then UlRemedy.RefreshPoisonReminder() end
    if UlRemedy.RefreshPoisonBar then UlRemedy.RefreshPoisonBar() end
    if UlRemedy.RefreshFarm then UlRemedy.RefreshFarm() end
    if UlRemedy.RefreshWishlist then UlRemedy.RefreshWishlist() end
    if UlRemedy.RefreshGoldHistory then UlRemedy.RefreshGoldHistory() end
    if not UlRemedy.sourceStandalone and UlSource and UlSource.OnFeatureChanged then UlSource.OnFeatureChanged() end
    if UlRemedy.RefreshOptions then UlRemedy.RefreshOptions() end
end

-- Shared by the chat command and the options window.
function UlRemedy.SetFeature(key, enabled)
    local feature
    for _, f in ipairs(FEATURES) do
        if f.key == key then feature = f end
    end
    if not feature then return end
    UlRemedy.enabled[key] = enabled and true or false
    local state = UlRemedy.enabled[key] and "|cff00ff00enabled|r" or "|cffff4444disabled|r"
    print(UlRemedy.name .. ": " .. feature.label .. " " .. state .. ".")
    NotifyModules()
end

local function Toggle(key)
    UlRemedy.SetFeature(key, not UlRemedy.enabled[key])
end

SLASH_ULREMEDY1 = "/ur"
SLASH_ULREMEDY2 = "/ulremedy"
SlashCmdList["ULREMEDY"] = function(msg)
    local cmd = strtrim(msg):lower()
    if cmd == "" then
        if UlRemedy.ToggleOptions then UlRemedy.ToggleOptions() else PrintHelp() end
        return
    end
    if cmd == "help" then
        PrintHelp()
        return
    end
    if cmd == "inv" or cmd == "bags" then
        if UlRemedy.ToggleInventoryWindow then UlRemedy.ToggleInventoryWindow() end
        return
    end
    if cmd == "played" then
        if UlRemedy.TogglePlaytimeWindow then UlRemedy.TogglePlaytimeWindow() end
        return
    end
    if cmd == "chat" then
        if UlRemedy.ToggleChatCopy then UlRemedy.ToggleChatCopy() end
        return
    end
    if cmd:match("^shade") then
        if UlRemedy.SetShade then UlRemedy.SetShade(cmd:match("^shade%s*(.*)$")) end
        return
    end
    if cmd:match("^darkprobe") then
        if UlRemedy.DarkModeProbe then UlRemedy.DarkModeProbe(strtrim(msg):match("^[Dd][Aa][Rr][Kk][Pp][Rr][Oo][Bb][Ee]%s*(.*)$")) end
        return
    end
    if cmd == "pt" then
        if UlRemedy.PlaytimeDebug then UlRemedy.PlaytimeDebug() end
        return
    end
    if cmd == "fp" then
        if UlRemedy.FlightPathDebug then UlRemedy.FlightPathDebug() end
        return
    end
    if cmd == "ft" or cmd:match("^ft%s") then
        if UlRemedy.FlightTimerCommand then UlRemedy.FlightTimerCommand(cmd:sub(3)) end
        return
    end
    if cmd == "mana" then
        if UlRemedy.ManaRegenDebug then UlRemedy.ManaRegenDebug() end
        return
    end
    if cmd == "fpreset" then
        if UlRemedy.ResetFlightPaths then UlRemedy.ResetFlightPaths() end
        return
    end
    if cmd == "zones" then
        if UlRemedy.ZoneLevelsDebug then UlRemedy.ZoneLevelsDebug() end
        return
    end
    if cmd == "dqlist" then
        if UlRemedy.DungeonQuestsList then UlRemedy.DungeonQuestsList() end
        return
    end
    if cmd == "dquests" then
        if UlRemedy.DungeonQuestsDebug then UlRemedy.DungeonQuestsDebug() end
        return
    end
    if cmd == "dungeons" then
        if UlRemedy.PrintDungeonList then UlRemedy.PrintDungeonList() end
        return
    end
    if cmd == "dpins" then
        if UlRemedy.DungeonEntrancesDebug then UlRemedy.DungeonEntrancesDebug() end
        return
    end
    if cmd == "bank" then
        if UlRemedy.BankWideDebug then UlRemedy.BankWideDebug() end
        return
    end
    if cmd == "gossip" then
        if UlRemedy.AutoGossipDebug then UlRemedy.AutoGossipDebug() end
        return
    end
    if cmd == "ahlog" then
        if UlRemedy.AuctionPostLog then UlRemedy.AuctionPostLog() end
        return
    end
    if cmd == "ahsales" then
        if UlRemedy.AuctionSalesDebug then UlRemedy.AuctionSalesDebug() end
        return
    end
    if cmd == "poisoninfo" then
        if UlRemedy.PoisonBarDebug then UlRemedy.PoisonBarDebug() end
        return
    end
    if cmd == "poison" then
        if UlRemedy.PoisonReminderDebug then UlRemedy.PoisonReminderDebug() end
        return
    end
    if cmd == "gold" then
        if UlRemedy.ToggleGoldWindow then UlRemedy.ToggleGoldWindow() end
        return
    end
    if cmd == "goldinfo" then
        if UlRemedy.GoldLog then UlRemedy.GoldLog.Debug() end
        return
    end
    if cmd == "wish" then
        if UlRemedy.ToggleWishlistWindow then UlRemedy.ToggleWishlistWindow() end
        return
    end
    if cmd == "farmwin" then
        if UlRemedy.ToggleFarmWindow then UlRemedy.ToggleFarmWindow() end
        return
    end
    if cmd == "farminfo" then
        if UlRemedy.FarmDebug then UlRemedy.FarmDebug() end
        return
    end
    if cmd == "pet" then
        if UlRemedy.AutoPetDebug then UlRemedy.AutoPetDebug() end
        return
    end
    if cmd == "notes" then
        if UlRemedy.PlayerNotesList then UlRemedy.PlayerNotesList() end
        return
    end
    if cmd == "noteprobe" then
        if UlRemedy.PlayerNotesProbe then UlRemedy.PlayerNotesProbe() end
        return
    end
    if cmd == "note" or cmd:match("^note%s") then
        -- Arguments from the untrimmed message: the note keeps its case.
        if UlRemedy.PlayerNoteCommand then UlRemedy.PlayerNoteCommand(strtrim(msg):match("^%a+%s*(.*)$")) end
        return
    end
    if cmd == "unnote" or cmd:match("^unnote%s") then
        if UlRemedy.PlayerUnnoteCommand then UlRemedy.PlayerUnnoteCommand(strtrim(msg):match("^%a+%s*(.*)$")) end
        return
    end
    if cmd == "remind" then
        if UlRemedy.ToggleRemindersWindow then UlRemedy.ToggleRemindersWindow() end
        return
    end
    if cmd == "macrolist" then
        if UlRemedy.MacroReport then UlRemedy.MacroReport() end
        return
    end
    if cmd == "jd" then
        if UlRemedy.JunkDeleterDebug then UlRemedy.JunkDeleterDebug() end
        return
    end
    if cmd == "fish" then
        if UlRemedy.FishingDebug then UlRemedy.FishingDebug() end
        return
    end
    if cmd == "vendorreset" then
        if UlRemedy.ResetVendorWindow then UlRemedy.ResetVendorWindow() end
        return
    end
    if cmd == "rs" then
        if UlRemedy.ReagentDebug then UlRemedy.ReagentDebug() end
        return
    end
    if cmd == "rsreset" then
        if UlRemedy.ResetReagentData then UlRemedy.ResetReagentData() end
        return
    end
    if cmd == "cp" then
        if UlRemedy.CraftProfitDebug then UlRemedy.CraftProfitDebug() end
        return
    end
    if cmd == "ah" then
        if UlRemedy.AuctionDebug then UlRemedy.AuctionDebug() end
        return
    end
    if cmd == "ahshare" then
        if UlRemedy.AuctionShareDebug then UlRemedy.AuctionShareDebug() end
        return
    end
    if cmd == "ahreset" then
        if UlRemedy.ResetAuctionPrices then UlRemedy.ResetAuctionPrices() end
        return
    end
    if cmd:match("^rollanchor%s") then
        if UlRemedy.RollAnchorCommand then UlRemedy.RollAnchorCommand(cmd:match("^rollanchor%s+(%S+)")) end
        return
    end
    if cmd == "rollside" then
        if UlRemedy.CycleLootRollSide then UlRemedy.CycleLootRollSide() end
        return
    end
    if cmd == "rolltest" then
        if UlRemedy.LootRollTest then UlRemedy.LootRollTest() end
        return
    end
    if cmd == "errors" then
        local ok, err = pcall(UlRemedy.DumpErrors, true)
        if not ok then print(UlRemedy.name .. ": could not read the error list: " .. tostring(err)) end
        return
    end
    if cmd == "tp" then
        if UlRemedy.TrainerPreviewDebug then UlRemedy.TrainerPreviewDebug() end
        return
    end
    if cmd == "tpreset" then
        if UlRemedy.ResetTrainerPreview then UlRemedy.ResetTrainerPreview() end
        return
    end
    if cmd:match("^tplevel") then
        if UlRemedy.TrainerPreviewLevelTest then UlRemedy.TrainerPreviewLevelTest(cmd:match("^tplevel%s*(%d*)")) end
        return
    end
    if cmd == "hub" then
        if UlRemedy.HubDebug then UlRemedy.HubDebug() end
        return
    end
    if cmd == "win" then
        if UlRemedy.MovableWindowsDebug then UlRemedy.MovableWindowsDebug() end
        return
    end
    if cmd == "winreset" then
        if UlRemedy.ResetWindowPositions then UlRemedy.ResetWindowPositions() end
        return
    end
    local matched = false
    for _, f in ipairs(FEATURES) do
        if cmd == f.key then
            Toggle(f.key)
            matched = true
            break
        end
    end
    if not matched then PrintHelp() end
end

local frame = CreateFrame("Frame", "UlRemedyCoreFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("ADDON_ACTION_BLOCKED")
frame:RegisterEvent("ADDON_ACTION_FORBIDDEN")

frame:SetScript("OnEvent", function(self, event, arg1, arg2)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        pcall(NoteBlocked, event == "ADDON_ACTION_BLOCKED" and "blocked" or "forbidden", arg1, arg2)
        return
    end
    if event == "ADDON_LOADED" and arg1 == UlRemedy.name then
        InitDB()
        -- Sources (SourceCore.lua) reads its own saved variable, after ours.
        if not UlRemedy.sourceStandalone and UlSource and UlSource.Init then
            local ok, err = pcall(UlSource.Init)
            if not ok then print(UlRemedy.name .. ": Sources could not start: " .. tostring(err)) end
        end
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGOUT" then
        -- Also fires on /reload: the error list is about to be lost.
        pcall(UlRemedy.DumpErrors, false)
    elseif event == "PLAYER_LOGIN" then
        print(UlRemedy.name .. " " .. UlRemedy.Version() .. " loaded. Type |cffffcc00/ur|r for options.")
        self:UnregisterEvent("PLAYER_LOGIN")
    end
end)
