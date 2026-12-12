# UlRemedyForever

A lightweight quality-of-life collection for **World of Warcraft: Forever**. A dozen small utilities in one addon, each individually toggleable with a slash command. Settings persist between sessions.

A separate addon from [UlRemedy](https://github.com/Knitresletta/UlRemedy) (retail). Only the features that make sense in Forever are included.

> **Status:** tested in-game on the Forever beta client (build 1.60.1).

## Price sharing: what leaves your machine

Since 1.10.0 the addon **shares auction prices with other UlRemedyForever users on your realm**, and this is **on by default**. Read this before you decide to keep it.

- **How:** addons have no network access. The only way two addons can talk is addon messages over the game's chat system. The addon joins a chat channel named `UlRemedyAH` (kept out of your chat windows, but it takes a channel number) and sends addon messages there. Nobody sees them as text.
- **What is sent:** item ID, lowest buyout per unit and the age of that price, for the prices *this character saw itself* at the auction house in the last 24 hours, plus a short hello on joining that says how fresh your newest price is. The chat system attaches your character name to every message, as it does to all chat.
- **What is never sent:** gold, bag or bank contents, other characters, and prices you received from others (nothing is relayed, so nothing echoes around the channel).
- **When:** after a full scan (unless someone else's broadcast came in within the last ten minutes), and on request from a newly joined user who asks the user with the freshest data for a copy, whispered as addon messages to that user only.
- **What comes in:** prices from others are stored when they are newer than yours and shown in the tooltip with a "shared" tag, so you can tell them apart. Everything received is checked and bounded; garbage is dropped.
- **Off:** `/ur auctionshare` or the Price Sharing checkbox in `/ur`. The channel is left at once. `/ur ahshare` shows what has been sent and received.

## Features

**Auto Repair**: Repairs your gear when you open a vendor. Guild bank funds first when they actually cover the cost, your own gold as fallback, and it only reports success once the repair is confirmed.

**Junk Seller**: Sells all grey items when you open a vendor.

**Junk Deleter** (off by default): When your bags are full, deletes the cheapest grey item to free a slot, so you can keep looting. It only ever touches grey (junk) items, and skips locked items, quest items and items whose vendor price the client has not cached yet. "Cheapest" means the stack with the lowest total vendor value. It stays idle while a vendor window is open, since the junk seller sells the greys there instead. Each deletion is reported in chat with the item and its value. The Forever client only lets an addon delete an item in response to a click or key press, so when the silent routes are refused a small popup appears naming the item, and one click on **Delete** removes it. The refusal is remembered per client build, so the alert icon it leaves in the AddOns list shows up once after a client update, not every session. Cancelling the popup pauses the feature until your bags have a free slot again. Turn it on with `/ur junkdelete`.

**Vendor Window**: A bigger merchant window. Every item the vendor sells is shown in one scrollable grid instead of ten per page, with a search box, a quality filter (all, uncommon+, rare+, epic+), a usable-only checkbox and a sort order (vendor order, name, price, quality). Drag the grip in the bottom-right corner to resize the window; it remembers its size across characters. Buying works exactly as before (right-click buys, shift-click buys a stack, drag to the cursor), because the grid uses Blizzard's own item slots. The buyback tab uses the same grid. `/ur vendorreset` restores the default size.

**Vendor Bags**: A bag panel docked to the right of the vendor window showing everything in your bags. One click sells an item; green and better items ask for confirmation first, locked items, quest items and items without a vendor value are never sold. Shift-click links an item in chat. A search box dims everything that does not match. While the panel is on, Blizzard's own bags stay closed at vendors. Turn the panel off with `/ur vendorbags` to get the normal bags back.

**Group Invite**: Auto-accepts group invites from friends, Battle.net friends and guildmates. Unknown inviters are left for you to handle.

**Auto Quest**: Hold Shift while talking to an NPC and the quest business is done for you: available quests are accepted one after another, quests you have finished are handed in, and a lone gossip line is chosen when the NPC has nothing else to offer. Without Shift, nothing happens. Left to you on purpose: a choice between several rewards (the reward window stays open), quests that cost gold to hand in and PvP-flagged quests (both get Blizzard's confirmation), a quest whose objectives are not done, and an NPC with several gossip lines. Trivial grey quests are accepted like any other, since holding Shift is a clear enough wish. `/ur autoquest` turns it off.

**Auto Gossip**: A flight master or banker whose gossip window holds a single line gets that line picked for you, so the flight map or the bank opens straight away. The kind of NPC is read from the icon on the line. Left alone on purpose: an NPC that also has a quest for you, every other kind of NPC (Shift and Auto Quest cover those), and any visit with Ctrl held, which is how you get to see the window itself. `/ur gossip` prints the lines of the NPC you are talking to and what the module makes of them; `/ur autogossip` turns it off.

**Enhanced Trainer**: Adds a **Train All** button to trainers that learns everything you can afford in one click.

**Trainer Preview**: What your class trainer has for you, without walking there. Two sources. The level of every rank of every class spell comes from [ForeverChanges](https://foreverchanges.pro)' spellbook pages (shipped in `TrainerData.lua`, built with `tools/build_trainer_data.py`, the build it was read from is in the tab's subtitle), so **Coming up** is filled in from the first login. Prices and what you have learned come from your class trainer: every visit reads the trainer's list (remembered per class across your characters) and that is what **Available now** and the total price are built from. The **Trainer** tab sits in the spellbook to the right of Blizzard's own tabs. On level up a chat line names the abilities that just became available and what they cost in total. Ranks you have replaced with a higher rank do not count as missing. A visit only adds to the list, it never shrinks it. Lines the trainer shows that are not class spells are kept out: recipes and items (no level requirement) are dropped, Beast Training shares the trainer window and is left alone (Train All is hidden there too; the client blocks it), a pet trainer's wares are filtered out by name, and anything else the trainer lists that ForeverChanges does not know for your class is shown with an orange `*`. `/ur tp` prints diagnostics, `/ur tpreset` forgets the list for the current class.

**Fishing Key**: One key for the whole catch. Set it under Keybindings > AddOns > UlRemedyForever. Without a fishing pole in hand it equips the best pole in your bags (highest item level); with the pole in hand and no bobber in the water it casts Fishing; while your bobber is the soft interact target (face it with the camera) the same key is Interact and takes the catch. The hook rides on the client's own soft targeting, which is off for keyboard and mouse and ten yards short by default: while Fishing is being channeled the module turns it on with thirty yards of reach, and restores the previous values when the channel ends (also after a reload mid-cast). The catch is never hooked for you; you press the key when the bobber splashes, and the weapons the pole replaced are yours to put back. `/ur fish` prints diagnostics.

**Fishing Sound** (off by default): While the line is out, music and ambience are muted and sound effects turned up so the splash stands out. Restored when the channel ends.

**Cursor Ring**: A dusty purple ring with a soft silver glow that follows your mouse cursor, visible on light and dark backgrounds alike.

**Movable Windows**: The standard Blizzard windows (character, spellbook, talents, quest log, friends, guild, trainer, merchant, mail, bank, professions, and any other window Blizzard registers as a panel) and every bag can be dragged anywhere, overlap each other, and come back where you left them the next time they open. Click a window to bring it in front. The world map is included. The spellbook and talent window (one window on this client) is the exception: it stays under Blizzard's control, because detaching it breaks its cooldown display, but it can still be dragged and comes back where you left it, and windows it closes on opening are reopened. Escape still closes them. Window positions are shared across your characters; bag positions are kept per character, since the bags differ in size from one character to the next. `/ur winreset` forgets all saved positions; turning the feature off takes full effect after `/reload`. If your action bars ever vanish in combat, turn it off with `/ur windows` and `/reload`, and please report it.

**Bag Sort Button**: Blizzard's bag sort button is back on the combined bag. The Forever client draws its slot counter over the button in that corner, so it is there but cannot be seen or clicked; the addon moves it to the right end of the search box and shortens the search box to make room. Clicking it is Blizzard's own sort, nothing else. Separate bags are not touched, their backpack shows the button already.

**Minimap Button**: One button on the minimap for the whole Ul family. Left-click opens a menu with rows for the inventory browser and the playtime window, the two Sources windows while Sources is on, and one per installed sibling addon, right-click opens this addon's options, and hovering lists them. The options window is not in the menu, the right click is its row. Drag it around the minimap's edge; the spot is remembered. This addon owns the button and the menu; the others register themselves at login and have no button of their own. `/ur minimap` hides it, `/ur hub` prints what is registered.

**Auto Macro**: Seven account macros that always use the best of what you carry. **UR Heal** is one key for a bad moment: pressed again and again it goes through your class's own self-heals, then a Healthstone, then your best healing potion, and starts over when combat ends. **UR Mana**, **UR Food**, **UR Drink** and **UR Bandage** use the best mana potion, food, drink and bandage in your bags. Best means the highest item level you are allowed to use; buff food (Well Fed) is never used, so it stays in your bags for when you want the buff. Conjured food comes before plain food, and conjured water before bought drinks. **UR Dynamite** and **UR Bomb** throw the best dynamite and the best bomb or grenade you carry and are able to use: one that needs an Engineering skill you do not have is skipped for a SAF-T or EZ-Thro one. The game asks where to throw, as when you click the item. The macros are created once in the General tab and rewritten in place out of combat when your bags, spells or level change, so they stay on your bars. `/ur macrolist` shows what each one uses and why. English client only for the tooltip part.

**Wide Bank**: Forever's bank is one grid of 8 x 11 slots, and when bank bags push the total past 88 the rest lands on extra pages with a tab each on the right edge. With Wide Bank the bank shows every slot at once: the slots of the other pages sit in extra columns to the right, the window grows sideways to fit and the page tabs are gone. The first 88 slots stay where they were, so buying a bank bag adds columns and moves nothing. Blizzard's own buttons are used, so search and sort work as before. A bank that fits on one page is left alone. `/ur bank` prints diagnostics; `/ur bankwide` turns it off and gives the pages back.

**Inventory Tracker**: Remembers gold, bag contents and bank contents for every character you log in with. Hovering an item shows which of your characters have it and whether it sits in their bags or bank, with a total across characters. `/ur inv` opens a window where you can browse each character's items, search by name, and see gold per character and in total. The All characters view shows each item once, with the counts added up and every holder named; hover the row for the breakdown. Bags and gold update live; the bank is read each time you open it, so a character's bank snapshot is from their last bank visit. Characters you no longer play can be removed with the **Forget character** button.

**Playtime**: Remembers `/played` for every character you log in with and shows it in a window of its own: one bar per character in class color, longest first, the time at the end of each bar, and the total across all of them at the top. Hover a row for the time at the current level, the character's share and when it was last seen. The bar of the character you are on keeps growing while the window is open. The addon asks the client once a few seconds after login and keeps the chat quiet from login until that answer has come, so the `/played` lines other addons request at login (MyCharForever and RXPGuides do) stay out of chat too; a `/played` you type yourself later prints as usual and updates the record. The record is brought up to date at logout and reload. Right-click a row to forget that character (characters from the beta, or ones you no longer play); the character you are on cannot be forgotten. `/ur played` or the Playtime row in the minimap button's menu opens the window, `/ur pt` prints diagnostics.

**Chat Copy**: A small Copy button at the chat frame's top-right corner opens the chat log in a window where the text can be selected and copied: everything is selected on open, so Ctrl+C copies the lot, and a drag selects part of it. Colour codes and link wrappers are stripped. The lines come from the selected chat tab, as many as the chat itself still keeps. `/ur chat` opens the window too.

**Dark Mode**: Turns Blizzard's frame borders dark grey: the bronze edges and corners around windows, bars, bags, unit frames, tooltips and the minimap. Backgrounds, pages, icons, portraits, bar fills and text are left alone, so content stays as it was inside darker frames. Off by default; the Dark Mode row under Interface turns it on, `/ur shade` sets how dark (0.35 by default, lower is darker). `/ur darkprobe` lists which frames were found and what was shaded in each, `/ur darkprobe mouse` names the frame under the mouse.

**Reagent Tooltip**: Items that are used as a reagent in a profession recipe get a "Used by: Alchemy, Engineering" line in their tooltip. Professions this character knows are green, the rest grey. Smelting counts as Mining, so ore shows Mining next to the professions that use the bars, and rogue poison materials show Poisons. Cooking reagents also say which stat the food buffs, as in "Cooking (Agi)" or "Cooking (Sta, Spi)"; reagents that go into food with more than three different buffs (spices, water) and food without a stat buff show plain "Cooking". Two sources feed it. A shipped table generated by `tools/build_reagents.py` from the Forever client's own recipe data (wago.tools DB2 exports, build 1.60.1.71037, so Forever's new recipes such as First Aid Kit and Root Tea are known), and what the addon learns in play: every time a profession window has its recipe list up, every recipe's reagents are read and remembered account-wide. Open each of your professions once and the line is right for Forever for those professions, on all your characters. Recipes the window does not list (unlearned drop recipes) are not seen, so learning only ever adds professions to an item, never removes one. `/ur rs` shows what has been learned, `/ur rsreset` forgets it.

**Auction Prices**: Items get an "Auction:" line in their tooltip with the lowest buyout per unit the auction house showed last time, and how long ago that was, right under the vendor sell price and in the same coin format. For a stack, a second line gives the price of the whole stack ("Auction x20:"). The game has no price database to ask, so the addon remembers what the auction house shows while you are there: everything you browse or search for is remembered on its own, and the whole list is read quietly each time you open the auction house when the last full scan is more than 15 minutes old (as often as the client allows). The quiet scan is read slowly, a few hundred auctions per frame, so it is not felt; the **Scan prices** button in the auction house window does the same at once. Prices are kept per realm and faction, account-wide. No average and no history, just the last thing the auction house showed. `/ur ah` prints what is known and which auction house data the client delivers, `/ur ahreset` forgets the prices for this realm and faction.

**Price Sharing**: Swaps auction prices with other UlRemedyForever users on your realm over a hidden chat channel, so one person's auction house visit fills everyone's tooltips. Shared prices are tagged "shared" in the tooltip and never override a price you saw yourself in the last ten minutes. See *Price sharing: what leaves your machine* at the top for exactly what is sent. `/ur ahshare` prints diagnostics.

**Farm** (off by default): A small bar with what your farming is worth: value per hour, total value and the session's time. It counts the coin and the items that really landed in your bags, read from the game's own "You receive loot" and "You loot" lines, so a full bag, an item left on the corpse and what a groupmate won are not counted, and your share of group coin and the rolls you won are. Quest rewards, vendor purchases and crafted items are left out. An item is worth its auction price less the 5% cut when Auction Prices has seen one in the last week and it beats the vendor price, and its vendor price otherwise. The clock starts at your first loot, stops while the game flags you AFK and takes back the idle minutes before that, and for the first ten minutes the rate divides by ten minutes so one early drop does not look like a fortune. A session survives `/reload` and a login within ten minutes; after a longer break a new one starts, and the finished one is kept (the newest thirty per character). Kills, gathers and XP are counted beside it: a kill is a mob that died to you or your group out in the world (inside instances, a corpse you looted), a gather is one herb or ore node, one fishing catch or one skinned corpse, and XP is everything the XP bar gained while the clock ran. A kill or a gather starts the clock too. Hover the bar for the split into coin, auction value and vendor value, with kills, gathers and XP per hour and the time to the next level; drag it to move it, The numbers on the bar are for the zone you are standing in, since what you want to know while farming is what this place is worth; the whole session is in the tooltip. **II** pauses, Shift-click **N** starts a new session. Clicking the bar opens the session window with four tabs. **Zones** has one row per zone with the time spent there, its value and its value per hour; a session is not cut at zone borders, the zone is a division inside it, and coming back to a zone carries on where it left off. An instance is a zone of its own and each stay in it is a run, so a dungeon also shows its runs and the value per run (walking back in as a ghost continues the run). Click a zone to see only its sources, and **All sessions** adds up every kept session. **Sources** has one row per mob, node and chest with what it gave, its value per kill and per hour; every loot line is booked on the loot window it came from, a roll you won on the corpse that showed the item, and what has no window on Group or Other. In a group the kills are the group's and the loot is yours, so value per kill reads low there. **Log** lists the session's receipts, newest first. **History** lists the finished sessions: click one to see its sources, Shift-right-click deletes it. A finished session shows its total at the prices of the moment it ended, while its rows are priced now. Hovering a mob out in the world adds what it has given you in the current session to its tooltip: kills, value per kill and its three most valuable drops. Inside instances the game hides which mob it is, so the tooltip is left alone there. **Farm** in the minimap menu hides and shows the bar; counting goes on while it is hidden. `/ur farminfo` prints diagnostics.

**Sources** (off by default): Remembers where your loot came from and tells you later. Every loot window is written down with its source (the mob, the herb or ore node, the chest, the fishing pool), the zone and the spot, and the item's tooltip then shows its top sources with a real drop rate ("5 of 12 Razorfen Quilguards"), the zone and when it was last seen. Only sources whose name has been seen are shown; nodes and chests get the name the game gives them when you open them. A corpse opened a second time for what was left behind is counted once. Herbs, ore, chests and fishing pools you looted get a small icon on the zone map, for the professions the character has. `/us` opens a browser over everything recorded, `/us trainer` and `/us reagents` point to the nearest class trainer and the nearest vendor with your class reagents or ammo that one of your characters has visited. Everything comes from your own looting: nothing is shipped, nothing is shared, and vanilla data is never used. This was the separate addon UlSource until 1.34.0, see [Sources](#sources-what-is-remembered-and-moving-from-ulsource).

**Auto Pet**: Summons one of your favorite companion pets when none is out. Favorites are the pets you star in the Pet Journal (Shift+P); the addon picks one at random each time. It acts only when the game itself has taken the pet away: after login or reload, when you come back to life, when you land from a flight and when you arrive in a new zone, or once combat ends if one of those happened mid-fight. Dismissing the pet yourself is respected until the next such moment. Nothing happens while dead, in combat, on a taxi, stealthed or in a vehicle, and nothing at all if you have no favorites (the addon says so once). `/ur pet` prints diagnostics.

**Player Notes**: Right-click a player (target, focus, party or raid member, a name in chat, a friend or guild member in those lists) and the menu has **Add note**; with a note on them, **Edit note** and **Remove note**. The note shows as a light blue line in the player's tooltip. Notes are kept per account, keyed by name and realm, so a note made on one character shows on all of them. Players only, NPCs share names. `/ur note <name> <text>` sets a note from the keyboard, `/ur note <name>` shows it, `/ur unnote <name>` removes it and `/ur notes` lists them all.

**Reminders**: A message to yourself at the top centre of the screen, one row per reminder with a checkbox in front, there until you tick it off: no timeout, nothing hides it. **Reminders** in the minimap menu (or the **+** on the panel, or `/ur remind`) opens a window: type the reminder, Enter adds it; tick **Every character sees it** first for one that every character gets until it is ticked off on any of them, otherwise it belongs to the character it was made on. The window lists what is waiting with the same checkboxes and has a button that puts the panel back at the top centre after you have dragged it elsewhere.

**Poison Reminder**: For rogues. An icon appears halfway between the middle and the top of the screen when a weapon has no poison on it (it pulses, and says which hand), or when the poison is about to run out (a steady, dimmer icon that names the hand with the time or charges left, in the last minute or under 5 charges). The off hand counts only when you hold a weapon there, and a fishing pole is left alone. Hidden while dead, on a flight and in rested areas, and before the character knows Poisons. It reminds and does nothing else: it cannot be clicked and applies nothing. `/ur poison` prints what it sees.

**Poison Bar**: For rogues. A small strip under the weapon slots in the character window with one icon per poison in your bags and how many you have. Left-click puts it on the main hand, right-click on the off hand, the same as using the poison and then clicking the weapon. Nothing is applied for you. Which items are poisons comes from the Forever client's own data, so it does not depend on the client language. The strip is hidden in combat: the client does not let an addon show or change such buttons there.

**Flight Paths**: Shows every flight master for your faction on the world map, including the ones you have not discovered yet. Undiscovered ones are tinted red, drawn slightly larger and have a pulsing red ring behind them; the ones you know are drawn as the normal faction icon. On a continent map (all of Eastern Kingdoms or Kalimdor) every icon is drawn a quarter smaller so they do not crowd each other; zone maps keep the full size. The locations come from the Forever client's own flight path table (so new Forever zones such as Riverglades and Mount Hyjal are included) and are projected onto whichever map you have open. Flight points the game already draws itself are left alone. Clicking a pin sets a map waypoint where the client supports it. The Forever client currently reports every flight path as known, so the addon keeps its own list instead: each time you open a flight master, every path you can fly to from there is saved for that character (paths the flight master lists as unreachable are ignored, since on Forever that includes undiscovered ones). Until you have done that once, all paths show as undiscovered. `/ur fp` prints diagnostics for the open map.

**Transports**: Shows boats, zeppelins, the Deeprun Tram and the Darnassus portals on the world map, each with a tooltip naming where it goes. Dock and tower positions come from the Forever client's transport route table, and the tram and portal positions from its area trigger table, so the Forever-only routes (Stormwind Harbor, Southshore, Powderfuse Port, Zephras Isle) are included. Clicking a pin sets a map waypoint where the client supports it.

**Dungeon Entrances**: Every dungeon and raid entrance on the world map, with Forever's level range in the tooltip colored for your level: yellow fits, green is easy, orange is soon, red is too high, grey is outgrown. Instances with several wings (Scarlet Monastery, Blackrock Spire, Dire Maul) list each wing with its own range, and outgrown entrances are drawn dimmed. Entrances the map already draws itself keep the game's pin and get the level line added to its tooltip instead. On continent maps the pins are drawn a quarter smaller. Clicking a pin sets a map waypoint where the client supports it. Level ranges are Forever's own, from [ForeverChanges](https://foreverchanges.pro). Positions are the Forever client's entrance points as [ForeverDB](https://foreverdb.net) reads them, except where the author has stood at the entrance in game (The Deadmines, The Hall of Thanes, Excavation Site: Wetlands), which wins. Instances no Forever source places yet (Shadowfang Keep, The Stockade, Stratholme, Zul'Gurub, Naxxramas and the five dungeons announced for later) get no pin until a source has them. `/ur dungeons` prints the whole list sorted by level, `/ur dpins` prints diagnostics for the open map. Moved here from UlDungeonCompanion when that addon was retired in November 2026.

**Wishlist** (off by default, needs Inventory Tracker): A hand-made list per character of the materials that character uses, for a profession or for its class. Nothing is guessed and there are no amounts: an item is on a list because you put it there, and the list says where the item belongs. Alt-click an item anywhere (bags, bank, a chat link) for a chooser with your characters on this realm, and click a name to put the item on, or take it off, that character's list; it works from any character. In the profession window, the Wishlist button on a recipe puts all of that recipe's required materials on a character's list in one click. `/ur wish` opens the window, where you can also drop an item on a character's list, remove one with a right-click, and see how much the character has and how much lies with the others. An item's tooltip says who uses it. At the bank, a slot holding something another character uses gets a frame in that character's class color, and a panel beside the bank lists what to take out, character by character. A click on a character's name in the panel takes its items out of the bank into your bags, and All takes out everything listed; it stops when the bags are full. At the mailbox, a panel beside the mail window has one row per character with something of theirs in your bags; a click opens the Send Mail tab, writes the recipient and attaches the stacks, up to the twelve one mail holds, and you press Send yourself. With more than that, send and click the row again. An item several of your other characters use is shared out between them in whole stacks: each stack goes to the one who has been mailed least of it so far, so over time they end up level, and each row shows only that character's share. An item the character you are playing uses itself stays where it is, at the bank and at the mailbox. Soulbound items are left out. The mail is addressed with the character's full name, which is read when that character logs in, so each one must have been logged in once. What another character has is as of its last login, and its bank as of its last bank visit.

**Dungeon Quests** (off by default): A marker on the zone map where a quest for a dungeon can be picked up, so you do not run past it. It only points: no plan, no order, no advice. Three kinds, told apart on the map: a pink marker with a small dungeon badge is a quest done in the dungeon, a pink marker without the badge is a quest that leads to one, and a smaller light blue marker is a breadcrumb, an optional "speak with X" that only sends you to another quest's giver. The tooltip names the giver, the quests, their level and the dungeon they are for. A marker is there only when the game itself says the quest can be taken now: not done, not in your log, your side and class, your level at least its minimum, not grey for your level, and the quest before it done. Givers, positions and chains are from [ForeverChanges](https://foreverchanges.pro) (`tools/build_dungeon_quests.py` regenerates the table; the date it was read is in every tooltip). Quests started by an item, quests picked up inside the instance and quests the site has no position for are left out rather than guessed at, and so are raid and elite-only quests. If the site has a chain wrong, a marker can show too early or too late; `/ur dquests` prints the markers on the open map and what was hidden there, and why.

**Zone Levels**: The level range a zone is meant for and whose territory it is (Alliance, Horde, Contested), under the zone's name when the mouse rests on it on a continent map, colored for your level: yellow fits, green is easy, orange is soon, red is too high, grey is outgrown. The retail map has this line built in, but the Forever client has no level data for its zones, so the line stays empty; the addon fills it, and steps aside for any zone the client does give a range. The ranges are Forever's own, read from the beta client by ForeverChanges (`tools/fetch_zones.py` regenerates the table), and they differ from the classic ones in most zones. Zones the client has no range for yet (Mount Hyjal, Shen'dralas) show nothing. `/ur zones` prints every zone with its range and the zone maps the data does not know.

**Loot Roll Anchor**: Blizzard's Need and Greed frames can be moved. Open Edit Mode and a box labeled **Loot Rolls** shows where they appear; drag it and the roll frames come up there from then on, stacking upward from the box. The position is kept across your characters. It is the addon's own box, not a real Edit Mode system, so the position is not part of your Edit Mode layouts. Never moved means never touched: until you drag the box the frames stay where Blizzard puts them. `/ur rollanchor move` shows the box outside Edit Mode, `/ur rollanchor reset` hands the frames back to Blizzard, `/ur rollanchor info` prints diagnostics and `/ur rollanchor` turns the feature off.

**Loot Rolls**: While a group loot roll is running, a small window lists every group member with what they chose (Need, Greed, Pass, Disenchant) and what they rolled, under the item's icon and name, so several rolls at once stay apart. The winner is shown for a few seconds after the roll ends. It sits to the right of the party frames by default; `/ur rollside` (or the button in `/ur`) cycles between right of the party frames, left of them, above the chat, and free, and dragging the window anywhere makes it free. `/ur rolltest` shows a fake roll with your current group so you can place it. The choices come from the game's loot history (the same data as Blizzard's loot history window), with the loot messages in chat as a fallback on clients that still print them.

## Options and commands

Type `/ur` to open the options window: one checkbox per feature, grouped under Vendor, Group, Quests, Interface, Items and Map, in the game's own style, in two columns, plus buttons for the inventory browser and the reset actions. Escape closes it. Every feature can also be toggled from chat with `/ur <feature>`, and `/ur help` prints the full command list.

| Command | Description |
|---------|-------------|
| `/ur repair` | Toggle auto repair |
| `/ur junk` | Toggle junk seller |
| `/ur junkdelete` | Toggle the junk deleter (deletes the cheapest grey item when bags are full; off by default) |
| `/ur vendor` | Toggle the vendor window (scrollable grid, search, filters, sorting, resizable) |
| `/ur vendorbags` | Toggle the bag panel docked to the vendor window |
| `/ur vendorreset` | Reset the vendor window to its default size |
| `/ur groupinvite` | Toggle group invite auto-accept |
| `/ur autoquest` | Toggle Auto Quest (hold Shift at an NPC to accept, hand in and pick a lone gossip line) |
| `/ur autogossip` | Toggle Auto Gossip (a flight master or banker with one gossip line gets it picked) |
| `/ur gossip` | Print the gossip lines of the NPC you are talking to and what Auto Gossip makes of them |
| `/ur bankwide` | Toggle Wide Bank (every bank slot in one window that grows sideways, no page tabs) |
| `/ur bank` | Print what Wide Bank saw and did the last time it laid out the bank |
| `/ur trainer` | Toggle the trainer Train All button |
| `/ur trainerpreview` | Toggle the Trainer tab in the spellbook and the level-up note |
| `/ur shade <0.2-1>` | How dark Dark Mode shades the frame art (lower is darker) |
| `/ur darkprobe [frame\|mouse]` | What Dark Mode found, every texture in one frame and whether it was shaded, or the name of the frame under the mouse |
| `/ur chat` | Open the chat log in a window the text can be copied from |
| `/ur tp` | Print trainer preview diagnostics (what is remembered, what is available now) |
| `/ur tpreset` | Forget the remembered trainer list for the current class |
| `/ur tplevel [n]` | What the level-up line would say at level n (current level when left out), and why |
| `/ur note <name> [text]` | Set a note on a player, or show it when no text is given |
| `/ur unnote <name>` | Remove the note on a player |
| `/ur notes` | List every player note, and whether the right-click menu hook was found |
| `/ur remind` | Open the reminders window (also Reminders in the minimap menu) |
| `/ur cursor` | Toggle the cursor ring |
| `/ur windows` | Toggle movable windows (drag Blizzard windows and bags; positions are remembered) |
| `/ur winreset` | Forget all saved window positions |
| `/ur win` | Print movable windows diagnostics, including the name of the window under the mouse |
| `/ur bagsort` | Toggle the sort button on the combined bag |
| `/ur minimap` | Toggle the minimap button |
| `/ur hub` | Print minimap button diagnostics and the Ul addons registered in its menu |
| `/ur errors` | Save this session's Lua errors and warnings, and the blocked actions behind the alert icon in the AddOns list (which function, how often, where from), to the saved variables and print a summary. Also done automatically on reload and logout. |
| `/ur inventory` | Toggle the inventory tracker (tooltip lines and scanning) |
| `/ur inv` | Open or close the inventory browser window |
| `/ur playtime` | Toggle playtime tracking |
| `/ur played` | Open or close the playtime window (a bar per character, total across them) |
| `/ur pt` | Print playtime diagnostics |
| `/ur reagents` | Toggle the reagent tooltip line |
| `/ur rs` | Print what the reagent tooltip has learned from profession windows |
| `/ur rsreset` | Forget what the reagent tooltip learned in play |
| `/ur auction` | Toggle the auction price tooltip lines and the Scan prices button |
| `/ur ah` | Print auction price diagnostics (items known, last scan, what the client offers) |
| `/ur ahreset` | Forget every auction price for this realm and faction |
| `/ur auctionshare` | Toggle price sharing with other users over the hidden chat channel |
| `/ur ahshare` | Print price sharing diagnostics (channel, sent, received, peers) |
| `/ur flightpaths` | Toggle flight path pins on the world map |
| `/ur transports` | Toggle boat, zeppelin, tram and portal pins on the world map |
| `/ur zonelevels` | Toggle zone level ranges under the zone name on continent maps |
| `/ur zones` | Print the zone level ranges and the zone maps the data does not know |
| `/ur rolls` | Toggle the loot roll window |
| `/ur rollanchor` | Toggle Loot Roll Anchor (a Loot Rolls box in Edit Mode moves the Need and Greed frames) |
| `/ur rollanchor move` | Show or hide the Loot Rolls box outside Edit Mode |
| `/ur rollanchor reset` | Give the roll frames back to Blizzard's own place |
| `/ur rollanchor info` | Print Loot Roll Anchor diagnostics |
| `/ur rollside` | Cycle where the loot roll window sits (party frames, chat, free) |
| `/ur rolltest` | Show a test loot roll with your current group |
| `/ur fp` | Print flight path diagnostics for the open map |
| `/ur fpreset` | Forget this character's known flight paths and sync again at a flight master |
| `/ur macros` | Toggle Auto Macro (UR Heal, Mana, Food, Drink, Bandage, Dynamite and Bomb) |
| `/ur macrolist` | Print what each auto macro uses and why |
| `/ur jd` | Print junk deleter diagnostics (free slots, cheapest junk, last trigger) |
| `/ur fishing` | Toggle the fishing key (equip the pole, cast, then hook via soft target) |
| `/ur fishsound` | Toggle muting music and ambience while the line is out |
| `/ur fish` | Print fishing diagnostics (key, soft target, settings to restore) |
| `/ur wishlist` | Toggle Wishlist (the materials each character uses; off by default) |
| `/ur wish` | Open the wishlist window |
| `/ur dungeonquests` | Toggle Dungeon Quests (quest givers for dungeons on the zone map; off by default) |
| `/ur dqlist` | List every dungeon quest that has a marker for this character now, zone by zone |
| `/ur dquests` | Print dungeon quest diagnostics (markers on the open map, what was hidden and why) |
| `/ur poisonreminder` | Toggle the poison reminder for rogues |
| `/ur poisonbar` | Toggle the poison bar in the character window for rogues |
| `/ur poisoninfo` | Print why the poison bar is or is not shown |
| `/ur poison` | Print poison reminder diagnostics (what each hand holds, what the client said, why the icon is or is not shown) |
| `/ur farm` | Toggle Farm (the bar with value per hour; off by default) |
| `/ur farmwin` | Open the farm session window (sources, log, history) |
| `/ur farminfo` | Print farm diagnostics (session, values, which chat lines were understood) |
| `/ur source` | Toggle Sources (record loot, tooltip lines, map pins; off by default) |
| `/us` | Open the Sources browser; `/us <item link or ID>` prints what is known about an item |
| `/us help` | List the Sources commands: `stats`, `trainer`, `reagents`, `nearby`, `nearbypins`, `pins`, `pinsall`, `lines <1-10>`, `ids`, `clear <item>`, `clearall yes` |

## Sources: what is remembered, and moving from UlSource

Sources keeps one account-wide table, `UlSourceDB`, in this addon's saved variables file: per source the number of loot windows opened, the zones and a few recent points; per item the sources it came from and how often; the names seen; and the class trainers and reagent vendors visited. Nothing is stored per loot, nothing leaves your machine, and with Sources off nothing is recorded. `/us clearall yes` forgets all of it.

**If you used UlSource:** the data moves by itself. Update UlRemedyForever, keep UlSource installed and log in once. While UlSource is enabled, the built-in Sources stands down and UlSource runs as before; both addons declare `UlSourceDB`, so the client writes the same table into both saved variables files when you log out. Then remove UlSource: Sources takes over with everything you had, and is switched on for you. `/ur hub` says which of the two is in charge.

If you removed UlSource first, Sources starts empty. Your data is still in `WTF/Account/<account>/SavedVariables/UlSource.lua`: install UlSource again for one login, then remove it. Do this early, because the UlSource file replaces whatever Sources has recorded in the meantime.

What did not come along: the raw loot probe (`/us probe`) and UlSource's own error log (`/us errors` is `/ur errors` now).

## For other Ul addons: joining the minimap menu

An addon gets a row in the minimap button's menu by registering once at `PLAYER_LOGIN`. The guard makes it a no-op when UlRemedyForever is not installed, so the addon keeps working on its own.

```lua
if UlRemedy and UlRemedy.Register then
    UlRemedy.Register({
        id = "UlExample",                                   -- unique, registering again replaces the row
        title = "UlExample",                                -- shown in the menu and the tooltip
        icon = "Interface\\AddOns\\UlExample\\media\\icon",  -- optional
        open = UlExample.ToggleWindow,                      -- called on click
        hidden = function() return false end,               -- optional: while it returns true the row is left out
    })
end
```

Add `## OptionalDeps: UlRemedyForever` to the addon's TOC so the client loads UlRemedyForever first. Nothing else is shared: no code, no saved variables.

## Licence

GPL-3.0, see `LICENSE.txt`, with the full text in `COPYING.txt` and the origin of every part in `NOTICE.txt`.

## Installation

Copy the `UlRemedyForever` folder into the `Interface/AddOns/` folder of your World of Warcraft: Forever installation.
