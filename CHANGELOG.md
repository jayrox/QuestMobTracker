# Changelog

Versions follow [Semantic Versioning](https://semver.org): MAJOR.MINOR.PATCH.

## 0.4.86

- Quest items in the bank: an item objective you're still short on fills its bar in blue for the ones in your bank. The quest log only counts your bags. The bank is read each time you open it, per character. `/qmt bank [word]` shows what's recorded.

## 0.4.85

- Hand-ins inside a dungeon: where Questie has no position, the hand-in line names the dungeon, and DungeonJournal's map spot when it has one ("Monument of Franclorn Forgewright · inside Blackrock Depths · on DungeonJournal's map, floor 2"). Clicking it opens the quest in DungeonJournal.

## 0.4.84

- Quest chains without Questie: QMT learns which quest leads to which from your turn-ins, when an NPC offers the next quest straight after a hand-in. A quest picked from a list isn't linked. `/qmt links` lists them, `/qmt links log` shows each hand-in and whether it linked.
- Mob bar: a click runs its macro once, on the press with "Cast on key down" on and on the release otherwise. It ran on both. Middle-click no longer pings: the game's own ping is usually on middle mouse and went off too. Alt-click still pings, and the ping keybind needs setting again.
- Mob bar: a quest across several zones shows only the mobs found in the zone you're in, by Questie's spawn data.

## 0.4.83

- Quest chains on the level bar work at any level, and only take over the bar when the quest is pinned. Unpinned, a chain quest's tooltip shows its step.

## 0.4.82

- Questie's version is remembered. When it changes, the mob lists saved for quests in your log are read from the new Questie, so its fixes reach quests you already have. A check that everything QMT reads from Questie is still there runs once per Questie (and QMT) version; anything missing is named in chat with Questie's version. `/qmt questie` runs it and lists the results; `/qmt debug` shows when it last ran.
- At max level, a quest that's part of a chain (like Onyxia's attunement) turns the level bar into the chain's progress: a part per step, done steps green; quests done side by side, like the Test of Skulls drakes, share a step. Hover for the whole chain; right-click a step that isn't in your log to open it in Questie's Journey. Needs Questie.
- Mob bar: a button per creature of the shown quest, with its portrait and its own raid marker. Click to target and mark it, right-click to mark it and go back to your target, both bindable. Mobs no longer needed leave the bar; dims when none are near. Shows only where those mobs spawn, and not once the quest is complete. Its tooltip names the quest and objective. Settings to show, lock (unlocked, drag its grip to move it) and turn off the markers; also `/qmt bar`. Alt-click also pings the mob for your party (attack by default, `/qmt bar ping <type>` to change), with its own keybind. Settings has a dropdown for the ping type and a picker for each slot's raid marker.

## 0.4.81

- Ctrl-clicking the quest's title in the window opens it in DungeonJournal, for when the level bar has no quest parts (at max level with no faction on the bar).

## 0.4.80

- Optional DungeonJournal support ("Use DungeonJournal" in settings): dungeon quests show their dungeon, the bosses a quest's objective names count as sources when Questie doesn't know its mobs, and Ctrl-clicking a quest on the level bar opens it in DungeonJournal.

## 0.4.79

- The minimap menu's turn-in run is now a "Completed Only" checkbox: tick it to track only the quests you can hand in, untick it to stop.

## 0.4.78

- A quest you focus somewhere else, such as OpenMap's quest log or the map, is focused in Questie too, and unfocusing it there unfocuses it in Questie. The focus the game gives a quest you just accepted isn't passed on.
- `/qmt focus <quest>` focuses the quest in Questie and the game as well as the window.

## 0.4.77

- Alt-click focuses the quest in Questie (12.21.0 or later), and Alt-click again unfocuses it. Without Questie it still uses the game's focus.
- `/qmt focus` takes a quest id as well as a name, e.g. `/qmt focus 6026`.
- The window and commands say "focus" everywhere, like the game and Questie.

## 0.4.76

- A quest you abandon and pick up again carries on with its old time, kills and drops. `/qmt fresh` starts it over, and "Resume abandoned quests" in the settings turns this off. A quest you turned in starts fresh.
- At max level the XP tile and column show Rep: each mob's kill reputation with the faction on your bar, or with no faction set, the one this quest's mobs gave the most. The bar's tooltip leaves out XP earned, and says how to put a faction on the bar when none is set.

## 0.4.75

- Pin quests with the star by the gear or `/qmt pin`. A pinned quest is always tracked, zone tracking and turn-in runs leave it alone, and the pin moves to the next quest of its chain when you pick that up. `/qmt pin list` and `/qmt pin clear` manage them.

## 0.4.74

- The settings gear sits beside the close button, and the timer sits beside the gear, so neither overlaps on clients with a larger close button.

## 0.4.73

- At max level the XP bar follows your watched reputation: quest parts show the reputation each quest gives, coloured by standing. A quest Questie has no reputation data for learns it the first time you turn it in.
- A quest's main objective mob, listed as a source because of an extra objective, reads "objective" until it's killed.

## 0.4.72

- A mob added to a quest from its tooltip is only announced when the quest didn't already list it, and the message is shorter: "<mob> added to known mobs for <quest>".

## 0.4.71

- A party member's segment shows a dim shade of their class colour until their progress fills it, in place of grey. The member you're watching gets a stronger shade.

## 0.4.70

- Turn-in runs also untrack quests in progress that only Questie's tracker lists. With Questie's "auto track" on, its tracker shows quests the game doesn't track, like those past the game's limit on tracked quests, so a run could leave most of your quests showing.
- Completed quests past the game's limit are listed in Questie's tracker during a run, and quests you had tracked come back there after it when the game's tracker is full.
- "Untrack quests from other zones" also untracks the quests only Questie's tracker lists.

## 0.4.69

- A quest's sources also include the mobs Questie names in its extra objectives, like the ghouls you slay to free the spirits in Defenders of Darrowshire. Quests already in your log pick them up.
- A mob whose game tooltip names one of your quests joins that quest's sources.
- `/qmt tip` lists what the game's tooltip data holds for your target.

## 0.4.68

- The party row reads each member's progress from the game itself, the same counts the mob tooltips show, so party members don't need any addon for it. Questie's shared progress fills in when the game's isn't there.
- Alt-click a party member's segment to watch their progress in the window, in place of your objectives, updating as they go. Alt-click it again for yours.
- For a member who isn't on the quest on show, Alt-click watches the quest they're working on, even one you've finished or never had. Their quests are learned from the tooltips of the mobs you target or mouse over.
- A party member the game lists as not on the quest now shows as not on it.

## 0.4.67

- Hover a quest's part of the level bar to see that quest's details, no Alt needed. The rest of the bar still shows the level and session totals, and Shift still lists the completed quests.

## 0.4.66

- The level bar shows your tracked quests again as soon as a turn-in run ends, instead of waiting for the next quest log change.

## 0.4.65

- A party member's tooltip and `/qmt party` list Quest Mob Tracker and Questie for everyone: light green when they run it, grey when not.

## 0.4.64

- Objectives and the level bar's quests turn yellow by three quarters done and stay yellow until complete, so a nearly done objective no longer looks like a finished green one.

## 0.4.63

- A party member's tooltip says "On this quest" when they're on it but share no progress, and no longer claims they don't run Questie when it just isn't sharing.

## 0.4.62

- In a party, a thin row above the level bar shows each party member's progress on the quest on show, filled in their class colour. Grey: they've turned it in before. Faint: on it, with no progress shared. Empty: not on it. Progress comes from Questie when they run it too.
- Hover a party member's segment for their counts, whether they're behind you (still on a quest that leads to yours), and whether they run Quest Mob Tracker and Questie.
- Party members running Quest Mob Tracker answer whether they have the quest, turned it in before, or never had it, through hidden addon messages that only go to your party.
- `/qmt party` lists who in your party runs Quest Mob Tracker (and which version) and Questie. `/qmt partytest` shows the party row with made-up members, to see it without a party.

## 0.4.61

- Click the hand-in box of a completed quest to mark where it's handed in: a pin on the world map, with an arrow to it. The arrow is TomTom's when TomTom is installed, otherwise the game's own; the window stays on the quest while it points there. If the game's in-game navigation is off, chat says how to turn it on.

## 0.4.60

- The quest focused in the game's tracker stays tracked during a turn-in run, including one you focus during the run.

## 0.4.59

- Turn-in runs open any collapsed zone in Questie's tracker that holds a hand-in, so none stay hidden, and collapse it again when the run ends.

## 0.4.58

- Turn-in runs keep quests in progress out of the tracker for the whole run: the game and Questie track a quest again when you accept it or make progress on it, and those are now untracked again. They come back when the run ends. A new setting, "Turn-in runs: keep quests in progress off", turns this off.

## 0.4.57

- The level bar's tooltips open beside the window, on the side toward the middle of the screen, so they no longer cover the bar while you hover its parts.

## 0.4.56

- Some clean-up and refactoring behind the scenes. Nothing changes in game.

## 0.4.55

- Turn-in runs (`/qmt turnins`, or the minimap menu): every completed quest in the log is tracked and every quest in progress untracked, from all zones, so the tracker lists only hand-ins. Questie's "current zone" filter and zone tracking pause meanwhile. The run ends by itself once nothing is left to hand in, then your tracked quests and zone settings come back.
- Right-clicking the minimap button opens a menu: show the window, start or stop a turn-in run, and settings.

## 0.4.54

- Fixed turn-ins counted at login without any being handed in. A turn-in now counts only for a quest that has been in the quest log since login, and only once, even when the game reports it again a minute later. Skipped ones show in `/qmt kills` and `/qmt trace`.
- The Shift list of completed quests in the level bar tooltip has a blank line above and below it.

## 0.4.53

- The level bar's Alt tooltip shows the quest's description from the quest log, shortened to a single paragraph.

## 0.4.52

- New setting under "Track every quest in the zone": "Untrack quests from other zones". As you enter a zone it untracks every quest that isn't this zone's, including ones you tracked yourself, except the focused quest.
- `/qmt zonedebug` says why a quest filed under another zone counts as this zone's, and lists the other zones' quests still tracked.

## 0.4.51

- Items a quest needs that aren't objectives, like the drop that summons a boss with the quest item, count too: with Questie, the mobs that drop them are listed as the quest's sources and their drops are counted.

## 0.4.50

- Each tracked quest in progress gets its own part of the level bar, after the completed ones, coloured by how far along it is: grey before anything is done, then red, orange and yellow.
- The quest shown in the window comes first on the bar: purple while nothing is done, otherwise a lighter shade of its colour.
- Right-click a quest's part of the bar to open it in the quest log.

## 0.4.49

- Hold Alt over the level bar to see the details of the quest under the cursor: zone, objectives, hand-in and reward. Alt-click a completed quest's part of the bar to focus it.

## 0.4.48

- When the quest shown is complete, its share of the completed-quest XP on the level bar is a lighter green.

## 0.4.47

- Reputation gains and losses in the XP bar tooltip are coloured by your standing with each faction, like the reputation window.

## 0.4.46

- "Track every quest in the zone" untracks the last zone's quests before tracking the new zone's, so they don't run into the game's limit on tracked quests.
- When that limit is still reached, it makes room by untracking the lowest-level quests from other zones, only as many as needed, and says which in chat. The focused quest is never untracked. It no longer keeps trying once the list is full, so the "You can't track any more quests" error shows at most once.
- `/qmt zonedebug` lists what zone tracking sees for the zone you're in.

## 0.4.45

- With Questie's "this zone only" on, a zone with none of your tracked quests, like a city, lists all of them instead of nothing. The filter comes back in the next zone that has one. "Show all quests in towns" in settings turns this off.
- "Track every quest in the zone" works without Questie and without "this zone only". It untracks the quests it tracked when you leave their zone, but never a quest you tracked yourself or the one you have focused.

## 0.4.44

- A quest focused in the game's tracker stays on show, even while you kill or loot for other quests.

## 0.4.43

- The Questie settings are always listed, greyed out with "Needs Questie" when it isn't installed. "Track every quest in the zone" is greyed out while "this zone only" is off.

## 0.4.42

- New setting "Questie tracker: this zone only", also `/qmt zone`: switches Questie's "Only Show Quests In Current Zone". While it's on, this window shows one of the zone's quests when nothing else is going on.
- New setting "Track every quest in the zone" (off by default): tracks every quest of the zone you enter, plus quests from other zones with an open objective or their hand-in there, so Questie's zone filter shows them all.
- Fixed: ore, herbs and other items looted from a world object could be credited to the last mob you killed. They're now named from Questie's object data, when it has them.

## 0.4.41

- Quest items you buy, craft, or take from the mailbox, bank or a trade are credited to Vendor, Auction House, Crafted, Mailbox, Bank or Trade instead of "Unknown source". The card reads "Latest item" for these.
- Quests whose items no mob or object drops show "Buy, craft or trade for these items".
- Fixed: a stack (like "Iron Bar x12") counted as one item.

## 0.4.40

- Fishing quests are tracked: each catch counts at the quest's fishing spot in the zone you're in, and quest fish go to their own spot. The Kills tile and column read "Catches" while fishing, with the catch rate under the tile.
- A quest item that comes from a single world object is credited to that object even when the loot source can't be named.
- The card hint fits the quest: fish at a spot, loot a source, or kill a mob.

## 0.4.39

- Fixed: looting two of the same mob in a row could credit the second drop to the first corpse, so drops were undercounted.
- Fixed: after restarting the computer the active timer could keep running and the game tracker focus could be ignored.
- Fixed: the Drops tooltip showed 0 under "In quest log".
- Quests that leave the log now go straight to /qmt history (the latest 20 are kept), and older finished quests move there too.
- "Reset all sessions" in settings now asks first.
- Holding Shift over the XP bar now expands the tooltip reliably.
- The minimap button follows the cursor when the minimap is scaled, and the window can be dragged from the idle timer.

## 0.4.38

- Hover the idle / in-log line under the timer to see when the quest was accepted, with how long ago that was. Quests already saved before this version have no recorded time.

## 0.4.37

- The active timer now runs only for the quest on show; quests out of focus are paused until they are focused again.

## 0.4.36

- Loot is matched to the corpse it came from: area looting with several corpses, loot lines that arrive after the window closes (group rolls), and coin lines. A corpse is no longer named after an unrelated target; mobs you never targeted are named from Questie by their creature id.
- The active timer starts as soon as a quest is focused (game tracker or /qmt focus) and on show, so quests with no kills or drops, like object quests, no longer show 0:00.

## 0.4.35

- Added an MIT licence.
- README updated for the minimap button, the hand-in line, the Shift tooltip and session totals surviving a reload.

## 0.4.34

- Hold Shift while hovering the XP bar to list the completed quests by zone with their XP and gold rewards.

## 0.4.33

- A completed quest now shows where to hand it in (from Questie) under the latest drop or kill, not only for quests with nothing to count.

## 0.4.32

- The settings window shows the addon version at the bottom.
- Source list: the number columns are packed to the right so names get more room, and a name that is still too long wraps onto a second line with the row growing to fit.

## 0.4.31

- Minimap button using the addon icon: click to show or hide the window, right-click for settings, drag to move it. It can be turned off in the settings window.

## 0.4.30

- Session totals (quests completed, XP, gold, reputation) now survive /reload and only reset on a new login.

## 0.4.29

- README updated for timed quests, escort quests, reputation and the sample linking, with new screenshots.
- Release changelogs on GitHub and CurseForge now show only the latest three versions; this file keeps the full history.

## 0.4.28

- The time remaining on a timed quest stays visible after its objectives are complete, until the quest is handed in.

## 0.4.27

- Timed quests show `Time remaining: h:mm:ss` as the last line of the objective block (amber, red in the last five minutes).
- Items that are made by using another item ("Untested Basilisk Sample" becoming "Acceptable Basilisk Sample") are linked by name: the mobs that drop the first item count as sources for the quest, and the made item is credited to the mob that dropped its precursor instead of the last mob killed.
- Fixed an error in the `/qmt trace` loot line when nothing was targeted, which stopped that loot from being credited.

## 0.4.26

- Quests with no counter (escort and "speak with" quests, for example `Lead Tooga to Torta`) are tracked too, so focusing one in the game's tracker switches the window to it. The card shows the quest's objective text.

## 0.4.25

- The addon's TOC file is now `QuestMobTracker.toc` (was `QuestMobTracker_Forever.toc`) so the CurseForge packager can find it.

## 0.4.24

- Packaging for CurseForge: `.pkgmeta`, the CurseForge project ID in the `.toc`, and a GitHub workflow that packages and publishes when a version tag is pushed.

## 0.4.23

- World-object rows in the source list show an icon instead of the grey "(object)" text: the icon Questie uses for objects when Questie is installed, otherwise a small box.
- The XP bar tooltip always shows a "Reputation gained" line ("none yet" until a gain is counted), and reputation lines are also read from the system chat channel.

## 0.4.22

- The XP bar tooltip lists the reputation gained this session, per faction (for example `Orgrimmar +100`), read from the game's reputation chat messages.

## 0.4.21

- Settings window: a gear button on the tracker, `/qmt config`, and an entry in the game's AddOns options open it. It has sliders for size and background opacity, a lock for the window position, a switch for the automatic chat messages, and a reset-sessions button.
- Quests with reputation objectives are tracked and shown like other objectives.

## 0.4.20

- The accent bar on the left of the quest card turns green when the quest is complete (gold otherwise), using the same green as completed objectives.

## 0.4.19

- The hand-in location (NPC, continent, zone, coordinates) sits in its own small grey block with a gap below the quest's objective text, and the objective text starts at the top of its card instead of hanging out of the bottom.
- README: install, what it shows and a description of each command.

## 0.4.18

- Quests whose objectives are object interactions (`0/1 Bloodsail Trunk examined`, "used", "activated") are now tracked too. Before, such a quest was ignored, so focusing it in the game's tracker left the window on the previous quest. Quests that are ready to turn in are tracked too, even when no countable objective is left (for example "Return to X"), so they can be focused and show their reward on the XP bar.
- When a quest has nothing to count, the card shows the quest's own objective text (for example "Speak with Witch Doctor Uzer'i...") instead of "No kills yet" / "No drops yet". With Questie installed, a second line gives the hand-in NPC or object, continent, zone and coordinates.

## 0.4.17

- Fixed `attempted to index a table that cannot be indexed with secret keys` (repeating once a second): this client can return "secret" GUIDs and names, which can't be used as table keys. Unit GUID/name lookups now skip secret values, and so does the loot-source GUID.

## 0.4.16

- Quests completed (session tooltip) now counts only definite turn-ins, so abandoned quests are not counted: the game's `<quest> completed.` message, the `QUEST_TURNED_IN` event, a quest leaving the log within 3s of a quest reward line (`Experience gained` / `Received <money>`), or Questie's `RegisterForQuestUpdates` API (backup, if Questie is installed).
- Session quest XP and gold come from the game's reward lines (`Experience gained: N.`, `Received <money>.`) instead of lookups; the reward money line is no longer credited to a looted mob.
- An XP-message kill only leaves its loot-claim marker when it counted the kill, and the marker is released when the corpse is identified, so it can't swallow a later loot-only kill.
- `/qmt kills` detail line adds turn-in and quest XP counters; `/qmt trace` prints turn-in lines.

## 0.4.15

- Nameplate kill detection: every visible creature nameplate is watched (`NAME_PLATE_UNIT_ADDED/REMOVED`, `UNIT_HEALTH` on the plate, plus the 1s check). A dead, not tap-denied creature counts as a kill even when it was never targeted.
- XP-message kills only leave a loot-claim marker when they are the ones that counted the kill, so a kill already counted from its nameplate can't swallow a later loot kill.
- Removed the `UnitHealth` read from the target-death check (hidden value on this client family; `UnitIsDead` is enough).

## 0.4.14

- Kill detection: this client delivers no combat log events (registering `COMBAT_LOG_EVENT_UNFILTERED` raised ADDON_ACTION_FORBIDDEN), so it is no longer registered.
- Looting a creature corpse that nothing else counted now counts a kill (also catches grey mobs); `LOOT_READY` is handled so auto-loot works. An XP-message kill claims its corpse's loot so it isn't counted twice.
- The target is also checked for death once a second, since `UNIT_HEALTH` is sparse here.
- Turn-ins are detected when a completed quest leaves the log (no `QUEST_TURNED_IN` event).
- `/qmt kills` shows which paths counted kills plus detail counters; `/qmt trace` prints each kill and the path that counted it; `/qmt debug` and `/qmt kills` show the addon version.
- Events are registered one per line, with a check that names any event the client blocks.

## 0.4.13

- XP bar: light purple segment after the green one showing where the bar would reach if the shown quest were completed; follows the focus, with a tooltip line.
- "Left your log" message reports total time in log, with active time in brackets.
- No longer registers COMBAT_LOG_EVENT_UNFILTERED (protected in this client; it raised ADDON_ACTION_FORBIDDEN).

## 0.4.12

- XP bar: thin dark dividers between each completed quest's share of the green section.
- XP bar tooltip: session block with quests completed, quest-related XP earned and gold earned (since login; turn-in rewards via `QUEST_TURNED_IN`).
- Objective lines are colored by progress, red through orange and yellow to green when complete.

## 0.4.11

- Gold: money looted a second or more after the loot window closed is now credited to the last corpse opened (10s window); `/qmt trace` also prints money lines.
- Drops tile uses the quest log's item count when it is higher than what was seen dropping, with a tooltip explaining the difference.

## 0.4.10

- Fixed 0.4.9: kills and XP stopped counting for mobs that Questie doesn't list for a quest (the handler errored). Unmatched mobs are held in memory again and claimed when they drop the quest item.

## 0.4.9

- Only mobs related to a quest are counted for it: kill objectives, Questie's mob/object list, or (without Questie) a mob that drops the quest item. Unmatched mobs are held in memory only and claimed when they drop the item.
- Every quest in the log tracks its own mobs and items regardless of which quest is shown.
- Fixed: a saved "Next quest" peek could become a permanent lock.
- Quest reward lookups are cached; per-mob lookup tables are pruned.
- Removed unused code (button helper, soft-focus logic), merged duplicate kill counting.

## 0.4.8

- Item values from Auctionator (optional dependency) and the game's vendor price in the source tooltips and the Gold tile tooltip.
- Source tooltips laid out like Auctionator's own: item link, then Vendor / Auction lines with coin icons, plus totals.

## 0.4.7

- Level progress bar along the bottom: current XP (blue), reward XP of completed quests (green), remaining (blank), with a tooltip.
- Removed the Auto / Next quest / Reset quest buttons; use `/qmt focus` and `/qmt reset`.
- Source row tooltips list every item each source has dropped, not just quest items.

## 0.4.6

- Source list shows 5 rows and scrolls with the mouse wheel.
- Sources are sorted by items dropped, then drops, then kills.

## 0.4.5

- Objective list moved inside the latest-drop card.
- Dropped the "just now" age from the latest drop/kill line.
- XP and Gold tiles have a tooltip with mob earnings, quest reward and total (reward read from the game API or Questie when available).

## 0.4.4

- Objective list (up to 5 kill/item objectives, green when complete) under the latest card.

## 0.4.3

- Follows the quest focused in the game's tracker; stays on it until another quest sees a kill or loot.
- "Next quest" is now a 20-second peek instead of a lock. Only `/qmt focus` locks.
- Shorter pre-kill timer label: `in log 3:55:22`.

## 0.4.2

- Redrew the icon's "!" to match the in-game quest marker (gold, tapered, dark outline).

## 0.4.1

- Added an addon-list icon (`icon.tga`, generated by `tools/make_icon.py`) and `## IconTexture` in the `.toc`.

## 0.4.0 - initial repository import

- Reads the quest log and tracks quests with kill or item objectives.
- Matches mobs to quests: kill objectives directly, item objectives by learning drops, plus the optional Questie database (mobs and world objects).
- Auto-focuses the quest for the mob you target or kill; `/qmt focus` to lock one.
- Counts kills from target death and the XP message, since this client sends no combat log events.
- Credits loot to the last mob killed or looted, or to a world object read from the tooltip.
- Active timer (first kill onwards, pauses after 60s idle) and idle timer; both freeze when the objectives are complete.
- Stat tiles, latest drop/kill card, per-source table, `/qmt scale` and `/qmt alpha`.

### Known issues

- Sessions that predate the active/idle timers carry their old running time as active time.
- Loot can be credited to the wrong mob if looted more than 90 seconds after the kill or out of order.
