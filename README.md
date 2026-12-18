# UlRemedyForever

A collection of small quality-of-life features for **World of Warcraft: Forever**, in one addon. It takes care of chores (repairing, selling junk, training), remembers things the game forgets (what your other characters carry, what things sell for, where your loot came from), and adds what the Forever map and interface are missing (flight masters, boats, dungeon entrances, zone levels).

Every feature is its own switch. Type `/ur` to open the options window and tick off what you want; nothing depends on anything else unless it says so. Most features are on from the start. A few that change more than the rest are off until you turn them on, and are marked *(off by default)* below.

Built for and tested on the Forever client. Data that the addon ships with (levels, positions, recipes) comes from Forever itself, never from classic or vanilla databases, so where Forever differs from the old game, the addon follows Forever.

## At the vendor

**Auto Repair** repairs your gear when you open a vendor. Guild funds are used when they cover the cost, your own gold otherwise.

**Junk Seller** sells every grey item when you open a vendor.

**Junk Deleter** *(off by default)* frees a bag slot when your bags are full by deleting the grey item that is worth the least, so you can keep looting. It only ever touches grey items and tells you in chat what it removed. When the game requires a click to delete, a small popup asks first.

**Vendor Window** makes the merchant window bigger: everything the vendor sells in one scrollable grid, with search, a quality filter, a usable-only checkbox and sorting. Drag the corner to resize it. Buying works as always.

**Vendor Bags** docks a panel with everything in your bags next to the vendor. One click sells an item. Green and better items ask first, and quest items are never sold.

## Bags, bank and your other characters

**Inventory Tracker** remembers gold, bags and bank for every character you log in with. An item's tooltip tells you which of your characters have it and where. `/ur inv` opens a browser where you can look through each character, search by name, and see your gold in total. Characters in another ruleset (Normal, PvP, RP, PvP RP) cannot send you anything, so they are shown in grey under a heading of their own and left out of the totals.

**Wishlist** *(off by default)* is for moving materials to the character that uses them. You make a list per character by hand: Alt-click an item and pick a character, or press the Wishlist button on a recipe in the profession window to add everything that recipe needs. From then on:

- an item's tooltip says who uses it,
- at the bank, those items are framed in the character's class color, and a panel takes them out with one click,
- at the mailbox, a panel addresses a mail to the right character and attaches what you carry for them. You press Send.

When several characters use the same item, the stacks are shared out between them so they end up even over time. Characters in another ruleset are not offered, since mail cannot reach them. Needs Inventory Tracker.

**Wide Bank** shows every bank slot at once instead of spreading them over pages. The window grows sideways when you buy bank bags.

**Bag Sort Button** brings back Blizzard's sort button on the combined bag, where the Forever client hides it behind the slot counter.

**Reagent Tooltip** adds a line such as "Used by: Alchemy, Engineering" to items that are materials for a profession, with the professions your character knows in green. Cooking materials also say which stat the food gives.

**Gold History** remembers how much gold each character has, day by day, and draws it as a graph: one character, or all characters in your ruleset added up. Pick the last 48 hours (hour by hour), 7 days, 30 days or everything, and hold the pointer over the line for the amount at that point. Under the graph it says what the session you are playing has brought in, and that does not reset at midnight. The graph starts the day you switch it on. `/ur gold` opens it.

**Playtime** remembers `/played` for all your characters and shows it as one bar per character, with the total at the top. `/ur played` opens it.

## Gold and loot

**Auction Prices** shows the lowest price an item is listed for at the auction house, right in its tooltip, with how old that price is. The addon remembers what the auction house shows while you are there; there is no outside price database. Two things come with it:

- **A vendor warning.** When you put something up for sale at a price that, after the auction house's 5% cut, pays no more than a vendor would, a small box under the Post button says so. It never stops you from posting.
- **The goblin auction house is kept apart.** It has its own auctions and takes a bigger cut. Prices read there are stored separately and never show up in your tooltips or sums, which are all about your own faction's auction house. The vendor warning counts with the goblin cut while you stand there.
- **Sold or expired.** The addon reads the auction house's letters when you open your mailbox and keeps count of how many of each item you sold and how many came back unsold. The tooltip then says, for example, "Sold 260 of 300 posted (87%)".

**Price Sharing** swaps those prices, and the sold and expired counts, with other UlRemedyForever users on your realm, so one person's visit to the auction house fills in everyone's tooltips. This is on by default and sends data to other players. The section *What Price Sharing sends* further down says exactly what.

**Craft Profit** puts a number on each recipe in the profession window: what crafting it earns or loses. It takes the auction price of what the recipe makes, less the auction house's 5% cut, and subtracts the materials. Materials are priced at the auction house, except what vendors sell (thread, vials, flux), which costs what the vendor charges. Green is profit, red is loss, and a grey "?" means a price is missing. Hover a recipe to see each material, where its price is from, and how old the oldest auction price is. The number is built on the lowest price last seen, so one odd auction can move it. Needs Auction Prices.

**Farm** *(off by default)* is a small bar that tells you what your farming is worth per hour. It counts the coin and items that actually landed in your bags and prices them at auction or vendor value. The bar shows the zone you are standing in; a click opens a window with the session split by zone and by mob, a log of what you got, and your earlier sessions. Dungeons count as zones of their own, with value per run. Kills, gathers and experience per hour are counted too.

**Sources** *(off by default)* remembers where your loot came from. After a while an item's tooltip tells you which mobs, nodes or chests gave it to you and how often ("5 of 12 Razorfen Quilguards"), and herbs, ore and chests you have found are marked on the zone map. `/us` opens a browser over everything recorded. It all comes from your own looting.

## Quests, travel and the map

**Auto Quest** does the clicking when you hold Shift while talking to an NPC: quests are accepted and finished ones handed in. Without Shift nothing happens, and a choice between rewards is always left to you.

**Auto Gossip** skips the one-line conversation at flight masters and bankers, so the flight map or the bank opens straight away. Hold Ctrl to see the conversation instead.

**Flight Paths** puts every flight master for your faction on the world map, with the ones you have not discovered yet in red.

**Flight Timer** shows a bar while you fly, with how long is left and a mark for every flight master you pass on the way. Those marks are where Request Stop sets you down, and when you press it the bar shows where you will land. The addon measures the time on your own flights: the first flights are estimated from the length of the route, and a route you have flown before shows the time it really took. Drag the bar to move it, or type `/ur ft show` to place it without flying.

**Transports** shows boats, zeppelins, the Deeprun Tram and portals on the world map, each saying where it goes. Forever's new routes are included.

**Dungeon Entrances** marks every dungeon and raid entrance on the world map, with Forever's level range colored for your level.

**Dungeon Quests** *(off by default)* marks where a quest for a dungeon can be picked up right now, so you do not run past it. Quests done inside the dungeon, quests that lead to one and optional "go speak with" quests each have their own marker. Quests you have done, cannot take yet or have outgrown are hidden.

**Zone Levels** shows a zone's level range and whose territory it is when you hover it on a continent map. The Forever client leaves that line empty.

## Your class

**Enhanced Trainer** adds a Train All button to trainers.

**Trainer Preview** adds a Trainer tab to the spellbook that shows what your class trainer has for you now and what is coming at later levels. What you have already learned is read from your spellbook, so the list is right without a trainer visit; prices show once you have visited a trainer. When you level up, a chat line tells you what just became available.

**Auto Macro** creates seven macros that always use the best thing you carry: **UR Heal** (your own self-heals, then a Healthstone, then your best healing potion), **UR Mana**, **UR Food**, **UR Drink**, **UR Bandage**, **UR Dynamite** and **UR Bomb**. They update themselves as your bags and level change, so they can stay on your bars. Buff food is never eaten by the macro.

**Poison Reminder** shows rogues an icon when a weapon has no poison on it, or when the poison is about to run out.

**Weapon Buffs** puts a small strip under the weapon slots in the character window with what you carry that coats a weapon: poisons, sharpening stones, weightstones, oils, the warlock's Firestones and Spellstones, and the mage's Scrolls of Imbue. Left-click applies one to the main hand, right-click to the off hand. You only see what your class can use. Hidden in combat.

**Auto Pet** brings out one of your favorite companion pets when the game has put it away: after login, death, flights and zone changes.

**Mana Regen** runs a spark across your mana bar, on the player frame and on the personal resource display under your character, after you spend mana on a spell. Spending mana holds back the mana your Spirit gives you for 5 seconds; when the spark reaches the end of the bar, that regeneration is back in full. Spend mana again and it starts over.

## In a group

**Group Invite** accepts group invites from friends and guildmates automatically. Strangers are left for you to answer.

**Loot Rolls** shows who chose Need, Greed or Pass on each roll, and what they rolled, in a small window by the party frames.

**Loot Roll Anchor** lets you move Blizzard's Need and Greed frames: open Edit Mode and drag the box labeled Loot Rolls.

**Player Notes** lets you right-click a player and add a note. It shows in their tooltip from then on, on all your characters.

## Fishing

**Fishing Key** is one key for the whole catch: it equips your best fishing pole, casts, and takes the catch when you press it at the splash. Set the key under Keybindings > AddOns > UlRemedyForever.

**Fishing Sound** *(off by default)* mutes music and ambience while the line is out, so the splash stands out.

## Interface

**Movable Windows** lets you drag Blizzard's windows and bags anywhere. They remember where you left them.

**Minimap Button** gives you one button for the addon: left-click for a menu with its windows, right-click for the options.

**Chat Copy** adds a Copy button to the chat frame that opens the chat log as text you can select and copy.

**Reminders** puts a note to yourself at the top of the screen that stays until you tick it off. A reminder can be for one character or for all of them.

**Cursor Ring** draws a ring around your mouse cursor so it is easier to find.

**Dark Mode** *(off by default)* turns the bronze borders of Blizzard's windows dark grey and leaves everything inside them alone.

## What Price Sharing sends

Price Sharing is the one feature that sends anything to other players, and it is on by default, so here is exactly what it does.

- **How:** addons cannot use the internet. The addon joins a hidden chat channel and exchanges addon messages there with other UlRemedyForever users. Nothing shows up in your chat.
- **What is sent:** item ID, lowest buyout price and how old that price is, for prices your character saw at the auction house in the last 24 hours. And, when the letters about your own auctions are read at the mailbox: item ID, how many sold and how many expired. Your character name goes with every message, as it does with everything sent through chat.
- **What is never sent:** your gold, what you sold for or to whom, what is in your bags or bank, anything about your other characters, and anything you received from others.
- **What you get:** prices from others appear in tooltips marked "shared", so you can tell them from the ones you saw yourself. Sold and expired counts from others are added to your own, and the tooltip says when shared counts are in the sum.
- **Turning it off:** untick Price Sharing in `/ur`, or type `/ur auctionshare`. The channel is left at once.

Everything else the addon remembers stays in its saved settings on your own machine.

## Commands

`/ur` opens the options window. `/ur help` lists every command. The ones you are most likely to use:

| Command | What it does |
|---------|--------------|
| `/ur` | Open the options window |
| `/ur <feature>` | Turn a feature on or off, for example `/ur junk` or `/ur farm` |
| `/ur inv` | Inventory browser for all your characters |
| `/ur wish` | Wishlist window |
| `/ur gold` | Gold window |
| `/ur played` | Playtime window |
| `/ur farmwin` | Farm session window |
| `/ur ft show` | Example flight bar, to drag it into place |
| `/us` | Sources browser |
| `/ur remind` | Reminders window |
| `/ur note <name> <text>` | Put a note on a player |
| `/ur dqlist` | List the dungeon quests you can pick up now |
| `/ur dungeons` | List every dungeon with its level range |
| `/ur macrolist` | Show what each auto macro uses |
| `/ur winreset` | Forget saved window positions |

## Good to know

- **Other characters' numbers are snapshots.** What a character carries is as of its last login, and its bank as of its last bank visit.
- **Log in once on each character.** Its full name and ruleset are read at login. Until then the wishlist will not fill in mail to it.
- **Some things have to be seen once.** Flight paths, trainer prices and auction prices fill in as you visit flight masters, trainers and the auction house.
- **Secure buttons rest in combat.** The game does not let addons change clickable action buttons during combat, so the Weapon Buffs strip hides and the auto macros update when the fight is over.
- **English client.** A few features read English item text and may be incomplete on other languages.
- **If something misbehaves,** turn that feature off in `/ur` and carry on. `/ur errors` saves what went wrong, which helps a great deal in a bug report.

## Coming from UlSource

Sources used to be a separate addon called UlSource. Your data moves by itself: update UlRemedyForever, keep UlSource installed, log in once, then remove UlSource.

## Installation

Install it with the CurseForge app, or copy the `UlRemedyForever` folder into `Interface/AddOns/` in your World of Warcraft: Forever installation.

## Feedback

Bugs and ideas are welcome at [github.com/Knitresletta/UlRemedyForever](https://github.com/Knitresletta/UlRemedyForever/issues).

## Licence

GPL-3.0.
