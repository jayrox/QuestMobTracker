-- Quest Mob Tracker (auto mode)
-- Reads your quest log and tracks every quest that has a kill objective
-- ("Kobold slain: 3/10") or an item-collection objective ("Mote of Myreal: 2/6").
--
-- Matching mobs to quests:
--   * kill objectives: the mob name comes straight from the objective text.
--   * item objectives: the mob is LEARNED when it drops that item for you.
-- Kills / XP / gold are recorded for every mob while a quest is active, so
-- anything from before a mob's first drop is counted once it is matched.
--
-- The addon's files, loaded in this order (see the .toc):
--   Core.lua      shared state and the quest session helpers
--   Journal.lua   DungeonJournal lookups: a quest's dungeon, the bosses it names, opening its page
--   Quests.lua    the quest log: Questie lookups, rewards, turn-in detection, timers and the quest scan
--   UI.lua        the window, the level bar and their tooltips
--   Zones.lua     zone tracking, Questie's zone filter and turn-in runs
--   Window.lua    which quest the window shows, and drawing it
--   Counting.lua  events: kills, loot, XP, money, reputation and turn-ins
--   Links.lua     quest chains learned from your own turn-ins (the next quest offered straight after a hand-in)
--   Bank.lua      what's in your bank, so a quest item left there shows on its objective
--   MobBar.lua    the mob bar: a secure button per mob of the shown quest (target, mark, ping)
--   QuestieCheck.lua  Questie's version (rebuilds saved Questie data when it changes) and a check of what QMT reads
--   Settings.lua  settings window, minimap button and slash commands
-- They share the table the game passes to each file (ns). A value that never changes is exported at the end of
-- the file that makes it and kept as a local by the files after it; one that changes (db, ui, the XP totals,
-- the chat patterns, functions defined in a later file) is always read as ns.<name>.

local _, ns = ...   -- the table the game shares between the addon's files

local ADDON = "QuestMobTracker"
local IDLE_AFTER = 60   -- seconds without quest activity before the active timer pauses

-- ns.db: the saved variables, set once the addon has loaded
local frame = CreateFrame("Frame")
-- ns.ui: the main window, set by BuildUI
local guidNames = {}
local cleuSeen = {}   -- debug: combat log subevents seen
local lastLoot = { token = 0 }
-- ns.lastLootSrc: {name=, at=} last corpse/object whose loot window we opened (outlives lastLoot)
-- ns.lootPatterns, createdPatterns, xpPattern, moneyPatterns, slainSuffix, questDonePat, questExpPat, questMoneyPat:
--   the chat line patterns, set by BuildPatterns
-- ns.scanErrShown: only report a quest-scan error once
-- This client can hand back "secret" values (e.g. a unit's GUID or name while it is restricted). A secret can't be
-- used as a table key, compared or pattern-matched, so unit lookups return nil for one and callers just skip it.
local rawGUID, rawName = UnitGUID, UnitName
local function NotSecret(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end
local function UGuid(unit) local v = rawGUID(unit); if NotSecret(v) then return v end return nil end
local function UName(unit) local v = rawName(unit); if NotSecret(v) then return v end return nil end


local function Version()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ok, v = pcall(function() return get and get(ADDON, "Version") end)
    return ok and v or "?"
end

local function print_(msg) print("|cff33ccff[QMT]|r " .. tostring(msg)) end
local function Notice(msg) if ns.db and ns.db.quiet then return end print_(msg) end   -- automatic messages; settings can silence them

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function GP(s, anchored)
    s = s:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")
    s = s:gsub("%%%%s", "(.+)")
    s = s:gsub("%%%%d", "(%%d+)")
    if anchored then s = "^" .. s .. "$" end
    return s
end

local function FormatTime(sec)
    sec = math.floor(sec or 0)
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end

local function Money(c)
    c = c or 0
    if GetCoinTextureString then return GetCoinTextureString(c) end
    return string.format("%dg %ds %dc", c / 10000, (c / 100) % 100, c % 100)
end

local function NewSession(title)
    return {
        title = title,
        active = true,
        elapsed = 0,        -- ACTIVE seconds (first kill onwards, only while working)
        idle = 0,           -- seconds spent waiting / between kills
        acceptedAt = time(), -- when the quest was first seen in the log
        completeAt = nil,
        objectives = {},   -- { type=, name= }
        members = {},      -- mob names matched to this quest
        mobs = {},         -- name -> {kills,xp,copper,drops,items}
        dropGUIDs = {},
        totalXP = 0,
        totalCopper = 0,
    }
end

local function Mob(s, name)
    local m = s.mobs[name]
    if not m then
        m = { kills = 0, xp = 0, copper = 0, drops = 0, items = 0 }
        s.mobs[name] = m
    end
    return m
end

-- Every quest in the log tracks its own mobs and items, whichever quest is focused in the window:
-- a kill or pickup updates every quest it belongs to. Only mobs related to a quest are counted
-- for it. A mob we can't tie to a quest (no Questie entry, not named by an objective) is held in
-- memory only (never saved) and claimed once it drops the quest item.
local pending = {}   -- quest title -> mob name -> stats

local function Related(s, name)
    return s.members[name] or (s.known and s.known[name]) or (s.knownObjs and s.knownObjs[name])
end

-- stats table to add to for this mob: saved if related, otherwise the in-memory holding area
local function Stat(s, name)
    if Related(s, name) then return Mob(s, name) end
    -- not (yet) known to belong to this quest: hold it in memory. Questie's list can be incomplete,
    -- so a mob that later drops the quest item still gets its earlier kills and XP.
    local p = pending[s.title]
    if not p then p = {}; pending[s.title] = p end
    local m = p[name]
    if not m then m = { kills = 0, xp = 0, copper = 0, drops = 0, items = 0 }; p[name] = m end
    return m
end

-- the mob just became related: move whatever we held for it into the saved stats
local function Adopt(s, name)
    local p = pending[s.title]
    local held = p and p[name]
    if not held then return end
    p[name] = nil
    local m = Mob(s, name)
    for _, k in ipairs({ "kills", "xp", "copper", "drops", "items" }) do m[k] = m[k] + held[k] end
    for f, n in pairs(held.rep or {}) do m.rep = m.rep or {}; m.rep[f] = (m.rep[f] or 0) + n end
end

-- Key shared by an item and the quest item made from it: "Untested Basilisk Sample" and "Acceptable Basilisk Sample"
-- both give "basilisk sample". Needs at least two words after the first, so single-word names never match.
local function ItemFamily(name)
    local rest = type(name) == "string" and name:match("^%S+%s+(.+)$")
    if rest and rest:find("%s") then return rest:lower() end
end

-- remembers every item a source dropped (for the row tooltip)
local function AddLoot(m, itemName, link, count)
    m.loot = m.loot or {}
    local e = m.loot[itemName]
    if not e then e = { count = 0 }; m.loot[itemName] = e end
    e.count = e.count + count
    e.link = link
end

local function ActiveSessions()
    local t = {}
    for _, s in pairs(ns.db.quests) do
        if s.active then t[#t + 1] = s end
    end
    return t
end

-- for the addon's other files
ns.ADDON, ns.IDLE_AFTER, ns.frame, ns.guidNames, ns.cleuSeen = ADDON, IDLE_AFTER, frame, guidNames, cleuSeen
ns.lastLoot, ns.NotSecret, ns.UGuid, ns.UName, ns.Version = lastLoot, NotSecret, UGuid, UName, Version
ns.print_, ns.Notice, ns.GP, ns.FormatTime, ns.Money = print_, Notice, GP, FormatTime, Money
ns.NewSession, ns.Mob, ns.pending, ns.Related, ns.Stat = NewSession, Mob, pending, Related, Stat
ns.Adopt, ns.ItemFamily, ns.AddLoot, ns.ActiveSessions = Adopt, ItemFamily, AddLoot, ActiveSessions
