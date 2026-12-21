# Quest Mob Tracker

A WoW Forever addon that tracks the quest you're working on: which mobs (or world objects) are tied to it, kills, drops, XP, gold and time.

![Quest Mob Tracker](media/main.png)

## Install

Install it from [CurseForge](https://www.curseforge.com/wow/addons/quest-mob-tracker), or copy this folder to `World of Warcraft\_forever_\Interface\AddOns\QuestMobTracker\`.

Questie is optional. If installed, its database is used to list the mobs and objects for each quest, and to show where a quest is handed in. Auctionator is optional too, for item values in the tooltips. So is DungeonJournal: for a dungeon quest it names the dungeon (in the quest's bar tooltip and the window's footer), lists the bosses the quest's objective names as sources when Questie doesn't know its mobs (as for many of Forever's new dungeons), and Ctrl-clicking the quest's title in the window, or its part of the level bar, opens it in DungeonJournal. Turn "Use DungeonJournal" off in settings to leave it out.

## What it shows

- Kills, drops, XP, gold and time for the quest in focus, plus a per-source table.
- The quest's objectives, coloured from red to green as they near completion. Kill, item, object and reputation objectives are tracked.
- Quests with nothing to count, such as escort and "speak with" quests, show their objective text instead. Any completed quest also shows where to hand it in, when Questie has it. Click that box to put a pin on the world map there, with an arrow to it: TomTom's if it's installed, otherwise the game's own (it needs the game's in-game navigation on: `/console showInGameNavigation 1`).
- In a party, a thin row above the level bar with a segment per party member, filled in their class colour as far as they've got on the quest on show. Hover a segment for their name, their counts, and what they run. The game sends each party member's progress itself, the same counts the mob tooltips show, so they don't need any addon; Questie's shared progress fills in when the game's isn't there. A faint segment means they're on the quest but no progress has come through. Alt-click a member's segment to watch their progress in the window, in place of your objectives, updating as they go; Alt-click it again for yours. For a member who isn't on the quest on show, it watches the quest they're working on, even one you've finished or never had: the addon learns their quests from the tooltips of the mobs you target or mouse over, so target one of the mobs they're after first. An empty segment means they're not on the quest; if they're still on a quest that leads to it (with Questie), the tooltip says they're behind you. Party members who run Quest Mob Tracker also say whether they've turned the quest in before: their segment shows grey.
- The time left on timed quests, in amber and then red in the last five minutes. It stays up until the quest is handed in.
- Fishing quests, like Nat Pagle's: each catch counts at the fishing spot you're at, and the quest fish land on their own spot. The tile and table read "Catches" while you fish.
- Items that are made by using another item, like turning an Untested sample into an Acceptable one, are tied back to the mobs that dropped the first item.
- Items a quest needs that aren't objectives, like the drop that summons a boss with the quest item, count too: with Questie, the mobs that drop them are listed and their drops counted.
- A level bar along the bottom: current XP, XP from finished quests in green, then the reward of each tracked quest still in progress, coloured by how far along it is: grey before anything is done, then red, orange and yellow. The quest shown in the window is first, in a lighter shade, or purple while nothing is done yet; when it's complete, its share of the green is lighter. Hover a quest's part of the bar for that quest's details (its zone, description, objectives, hand-in and reward); hover the rest of the bar for the session totals, including the reputation gained, coloured by your standing with each faction. Hold Shift while hovering to list the completed quests by zone, with their XP and gold rewards. Alt-click a quest's part of the bar to focus it: with Questie 12.21.0 or later that's Questie's own focus, which also fades the other quests on the map, and Alt-clicking the focused quest's part again unfocuses it. Without it, or for a quest Questie can't focus, it's the game's focus. Right-click a quest's part to open it in the quest log (not in combat). At max level, with a faction set to "Show as Experience Bar" in the reputation window, the bar tracks that reputation instead: your standing in its colour, then the reputation your completed and tracked quests give that faction. Rewards come from Questie; for a quest Questie doesn't know (like Forever's own Scourge invasion quests), the reputation it gave when you last turned it in is remembered and used. The window's XP tile and column then show Rep: the reputation with that faction each mob's kills gave. With no faction set, they show the faction this quest's mobs gave the most reputation, named on the tile (its tooltip lists each faction), and the bar's tooltip says how to set one. The totals survive `/reload` and start over on a new login.

![XP bar tooltip](media/exp_hover.png)

![Fishing quest](media/main_fishing.png)

The window stays on the quest focused in the game's tracker, even while you kill or loot for other quests. With no quest focused, it follows whichever quest you're working on. Use `/qmt focus` to focus one by name or quest id. A quest you focus somewhere else, such as another addon's quest log or the map, is focused in Questie too.

## Commands

- The minimap button shows or hides the window on click. Right-click it for a menu: show the window, Completed Only (tick it for a turn-in run, see `/qmt turnins`), and settings. Drag it to move it; turn it off in settings.
- `/qmt show` and `/qmt hide` show or hide the window.
- `/qmt config` opens the settings window: size, background opacity, locking the window, and the chat messages. The gear button on the window does the same.
- `/qmt focus <quest>` focuses the window on a quest by name, or by quest id: `/qmt focus 6026`, and focuses it in Questie and the game too. `/qmt focus` on its own goes back to following the game's tracker.
- `/qmt scale <n>` makes the window bigger or smaller, from 0.4 to 2, for example `/qmt scale 1.2`.
- `/qmt alpha <n>` sets how see-through the window is, from 0 to 1.
- `/qmt zone` turns Questie's "Only Show Quests In Current Zone" tracker setting on or off. It's also in the settings window. In a zone with none of your tracked quests, like a city, Questie lists them all until you reach a zone that has one; turn off "Show all quests in towns" in settings to keep the filter there. While it's on, this window shows one of the zone's quests when nothing else is going on. Questie still hides quests you haven't tracked.
- "Track every quest in the zone" in settings tracks all of the zone's quests as you enter it, and untracks them when you leave. Quests you tracked yourself, and the quest focused in the game's tracker, are left alone. When the game's limit on tracked quests is reached, it untracks the lowest-level quests from other zones to make room, only as many as needed, and says which in chat. The focused quest is never untracked. It works without Questie; with Questie it also tracks quests from other zones with an open objective or their hand-in there. Turn on "Untrack quests from other zones" under it to untrack every other quest as you enter a zone, including ones you tracked yourself, except the focused quest. A quest you track by hand after that stays until you enter another zone.
- `/qmt turnins` starts a turn-in run: it tracks every completed quest in your log and untracks every quest in progress, from all zones, so the tracker lists only hand-ins. The quest focused in the game's tracker stays tracked, even one you focus during the run. Questie's "current zone" filter and zone tracking are off meanwhile, and quests that complete during the run are tracked too. When the game's limit on tracked quests is reached, Questie's tracker lists the rest; without Questie they're added as you hand others in. The game and Questie track a quest again when you accept it or make progress on it; those are untracked again during the run, unless you turn off "Turn-in runs: keep quests in progress off" in settings. A collapsed zone in Questie's tracker that holds a hand-in is opened for the run, and collapsed again after. The run ends by itself once nothing is left to hand in, or with `/qmt turnins` again; then the quests you had tracked come back, and so do the zone settings.
- `/qmt reset` clears all the tracked sessions and starts fresh.
- `/qmt history` lists the quests you've finished. If you abandon a quest (after a wipe, say) and pick it up again, it carries on with its old time, kills and drops; `/qmt fresh` starts it over, and "Resume abandoned quests" in the settings turns this off. A quest you turned in starts fresh.
- `/qmt kills` shows how your kills were counted. Useful when a kill seems to be missing.
- `/qmt trace` prints a chat line each time a kill or turn-in is counted, and which method caught it.
- `/qmt zonedebug` lists what zone tracking sees for the zone you're in, and tries to track its quests.
- `/qmt party` lists your party members and whether each runs Quest Mob Tracker (with its version) and Questie. Hovering a segment of the party row says the same.
- `/qmt partytest` shows four made-up party members on the shown quest, one of each kind, to see how the party row looks. Run it again to stop.
- `/qmt pin` pins the shown quest, or `/qmt pin <quest>` one from your log by name. `/qmt pin list` shows pinned quests and `/qmt pin clear` unpins all. The star beside the gear does the same for the shown quest. A pinned quest is always tracked, and zone tracking, making room and turn-in runs never untrack it. Once you turn it in, the pin moves to the next quest of its chain when you pick that up (using Questie's data), so a long chain like an epic mount's stays pinned. With Questie's "only quests in the current zone" option on, Questie's tracker still hides it outside its zone.
- `/qmt tip` lists what the game's tooltip data holds for your target: each line's type, quest id and text. Useful when a mob isn't picked up.
- `/qmt debug` prints the addon version and what the quest log returns. Handy for bug reports.

## Licence

MIT, see [LICENSE](LICENSE).
