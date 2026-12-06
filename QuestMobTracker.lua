-- Quest Mob Tracker (auto mode)
-- Reads your quest log and tracks every quest that has a kill objective
-- ("Kobold slain: 3/10") or an item-collection objective ("Mote of Myreal: 2/6").
--
-- Matching mobs to quests:
--   * kill objectives: the mob name comes straight from the objective text.
--   * item objectives: the mob is LEARNED when it drops that item for you.
-- Kills / XP / gold are recorded for every mob while a quest is active, so
-- anything from before a mob's first drop is counted once it is matched.

local ADDON = "QuestMobTracker"
local IDLE_AFTER = 60   -- seconds without quest activity before the active timer pauses

local db
local frame = CreateFrame("Frame")
local ui
local guidNames = {}
local cleuSeen = {}   -- debug: combat log subevents seen
local lastLoot = { token = 0 }
local lastLootSrc   -- {name=, at=} last corpse/object whose loot window we opened (outlives lastLoot)
local lootPatterns, createdPatterns, xpPattern, moneyPatterns, slainSuffix, questDonePat, questExpPat, questMoneyPat
local scanErrShown   -- only report a quest-scan error once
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
local function Notice(msg) if db and db.quiet then return end print_(msg) end   -- automatic messages; settings can silence them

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
    for _, s in pairs(db.quests) do
        if s.active then t[#t + 1] = s end
    end
    return t
end

---------------------------------------------------------------------------
-- Quest log scanning
---------------------------------------------------------------------------
local function ParseObjective(text, otype)
    if not text then return nil end
    -- supports "Name: 3/12", "3/12 Name" and "Name slain: 3/12"
    local name = text:match("^(.-):%s*%d+/%d+$") or text:match("^%d+/%d+%s+(.+)$")
    if not name then return nil end
    if otype == "monster" then
        name = name:gsub("%s+slain$", "")
        if slainSuffix and name:sub(-#slainSuffix) == slainSuffix then
            name = name:sub(1, #name - #slainSuffix)
        end
    end
    return name
end

-- Optional: Questie's database. Returns a set of mob names (or nil) for a quest.
local function QuestieMobs(questId)
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    local ok, result, result2, result3 = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        if not DB or not DB.QueryQuestSingle then return nil end
        local objectives = DB.QueryQuestSingle(questId, "objectives")
        if type(objectives) ~= "table" then return nil end
        local names, count = {}, 0
        local objects, ocount = {}, 0
        local function addObj(id)
            local name = id and DB.QueryObjectSingle and DB.QueryObjectSingle(id, "name")
            if name and not objects[name] then objects[name] = true; ocount = ocount + 1 end
        end
        local function addNpc(id)
            local name = id and DB.QueryNPCSingle(id, "name")
            if name and not names[name] then names[name] = true; count = count + 1 end
        end
        for _, o in ipairs(objectives[1] or {}) do addNpc(o[1]) end            -- creature objectives
        for _, o in ipairs(objectives[5] or {}) do                              -- kill credit objectives
            for _, id in ipairs(type(o[1]) == "table" and o[1] or {}) do addNpc(id) end
            addNpc(o[2])
        end
        for _, o in ipairs(objectives[2] or {}) do addObj(o[1]) end            -- object objectives
        for _, o in ipairs(objectives[3] or {}) do                              -- item objectives
            local drops = o[1] and DB.QueryItemSingle(o[1], "npcDrops")
            for _, id in ipairs(drops or {}) do addNpc(id) end
            local odrops = o[1] and DB.QueryItemSingle(o[1], "objectDrops")    -- items from world objects
            for _, id in ipairs(odrops or {}) do addObj(id) end
        end
        -- items the quest needs that aren't objectives, like the drop that summons the boss with the quest item:
        -- the mobs and objects that give them are the quest's too
        local srcItems, scount = {}, 0
        local req = DB.QueryQuestSingle(questId, "requiredSourceItems")
        for _, itemId in ipairs(type(req) == "table" and req or {}) do
            local iname = DB.QueryItemSingle(itemId, "name")
            if type(iname) == "string" and not srcItems[iname] then srcItems[iname] = true; scount = scount + 1 end
            for _, id in ipairs(DB.QueryItemSingle(itemId, "npcDrops") or {}) do addNpc(id) end
            for _, id in ipairs(DB.QueryItemSingle(itemId, "objectDrops") or {}) do addObj(id) end
        end
        return count > 0 and names or nil, ocount > 0 and objects or nil, scount > 0 and srcItems or nil
    end)
    if not ok then return nil end
    return result, result2, result3
end

-- Optional (Questie): for each objective item, the world objects that give it, and whether any creature drops it.
-- Used when the loot source can't be named (fishing: the "corpse" is the bobber), so a catch of "Feralas Ahi"
-- goes to "Feralas Ahi Fishing Location". Cached in memory per quest.
local itemSrcCache = {}
local function QuestieItemSources(questId)
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    if itemSrcCache[questId] then return itemSrcCache[questId] end
    local ok, out = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        if not DB or not DB.QueryQuestSingle or not DB.QueryItemSingle then return nil end
        local objectives = DB.QueryQuestSingle(questId, "objectives")
        if type(objectives) ~= "table" then return nil end
        local t, any = {}, false
        for _, o in ipairs(objectives[3] or {}) do
            local name = o[1] and DB.QueryItemSingle(o[1], "name")
            if type(name) == "string" then
                local objs = {}
                for _, id in ipairs(DB.QueryItemSingle(o[1], "objectDrops") or {}) do
                    local oname = DB.QueryObjectSingle and DB.QueryObjectSingle(id, "name")
                    if oname then objs[#objs + 1] = { name = oname, spawns = DB.QueryObjectSingle(id, "spawns") } end
                end
                local npcs = DB.QueryItemSingle(o[1], "npcDrops")
                t[name] = { objs = objs, fromMobs = type(npcs) == "table" and #npcs > 0 }
                any = true
            end
        end
        return any and t or nil
    end)
    if ok and out then itemSrcCache[questId] = out; return out end
end

-- True when Questie names no mob or world object for any of the quest's items: they're bought, crafted or traded.
local function ItemsNotLooted(s)
    local srcs = QuestieItemSources(s.questId)
    if not srcs then return false end
    local any = false
    for _, o in ipairs(s.objectives or {}) do
        if o.type ~= "item" then return false end
        local e = srcs[o.name]
        if not e or e.fromMobs or #e.objs > 0 then return false end
        any = true
    end
    return any
end

-- Fishing: the loot window's source is the bobber (game object 35591), which names nothing.
local function IsBobber(guid)
    return type(guid) == "string" and guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)") == "35591"
end

-- The quest's fishing location (a world object giving one of its items) in the zone you're in, nearest first.
local function FishingSpotHere(s)
    local srcs = QuestieItemSources(s.questId)
    if not srcs or not (C_Map and C_Map.GetBestMapForUnit) then return nil end
    local ok, spot = pcall(function()
        local map = C_Map.GetBestMapForUnit("player")
        local ZoneDB = map and QuestieLoader:ImportModule("ZoneDB")
        local area = ZoneDB and ZoneDB.GetAreaIdByUiMapId and ZoneDB:GetAreaIdByUiMapId(map)
        if not area then return nil end
        local px, py
        local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
        if pos then px, py = pos:GetXY(); px, py = px * 100, py * 100 end
        local best, bestD
        for _, e in pairs(srcs) do
            for _, o in ipairs(e.objs) do
                local pts = type(o.spawns) == "table" and o.spawns[area]
                for _, pt in ipairs(type(pts) == "table" and pts or {}) do
                    local d = (px and pt[1] and pt[2]) and ((pt[1] - px) ^ 2 + (pt[2] - py) ^ 2) or 0
                    if not bestD or d < bestD then best, bestD = o.name, d end
                end
            end
        end
        return best
    end)
    return ok and spot or nil
end

-- Optional (Questie): where the quest is handed in, as "Name" and a second line "Continent, Zone · x, y". Cached; a failed lookup
-- (database not ready, or no spawn data) is retried after 30s.
local destCache, destFailedAt = {}, {}
local function QuestDestination(questId)
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    if destCache[questId] then return destCache[questId] end
    if destFailedAt[questId] and GetTime() - destFailedAt[questId] < 30 then return nil end
    local ok, text = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        local fin = DB and DB.QueryQuestSingle and DB.QueryQuestSingle(questId, "finishedBy")
        if type(fin) ~= "table" then return nil end
        local npcId = type(fin[1]) == "table" and fin[1][1] or nil
        local objId = type(fin[2]) == "table" and fin[2][1] or nil
        local name, spawns
        if npcId then
            name, spawns = DB.QueryNPCSingle(npcId, "name"), DB.QueryNPCSingle(npcId, "spawns")
        elseif objId then
            name, spawns = DB.QueryObjectSingle(objId, "name"), DB.QueryObjectSingle(objId, "spawns")
        end
        if not name then return nil end
        local parts = { name }
        if type(spawns) == "table" then
            local areaId
            for id, pts in pairs(spawns) do   -- lowest area id with a real point, so the choice is stable
                if type(pts) == "table" and pts[1] and (pts[1][1] or -1) > 0 and (not areaId or id < areaId) then areaId = id end
            end
            if areaId then
                local pt = spawns[areaId][1]
                local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
                local mapId = ZoneDB and ZoneDB.GetUiMapIdByAreaId and ZoneDB:GetUiMapIdByAreaId(areaId)
                local info = mapId and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapId)
                if info and info.name then
                    local continent
                    local cur, guard = info, 0
                    while cur and cur.parentMapID and cur.parentMapID ~= 0 and guard < 8 do
                        cur = C_Map.GetMapInfo(cur.parentMapID); guard = guard + 1
                        if cur and Enum and Enum.UIMapType and cur.mapType == Enum.UIMapType.Continent then continent = cur.name; break end
                    end
                    parts[#parts + 1] = (continent and (continent .. ", ") or "") .. info.name
                end
                parts[#parts + 1] = string.format("%.1f, %.1f", pt[1], pt[2])
            end
        end
        return parts[1] .. (parts[2] and ("\n" .. table.concat(parts, "  ·  ", 2)) or "")
    end)
    if ok and text then destCache[questId] = text; return text end
    destFailedAt[questId] = GetTime()
end

-- The quest's objective description ("Speak with X at Y"), for quests whose log shows no objective rows.
-- Needs the quest selected in the log, so the selection is put back; cached per quest.
local objTextCache, descCache = {}, {}
local function ReadQuestText(index, questId)
    if not GetQuestLogQuestText then return end
    local ok, desc, obj = pcall(function()
        local oldSel = GetQuestLogSelection and GetQuestLogSelection()
        if SelectQuestLogEntry then SelectQuestLogEntry(index) end
        local d, o = GetQuestLogQuestText(index)
        if oldSel and SelectQuestLogEntry then SelectQuestLogEntry(oldSel) end
        return d, o
    end)
    if not ok then return end
    if type(obj) == "string" and obj ~= "" then objTextCache[questId] = obj end
    if type(desc) == "string" and desc ~= "" then descCache[questId] = desc end
end
local function QuestObjectiveText(index, questId)
    if not objTextCache[questId] then ReadQuestText(index, questId) end
    return objTextCache[questId]
end
-- The quest's story text from the log, for the level bar's Alt tooltip; cached per quest.
local function QuestDescription(questId)
    if not questId then return nil end
    if descCache[questId] then return descCache[questId] end
    local index = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questId))
        or (GetQuestLogIndexByID and GetQuestLogIndexByID(questId))
    if not index or index == 0 then return nil end
    ReadQuestText(index, questId)
    return descCache[questId]
end

-- Reads the quest log with whichever API this client has.
-- Returns list of {title=, questId=, complete=, objs={ {type=,text=} }}
local function ReadQuestLog()
    local out = {}
    if C_QuestLog and C_QuestLog.GetInfo and C_QuestLog.GetNumQuestLogEntries then
        local n = C_QuestLog.GetNumQuestLogEntries()
        local zone
        for i = 1, n do
            local info = C_QuestLog.GetInfo(i)
            if info and info.isHeader then zone = info.title end
            if info and not info.isHeader and info.questID then
                local q = { title = info.title, questId = info.questID, objs = {}, zone = zone, level = info.level }
                q.complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(info.questID) or false
                local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(info.questID) or {}
                for _, o in ipairs(objs) do q.objs[#q.objs + 1] = { type = o.type, text = o.text, finished = o.finished } end
                if C_QuestLog.GetQuestWatchType then q.watched = C_QuestLog.GetQuestWatchType(info.questID) ~= nil end
                local hasText = false
                for _, o in ipairs(q.objs) do if o.text and o.text ~= "" then hasText = true end end
                if not hasText then q.text = QuestObjectiveText(i, info.questID) end
                out[#out + 1] = q
            end
        end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
        local oldSel = GetQuestLogSelection and GetQuestLogSelection()
        local zone
        for i = 1, GetNumQuestLogEntries() do
            local title, level, _, isHeader, _, isComplete, _, questId = GetQuestLogTitle(i)
            if title and isHeader then zone = title end
            if title and not isHeader then
                local q = { title = title, questId = questId, complete = (isComplete == 1 or isComplete == true), objs = {},
                    zone = zone, level = level }
                for j = 1, (GetNumQuestLeaderBoards(i) or 0) do
                    local text, otype, finished = GetQuestLogLeaderBoard(j, i)
                    q.objs[#q.objs + 1] = { type = otype, text = text, finished = finished }
                end
                if IsQuestWatched then q.watched = IsQuestWatched(i) and true or false end
                local hasText = false
                for _, o in ipairs(q.objs) do if o.text and o.text ~= "" then hasText = true end end
                if not hasText then q.text = QuestObjectiveText(i, questId) end
                out[#out + 1] = q
            end
        end
        if oldSel and SelectQuestLogEntry then SelectQuestLogEntry(oldSel) end
    end
    return out
end

-- calls f(...) and returns its result only if it is a positive number
local function Try(f, ...)
    local ok, v = pcall(f, ...)
    if ok and type(v) == "number" and v > 0 then return v end
end

-- Reward lookups hit the game API and Questie on every quest-log update, so cache them.
-- Hits are kept; misses are retried after 30s (Questie may not be ready yet).
local rewardCache = {}
local function CachedReward(kind, questId, fetch)
    if not questId then return nil end
    local key, now = kind .. ":" .. questId, GetTime()
    local c = rewardCache[key]
    if c and (c.v or now - c.at < 30) then return c.v end
    local v = fetch(questId)
    rewardCache[key] = { v = v, at = now }
    return v
end

-- XP the quest itself pays on turn-in. Tries the game's API, then Questie's XP module.
local function FetchRewardXP(questId)
    local v
    if GetQuestLogRewardXP then v = Try(GetQuestLogRewardXP, questId) end
    if not v and C_QuestLog and C_QuestLog.GetQuestLogRewardXP then v = Try(C_QuestLog.GetQuestLogRewardXP, questId) end
    if not v and QuestieLoader then
        local ok, QXP = pcall(function() return QuestieLoader:ImportModule("QuestXP") end)
        if ok and QXP and QXP.GetQuestLogRewardXP then v = Try(QXP.GetQuestLogRewardXP, questId) end
    end
    return v
end

-- Copper the quest pays on turn-in (game API, then Questie's DB).
local function FetchRewardMoney(questId)
    local v
    if GetQuestLogRewardMoney then v = Try(GetQuestLogRewardMoney, questId) end
    if not v and C_QuestLog and C_QuestLog.GetQuestLogRewardMoney then v = Try(C_QuestLog.GetQuestLogRewardMoney, questId) end
    if not v and QuestieLoader then
        local ok, DB = pcall(function() return QuestieLoader:ImportModule("QuestieDB") end)
        if ok and DB and DB.QueryQuestSingle then v = Try(DB.QueryQuestSingle, questId, "rewardMoney") end
    end
    return v
end

local function QuestRewardXP(questId) return CachedReward("xp", questId, FetchRewardXP) end
local function QuestRewardMoney(questId) return CachedReward("money", questId, FetchRewardMoney) end

local pendingXP = 0   -- reward XP of every completed quest in the log (not yet turned in)
local pendingList = {}  -- reward XP of each completed quest, for the bar dividers
local pendingTitles = {}  -- the title of each pendingList entry, to light up the shown quest's segment
local pendingIds = {}  -- the quest ID of each pendingList entry, to open it in the quest log
local completedQuests = {}  -- {title=, zone=, xp=, copper=} of each completed quest, for the Shift tooltip
local focusXP = 0   -- reward XP of the shown quest when it is not complete yet
local inProgress = {}   -- quests not yet complete, in log order: {title=, xp=, frac=, watched=}, for the bar's progress segments
local trackedXP = 0   -- reward XP of the in-progress quests shown on the bar
local completeCount = 0   -- quests in the log that are complete (not yet turned in)
-- quest-related earnings since login (not saved): mob XP/gold of related mobs plus turn-in rewards
local login = { xp = 0, copper = 0, turnedIn = 0, rep = {} }   -- rep: faction -> reputation gained this session
local dbg = {}   -- debug counters for /qmt kills
local function Dbg(k, v) dbg[k] = v == nil and ((dbg[k] or 0) + 1) or v end

-- A quest is counted as completed only on a definite turn-in signal, never just because it left the log (an
-- abandoned quest leaves the log too, and this client's QUEST_TURNED_IN can come late or not at all):
--   1. the game's "<quest> completed." message   2. the QUEST_TURNED_IN event   3. Questie's API, if installed.
-- Whichever arrives first counts it; the others are skipped for the same title.
local titleById = {}     -- questId -> title, from the last scan
-- Titles seen in the quest log since login. This client can deliver a turn-in signal late, even at the next
-- login, so a signal for a quest that hasn't been in the log this session belongs to an earlier one.
local turns = { at = {}, inLog = {} }   -- at: title -> GetTime() it was counted; inLog: the titles seen
local PAIR_WINDOW = 3   -- seconds: a quest leaving the log and a quest reward line "at the same time"
local lastTurnInAt = -100
local reward = { at = -100, used = true }   -- latest quest reward line (Experience gained / Received money)
local left = {}                              -- quests that just left the log and haven't been explained yet

local function CountTurnIn(title, via)
    local now = GetTime()
    -- counted already: a late signal for the same turn-in can follow a minute later
    if turns.at[title] then return end
    if not turns.inLog[title] then
        Dbg("turn-ins skipped (not in the log this session)")
        if db and db.traceLoot then print_("turn-in trace: '" .. tostring(title) .. "' via " .. via .. " skipped, not in the log this session") end
        return
    end
    turns.at[title] = now
    lastTurnInAt = now
    -- a reward line belonging to this turn-in must not be matched with some other quest leaving the log
    if now - reward.at < PAIR_WINDOW then reward.used = true end
    for i = #left, 1, -1 do if left[i].title == title then table.remove(left, i) end end
    login.turnedIn = login.turnedIn + 1
    Dbg("turn-ins")
    if db and db.traceLoot then print_("turn-in trace: '" .. tostring(title) .. "' counted via " .. via) end
end

-- An abandoned quest pays nothing, so a quest leaving the log together with a quest reward line is a turn-in.
-- The two can arrive in either order.
local function TryPair()
    local now = GetTime()
    for i = #left, 1, -1 do if now - left[i].at > PAIR_WINDOW then table.remove(left, i) end end
    if reward.used or now - reward.at > PAIR_WINDOW or #left == 0 then return end
    reward.used = true
    local q = table.remove(left, 1)
    CountTurnIn(q.title, "left the log + reward line")
end

local function QuestLeftLog(title)
    left[#left + 1] = { title = title, at = GetTime() }
    TryPair()
end

local function QuestRewardSeen()
    local now = GetTime()
    reward.at = now
    -- already explained by a turn-in counted a moment ago (e.g. the "completed." message came first)?
    reward.used = now - lastTurnInAt < PAIR_WINDOW
    TryPair()
end

-- Timed quests ("Time Remaining: 01:52:30"): seconds left, or nil when the quest has no time limit.
local questTimers = {}   -- title -> { left = seconds at read time, at = GetTime(), checked = GetTime() }
local function ReadTimeLeft(questId, title)
    if C_QuestLog and C_QuestLog.GetTimeAllowed and questId then
        local total, elapsed = C_QuestLog.GetTimeAllowed(questId)
        if type(total) == "number" and type(elapsed) == "number" and total > 0 then return math.max(0, total - elapsed) end
        return nil
    end
    -- older API: only the selected quest can be asked, and only when some quest is timed at all
    if GetQuestTimers and GetQuestLogTimeLeft and GetNumQuestLogEntries and GetQuestLogTitle and SelectQuestLogEntry then
        if select("#", GetQuestTimers()) == 0 then return nil end
        local old = GetQuestLogSelection and GetQuestLogSelection()
        local left
        for i = 1, GetNumQuestLogEntries() do
            local t, _, _, isHeader, _, _, _, id = GetQuestLogTitle(i)
            if t and not isHeader and ((questId and id == questId) or t == title) then
                SelectQuestLogEntry(i)
                left = GetQuestLogTimeLeft()
                break
            end
        end
        if old then SelectQuestLogEntry(old) end
        return type(left) == "number" and left or nil
    end
end

local function UpdateQuestTimer(questId, title)
    local now = GetTime()
    local t = questTimers[title]
    if t and now - t.checked < 5 then return end
    local ok, left = pcall(ReadTimeLeft, questId, title)
    questTimers[title] = { left = ok and left or nil, at = now, checked = now }
end

-- seconds left on a timed quest, counting down between reads
local function TimeLeft(title)
    local t = questTimers[title]
    if not (t and t.left) then return nil end
    return math.max(0, t.left - (GetTime() - t.at))
end

-- Items that don't come from a corpse or world object: bought, crafted, or taken from the mail, bank or a trade.
-- The window that was open says where. Mail, bank and trade print no loot line, so for those the quest log's
-- item count going up is what tells us.
local WINDOWS = {
    MERCHANT_SHOW = { "merchant", "Vendor" },            MERCHANT_CLOSED = { "merchant" },
    AUCTION_HOUSE_SHOW = { "auction", "Auction House" }, AUCTION_HOUSE_CLOSED = { "auction" },
    MAIL_SHOW = { "mail", "Mailbox", true },             MAIL_CLOSED = { "mail" },
    BANKFRAME_OPENED = { "bank", "Bank", true },         BANKFRAME_CLOSED = { "bank" },
    TRADE_SHOW = { "trade", "Trade", true },             TRADE_CLOSED = { "trade" },
}
local CRAFTED = "Crafted"
local openWindows = {}   -- key -> { label=, silent=, opened=, closed= }
local recentChatItem = {}   -- item name -> GetTime() of its last loot line

local function OnWindowEvent(event)
    local w = WINDOWS[event]
    if not w then return end
    if w[2] then
        openWindows[w[1]] = { label = w[2], silent = w[3], opened = GetTime() }
    elseif openWindows[w[1]] then
        openWindows[w[1]].closed = GetTime()
    end
end

-- The most recently opened window that is still open (or closed a moment ago); silentOnly for mail, bank and trade.
local function WindowSource(silentOnly)
    local best
    local now = GetTime()
    for _, w in pairs(openWindows) do
        if (not w.closed or now - w.closed < 2) and (w.silent or not silentOnly)
            and (not best or w.opened > best.opened) then best = w end
    end
    return best and best.label
end

-- Count an item that arrived from somewhere other than a mob or object.
local function CreditOther(s, src, itemName, link, count)
    s.members[src] = true
    s.other = s.other or {}
    s.other[src] = true
    s.lastActive = GetTime()
    s.started = true
    s.latest = { item = itemName, count = count, mob = src, at = time() }
    local m = Mob(s, src)
    m.items = m.items + count
    m.drops = m.drops + 1
    AddLoot(m, itemName, link, count)
end

-- The quest log's item count went up: when mail, the bank or a trade is open and no loot line named the item, credit that.
local function CheckSilentGain(s, itemName, prev, cur)
    if not prev or cur <= prev then return end
    local src = WindowSource(true)
    if not src then return end
    local at = GetTime()
    C_Timer.After(1, function()   -- give a loot line for the same item time to arrive
        if recentChatItem[itemName] and recentChatItem[itemName] > at - 2 then return end
        if s.active == false then return end
        CreditOther(s, src, itemName, nil, cur - prev)
    end)
end

-- A quest that left the log (turned in or abandoned) moves to the history list, the latest 20 kept.
local function ArchiveSession(title, s)
    s.active = false
    db.history[#db.history + 1] = s
    while #db.history > 20 do table.remove(db.history, 1) end
    if db.quests[title] == s then db.quests[title] = nil end
    pending[title] = nil
end

local function ScanQuests()
    local seen = {}
    local pend = 0
    local log = ReadQuestLog()
    wipe(pendingList)
    wipe(pendingTitles)
    wipe(pendingIds)
    wipe(inProgress)
    wipe(completedQuests)
    completeCount = 0
    for _, q in ipairs(log) do
        titleById[q.questId or 0] = q.title
        turns.inLog[q.title] = true
        -- still in the log well after it was counted: picked up again (a repeatable), so it can count again
        if turns.at[q.title] and GetTime() - turns.at[q.title] > 15 then turns.at[q.title] = nil end
        if q.complete then
            completeCount = completeCount + 1
            local r = QuestRewardXP(q.questId) or 0
            local money = QuestRewardMoney(q.questId)   -- also warms the cache while the quest is still in the log
            completedQuests[#completedQuests + 1] = { title = q.title, zone = q.zone, xp = r, copper = money or 0 }
            pend = pend + r
            if r > 0 then pendingList[#pendingList + 1] = r; pendingTitles[#pendingList] = q.title; pendingIds[#pendingList] = q.questId end
        else
            -- average completion of the objectives: "3/8" counts as 3/8, one without a count as done or not
            local sum, n = 0, 0
            for _, o in ipairs(q.objs) do
                local a, b = (o.text or ""):match("(%d+)%s*/%s*(%d+)")
                a, b = tonumber(a), tonumber(b)
                if a and b and b > 0 then sum = sum + math.min(1, a / b)
                else sum = sum + ((o.finished and o.finished ~= 0) and 1 or 0) end
                n = n + 1
            end
            local r = QuestRewardXP(q.questId) or 0
            if r > 0 then
                inProgress[#inProgress + 1] = { title = q.title, questId = q.questId, xp = r, frac = n > 0 and sum / n or 0, watched = q.watched }
            end
        end
    end
    pendingXP = pend
    for _, q in ipairs(log) do
        local title = q.title
        local objs = {}
        for _, o in ipairs(q.objs) do
            if o.type == "monster" or o.type == "item" or o.type == "object" or o.type == "event" or o.type == "reputation" then   -- "Chest examined", "Rune used" etc. too, so the quest can be focused
                local name = ParseObjective(o.text, o.type)
                if name then objs[#objs + 1] = { type = o.type, name = name, text = o.text } end
            end
        end
        -- objective text the counters can't use ("Speak with X", "Lead Tooga to Torta"), shown in place of the kill/drop line
        local other = {}
        for _, o in ipairs(q.objs) do
            if o.text and o.text ~= "" and not ParseObjective(o.text, o.type) then other[#other + 1] = o.text end
        end
        if #other == 0 and q.text then other[1] = q.text end
        -- a ready-to-turn-in quest can have no countable objective left ("Return to X"); escort and talk quests have no counter at all
        if #objs > 0 or q.complete or #other > 0 then
            seen[title] = true
            local s = db.quests[title]
            if not s or not s.active then
                if s then ArchiveSession(title, s) end
                s = NewSession(title)
                db.quests[title] = s
                Notice("Tracking '" .. title .. "'.")
            end
            -- item counts from the log, to catch items that arrive without a loot line (mail, bank, trade)
            s.have = s.have or {}
            for _, o in ipairs(objs) do
                if o.type == "item" then
                    local cur = tonumber((o.text or ""):match("(%d+)/%d+")) or 0
                    CheckSilentGain(s, o.name, s.have[o.name], cur)
                    s.have[o.name] = cur
                end
            end
            s.objectives = objs
            s.questId = q.questId
            s.zone = q.zone   -- the quest log header it's filed under
            s.otherText = #other > 0 and table.concat(other, "\n") or nil
            s.destination = QuestDestination(q.questId)   -- shown for quests with only text objectives, and once any quest is complete
            UpdateQuestTimer(q.questId, title)
            s.rewardXP = QuestRewardXP(q.questId) or s.rewardXP
            s.rewardMoney = QuestRewardMoney(q.questId) or s.rewardMoney
            s.isObject = s.isObject or {}
            if s.started == nil and s.elapsed > 5 then s.started = true end
            -- knownV 2: also the sources of the quest's required items, so sessions saved before that are read again
            if s.knownV ~= 2 or (not s.known and not s.knownObjs) then
                local k, ko, si = QuestieMobs(q.questId)   -- nil until Questie's DB is ready
                if k or ko or si then s.known, s.knownObjs, s.sourceItems, s.knownV = k, ko, si, 2 end
            end
            for _, o in ipairs(objs) do
                -- with Questie data, ignore "monster" objectives that aren't real mobs
                if o.type == "monster" and (not s.known or s.known[o.name]) then
                    s.members[o.name] = true
                end
            end
            -- mobs that became related (objective text, or Questie data arriving late)
            for name in pairs(pending[title] or {}) do
                if Related(s, name) then Adopt(s, name) end
            end
            s.complete = q.complete and true or false
            if not q.complete and s.completeAt then s.completeAt = nil end
            if q.complete and s.started and not s.completeAt then
                s.completeAt = s.elapsed
                Notice("'" .. title .. "' objectives complete in " .. FormatTime(s.elapsed) .. ".")
            end
        end
    end

    for title, s in pairs(db.quests) do
        if s.active and not seen[title] then
            s.active = false
            QuestLeftLog(title)
            Notice("'" .. title .. "' left your log. Total time in log " .. FormatTime(s.elapsed + (s.idle or 0))
                .. " (active " .. FormatTime(s.elapsed) .. ").")
            ArchiveSession(title, s)
        end
    end
end

local function Debug()
    local t = {}
    print_("Quest Mob Tracker v" .. Version())
    for k, v in pairs(cleuSeen) do t[#t + 1] = k .. "=" .. v end
    table.sort(t)
    print_("Combat log events seen: " .. (#t > 0 and table.concat(t, ", ") or "none"))
    print_("C_QuestLog.GetInfo: " .. tostring(C_QuestLog and C_QuestLog.GetInfo ~= nil)
        .. ", GetQuestLogTitle: " .. tostring(GetQuestLogTitle ~= nil)
        .. ", Questie: " .. tostring(QuestieLoader ~= nil))
    local log = ReadQuestLog()
    print_("Quests read: " .. #log)
    for _, q in ipairs(log) do
        print_(string.format("- %s (id %s) %d objective(s)", tostring(q.title), tostring(q.questId), #q.objs))
        for _, o in ipairs(q.objs) do print_(string.format("    [%s] %s", tostring(o.type), tostring(o.text))) end
    end
end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ACCENT = { 1.0, 0.72, 0.25 }
local W, PAD, MAX_MOBS, MAX_OBJ = 372, 12, 5, 5
local scrollOffset, scrollTitle = 0, nil   -- source list scroll position
local OBJ_H = 14

-- red -> orange -> yellow -> green, the tracker's quest-difficulty colors; green only when complete
local PROGRESS_STOPS = { { 1, 0.20, 0.20 }, { 1, 0.50, 0.15 }, { 1, 0.82, 0.10 }, { 0.40, 1, 0.40 } }
-- red at 0, through orange and yellow, to green at 1
local function ProgressRGB(frac)
    frac = math.min(1, math.max(0, frac))
    if frac >= 1 then local c = PROGRESS_STOPS[4]; return c[1], c[2], c[3] end
    local t = frac * 3                       -- 0..3 over the first three segments
    local i = math.min(3, math.floor(t) + 1)
    local a, b, f = PROGRESS_STOPS[i], PROGRESS_STOPS[i + 1], t - (i - 1)
    return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
end
local function ProgressColor(frac)
    local r, g, b = ProgressRGB(frac)
    return string.format("|cff%02x%02x%02x", math.floor(r * 255), math.floor(g * 255), math.floor(b * 255))
end
-- the level bar's colour for a quest in progress: grey before anything is done, then as ProgressRGB
local function QuestBarRGB(frac)
    if frac <= 0 then return 0.55, 0.56, 0.6 end
    return ProgressRGB(frac)
end
local ROW_H = 18
local picked  -- session currently displayed

-- Inline icon for world-object rows: Questie's own object icon when installed, else a plain box.
local function ObjectIcon()
    local path
    if type(Questie) == "table" then
        -- the icon Questie itself draws for objects (honours its icon options), else its stock object icon
        local used = type(Questie.usedIcons) == "table" and Questie.ICON_TYPE_OBJECT and Questie.usedIcons[Questie.ICON_TYPE_OBJECT]
        path = used or (type(Questie.icons) == "table" and Questie.icons["object"])
    end
    if type(path) ~= "string" then path = "Interface\\Icons\\INV_Box_01" end
    return "|T" .. path .. ":12:12:0:0|t "
end

local function ShortMoney(c)
    c = math.floor(c or 0)
    local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    if g > 0 then return string.format("|cffffd700%dg|r |cffc7c7cf%ds|r", g, s) end
    if s > 0 then return string.format("|cffc7c7cf%ds|r |cffeda55f%dc|r", s, cc) end
    return string.format("|cffeda55f%dc|r", cc)
end

local function Ago(t)
    if not t then return "" end
    local d = time() - t
    if d < 60 then return "" end   -- "just now" is implied
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    return math.floor(d / 3600) .. "h ago"
end

-- coin text with the gold/silver/copper icons, like the game's own item tooltips
-- Reputation standing (1 Hated .. 8 Exalted) per faction name, read from the reputation list. Factions under a
-- collapsed header aren't listed, so what was seen before is kept.
local standingSeen = {}
local function FactionStandings()
    local function Note(name, standing)
        if type(name) == "string" and type(standing) == "number" and standing > 0 then standingSeen[name] = standing end
    end
    if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
        for i = 1, C_Reputation.GetNumFactions() do
            local d = C_Reputation.GetFactionDataByIndex(i)
            if d and not d.isHeader or (d and d.isHeaderWithRep) then Note(d.name, d.reaction) end
        end
    elseif GetNumFactions and GetFactionInfo then
        for i = 1, GetNumFactions() do
            local name, _, standing, _, _, _, _, _, isHeader, _, hasRep = GetFactionInfo(i)
            if not isHeader or hasRep then Note(name, standing) end
        end
    end
    return standingSeen
end
-- the reputation window's bar colours: red for Hated and Hostile, orange Unfriendly, yellow Neutral, green above
local STANDING_COLORS = {
    { r = 0.8, g = 0.3, b = 0.22 }, { r = 0.8, g = 0.3, b = 0.22 }, { r = 0.75, g = 0.27, b = 0 },
    { r = 0.9, g = 0.7, b = 0 }, { r = 0, g = 0.6, b = 0.1 }, { r = 0, g = 0.6, b = 0.1 },
    { r = 0, g = 0.6, b = 0.1 }, { r = 0, g = 0.6, b = 0.1 },
}
local function StandingColor(standing)
    if not standing then return nil end
    local c = type(FACTION_BAR_COLORS) == "table" and FACTION_BAR_COLORS[standing]
    if type(c) == "table" and c.r then return c end
    return STANDING_COLORS[standing]
end

local function CoinText(c)
    c = math.floor((c or 0) + 0.5)
    -- Auctionator's padded format (62 [s] 02 [c]) when it's installed, so the numbers line up with its tooltips
    if Auctionator and Auctionator.Utilities and Auctionator.Utilities.CreatePaddedMoneyString then
        local ok, t = pcall(Auctionator.Utilities.CreatePaddedMoneyString, c)
        if ok and t then return t end
    end
    if GetCoinTextureString then
        local ok, t = pcall(GetCoinTextureString, c)
        if ok and t then return t end
    end
    return ShortMoney(c)
end

-- Per-item worth in copper: vendor sell price (game) and auction price (Auctionator, if installed).
local function ItemWorth(link, name)
    local vendor, ah
    local ref = link or name
    if ref then
        local ok, sell = pcall(function() return select(11, GetItemInfo(ref)) end)
        if ok and type(sell) == "number" then vendor = sell end
    end
    local API = Auctionator and Auctionator.API and Auctionator.API.v1
    if API and link then
        if API.GetAuctionPriceByItemLink then
            local ok, p = pcall(API.GetAuctionPriceByItemLink, "QuestMobTracker", link)
            if ok and type(p) == "number" and p > 0 then ah = p end
        end
    end
    return vendor, ah
end

-- totals over a loot table { [name] = {count=, link=} }: vendor value, and AH value (vendor where no AH data)
local function LootWorth(loot, vendorTotal, ahTotal, haveAH)
    for name, e in pairs(loot or {}) do
        local v, a = ItemWorth(e.link, name)
        vendorTotal = vendorTotal + (v or 0) * e.count
        if a then haveAH = true end
        ahTotal = ahTotal + (a or v or 0) * e.count
    end
    return vendorTotal, ahTotal, haveAH
end

local function Panel(parent, w, h, alpha)
    local f = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(w, h)
    f:SetBackdrop({ bgFile = WHITE })
    f:SetBackdropColor(1, 1, 1, alpha or 0.06)
    return f
end

local function Text(parent, font, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormalSmall")
    t:SetJustifyH(justify or "LEFT")
    return t
end

local Refresh  -- forward declaration
local OpenConfig, RegisterOptions, UpdateMinimapButton -- settings window and its AddOns-options entry, defined further down

local function BuildUI()
    ui = CreateFrame("Frame", "QMTFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    ui:SetSize(W, 300)
    ui:SetPoint("CENTER", UIParent, "CENTER", 400, 100)
    ui:SetMovable(true)
    ui:EnableMouse(true)
    ui:SetClampedToScreen(true)
    ui:RegisterForDrag("LeftButton")
    ui:SetScript("OnDragStart", function(self) if not db.locked then self:StartMoving() end end)
    ui:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        db.pos = { p, rp, x, y }
    end)
    ui:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    ui:SetBackdropColor(0.06, 0.07, 0.09, db.alpha or 0.6)
    ui:SetBackdropBorderColor(0, 0, 0, math.min(1, (db.alpha or 0.6) + 0.2))
    ui:SetScale(db.scale or 0.85)

    -- accent line along the top
    local line = ui:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    line:SetPoint("TOPLEFT", 0, 0); line:SetPoint("TOPRIGHT", 0, 0); line:SetHeight(2)

    -- header
    ui.icon = ui:CreateTexture(nil, "ARTWORK")
    ui.icon:SetSize(22, 22)
    ui.icon:SetPoint("TOPLEFT", PAD, -10)
    ui.icon:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon")
    ui.title = Text(ui, "GameFontNormalLarge")
    ui.title:SetPoint("LEFT", ui.icon, "RIGHT", 8, 0)
    ui.title:SetWidth(W - 150)
    ui.title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    ui.timer = Text(ui, "GameFontHighlight", "RIGHT")
    ui.timer:SetPoint("TOPRIGHT", ui, "TOPRIGHT", -56, -11)
    ui.idle = Text(ui, "GameFontNormalSmall", "RIGHT")
    ui.idle:SetPoint("TOPRIGHT", ui, "TOPRIGHT", -56, -26)
    ui.idle:SetTextColor(0.5, 0.52, 0.58)
    ui.idleHit = CreateFrame("Frame", nil, ui)
    ui.idleHit:SetSize(110, 14)
    ui.idleHit:SetPoint("TOPRIGHT", ui, "TOPRIGHT", -56, -25)
    ui.idleHit:EnableMouse(true)
    ui.idleHit:SetScript("OnEnter", function(self)
        local s = picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Quest accepted")
        if s.acceptedAt then
            GameTooltip:AddLine(date("%A, %d %B %Y  %H:%M", s.acceptedAt), 1, 1, 1)
            local ago = math.max(0, time() - s.acceptedAt)
            local d, h, m = math.floor(ago / 86400), math.floor(ago % 86400 / 3600), math.floor(ago % 3600 / 60)
            GameTooltip:AddLine((d > 0 and (d .. "d ") or "") .. (ago >= 3600 and (h .. "h ") or "") .. m .. "m ago", 0.6, 0.6, 0.6)
        else
            GameTooltip:AddLine("Not recorded (accepted before this was tracked)", 0.6, 0.6, 0.6, true)
        end
        GameTooltip:Show()
    end)
    ui.idleHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- the hover area must not stop the window being dragged from this spot
    ui.idleHit:RegisterForDrag("LeftButton")
    ui.idleHit:SetScript("OnDragStart", function() if not db.locked then ui:StartMoving() end end)
    ui.idleHit:SetScript("OnDragStop", function() ui:GetScript("OnDragStop")(ui) end)
    ui.close = CreateFrame("Button", nil, ui, "UIPanelCloseButton")
    ui.close:SetPoint("TOPRIGHT", 2, 0)
    ui.close:HookScript("OnClick", function() db.hidden = true end)
    ui.gear = CreateFrame("Button", nil, ui)
    ui.gear:SetSize(16, 16)
    ui.gear:SetPoint("TOPRIGHT", ui, "TOPRIGHT", -34, -9)
    ui.gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
    ui.gear:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton")
    ui.gear:GetHighlightTexture():SetAlpha(0.5)
    ui.gear:SetScript("OnClick", function() OpenConfig() end)
    ui.gear:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM"); GameTooltip:AddLine("Settings"); GameTooltip:Show()
    end)
    ui.gear:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- stat tiles
    local labels = { "Kills", "Drops", "XP", "Gold" }
    local tw = (W - PAD * 2 - 6 * 3) / 4
    ui.tiles = {}
    for i, label in ipairs(labels) do
        local t = Panel(ui, tw, 54)
        t:SetPoint("TOPLEFT", PAD + (i - 1) * (tw + 6), -42)
        t.label = Text(t, "GameFontNormalSmall"); t.label:SetPoint("TOPLEFT", 8, -7)
        t.label:SetTextColor(0.62, 0.64, 0.7); t.label:SetText(label)
        t.value = Text(t, "GameFontHighlightLarge"); t.value:SetPoint("TOPLEFT", 8, -20)
        t.sub = Text(t, "GameFontNormalSmall"); t.sub:SetPoint("BOTTOMLEFT", 8, 6)
        t.sub:SetTextColor(0.5, 0.52, 0.58)
        ui.tiles[i] = t
    end
    -- Drops tile tooltip: what we saw drop vs what the quest log says
    ui.tiles[2]:EnableMouse(true)
    ui.tiles[2]:SetScript("OnEnter", function(self)
        local s = picked
        if not s or not self.qmtLog then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Quest items", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("In quest log", tostring(self.qmtLog), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Seen dropping", tostring(self.qmtTracked or 0), 1, 1, 1, 1, 1, 1)
        if self.qmtLog > (self.qmtTracked or 0) then
            GameTooltip:AddLine((self.qmtLog - self.qmtTracked) .. " picked up before tracking or from an unseen source", 0.6, 0.6, 0.6, true)
        end
        GameTooltip:Show()
    end)
    ui.tiles[2]:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- XP tile tooltip: mobs + quest reward = total
    ui.tiles[3]:EnableMouse(true)
    ui.tiles[3]:SetScript("OnEnter", function(self)
        local s = picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Quest XP", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("From mobs", tostring(self.qmtXP or 0), 1, 1, 1, 1, 1, 1)
        if s.rewardXP then
            GameTooltip:AddDoubleLine("Quest reward", tostring(s.rewardXP), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Total so far + reward", tostring((self.qmtXP or 0) + s.rewardXP), 1, 0.82, 0, 1, 0.82, 0)
        else
            GameTooltip:AddLine("Quest reward XP not available", 0.6, 0.6, 0.6)
        end
        GameTooltip:AddDoubleLine("Per hour", string.format("%d", self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    ui.tiles[3]:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Gold tile tooltip: mob gold + quest reward
    ui.tiles[4]:EnableMouse(true)
    ui.tiles[4]:SetScript("OnEnter", function(self)
        local s = picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Quest gold", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("From mobs", CoinText(self.qmtCopper or 0), 1, 1, 1, 1, 1, 1)
        local vt, at, haveAH = 0, 0, false
        for _, m in pairs(s.mobs) do vt, at, haveAH = LootWorth(m.loot, vt, at, haveAH) end
        if vt > 0 or at > 0 then
            GameTooltip:AddDoubleLine("Vendor", CoinText(vt), 1, 0.82, 0, 1, 1, 1)
            if haveAH then GameTooltip:AddDoubleLine("Auction", CoinText(at), 1, 0.82, 0, 1, 1, 1) end
        end
        if s.rewardMoney then
            GameTooltip:AddDoubleLine("Quest reward", CoinText(s.rewardMoney), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Total so far + reward", CoinText((self.qmtCopper or 0) + s.rewardMoney), 1, 0.82, 0, 1, 0.82, 0)
        else
            GameTooltip:AddLine("Quest reward gold not available", 0.6, 0.6, 0.6)
        end
        GameTooltip:AddDoubleLine("Per hour", CoinText(self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    ui.tiles[4]:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- latest find card
    ui.card = Panel(ui, W - PAD * 2, 46, 0.08)
    ui.card:SetPoint("TOPLEFT", PAD, -104)
    local bar = ui.card:CreateTexture(nil, "ARTWORK")
    ui.cardBar = bar   -- gold; green once the quest is complete (set in Refresh)
    bar:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    bar:SetPoint("TOPLEFT"); bar:SetPoint("BOTTOMLEFT"); bar:SetWidth(3)
    ui.cardTitle = Text(ui.card, "GameFontHighlight"); ui.cardTitle:SetPoint("TOPLEFT", 14, -9)
    ui.cardSub = Text(ui.card, "GameFontNormalSmall"); ui.cardSub:SetPoint("TOPLEFT", 14, -26)
    ui.cardSub:SetTextColor(0.62, 0.64, 0.7)
    ui.cardDest = Text(ui.card, "GameFontNormalSmall")   -- "Hand in: ..." under cardSub once a quest is complete
    ui.cardDest:SetTextColor(0.62, 0.64, 0.7); ui.cardDest:SetWordWrap(true); ui.cardDest:Hide()
    ui.cardTimer = Text(ui.card, "GameFontNormalSmall"); ui.cardTimer:SetPoint("TOPLEFT", 14, -9)
    ui.cardTimer:Hide()

    -- objective list (inside the card, above the latest line; positioned in Refresh)
    ui.objFS = {}
    for i = 1, MAX_OBJ do
        local fs = Text(ui.card, "GameFontHighlightSmall")
        fs:SetWidth(W - PAD * 2 - 24)
        ui.objFS[i] = fs
    end

    -- mob table (columns are offsets from the left of the row)
    -- number columns packed to the right so the name column gets the room (right edge at 348)
    local colX = { kills = 172, drops = 208, xp = 246, gold = 290 }
    local colW = { kills = 32, drops = 34, xp = 40, gold = 58 }
    local function Cols(row, header)
        local font = header and "GameFontNormalSmall" or "GameFontHighlightSmall"
        row.name = Text(row, font)
        row.name:SetPoint("LEFT", 0, 0); row.name:SetWidth(166)
        row.name:SetWordWrap(true); row.name:SetMaxLines(2)   -- a long name wraps onto a second line; the row grows to fit (see Refresh)
        row.cols = {}
        for _, k in ipairs({ "kills", "drops", "xp", "gold" }) do
            local fs = Text(row, font, "RIGHT")
            fs:SetPoint("LEFT", colX[k], 0); fs:SetWidth(colW[k])
            row.cols[k] = fs
        end
    end
    ui.headRow = CreateFrame("Frame", nil, ui)
    ui.headRow:SetSize(W - PAD * 2, ROW_H)
    ui.headRow:SetPoint("TOPLEFT", PAD, -158)
    Cols(ui.headRow, true)
    ui.headRow.name:SetText("Source"); ui.headRow.name:SetTextColor(0.62, 0.64, 0.7)
    for k, label in pairs({ kills = "Kills", drops = "Drops", xp = "XP", gold = "Gold" }) do
        ui.headRow.cols[k]:SetText(label); ui.headRow.cols[k]:SetTextColor(0.62, 0.64, 0.7)
    end
    ui.rows = {}
    for i = 1, MAX_MOBS do
        local r = CreateFrame("Frame", nil, ui)
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            local s, name = picked, self.srcName
            if not s or not name then return end
            local m = s.mobs[name]
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(name, 1, 0.82, 0)
            if m then
                local isSpot = s.fishing and s.isObject and s.isObject[name]
                GameTooltip:AddDoubleLine(isSpot and "Catches" or "Kills", tostring(m.kills), 0.7, 0.7, 0.7, 1, 1, 1)
                GameTooltip:AddDoubleLine("Drops", tostring(m.drops), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            local list = {}
            for itemName, e in pairs(m and m.loot or {}) do list[#list + 1] = { name = itemName, e = e } end
            table.sort(list, function(a, b)
                if a.e.count ~= b.e.count then return a.e.count > b.e.count end
                return a.name < b.name
            end)
            if #list == 0 then
                GameTooltip:AddLine("No items recorded yet", 0.6, 0.6, 0.6)
            else
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Items dropped", 0.62, 0.64, 0.7)
                -- laid out like Auctionator's own item tooltip: link, then Vendor / Auction lines
                local hasAuctionator = Auctionator and Auctionator.API and Auctionator.API.v1
                for _, it in ipairs(list) do
                    local v, a = ItemWorth(it.e.link, it.name)
                    local n = it.e.count
                    local suffix = n > 1 and (" |cffffffff(x" .. n .. ")|r") or ""
                    GameTooltip:AddLine(it.e.link or it.name)
                    if v and v > 0 then
                        GameTooltip:AddDoubleLine("Vendor" .. suffix, "|cffffffff" .. CoinText(v * n) .. "|r")
                    end
                    if hasAuctionator then
                        GameTooltip:AddDoubleLine("Auction" .. suffix,
                            "|cffffffff" .. (a and CoinText(a * n) or "Unknown  ") .. "|r")
                    end
                end
                local vt, at, haveAH = LootWorth(m.loot, 0, 0, false)
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Total vendor", "|cffffffff" .. CoinText(vt) .. "|r")
                if haveAH then
                    GameTooltip:AddDoubleLine("Total auction", "|cffffffff" .. CoinText(at) .. "|r")
                end
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetSize(W - PAD * 2, ROW_H)
        r:SetPoint("TOPLEFT", PAD, -158 - ROW_H * i)
        Cols(r, false)
        ui.rows[i] = r
    end
    ui.more = Text(ui, "GameFontNormalSmall"); ui.more:SetTextColor(0.5, 0.52, 0.58)
    ui:EnableMouseWheel(true)
    ui:SetScript("OnMouseWheel", function(_, delta)
        scrollOffset = scrollOffset - delta
        Refresh()
    end)

    -- footer
    ui.foot = Text(ui, "GameFontNormalSmall")
    ui.foot:SetTextColor(0.5, 0.52, 0.58)

    -- level progress bar: [current xp | xp from completed quests | remaining]
    local bw = W - PAD * 2
    ui.xpBar = CreateFrame("Frame", nil, ui)
    ui.xpBar:SetSize(bw, 6)
    ui.xpBar:EnableMouse(true)
    ui.xpBar.bg = ui.xpBar:CreateTexture(nil, "BACKGROUND")
    ui.xpBar.bg:SetAllPoints(); ui.xpBar.bg:SetColorTexture(1, 1, 1, 0.08)
    ui.xpBar.cur = ui.xpBar:CreateTexture(nil, "ARTWORK")
    ui.xpBar.cur:SetColorTexture(0.25, 0.55, 1, 0.95)
    ui.xpBar.cur:SetPoint("TOPLEFT"); ui.xpBar.cur:SetPoint("BOTTOMLEFT")
    ui.xpBar.pend = ui.xpBar:CreateTexture(nil, "ARTWORK")
    ui.xpBar.pend:SetColorTexture(0.3, 0.85, 0.4, 0.95)
    ui.xpBar.pend:SetPoint("TOPLEFT", ui.xpBar.cur, "TOPRIGHT"); ui.xpBar.pend:SetPoint("BOTTOMLEFT", ui.xpBar.cur, "BOTTOMRIGHT")
    ui.xpBar.mine = ui.xpBar:CreateTexture(nil, "ARTWORK", nil, 1)   -- the shown quest's share of the green, when it's complete
    ui.xpBar.mine:SetColorTexture(0.6, 1, 0.65, 0.95)
    ui.xpBar.mine:Hide()
    ui.xpBar.prog = {}   -- one per quest in progress, after the green: its reward, coloured by how far along it is
    ui.xpBar.div = {}
    local function ShowXPTooltip(self)
        local xp, mx = UnitXP("player"), UnitXPMax("player")
        if not mx or mx <= 0 then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Level " .. (UnitLevel("player") or "?") .. " progress", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("Current", string.format("%d / %d (%.0f%%)", xp, mx, xp / mx * 100), 0.4, 0.7, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Completed quests", string.format("+%d (%.0f%%)", pendingXP, pendingXP / mx * 100), 0.4, 0.9, 0.5, 1, 1, 1)
        if #completedQuests > 0 then
            if IsShiftKeyDown() then
                -- the completed quests by zone, in quest log order, with what each one pays
                local lastZone
                GameTooltip:AddLine(" ")
                for _, c in ipairs(completedQuests) do
                    local zone = c.zone or "Other"
                    if zone ~= lastZone then
                        GameTooltip:AddLine(zone, 0.62, 0.64, 0.7)
                        lastZone = zone
                    end
                    local reward = {}
                    if c.xp > 0 then reward[#reward + 1] = "+" .. c.xp .. " XP" end
                    if c.copper > 0 then reward[#reward + 1] = CoinText(c.copper) end
                    GameTooltip:AddDoubleLine("  " .. c.title, #reward > 0 and table.concat(reward, "   ") or "-", 0.85, 0.85, 0.85, 0.4, 0.9, 0.5)
                end
                GameTooltip:AddLine(" ")
            end
        end
        GameTooltip:AddDoubleLine("After turn-ins", string.format("%d / %d", xp + pendingXP, mx), 0.7, 0.7, 0.7, 1, 1, 1)
        if focusXP > 0 then
            GameTooltip:AddDoubleLine("If shown quest is done", string.format("+%d -> %d / %d", focusXP, xp + pendingXP + focusXP, mx), 0.7, 0.7, 0.7, 1, 1, 1)
        end
        if trackedXP > focusXP then
            GameTooltip:AddDoubleLine("If all quests on the bar are done", string.format("+%d -> %d / %d", trackedXP, xp + pendingXP + trackedXP, mx), 0.7, 0.7, 0.7, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("Remaining", tostring(math.max(0, mx - xp - pendingXP)), 0.7, 0.7, 0.7, 1, 1, 1)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("This session (quest related)", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("Quests completed", string.format("%d (%d turned in)", completeCount + login.turnedIn, login.turnedIn), 0.7, 0.7, 0.7, 1, 1, 1)
        GameTooltip:AddDoubleLine("XP earned", tostring(login.xp), 0.7, 0.7, 0.7, 1, 1, 1)
        GameTooltip:AddDoubleLine("Gold earned", CoinText(login.copper), 0.7, 0.7, 0.7, 1, 1, 1)
        local factions = {}
        for name in pairs(login.rep) do factions[#factions + 1] = name end
        if #factions == 0 then
            GameTooltip:AddDoubleLine("Reputation gained", "none yet", 0.7, 0.7, 0.7, 0.5, 0.52, 0.58)
        else
            table.sort(factions, function(a, b)
                if login.rep[a] ~= login.rep[b] then return login.rep[a] > login.rep[b] end
                return a < b
            end)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Reputation gained", 1, 0.82, 0)
            local standings = FactionStandings()
            for _, name in ipairs(factions) do
                local v = login.rep[name]
                local c = StandingColor(standings[name])
                local text = (v >= 0 and "+" or "") .. v
                if c then
                    GameTooltip:AddDoubleLine(name, text, c.r, c.g, c.b, c.r, c.g, c.b)
                else   -- standing unknown (its header is collapsed in the reputation window)
                    GameTooltip:AddDoubleLine(name, text, 0.7, 0.7, 0.7, v >= 0 and 0.4 or 1, v >= 0 and 0.9 or 0.4, v >= 0 and 0.5 or 0.4)
                end
            end
        end
        local hintShift = #completedQuests > 0 and not IsShiftKeyDown()
        local hintAlt = self.segs and #self.segs > 0
        if hintShift or hintAlt then GameTooltip:AddLine(" ") end
        if hintShift then GameTooltip:AddLine("Hold Shift to list the completed quests", 0.5, 0.52, 0.58) end
        if hintAlt then
            GameTooltip:AddLine("Hold Alt over a quest's part of the bar for its details", 0.5, 0.52, 0.58)
            GameTooltip:AddLine("Right-click a quest's part to open it in the quest log", 0.5, 0.52, 0.58)
        end
        GameTooltip:Show()
    end
    -- the quest share (segment) of the bar under the cursor
    local function SegmentAt(self)
        local segs = self.segs
        if not segs or not GetCursorPosition then return end
        local cx = GetCursorPosition()
        local left, scale = self:GetLeft(), self:GetEffectiveScale()
        if type(cx) ~= "number" or type(left) ~= "number" or type(scale) ~= "number" or scale <= 0 then return end
        local x = cx / scale - left
        for i, g in ipairs(segs) do
            if x >= g.x0 and x < g.x1 then return i, g end
        end
    end
    -- Alt tooltip: one quest's details
    local function ShowSegmentTooltip(self, g)
        local s = db.quests[g.title]
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(g.title, 1, 0.82, 0)
        if s and s.zone then GameTooltip:AddLine(s.zone, 0.62, 0.64, 0.7) end
        if g.progress then
            local r, gr, b = QuestBarRGB(g.frac or 0)
            GameTooltip:AddLine(string.format("In progress: %d%% done", math.floor((g.frac or 0) * 100 + 0.5)), r, gr, b)
        else
            GameTooltip:AddLine("Complete, ready to hand in", 0.4, 0.9, 0.5)
        end
        if s and s.complete and s.destination then GameTooltip:AddLine("Hand in: " .. s.destination, 0.85, 0.85, 0.85, true) end
        local desc = QuestDescription(g.questId or (s and s.questId))
        if desc then
            desc = desc:gsub("%s+", " ")
            if #desc > 320 then desc = desc:sub(1, 320):gsub("%s+%S*$", "") .. "..." end   -- the first few lines
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(desc, 0.75, 0.72, 0.62, true)
            GameTooltip:AddLine(" ")
        end
        if s then
            for _, o in ipairs(s.objectives or {}) do
                local a, b = (o.text or ""):match("(%d+)%s*/%s*(%d+)")
                local done = s.complete or (a and tonumber(a) >= tonumber(b))
                GameTooltip:AddLine("  " .. (o.text or o.name or ""), done and 0.4 or 0.85, done and 0.9 or 0.85, done and 0.5 or 0.85, true)
            end
            if s.otherText and not s.complete then GameTooltip:AddLine(s.otherText, 0.85, 0.85, 0.85, true) end
        end
        local reward = {}
        if (g.xp or 0) > 0 then reward[#reward + 1] = "+" .. g.xp .. " XP" end
        local money = s and s.rewardMoney or 0
        if money > 0 then reward[#reward + 1] = CoinText(money) end
        if #reward > 0 then GameTooltip:AddDoubleLine("Reward", table.concat(reward, "   "), 0.7, 0.7, 0.7, 0.4, 0.9, 0.5) end
        GameTooltip:AddLine(" ")
        if g.shown then
            GameTooltip:AddLine("Shown in the window", 0.5, 0.52, 0.58)
        else
            GameTooltip:AddLine("Alt-click to focus this quest", 0.5, 0.52, 0.58)
        end
        GameTooltip:AddLine("Right-click to open it in the quest log", 0.5, 0.52, 0.58)
        GameTooltip:Show()
    end
    -- focus a quest from the bar: the game's tracker focus, or the /qmt focus lock if one is set
    local function FocusQuest(title)
        local s = db.quests[title]
        local id = s and s.questId
        if db.focus and db.focus ~= "" then
            db.focus = title
        elseif id and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
            C_SuperTrack.SetSuperTrackedQuestID(id)
        elseif id and SetSuperTrackedQuestID then
            SetSuperTrackedQuestID(id)
        else
            db.focus = title
        end
        Refresh()
    end
    -- open the quest log on a quest. Forever's log lives on the world map, and opening it there from addon code taints
    -- the map, so select the quest and open the map to it (as Questie does); a standalone log is opened and scrolled.
    local function OpenQuestInLog(questId)
        if not questId then return end
        if InCombatLockdown and InCombatLockdown() then print_("Can't open the quest log in combat."); return end
        if InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() then
            print_("Can't open the quest log from an addon in controller mode."); return
        end
        local forever = WOW_PROJECT_CAMELOT and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
        local logFrame = QuestLogExFrame or ClassicQuestLog or QuestLogFrame
        if forever and C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(questId)
            local map = GetQuestUiMapID and GetQuestUiMapID(questId)
            if (not map or map == 0) and C_QuestLog.GetNextWaypoint then map = C_QuestLog.GetNextWaypoint(questId) end
            if (not map or map == 0) and C_Map and C_Map.GetBestMapForUnit then map = C_Map.GetBestMapForUnit("player") end
            if not map or map == 0 then return end
            if C_Map and C_Map.OpenWorldMap then C_Map.OpenWorldMap(map)
            elseif WorldMapFrame then WorldMapFrame:Show(); WorldMapFrame:SetMapID(map) end
        elseif QuestMapFrame_OpenToQuestDetails and not logFrame then
            QuestMapFrame_OpenToQuestDetails(questId)
        elseif logFrame then
            local index = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questId))
                or (GetQuestLogIndexByID and GetQuestLogIndexByID(questId))
            if not index or index == 0 then return end
            if SelectQuestLogEntry then SelectQuestLogEntry(index) end
            if QuestLog_SetSelection then pcall(QuestLog_SetSelection, index) end
            local bar = (QuestLogListScrollFrame and QuestLogListScrollFrame.ScrollBar) or QuestLogListScrollFrameScrollBar
            if bar and bar.GetValueStep then
                local step = bar:GetValueStep()
                bar:SetValue(math.max(0, index * step - step * 3))   -- a few lines of context above it
            end
            if not logFrame:IsShown() then ShowUIPanel(logFrame) end
            if QuestLog_UpdateQuestDetails then pcall(QuestLog_UpdateQuestDetails) end
            if QuestLog_Update then pcall(QuestLog_Update) end
        end
    end
    local function ShowBarTooltip(self)
        local _, g
        if IsAltKeyDown and IsAltKeyDown() then _, g = SegmentAt(self) end
        if g then ShowSegmentTooltip(self, g) else ShowXPTooltip(self) end
    end
    ui.xpBar:SetScript("OnEnter", function(self)
        self.qmtHover, self.qmtShift = true, IsShiftKeyDown() and true or false
        self.qmtSeg = (IsAltKeyDown and IsAltKeyDown()) and SegmentAt(self) or nil
        ShowBarTooltip(self)
    end)
    ui.xpBar:SetScript("OnLeave", function(self) self.qmtHover = false; GameTooltip:Hide() end)
    -- pressing or releasing Shift or Alt while hovering switches tooltips; with Alt, so does moving to another quest's share.
    -- Checked every frame while hovered: MODIFIER_STATE_CHANGED isn't reliably delivered on this client.
    ui.xpBar:SetScript("OnUpdate", function(self)
        if not self.qmtHover then return end
        local shift = IsShiftKeyDown() and true or false
        local seg = (IsAltKeyDown and IsAltKeyDown()) and SegmentAt(self) or nil
        if shift ~= self.qmtShift or seg ~= self.qmtSeg then
            self.qmtShift, self.qmtSeg = shift, seg
            ShowBarTooltip(self)
        end
    end)
    -- Alt-click a quest's share to focus it
    ui.xpBar:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then   -- right-click a quest's share to open it in the quest log
            local _, g = SegmentAt(self)
            if g then OpenQuestInLog(g.questId) end
            return
        end
        if button ~= "LeftButton" or not (IsAltKeyDown and IsAltKeyDown()) then return end
        local _, g = SegmentAt(self)
        if g and not g.shown then
            FocusQuest(g.title)
            self.qmtSeg = nil   -- redraw the tooltip on the next frame
        end
    end)

    if db.pos then
        ui:ClearAllPoints()
        ui:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
    end
    if db.hidden then ui:Hide() end
end

-- all mobs we associate with this quest (matched + Questie-listed)
local function QuestMobNames(s)
    local set, names = {}, {}
    for name in pairs(s.members) do set[name] = true end
    if s.known then for name in pairs(s.known) do set[name] = true end end
    if s.knownObjs then for name in pairs(s.knownObjs) do set[name] = true end end
    for name in pairs(set) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        -- most drops first, then most kills
        local ma, mb = s.mobs[a] or {}, s.mobs[b] or {}
        local ia, ib = ma.items or 0, mb.items or 0
        if ia ~= ib then return ia > ib end
        local da, db_ = ma.drops or 0, mb.drops or 0
        if da ~= db_ then return da > db_ end
        local ka, kb = ma.kills or 0, mb.kills or 0
        if ka ~= kb then return ka > kb end
        return a < b
    end)
    return names
end

local function SuperTrackedId()
    if C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID then return C_SuperTrack.GetSuperTrackedQuestID() end
    if GetSuperTrackedQuestID then return GetSuperTrackedQuestID() end
end

-- Questie's tracker setting "Only Show Quests In Current Zone": read, and switched from our settings or /qmt zone.
local function QuestieProfile()
    return Questie and type(Questie.db) == "table" and type(Questie.db.profile) == "table" and Questie.db.profile or nil
end
-- On in Questie, or on but paused by us in a zone without any of your quests (see UpdateZonePause)
local function QuestieZoneOnly()
    local p = QuestieProfile()
    return p and (p.trackerShowOnlyCurrentZoneQuests or (db and db.zoneOnlyPaused)) and true or false
end
local function UpdateQuestieTracker()
    pcall(function()   -- what Questie's own checkbox does after changing it
        local T = QuestieLoader:ImportModule("QuestieTracker")
        if T and T.Update then T:Update() end
    end)
end
-- Questie's own rule for its "current zone" filter: a quest filed under another zone still belongs here when one of
-- its open objectives is here, or, once complete, its hand-in. False when Questie doesn't know the quest.
local function QuestieWorkHere(questId, complete, zoneId)
    local AQ = QuestieLoader:ImportModule("ActiveQuests")
    local a = AQ and AQ.Get and AQ.Get(questId)
    local quest = a and a.quest
    if type(quest) ~= "table" then return false end
    if quest.zoneOrSort == zoneId then return true, "Questie files it under this zone" end
    local function SpawnsHere(list)
        for _, sp in pairs(list or {}) do
            if type(sp) == "table" and sp.Spawns and sp.Spawns[zoneId] then return true end
        end
    end
    if complete then
        local DB = QuestieLoader:ImportModule("QuestieDB")
        local fin = quest.Finisher or {}
        for _, kind in ipairs({ { fin.NPC, DB and DB.GetNPC }, { fin.GameObject, DB and DB.GetObject } }) do
            for _, id in ipairs(kind[1] or {}) do
                local e = kind[2] and kind[2](DB, id)
                if e and e.spawns and e.spawns[zoneId] then return true, "its hand-in (" .. tostring(e.name or id) .. ") is here" end
            end
        end
    else
        for _, o in pairs(quest.Objectives or {}) do
            if not o.Completed and SpawnsHere(o.spawnList) then return true, "an open objective is here" end
        end
        for _, o in pairs(quest.SpecialObjectives or {}) do
            if not o.Completed and SpawnsHere(o.spawnList) then return true, "an open objective is here" end
        end
    end
    return false
end

-- the quests in the log that Questie's zone filter would keep in the zone you're in: filed under it, or with work there
local function QuestsHere()
    local out = {}
    local zone = GetRealZoneText and GetRealZoneText()
    if not zone or zone == "" then return out end
    local ok, zoneId = pcall(function() return QuestieLoader:ImportModule("QuestiePlayer"):GetCurrentZoneId() end)
    if not ok or zoneId == 0 then zoneId = nil end
    for _, q in ipairs(ReadQuestLog()) do
        if q.questId then
            local here = q.zone == zone
            if here then q.why = "filed under this zone" end
            if not here and zoneId then
                local ok2, r, why = pcall(QuestieWorkHere, q.questId, q.complete, zoneId)
                here = ok2 and r
                q.why = ok2 and why or (not ok2 and ("error: " .. tostring(r))) or nil
            end
            if here then out[#out + 1] = q end
        end
    end
    return out
end
local function Watched(questId)
    if not (C_QuestLog and C_QuestLog.GetQuestWatchType) then return true end
    return C_QuestLog.GetQuestWatchType(questId) ~= nil
end

-- "Track every quest in the zone": works with or without Questie. Every quest of the zone you're in gets a watch
-- (plus, with Questie, quests from other zones with work there). Quests it tracked are untracked again once you're
-- in a zone they don't belong to; quests you tracked yourself are left alone unless the game's limit on tracked
-- quests leaves no room for this zone's (then the lowest-level ones go first, never the focused quest).
-- zt.fullWarned: the zone we last said was over the limit, so it's said once per visit
-- zt.watchCap: how many quests the client lets you track, once it has refused one
-- zt.stripped: the zone whose arrival last untracked other zones' quests: once per visit, so you can still track one by hand
local zt = {}
local function TrackZoneQuests()
    if not (db and db.trackZoneQuests) then return end
    if not (C_QuestLog and C_QuestLog.AddQuestWatch and C_QuestLog.GetQuestWatchType) then return end
    local zone = GetRealZoneText and GetRealZoneText()
    if not zone or zone == "" then return end   -- still loading
    local inLog, log = {}, ReadQuestLog()
    if #log == 0 then return end   -- the log can read empty while loading: don't forget anything then
    for _, q in ipairs(log) do if q.questId then inLog[q.questId] = true end end
    db.autoTracked = db.autoTracked or {}
    local auto, here, list = db.autoTracked, {}, QuestsHere()
    for _, q in ipairs(list) do here[q.questId] = true end
    -- untrack the last zone's quests first: the game caps how many quests can be watched
    local focused = SuperTrackedId()
    for id in pairs(auto) do
        if not inLog[id] or not Watched(id) then
            auto[id] = nil   -- handed in, abandoned, or untracked by you
        elseif not here[id] and id ~= focused then   -- the focused quest stays tracked on the way to its zone
            if C_QuestLog.RemoveQuestWatch then pcall(C_QuestLog.RemoveQuestWatch, id) end
            auto[id] = nil
        end
    end
    -- "Untrack quests from other zones": on arriving, untrack every quest that isn't this zone's, tracked by hand or
    -- not, except the focused one. Once per visit, so a quest you track by hand afterwards stays.
    if db.untrackOtherZones and zt.stripped ~= zone and C_QuestLog.RemoveQuestWatch then
        zt.stripped = zone
        local n = 0
        for _, q in ipairs(log) do
            if q.questId and not here[q.questId] and q.questId ~= focused and Watched(q.questId) then
                pcall(C_QuestLog.RemoveQuestWatch, q.questId)
                if not Watched(q.questId) then auto[q.questId] = nil; n = n + 1 end
            end
        end
        if n > 0 then Notice(string.format("Untracked %d quest%s from other zones.", n, n == 1 and "" or "s")) end
    end
    local Count = C_QuestLog.GetNumQuestWatches
    local function Full()
        local max = type(MAX_WATCHABLE_QUESTS) == "number" and MAX_WATCHABLE_QUESTS or zt.watchCap
        if max and Count then return Count() >= max end
        return not Count and zt.fullWarned == zone   -- can't count: don't retry in a zone already found full
    end
    -- add this zone's quests until the list is full; each refused add puts an error on screen, so stop at the first
    local function AddAll()
        local left = {}
        for _, q in ipairs(list) do
            if not Watched(q.questId) then
                if #left > 0 or Full() then
                    left[#left + 1] = q
                else
                    pcall(C_QuestLog.AddQuestWatch, q.questId)
                    if Watched(q.questId) then
                        auto[q.questId] = true
                    else
                        left[#left + 1] = q
                        if Count then zt.watchCap = Count() end   -- the client's limit, learned from its refusal
                    end
                end
            end
        end
        return left
    end
    local left = AddAll()
    if #left == 0 then zt.fullWarned = nil; return end
    -- full: make room by untracking other zones' quests, lowest level first, only as many as this zone needs.
    -- The focused quest is never untracked.
    local others = {}
    for _, q in ipairs(log) do
        if q.questId and not here[q.questId] and q.questId ~= focused and Watched(q.questId) then others[#others + 1] = q end
    end
    table.sort(others, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
        return a.title < b.title
    end)
    local dropped = {}
    for i = 1, math.min(#left, #others) do
        local q = others[i]
        if C_QuestLog.RemoveQuestWatch then pcall(C_QuestLog.RemoveQuestWatch, q.questId) end
        if not Watched(q.questId) then
            auto[q.questId] = nil
            dropped[#dropped + 1] = q.level and string.format("%s (%d)", q.title, q.level) or q.title
        end
    end
    if #dropped > 0 then
        left = AddAll()
        print_("Untracked to make room for this zone's quests: " .. table.concat(dropped, ", ") .. ".")
    end
    if #left > 0 and zt.fullWarned ~= zone then
        zt.fullWarned = zone
        print_(string.format("%d of this zone's quests couldn't be tracked: the game's limit on tracked quests is "
            .. "reached.", #left))
    elseif #left == 0 then
        zt.fullWarned = nil
    end
end

-- Questie's zone filter leaves its tracker empty in a zone with none of your tracked quests, like a capital city.
-- There the filter is switched off, so every quest shows, and back on in the next zone that has one.
-- /qmt zonedebug: what zone tracking sees, and what happens when it tracks this zone's quests
local function ZoneDebug()
    local W = C_QuestLog or {}
    print_(string.format("Zone: %s (sub: %s)  track zone quests: %s  this zone only: %s  paused: %s",
        tostring(GetRealZoneText and GetRealZoneText()), tostring(GetSubZoneText and GetSubZoneText()),
        tostring(db.trackZoneQuests), tostring(QuestieZoneOnly()), tostring(db.zoneOnlyPaused)))
    print_(string.format("Watched: %s  AddQuestWatch: %s  RemoveQuestWatch: %s  focused: %s",
        tostring(W.GetNumQuestWatches and W.GetNumQuestWatches()), tostring(W.AddQuestWatch ~= nil),
        tostring(W.RemoveQuestWatch ~= nil), tostring((SuperTrackedId()))))
    local here, why = {}, {}
    for _, q in ipairs(QuestsHere()) do here[q.questId] = true; why[q.questId] = q.why end
    local focused = SuperTrackedId()
    for _, q in ipairs(ReadQuestLog()) do
        if here[q.questId] and q.zone ~= (GetRealZoneText and GetRealZoneText()) then
            print_(string.format("  %s [%s] under %q counts as here: %s", q.title, tostring(q.questId), tostring(q.zone),
                tostring(why[q.questId] or "?")))
        elseif not here[q.questId] and Watched(q.questId) then
            print_(string.format("  %s [%s] under %q is tracked from another zone%s%s", q.title, tostring(q.questId),
                tostring(q.zone), q.questId == focused and " (focused)" or "",
                db.autoTracked and db.autoTracked[q.questId] and " (auto)" or ""))
        end
    end
    for _, q in ipairs(ReadQuestLog()) do
        if here[q.questId] or q.zone == (GetRealZoneText and GetRealZoneText()) then
            local before = W.GetQuestWatchType and W.GetQuestWatchType(q.questId)
            local ok, err = true, nil
            if before == nil and W.AddQuestWatch then ok, err = pcall(W.AddQuestWatch, q.questId) end
            local after = W.GetQuestWatchType and W.GetQuestWatchType(q.questId)
            print_(string.format("  %s [%s] under %q  here: %s  watch: %s -> %s%s%s", q.title, tostring(q.questId),
                tostring(q.zone), tostring(here[q.questId] or false), tostring(before), tostring(after),
                db.autoTracked and db.autoTracked[q.questId] and "  (auto)" or "", ok and "" or ("  error: " .. tostring(err))))
        end
    end
end

-- "Show all quests in towns", on unless turned off in settings
local function PauseInEmptyZones()
    return db.pauseInTown ~= false
end
local function UpdateZonePause()
    local p = QuestieProfile()
    if not p then return end
    if not QuestieZoneOnly() then db.zoneOnlyPaused = nil; return end
    local any = not PauseInEmptyZones()   -- turned off: always filter, ending any pause
    if not any then
        for _, q in ipairs(QuestsHere()) do
            if Watched(q.questId) then any = true; break end
        end
    end
    if p.trackerShowOnlyCurrentZoneQuests ~= any then
        p.trackerShowOnlyCurrentZoneQuests = any
        db.zoneOnlyPaused = (not any) or nil
        UpdateQuestieTracker()
    end
end

local function UpdateZone()
    if db.turnInRun then pcall(zt.RunUpdate); return end   -- zone tracking waits until the run is over
    pcall(TrackZoneQuests)
    pcall(UpdateZonePause)
end

-- quest log updates come in bursts: look at the zone once they settle
local zoneUpdateDue
local function UpdateZoneSoon()
    if zoneUpdateDue or not (QuestieZoneOnly() or db.trackZoneQuests or db.turnInRun) then return end
    zoneUpdateDue = true
    C_Timer.After(1, function() zoneUpdateDue = nil; UpdateZone() end)
end

local function SetQuestieZoneOnly(on)
    local p = QuestieProfile()
    if not p then return false end
    p.trackerShowOnlyCurrentZoneQuests = on and true or false
    db.zoneOnlyPaused = nil
    if on then UpdateZone() end
    UpdateQuestieTracker()
    return true
end

-- Turn-in run (/qmt turnins): every completed quest in the log is tracked and every one in progress untracked, from
-- all zones, so the tracker lists only hand-ins. Questie's "current zone only" filter is off meanwhile. Quests that
-- complete during the run are tracked as they do. The run ends by itself once nothing is left to hand in, or with
-- /qmt turnins again: then the quests you had tracked come back and zone tracking takes over again.
-- Returns how many quests it tracked and how many the game's limit kept out.
function zt.RunUpdate(starting)
    local run = db.turnInRun
    if not run then return 0, 0 end
    local log = ReadQuestLog()
    if #log == 0 then return 0, 0 end   -- the log can read empty while loading
    local W = C_QuestLog
    run.added = run.added or {}
    if starting then   -- untrack first: the game caps how many quests can be watched
        for _, q in ipairs(log) do
            if q.questId and not q.complete and Watched(q.questId) then pcall(W.RemoveQuestWatch, q.questId) end
        end
    end
    local done, n, refused = 0, 0, 0
    for _, q in ipairs(log) do
        if q.questId and q.complete then
            done = done + 1
            -- each one only once, so a quest you untrack yourself stays untracked; after one refusal, stop trying
            -- until a hand-in makes room (each refused add puts an error on screen)
            if not run.added[q.questId] and not Watched(q.questId) and refused == 0 then
                pcall(W.AddQuestWatch, q.questId)
            end
            if Watched(q.questId) then
                if not run.added[q.questId] then n = n + 1 end
                run.added[q.questId] = true
            elseif not run.added[q.questId] then
                refused = refused + 1
            end
        end
    end
    if done == 0 and not starting then zt.EndRun("Turn-in run done: nothing left to hand in.") end
    return n, refused
end

function zt.StartRun()
    local W = C_QuestLog
    if not (W and W.AddQuestWatch and W.RemoveQuestWatch and W.GetQuestWatchType) then
        print_("Turn-in runs need the game's quest tracking functions, which this client doesn't have."); return
    end
    local any, tracked = false, {}
    for _, q in ipairs(ReadQuestLog()) do
        if q.questId then
            if q.complete then any = true elseif Watched(q.questId) then tracked[#tracked + 1] = q.questId end
        end
    end
    if not any then print_("No completed quests in your log to hand in."); return end
    db.turnInRun = { tracked = tracked, zoneOnly = QuestieZoneOnly(), added = {} }
    local p = QuestieProfile()
    if p and db.turnInRun.zoneOnly then
        p.trackerShowOnlyCurrentZoneQuests = false
        db.zoneOnlyPaused = nil
    end
    local n, refused = zt.RunUpdate(true)
    UpdateQuestieTracker()
    print_(string.format("Turn-in run: tracking %d completed quest%s, untracked %d in progress. /qmt turnins again to stop.",
        n, n == 1 and "" or "s", #tracked))
    if refused > 0 then
        print_(string.format("%d more couldn't be tracked: the game's limit on tracked quests is reached. They're added as you hand others in.", refused))
    end
end

function zt.EndRun(msg)
    local run = db.turnInRun
    if not run then return end
    db.turnInRun = nil
    local W, inLog = C_QuestLog, {}
    for _, q in ipairs(ReadQuestLog()) do if q.questId then inLog[q.questId] = true end end
    -- back to how it was: the run's quests untracked, yours tracked again
    for id in pairs(run.added or {}) do
        if inLog[id] and Watched(id) then pcall(W.RemoveQuestWatch, id) end
    end
    for _, id in ipairs(run.tracked or {}) do
        if inLog[id] and not Watched(id) then
            pcall(W.AddQuestWatch, id)
            if not Watched(id) then break end   -- the game's limit: the rest stay untracked
        end
    end
    local p = QuestieProfile()
    if p and run.zoneOnly then p.trackerShowOnlyCurrentZoneQuests = true end
    UpdateZone()
    UpdateQuestieTracker()
    if msg then print_(msg) end
end

-- With Questie's tracker on current zone only, a quest filed under the zone you're in (its quest log header)
local function InCurrentZone(s)
    local zone = GetRealZoneText and GetRealZoneText()
    return zone and zone ~= "" and s.zone == zone
end

-- Which quest are we "currently working on"?
--   1. /qmt focus <name> override
--   2. the quest focused in the game's tracker
--   3. the mob you have targeted belongs to a quest in your log
--   4. a quest whose mob you killed / looted in the last 5 minutes (most recent wins)
--   5. the most recently active one, else first alphabetically
local function PickQuest(list)
    if db.focus and db.focus ~= "" then
        local f = db.focus:lower()
        for _, s in ipairs(list) do
            if s.title:lower():find(f, 1, true) then return s end
        end
    end
    local now = GetTime()
    -- the quest focused in the game's tracker stays on show, whatever else you kill or loot
    local st = SuperTrackedId()
    if st and st ~= 0 then
        for _, s in ipairs(list) do
            if s.questId == st then return s end
        end
    end
    -- targeting a mob that belongs to a quest in the log: focus that quest
    local target = UnitExists("target") and not UnitIsPlayer("target") and UName("target")
    if target then
        local hits = {}
        for _, s in ipairs(list) do
            if s.members[target] or (s.known and s.known[target]) then hits[#hits + 1] = s end
        end
        if #hits > 0 then
            local pick = hits[1]
            for _, s in ipairs(hits) do
                if s.lastActive and (not pick.lastActive or s.lastActive > pick.lastActive) then pick = s end
            end
            if not pick.lastActive then
                for _, s in ipairs(hits) do if s.questId == st then pick = s end end
            end
            pick.lastActive = now   -- stays focused for a while after you drop the target
            return pick
        end
    end
    local best
    for _, s in ipairs(list) do
        if s.lastActive and (not best or s.lastActive > best.lastActive) then best = s end
    end
    if best and now - best.lastActive < 300 then return best end
    -- nothing going on: with Questie showing only this zone's quests, show one of those too
    if QuestieZoneOnly() then
        local here
        for _, s in ipairs(list) do
            if InCurrentZone(s) and (not here or (s.lastActive or 0) > (here.lastActive or 0)
                or ((s.lastActive or 0) == (here.lastActive or 0) and s.title < here.title)) then here = s end
        end
        if here then return here end
    end
    if best then return best end
    table.sort(list, function(a, b) return a.title < b.title end)
    return list[1]
end

Refresh = function()
    if not ui or not ui:IsShown() or not db then return end
    local list = ActiveSessions()
    local s = PickQuest(list)
    picked = s

    local rowsShown = 0
    local barColor = (s and s.complete) and PROGRESS_STOPS[4] or ACCENT   -- green once the quest is complete
    ui.cardBar:SetColorTexture(barColor[1], barColor[2], barColor[3], 1)
    local objectiveText = false   -- card shows the quest's objective text instead of kill/drop lines
    if not s then
        ui.title:SetText("Quest Mob Tracker")
        ui.timer:SetText("")
        ui.idle:SetText("")
        ui.tiles[1].label:SetText("Kills"); ui.headRow.cols.kills:SetText("Kills")
        for _, t in ipairs(ui.tiles) do t.value:SetText("-"); t.sub:SetText("") end
        ui.cardTitle:SetText("No tracked quest")
        ui.cardSub:SetText("Needs a quest with kill, item or object objectives")
        ui.foot:SetText("")
    else
        local names = QuestMobNames(s)
        local hasItem = false
        for _, o in ipairs(s.objectives) do if o.type == "item" then hasItem = true end end

        local kills, drops, items, xp, copper = 0, 0, 0, 0, 0
        for _, name in ipairs(names) do
            local m = s.mobs[name]
            if m then
                kills = kills + m.kills; drops = drops + m.drops; items = items + m.items
                xp = xp + m.xp; copper = copper + m.copper
            end
        end
        local hours = math.max(s.elapsed, 60) / 3600

        ui.title:SetText(s.title)
        ui.timer:SetText((s.completeAt and "|cff66ff66done|r  " or "") .. FormatTime(s.elapsed))
        ui.idle:SetText((s.started and "idle " or "in log ") .. FormatTime(s.idle))

        local T = ui.tiles
        ui.headRow.cols.kills:SetText(s.fishing and "Catch" or "Kills")
        T[1].label:SetText(s.fishing and "Catches" or "Kills"); T[1].value:SetText(kills);  T[1].sub:SetText(string.format("%d / hr", kills / hours))
        -- the quest log's own count is authoritative; ours can miss items picked up before
        -- tracking started or from a source we couldn't see
        local logItems = 0
        for _, o in ipairs(s.objectives) do
            if o.type == "item" then logItems = logItems + (tonumber((o.text or ""):match("(%d+)/%d+")) or 0) end
        end
        T[2].qmtTracked, T[2].qmtLog = items, logItems
        T[2].value:SetText(hasItem and math.max(items, logItems) or drops)
        T[2].sub:SetText(hasItem and (kills > 0 and string.format("%.0f%% rate", drops / kills * 100) or "items") or "drops")
        T[3].value:SetText(xp)
        T[3].sub:SetText(string.format("%d / hr", xp / hours))
        T[3].qmtXP, T[3].qmtPerHr = xp, xp / hours
        T[4].value:SetText(ShortMoney(copper))
        T[4].sub:SetText(ShortMoney(copper / hours) .. " /hr")
        T[4].qmtCopper, T[4].qmtPerHr = copper, copper / hours

        if hasItem and s.latest then
            ui.cardTitle:SetText(string.format("%s |cffaaaaaax%d|r", s.latest.item, s.latest.count))
            local ago = Ago(s.latest.at)
            local how = (s.other and s.other[s.latest.mob]) and "Latest item · " or "Latest drop · "
            ui.cardSub:SetText(how .. s.latest.mob .. (ago ~= "" and (" · " .. ago) or ""))
        elseif not hasItem and s.latestKill then
            ui.cardTitle:SetText(s.latestKill.name)
            local ago = Ago(s.latestKill.at)
            ui.cardSub:SetText("Latest kill" .. (ago ~= "" and (" · " .. ago) or ""))
        else
            if #s.objectives == 0 and s.otherText then
                -- nothing to count: show what the quest asks for instead of "No kills yet"
                local c = s.complete and "|cff66ff66" or "|cffdddddd"
                ui.cardTitle:SetText(c .. s.otherText .. "|r")
                ui.cardSub:SetText(s.destination or "")   -- hand-in location, a small gap below the objective
                objectiveText = true
            else
                ui.cardTitle:SetText(hasItem and "No drops yet" or "No kills yet")
                ui.cardSub:SetText(#names > 0 and (s.fishing and "Fish at a listed spot below" or (s.knownObjs and not s.known) and "Loot a listed source below" or "Kill a listed mob below")
                    or ItemsNotLooted(s) and "Buy, craft or trade for these items" or "Waiting for a matching mob")
            end
        end

        if scrollTitle ~= s.title then scrollTitle, scrollOffset = s.title, 0 end
        scrollOffset = math.max(0, math.min(scrollOffset, #names - MAX_MOBS))
        for i = 1, MAX_MOBS do
            local r, name = ui.rows[i], names[i + scrollOffset]
            r.srcName = name
            if name then
                local m = s.mobs[name] or { kills = 0, drops = 0, items = 0, xp = 0, copper = 0 }
                local isObj = (s.isObject and s.isObject[name]) or (s.knownObjs and s.knownObjs[name] and not (s.known and s.known[name]))
                r.name:SetText(isObj and (ObjectIcon() .. name) or name)
                local other = s.other and s.other[name]   -- vendor, crafted, mail...
                r.cols.kills:SetText(((isObj or other) and m.kills == 0) and "-" or m.kills)   -- objects: fishing catches
                r.cols.drops:SetText(hasItem and m.items or "-")
                r.cols.xp:SetText(m.xp)
                r.cols.gold:SetText(ShortMoney(m.copper))
                local dim = (m.kills == 0 and m.items == 0)
                r.name:SetTextColor(dim and 0.55 or 1, dim and 0.57 or 1, dim and 0.62 or 1)
                r:Show()
                rowsShown = rowsShown + 1
            else
                r:Hide()
            end
        end
        ui.foot:SetText(string.format("%d source(s) known%s", #names, (db.focus and db.focus ~= "") and "  ·  locked (/qmt focus to unlock)" or ""))
        if #names > MAX_MOBS then
            ui.more:SetText(string.format("%d-%d of %d  ·  scroll for more",
                scrollOffset + 1, scrollOffset + MAX_MOBS, #names))
        else
            ui.more:SetText("")
        end
    end
    if not s then for i = 1, MAX_MOBS do ui.rows[i]:Hide() end end

    -- objective list under the card
    local nObj = s and math.min(#s.objectives, MAX_OBJ) or 0
    for i = 1, MAX_OBJ do
        local fs = ui.objFS[i]
        local o = i <= nObj and s.objectives[i]
        if o then
            local text = o.text or o.name
            local have, need = text:match("(%d+)/(%d+)")
            local frac = have and tonumber(need) > 0 and tonumber(have) / tonumber(need)
            fs:SetText((frac and ProgressColor(frac) or "|cffdddddd") .. text .. "|r")
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", ui.card, "TOPLEFT", 14, -9 - (i - 1) * OBJ_H)
            fs:Show()
        else
            fs:Hide()
        end
    end
    -- time limit ("Time remaining: 1:52:30") as the last line of the objective block; amber, red in the last five minutes
    local left = s and TimeLeft(s.title)   -- stays up after the objectives are done: the quest is timed until it's handed in
    local timerH = left and OBJ_H or 0
    if left then
        local c = left < 300 and "|cffff5555" or "|cffffc83d"
        ui.cardTimer:SetText(c .. "Time remaining: " .. FormatTime(left) .. "|r")
        ui.cardTimer:ClearAllPoints(); ui.cardTimer:SetPoint("TOPLEFT", ui.card, "TOPLEFT", 14, -9 - nObj * OBJ_H)
        ui.cardTimer:Show()
    else
        ui.cardTimer:Hide()
    end
    local objBlock = (nObj > 0 and (nObj * OBJ_H + 6) or 0) + timerH
    local textW = W - PAD * 2 - 24
    -- a finished quest also shows where to hand it in, under the usual line
    local showDest = s and s.complete and s.destination and not objectiveText
    local destH = 0
    ui.cardTitle:SetWidth(objectiveText and textW or 0)
    ui.cardSub:SetWidth(objectiveText and textW or 0)
    if showDest then
        ui.cardDest:SetWidth(textW)
        ui.cardDest:SetText("|cff66ff66Hand in:|r " .. s.destination)
        ui.cardDest:Show()
        destH = math.ceil(ui.cardDest:GetStringHeight()) + 6   -- 6px gap above it
    else
        ui.cardDest:Hide()
    end
    if objectiveText then
        ui.cardTitle:SetWordWrap(true); ui.cardSub:SetWordWrap(true)
        local subH = s.destination and (math.ceil(ui.cardSub:GetStringHeight()) + 6) or 0
        objBlock = math.max(-14, math.ceil(ui.cardTitle:GetStringHeight()) + subH + 24 - 46) + timerH
    end
    ui.card:SetHeight(46 + objBlock + destH)
    ui.cardTitle:ClearAllPoints(); ui.cardTitle:SetPoint("TOPLEFT", 14, objectiveText and (-9 - timerH) or (-9 - objBlock))
    ui.cardSub:ClearAllPoints()
    if objectiveText then ui.cardSub:SetPoint("TOPLEFT", ui.cardTitle, "BOTTOMLEFT", 0, -6)
    else ui.cardSub:SetPoint("TOPLEFT", 14, -26 - objBlock) end
    ui.cardDest:ClearAllPoints(); ui.cardDest:SetPoint("TOPLEFT", ui.cardSub, "BOTTOMLEFT", 0, -6)
    local top = -158 - objBlock - destH
    ui.headRow:ClearAllPoints(); ui.headRow:SetPoint("TOPLEFT", PAD, top)
    local rowY = top - ROW_H   -- rows grow when a long name wraps onto a second line
    for i = 1, MAX_MOBS do
        local r = ui.rows[i]
        local rh = ROW_H
        if r:IsShown() then rh = math.max(ROW_H, math.ceil(r.name:GetStringHeight()) + 6) end
        r:SetHeight(rh)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", PAD, rowY)
        if r:IsShown() then rowY = rowY - rh end
    end

    -- layout below the table
    local y = rowY - 4
    ui.more:ClearAllPoints(); ui.more:SetPoint("TOPLEFT", PAD, y)
    if ui.more:GetText() and ui.more:GetText() ~= "" then y = y - 16 end
    ui.foot:ClearAllPoints(); ui.foot:SetPoint("TOPLEFT", PAD, y - 6)
    y = y - 6 - 14   -- bottom of the footer line
    local height = -y + PAD
    local xp, mx = UnitXP("player"), UnitXPMax("player")
    if xp and mx and mx > 0 then
        local bw = W - PAD * 2
        local curW = bw * math.min(1, xp / mx)
        local pendW = math.min(bw - curW, bw * pendingXP / mx)
        ui.xpBar.cur:SetWidth(math.max(0.001, curW))
        ui.xpBar.pend:SetWidth(math.max(0.001, pendW))
        ui.xpBar.pend:SetShown(pendW > 0.5)
        -- where each quest's share sits, for the colours, the dividers, the Alt tooltip and Alt-click
        local segs, sx = {}, curW
        for i = 1, #pendingList do
            local w = bw * pendingList[i] / mx
            local x1 = math.min(sx + w, curW + pendW)
            if x1 > sx then segs[#segs + 1] = { x0 = sx, x1 = x1, title = pendingTitles[i], questId = pendingIds[i], xp = pendingList[i] } end
            sx = sx + w
        end
        -- after the green: the quests in progress, the shown one first, then the tracked ones, each coloured by progress
        local order = {}
        focusXP = 0
        for _, p in ipairs(inProgress) do
            if s and p.title == s.title then table.insert(order, 1, p); focusXP = p.xp
            elseif p.watched then order[#order + 1] = p end
        end
        trackedXP = 0
        sx = curW + pendW
        local np = 0
        for _, p in ipairs(order) do
            local x1 = math.min(bw, sx + bw * p.xp / mx)
            if x1 - sx > 0.5 then
                trackedXP = trackedXP + p.xp
                local shownQuest = s and p.title == s.title
                segs[#segs + 1] = { x0 = sx, x1 = x1, title = p.title, questId = p.questId, xp = p.xp, frac = p.frac, progress = true, shown = shownQuest }
                np = np + 1
                local tex = ui.xpBar.prog[np]
                if not tex then tex = ui.xpBar:CreateTexture(nil, "ARTWORK"); ui.xpBar.prog[np] = tex end
                local r, g, b = QuestBarRGB(p.frac)
                if shownQuest then
                    if p.frac <= 0 then r, g, b = 0.72, 0.58, 1   -- nothing done yet: purple
                    else r, g, b = r + (1 - r) * 0.45, g + (1 - g) * 0.45, b + (1 - b) * 0.45 end   -- lighter, like the shown completed quest's green
                end
                tex:SetColorTexture(r, g, b, 0.9)
                tex:ClearAllPoints(); tex:SetPoint("TOPLEFT", ui.xpBar, "TOPLEFT", sx, 0)
                tex:SetSize(x1 - sx, 6)
                tex:Show()
            end
            sx = x1
            if sx >= bw then break end
        end
        for i = np + 1, #ui.xpBar.prog do ui.xpBar.prog[i]:Hide() end
        -- lighter green: the shown quest's share, when it's one of the completed ones
        local mine
        if s and s.complete then
            for _, g in ipairs(segs) do if not g.progress and g.title == s.title then mine = g; break end end
        end
        if mine and mine.x1 - mine.x0 > 0.5 then
            ui.xpBar.mine:ClearAllPoints()
            ui.xpBar.mine:SetPoint("TOPLEFT", ui.xpBar, "TOPLEFT", mine.x0, 0)
            ui.xpBar.mine:SetSize(mine.x1 - mine.x0, 6)
            ui.xpBar.mine:Show()
        else
            ui.xpBar.mine:Hide()
        end
        for _, g in ipairs(segs) do if g.shown or g == mine then g.shown = true end end
        ui.xpBar.segs = segs
        -- thin dark divider after each quest's share (except the last)
        local shown = 0
        for i = 1, #segs - 1 do
            local x = segs[i].x1
            shown = shown + 1
            local d = ui.xpBar.div[shown]
            if not d then
                d = ui.xpBar:CreateTexture(nil, "OVERLAY")
                d:SetColorTexture(0, 0, 0, 0.55)
                d:SetSize(1, 6)
                ui.xpBar.div[shown] = d
            end
            d:ClearAllPoints(); d:SetPoint("TOPLEFT", ui.xpBar, "TOPLEFT", x, 0)
            d:Show()
        end
        for i = shown + 1, #ui.xpBar.div do ui.xpBar.div[i]:Hide() end
        ui.xpBar:ClearAllPoints(); ui.xpBar:SetPoint("TOPLEFT", ui, "TOPLEFT", PAD, y - 2)
        ui.xpBar:Show()
        height = height + 2 + 6
    else
        ui.xpBar:Hide()   -- max level
    end
    ui:SetHeight(height)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function BuildPatterns()
    lootPatterns = {}
    -- the "x%d" forms first: the single form's (.+) would also match "[Iron Bar]x12" and count it as one
    for _, g in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF" }) do
        if _G[g] then lootPatterns[#lootPatterns + 1] = GP(_G[g], true) end
    end
    -- "You create: X." from a profession (or from using an item)
    createdPatterns = {}
    for _, g in ipairs({ "LOOT_ITEM_CREATED_SELF_MULTIPLE", "LOOT_ITEM_CREATED_SELF" }) do
        if _G[g] then
            local p = GP(_G[g], true)
            lootPatterns[#lootPatterns + 1] = p
            createdPatterns[p] = true
        end
    end
    xpPattern = GP(COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."):gsub("%$$", "")
    moneyPatterns = {
        gold   = GP(GOLD_AMOUNT or "%d Gold"),
        silver = GP(SILVER_AMOUNT or "%d Silver"),
        copper = GP(COPPER_AMOUNT or "%d Copper"),
    }
    -- the game's own turn-in messages: "<quest> completed.", "Experience gained: N.", "Received <money>."
    questDonePat = GP(ERR_QUEST_COMPLETE_S or "%s completed.", true)
    questExpPat = GP(ERR_QUEST_REWARD_EXP_I or "Experience gained: %d.", true)
    questMoneyPat = GP(ERR_QUEST_REWARD_MONEY_S or "Received %s.", true)
    slainSuffix = (QUEST_MONSTERS_KILLED or "%s slain: %d/%d"):match("%%s(.-):")
end

local engaged, counted = {}, {}   -- guid -> last time we hit it / already counted
local lastKillAt, xpCounted = {}, {}   -- name -> time (kill seen by combat log / by XP message)
local lastXPName, lastXPAt
local lastSource   -- {name=, at=} last mob we killed or looted
local lastObject   -- {name=, at=} last world object (not a unit) we hovered

-- Name of the world object under the cursor (herb, chest, quest object...), if any.
local function WorldObjectName()
    local ok, name = pcall(function()
        if UnitExists("mouseover") then return nil end
        if not GameTooltip:IsShown() or GameTooltip:GetOwner() ~= UIParent then return nil end
        local t = GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText()
        if t and t ~= "" then return t end
    end)
    if ok and name then lastObject = { name = name, at = GetTime() } end
    return ok and name or nil
end

local function RememberUnit(unit)
    if UnitExists(unit) and not UnitIsPlayer(unit) then
        local g, n = UGuid(unit), UName(unit)
        if g and n then guidNames[g] = n end
    end
end

-- Adds a kill of `name` to every active quest; marks the quest active if the mob belongs to it.
local function RecordKill(name, markActive)
    for _, s in ipairs(ActiveSessions()) do
        local m = Stat(s, name)
        m.kills = m.kills + 1
        if s.members[name] or (s.known and s.known[name]) then
            if markActive then s.lastActive = GetTime() end
            s.started = true
            s.latestKill = { name = name, at = time() }
        end
    end
end

local xpUnclaimed = {}   -- name -> {count, at}: XP-message kills whose corpse we haven't seen looted yet
local killVia = {}   -- debug: kills recorded per detection path (combat log / target death / xp message)
local function CountKill(guid, name, via)
    lastSource = { name = name, at = GetTime() }
    if guid then
        if counted[guid] then return end
        counted[guid] = GetTime()
        guidNames[guid] = name
        -- already counted a moment ago from the XP message?
        if xpCounted[name] and GetTime() - xpCounted[name] < 3 then
            xpCounted[name] = nil
            -- this corpse is now identified, so the XP kill's "claim the next loot" marker is spent
            local u = xpUnclaimed[name]
            if u and u.count > 0 then u.count = u.count - 1 end
            return
        end
    end
    lastKillAt[name] = GetTime()
    killVia[via or "?"] = (killVia[via or "?"] or 0) + 1
    if db.traceLoot then print_("kill trace: " .. name .. " counted via " .. tostring(via)) end
    RecordKill(name, true)
end

local function OnCombatLog()
    local getter = CombatLogGetCurrentEventInfo or (C_CombatLog and C_CombatLog.GetCurrentEventInfo)
    if not getter then cleuSeen["no getter"] = 1; return end
    local _, sub, _, srcGUID, _, _, _, destGUID, destName = getter()
    cleuSeen[sub or "?"] = (cleuSeen[sub or "?"] or 0) + 1
    if not destGUID or not destName then return end
    local mine = srcGUID == UGuid("player") or (UGuid("pet") and srcGUID == UGuid("pet"))
    if sub == "PARTY_KILL" then
        guidNames[destGUID] = destName
        if mine then CountKill(destGUID, destName, "combat log PARTY_KILL") end
    elseif sub == "UNIT_DIED" then
        guidNames[destGUID] = destName
        -- fallback: PARTY_KILL doesn't always fire; count mobs we hit in the last minute
        if engaged[destGUID] and GetTime() - engaged[destGUID] < 60 then CountKill(destGUID, destName, "combat log UNIT_DIED") end
    elseif mine and not destGUID:find("^Player") and
        (sub:find("_DAMAGE$") or sub == "SPELL_PERIODIC_DAMAGE" or sub == "SWING_DAMAGE") then
        engaged[destGUID] = GetTime()
    end
end

-- The combat log isn't available to addons on every client, so also watch the
-- target's health: when it dies and the kill was yours, count it.
local function OnTargetHealth(poll)
    if not poll then Dbg("health events") end
    if not UnitExists("target") or UnitIsPlayer("target") or not UnitIsDead("target") then return end
    Dbg("target dead")
    if UnitIsTapDenied and UnitIsTapDenied("target") then Dbg("tap denied"); return end
    local guid, name = UGuid("target"), UName("target")
    if guid and name then
        guidNames[guid] = name
        CountKill(guid, name, poll and "target dead (1s check)" or "target death (UNIT_HEALTH)")
    end
end

-- Nameplate method (same idea as the CountMyKills addon): every visible creature nameplate is a unit token
-- we can ask UnitIsDead / UnitIsTapDenied about, so mobs die-and-count even when they aren't targeted.
local plates = {}   -- unit token ("nameplate3") -> { guid=, name=, counted= }

local function PlateAdded(token)
    if not (UnitExists(token) and not UnitIsPlayer(token)) then return end
    local guid, name = UGuid(token), UName(token)
    if not (guid and name and guid:find("^Creature")) then return end
    guidNames[guid] = name
    plates[token] = { guid = guid, name = name, counted = counted[guid] ~= nil }
    Dbg("plates seen")
end

local function CheckPlate(token)
    local e = plates[token]
    if not e or e.counted then return end
    if counted[e.guid] then e.counted = true; return end
    if not UnitExists(token) or UGuid(token) ~= e.guid or not UnitIsDead(token) then return end
    if UnitIsTapDenied and UnitIsTapDenied(token) then Dbg("plate tap denied"); e.counted = true; return end
    e.counted = true
    CountKill(e.guid, e.name, "nameplate")
end

local function CheckAllPlates()
    for token in pairs(plates) do CheckPlate(token) end
end

local function MoneyIn(text)
    local g = tonumber(text:match(moneyPatterns.gold)) or 0
    local sv = tonumber(text:match(moneyPatterns.silver)) or 0
    local c = tonumber(text:match(moneyPatterns.copper)) or 0
    return g * 10000 + sv * 100 + c
end

-- Name of a creature from its GUID: what we saw on a target / nameplate / mouseover, else Questie's NPC name
-- (the NPC id is inside the GUID). Lets us name corpses we never targeted, e.g. ones killed by area damage.
-- A loot source's name from its GUID: a creature, or a world object (ore vein, herb, chest), which also returns true.
local function NameForGuid(guid)
    if not guid then return nil end
    if guidNames[guid] then return guidNames[guid] end
    local objId = tonumber(guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
    if objId then
        if IsBobber(guid) or not (QuestieLoader and QuestieLoader.ImportModule) then return nil end
        local ok, name = pcall(function()
            local DB = QuestieLoader:ImportModule("QuestieDB")
            return DB and DB.QueryObjectSingle and DB.QueryObjectSingle(objId, "name")
        end)
        if ok and type(name) == "string" and name ~= "" then return name, true end
        return nil
    end
    local npcId = tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
    if npcId and QuestieLoader and QuestieLoader.ImportModule then
        local ok, name = pcall(function()
            local DB = QuestieLoader:ImportModule("QuestieDB")
            return DB and DB.QueryNPCSingle and DB.QueryNPCSingle(npcId, "name")
        end)
        if ok and type(name) == "string" and name ~= "" then guidNames[guid] = name; return name end
    end
    return nil
end

-- What each slot of the loot window holds and which corpse it came from, so a chat line can be matched to its
-- own corpse even when several corpses are looted at once or the line arrives after the window closed
-- (group loot rolls). Entries are used once and expire after a minute.
local lootPending = {}   -- list of { item=name | copper=amount, guid=, at= }

local function TakePending(item, copper)
    local now = GetTime()
    for i = #lootPending, 1, -1 do
        if now - lootPending[i].at > 60 then table.remove(lootPending, i) end
    end
    for i, e in ipairs(lootPending) do
        if (item and e.item == item) or (copper and e.copper == copper) then
            table.remove(lootPending, i)
            return e
        end
    end
end

-- Count (once) a creature corpse we are looting, when no death check saw it die. Only when the name is certain.
local function ClaimCorpse(guid, name)
    local claim = name and xpUnclaimed[name]
    if claim and claim.count > 0 and GetTime() - claim.at <= 120 and not counted[guid] then
        claim.count = claim.count - 1
        counted[guid] = GetTime()   -- this corpse was already counted from its XP message
    elseif guid:find("^Creature") and not counted[guid] then
        local kname = name or (UGuid("target") == guid and UName("target")) or nil
        if kname then pcall(CountKill, guid, kname, "loot") else Dbg("loot: corpse name unknown") end
    elseif counted[guid] then Dbg("loot: already counted")
    else Dbg("loot: not a creature guid") end
end

local function OnLootOpened()
    local guid
    local seen, order = {}, {}   -- every distinct source in the window (area looting opens several corpses at once)
    if GetLootSourceInfo then
        for slot = 1, GetNumLootItems() do
            local g = GetLootSourceInfo(slot)
            if not NotSecret(g) then g = nil end
            if g then
                guid = guid or g
                if not seen[g] then
                    seen[g] = true; order[#order + 1] = g
                    -- the window is read on both LOOT_READY and LOOT_OPENED (and again when a corpse is reopened):
                    -- replace this corpse's slots rather than storing them twice
                    for i = #lootPending, 1, -1 do
                        if lootPending[i].guid == g then table.remove(lootPending, i) end
                    end
                end
                -- remember this slot's contents against its own corpse
                local ok = pcall(function()
                    local now = GetTime()
                    local link = GetLootSlotLink and GetLootSlotLink(slot)
                    local item = link and NotSecret(link) and link:match("%[(.-)%]")
                    if item then
                        lootPending[#lootPending + 1] = { item = item, guid = g, at = now }
                    elseif GetLootSlotInfo then
                        local _, text = GetLootSlotInfo(slot)
                        local copper = text and NotSecret(text) and MoneyIn((text:gsub("\n", " "))) or 0
                        if copper > 0 then lootPending[#lootPending + 1] = { copper = copper, guid = g, at = now } end
                    end
                end)
                if not ok then Dbg("loot slot read failed") end
            end
        end
    end
    lastLoot.token = lastLoot.token + 1
    Dbg("loot opened"); Dbg("last loot guid", tostring(guid))
    lastLoot.guid = guid
    local name, isObj = NameForGuid(guid)
    lastLoot.isObject = isObj and true or false
    if not name then
        local obj = WorldObjectName()
        if obj then name = obj; lastLoot.isObject = true end
    end
    -- the target only names the corpse when it is the corpse being looted (or when we have no GUID to compare)
    if not name and (not guid or UGuid("target") == guid) then name = UName("target") end
    name = name or (not guid and lastXPName and lastXPAt and GetTime() - lastXPAt < 30 and lastXPName) or nil
    lastLoot.name = name
    -- fishing: each cast (its own bobber) counts once as a catch at the quest's fishing spot in this zone
    if IsBobber(guid) then
        if not counted[guid] then
            counted[guid] = GetTime()
            for _, s in ipairs(ActiveSessions()) do
                local spot = FishingSpotHere(s)
                if spot then
                    s.members[spot] = true
                    s.isObject = s.isObject or {}; s.isObject[spot] = true
                    local m = Mob(s, spot); m.kills = m.kills + 1
                    s.fishing, s.started, s.lastActive = true, true, GetTime()
                    if db.traceLoot then print_("fishing trace: catch at " .. spot .. " for '" .. s.title .. "'") end
                end
            end
        end
        return   -- a bobber is not a corpse: nothing to claim
    end
    -- Fallback kill: looting a creature corpse we never counted (no combat log here, and no XP message
    -- for grey mobs).
    for _, g in ipairs(order) do
        if g == guid then ClaimCorpse(g, name and not lastLoot.isObject and name or NameForGuid(g))
        else ClaimCorpse(g, NameForGuid(g)) end
    end
    if name then lastLootSrc = { name = name, at = GetTime() } end
    if name and not lastLoot.isObject then lastSource = { name = name, at = GetTime() } end
end

local function OnLootClosed()
    local t = lastLoot.token
    C_Timer.After(1.5, function()
        if lastLoot.token == t then lastLoot.guid, lastLoot.name, lastLoot.isObject = nil, nil, nil end
    end)
end

local function OnChatLoot(msg)
    for _, p in ipairs(lootPatterns) do
        local link, count = msg:match(p)
        if link then
            local itemName = link:match("%[(.-)%]")
            count = tonumber(count) or 1
            if db.traceLoot then
                print_(string.format("loot trace: item=%s lootName=%s lootGUID=%s lastSource=%s (%ss ago) lastXP=%s target=%s",
                    tostring(itemName), tostring(lastLoot.name), tostring(lastLoot.guid),
                    tostring(lastSource and lastSource.name),
                    lastSource and string.format("%.0f", GetTime() - lastSource.at) or "-",
                    tostring(lastXPName), tostring((UName("target")))))
            end
            local src, isObj = lastLoot.name, lastLoot.isObject
            local lootGuid = lastLoot.guid
            -- the loot window told us which corpse held this item: trust that over "the last mob" guesses
            local entry = TakePending(itemName)
            if entry then
                local pname, pobj = NameForGuid(entry.guid)
                if pname then src, isObj, lootGuid = pname, pobj and true or false, entry.guid end
            end
            -- looted from a world object (ore vein, herb, chest): never the last mob you killed
            local srcGuid = (entry and entry.guid) or lastLoot.guid
            local fromObject = type(srcGuid) == "string" and srcGuid:find("^GameObject") ~= nil
            local fishing = IsBobber(entry and entry.guid or lootGuid)
            if fishing then lootGuid = entry and entry.guid or lootGuid end
            recentChatItem[itemName] = GetTime()
            -- not from a corpse or object: crafted, or bought at a vendor or the auction house
            local via
            if not entry and not fishing and not lastLoot.name then
                via = createdPatterns[p] and CRAFTED or WindowSource()
            end
            if not src then
                local obj = WorldObjectName()
                if obj then
                    src, isObj = obj, true
                elseif lastObject and GetTime() - lastObject.at < 5
                    and not (lastSource and lastSource.at > lastObject.at) then
                    src, isObj = lastObject.name, true
                end
            end
            if not src and fromObject then isObj = true end
            src = src or (not fromObject and lastSource and GetTime() - lastSource.at < 90 and lastSource.name) or "Unknown source"
            local family = ItemFamily(itemName)
            for _, s in ipairs(ActiveSessions()) do
                local matched = false
                local src, isObj = src, isObj
                -- bought or crafted: counts for a quest that asks for this item, unless it's made from a precursor
                -- whose drop was already counted (that's handled below)
                if via and not (family and s.feeder and s.feeder[family]) then
                    for _, o in ipairs(s.objectives) do
                        if o.type == "item" and o.name == itemName then
                            CreditOther(s, via, itemName, link, count)
                            break
                        end
                    end
                    matched = true   -- nothing else to do for this quest
                end
                if fishing then   -- a catch belongs to the quest's fishing spot you're at
                    local spot = FishingSpotHere(s)
                    if spot then src, isObj = spot, true end
                end
                -- A precursor of an objective item ("Untested X Sample" for "Acceptable X Sample"): the mob that dropped
                -- it belongs to the quest, even though the objective item itself is made by using it.
                if family and not isObj and not matched then
                    for _, o in ipairs(s.objectives) do
                        if o.type == "item" and o.name ~= itemName and ItemFamily(o.name) == family then
                            s.members[src] = true
                            Adopt(s, src)
                            s.feeder = s.feeder or {}
                            s.feeder[family] = src
                            s.lastActive = GetTime()
                            s.started = true
                            s.latest = { item = itemName, count = count, mob = src, at = time() }
                            local m = Mob(s, src)
                            m.items = m.items + count
                            if lootGuid then
                                if not s.dropGUIDs[lootGuid] then
                                    s.dropGUIDs[lootGuid] = true
                                    m.drops = m.drops + 1
                                end
                            else
                                m.drops = m.drops + 1
                            end
                            AddLoot(m, itemName, link, count)
                            matched = true
                            break
                        end
                    end
                end
                for _, o in ipairs(s.objectives) do
                    if not matched and o.type == "item" and o.name == itemName then
                        local src, isObj = src, isObj
                        -- made by using a precursor (no corpse was looted): credit the mob that dropped the precursor
                        local converted = false
                        if family and not lootGuid and s.feeder and s.feeder[family] then
                            src, isObj, converted = s.feeder[family], false, true
                        end
                        -- Questie says this item only comes from world objects: use that
                        if not isObj and s.knownObjs and not s.known then
                            local only, n = nil, 0
                            for oname in pairs(s.knownObjs) do only = oname; n = n + 1 end
                            if n == 1 then src, isObj = only, true end
                        end
                        -- the source isn't one of this quest's (a fishing bobber, or nothing we could name): when this item
                        -- comes from one world object only and from no creature, it came from there
                        if not converted and (isObj or not Related(s, src)) then
                            local srcs = QuestieItemSources(s.questId)
                            local e = srcs and srcs[itemName]
                            if e and not e.fromMobs and #e.objs == 1 then src, isObj = e.objs[1].name, true end
                        end
                        if s.knownObjs and s.knownObjs[src] then isObj = true end
                        s.members[src] = true
                        Adopt(s, src)
                        if isObj then s.isObject[src] = true end
                        s.lastActive = GetTime()
                        s.started = true
                        s.latest = { item = itemName, count = count, mob = src, at = time() }
                        local m = Mob(s, src)
                        if not converted then   -- a converted item was already counted when its precursor dropped
                            m.items = m.items + count
                            if lootGuid then
                                if not s.dropGUIDs[lootGuid] then
                                    s.dropGUIDs[lootGuid] = true
                                    m.drops = m.drops + 1
                                end
                            else
                                m.drops = m.drops + 1
                            end
                        end
                        AddLoot(m, itemName, link, count)
                        matched = true
                        break
                    end
                end
                -- an item the quest needs that isn't an objective (the drop that summons the boss): a drop from its source
                if not matched and not via and s.sourceItems and s.sourceItems[itemName] and src ~= "Unknown source" then
                    if s.knownObjs and s.knownObjs[src] then isObj = true end
                    s.members[src] = true
                    Adopt(s, src)
                    if isObj then s.isObject[src] = true end
                    s.lastActive = GetTime()
                    s.started = true
                    s.latest = { item = itemName, count = count, mob = src, at = time() }
                    local m = Mob(s, src)
                    m.items = m.items + count
                    if lootGuid then
                        if not s.dropGUIDs[lootGuid] then
                            s.dropGUIDs[lootGuid] = true
                            m.drops = m.drops + 1
                        end
                    else
                        m.drops = m.drops + 1
                    end
                    AddLoot(m, itemName, link, count)
                    matched = true
                end
                -- any other item from one of this quest's mobs goes in the tooltip list too
                if not matched and Related(s, src) then
                    AddLoot(Mob(s, src), itemName, link, count)
                end
            end
            return
        end
    end
end

local function OnChatXP(msg)
    local name, amount = msg:match(xpPattern)
    amount = tonumber(amount)
    if not (name and amount) then return end
    lastXPName, lastXPAt = name, GetTime()
    lastSource = { name = name, at = GetTime() }
    -- kill count from the XP message, unless a death check already counted this kill a moment ago
    if not lastKillAt[name] or GetTime() - lastKillAt[name] > 3 then
        do   -- remember which corpse this was, so looting it later isn't counted as another kill
            local tg = UGuid("target")
            if tg and UName("target") == name then
                counted[tg] = GetTime(); guidNames[tg] = name
            else   -- corpse unknown: the next loot of this name claims this kill instead of counting again
                local u = xpUnclaimed[name]
                if not u or GetTime() - u.at > 120 then u = { count = 0 }; xpUnclaimed[name] = u end
                u.count, u.at = u.count + 1, GetTime()
            end
        end
        xpCounted[name] = GetTime()
        killVia["xp message"] = (killVia["xp message"] or 0) + 1
        if db.traceLoot then print_("kill trace: " .. name .. " counted via xp message (CHAT_MSG_COMBAT_XP_GAIN)") end
        RecordKill(name, false)
    end
    local related = false
    for _, s in ipairs(ActiveSessions()) do
        if Related(s, name) then related = true end
        local m = Stat(s, name)
        m.xp = m.xp + amount
        s.totalXP = s.totalXP + amount
    end
    if related then login.xp = login.xp + amount end
end

-- Quest turn-in messages. Returns true when the line was one of them. Quests that only finish at the
-- hand-in aren't "complete" in the log beforehand, so the log can't tell us; the messages can.
local lastQuestMoney = { amount = 0, at = -10 }

-- "Reputation with Orgrimmar increased by 100." (also the older "Your X reputation has increased by N.")
local lastRepMsg, lastRepAt = nil, -10
local function OnChatFaction(msg)
    if type(msg) ~= "string" or not NotSecret(msg) then return end
    local name, n = msg:match("[Rr]eputation with (.-) increased by (%d+)")
    local sign = 1
    if not name then name, n = msg:match("Your (.-) reputation has increased by (%d+)") end
    if not name then name, n = msg:match("[Rr]eputation with (.-) decreased by (%d+)"); sign = -1 end
    if not name then name, n = msg:match("Your (.-) reputation has decreased by (%d+)"); sign = -1 end
    n = tonumber(n)
    if not (name and n) then return end
    -- the same line can reach more than one chat event; count it once
    local now = GetTime()
    if lastRepMsg == msg and now - lastRepAt < 1 then return end
    lastRepMsg, lastRepAt = msg, now
    login.rep[name] = (login.rep[name] or 0) + sign * n
    pcall(FactionStandings)   -- note its standing now, in case its header is collapsed later
    if db.traceLoot then print_("rep trace: " .. name .. " " .. (sign * n)) end
end

local function OnQuestMsg(msg)
    if not (questDonePat and msg) then return false end
    local title = msg:match(questDonePat)
    if title then
        CountTurnIn(title, "completed message")
        return true
    end
    local xp = tonumber(msg:match(questExpPat))
    if xp then
        QuestRewardSeen()
        login.xp = login.xp + xp
        Dbg("quest xp seen", (dbg["quest xp seen"] or 0) + xp)
        if db.traceLoot then print_("turn-in trace: +" .. xp .. " xp") end
        return true
    end
    local money = msg:match(questMoneyPat)
    if money then
        local total = MoneyIn(money)
        if total > 0 then QuestRewardSeen() end
        -- the same line can reach both chat events; count it once
        if total > 0 and not (lastQuestMoney.amount == total and GetTime() - lastQuestMoney.at < 1) then
            lastQuestMoney.amount, lastQuestMoney.at = total, GetTime()
            login.copper = login.copper + total
            if db.traceLoot then print_("turn-in trace: +" .. total .. " copper") end
        end
        return true
    end
    return false
end

local function OnChatMoney(msg)
    if OnQuestMsg(msg) then return end   -- quest reward money is not mob gold
    local g = tonumber(msg:match(moneyPatterns.gold)) or 0
    local sv = tonumber(msg:match(moneyPatterns.silver)) or 0
    local c = tonumber(msg:match(moneyPatterns.copper)) or 0
    local total = g * 10000 + sv * 100 + c
    if total <= 0 then return end
    -- The money line can arrive a second or more after the loot window closed (and lastLoot is
    -- cleared), so fall back to the last corpse we opened.
    local src = lastLoot.name
    local entry = TakePending(nil, total)   -- the loot window listed this exact amount against a corpse
    local pname = entry and NameForGuid(entry.guid)
    if pname then src = pname end
    if not src and lastLootSrc and GetTime() - lastLootSrc.at < 10 then src = lastLootSrc.name end
    if db.traceLoot then
        print_(string.format("money trace: %d copper, source=%s (lastLoot=%s)", total, tostring(src), tostring(lastLoot.name)))
    end
    local related = false
    for _, s in ipairs(ActiveSessions()) do
        s.totalCopper = s.totalCopper + total
        if src then
            if Related(s, src) then related = true end
            local m = Stat(s, src)
            m.copper = m.copper + total
        end
    end
    if related then login.copper = login.copper + total end
end


-- Name of a quest by id: from the last scan, else Questie's database (the quest may never have been in the log).
local function TitleFor(questId)
    if not questId then return nil end
    if titleById[questId] then return titleById[questId] end
    local name
    if QuestieLoader and QuestieLoader.ImportModule then
        local ok, DB = pcall(function() return QuestieLoader:ImportModule("QuestieDB") end)
        if ok and DB and DB.QueryQuestSingle then name = Try(DB.QueryQuestSingle, questId, "name") end
    end
    return name or ("quest " .. tostring(questId))
end

-- Backup signal: Questie's public API reports turn-ins and abandons separately and already copes with this
-- client's late/missing QUEST_TURNED_IN.
local questieHooked = false
local function HookQuestie()
    if questieHooked then return end
    local api = Questie and Questie.API
    if not (api and type(api.RegisterForQuestUpdates) == "function") then return end
    questieHooked = true
    local reasons = api.Enums and api.Enums.QuestUpdateTriggerReason
    local turnedIn = reasons and reasons.QUEST_TURNED_IN or 3
    api.RegisterForQuestUpdates(function(questId, _, why)
        if why == turnedIn then CountTurnIn(TitleFor(questId), "Questie API") end
    end)
end

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if (...) ~= ADDON then return end
        QuestMobTrackerDB = QuestMobTrackerDB or {}
        db = QuestMobTrackerDB
        db.quests = db.quests or {}
        db.history = db.history or {}
        -- older versions left finished quests in db.quests for good: move them to the history list
        for title, s in pairs(db.quests) do
            if not s.active then ArchiveSession(title, s) end
        end
        -- "Next quest" used to save a temporary focus; it must not turn into a permanent lock
        if db.focusSoft then db.focus = nil end
        db.focusSoft, db.focusAt = nil, nil
        BuildPatterns()
        BuildUI()
        pcall(RegisterOptions)
        pcall(UpdateMinimapButton)
    elseif not db then
        return
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        UpdateZone()
    elseif event == "QUEST_WATCH_LIST_CHANGED" then
        UpdateZoneSoon()
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(3, UpdateZone)   -- once Questie has loaded its settings
        -- session totals survive /reload but start fresh on a new login
        local initial, reloading = ...
        if reloading and type(db.session) == "table" then
            local s = db.session
            login.xp, login.copper = tonumber(s.xp) or 0, tonumber(s.copper) or 0
            login.turnedIn = tonumber(s.turnedIn) or 0
            login.rep = type(s.rep) == "table" and s.rep or {}
        elseif initial then
            db.session = nil
        end
        -- lastActive is a GetTime() value, which counts from when the computer started: one saved before a
        -- restart can lie in the future, so it only means something within the same game session
        if initial then
            for _, s in pairs(db.quests) do s.lastActive = nil end
        end
    elseif event == "PLAYER_LOGOUT" then
        db.session = { xp = login.xp, copper = login.copper, turnedIn = login.turnedIn, rep = login.rep }
    elseif event == "QUEST_TURNED_IN" then
        local questId = ...
        pcall(function() CountTurnIn(TitleFor(questId), "QUEST_TURNED_IN event") end)
    elseif event == "PLAYER_LOGIN" or event == "QUEST_LOG_UPDATE" or event == "QUEST_ACCEPTED"
        or event == "UNIT_QUEST_LOG_CHANGED" then
        pcall(HookQuestie)
        UpdateZoneSoon()   -- a quest picked up or handed in can fill or empty the zone
        local ok, err = pcall(ScanQuests)
        if not ok and not scanErrShown then scanErrShown = true; print_("Scan error: " .. tostring(err)) end
    elseif event == "PLAYER_TARGET_CHANGED" then
        pcall(RememberUnit, "target")
        Refresh()
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        pcall(RememberUnit, "mouseover")
    elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
        local ok, err = pcall(OnCombatLog)
        if not ok then cleuSeen["ERR " .. tostring(err):sub(1, 80)] = 1 end
    elseif event == "UNIT_HEALTH" then
        local unit = ...
        if unit == "target" then pcall(OnTargetHealth)
        elseif plates[unit] then pcall(CheckPlate, unit) end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        pcall(PlateAdded, (...))
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local token = ...
        pcall(CheckPlate, token)   -- last look: it may have died just as the plate went away
        plates[token] = nil
    elseif event == "LOOT_OPENED" or event == "LOOT_READY" then
        OnLootOpened()   -- with auto-loot LOOT_READY comes first and the window may close before LOOT_OPENED
    elseif event == "LOOT_CLOSED" then
        OnLootClosed()
    elseif event == "CHAT_MSG_LOOT" then
        OnChatLoot((...))
    elseif WINDOWS[event] then
        OnWindowEvent(event)
    elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
        OnChatXP((...))
    elseif event == "CHAT_MSG_MONEY" then
        OnChatMoney((...))
    elseif event == "CHAT_MSG_COMBAT_FACTION_CHANGE" then
        pcall(OnChatFaction, (...))
    elseif event == "CHAT_MSG_SYSTEM" then
        pcall(OnChatFaction, (...))   -- some clients deliver reputation lines here
        pcall(OnQuestMsg, (...))
    end
end)

-- diagnostic: the client blocks a protected call without saying which; remember what we were registering
local registering
local diag = CreateFrame("Frame")
pcall(diag.RegisterEvent, diag, "ADDON_ACTION_FORBIDDEN")
diag:SetScript("OnEvent", function(_, _, addon, func)
    if addon == ADDON then print_("Blocked call " .. tostring(func) .. " while registering " .. tostring(registering)) end
end)

-- One call per event on purpose: a blocked (protected) call is reported with its line number,
-- so the line tells us which event the client refused.
local function Registered(e, ok, err)
    registering = nil
    -- a protected event is blocked (and logged by BugGrabber) rather than raising an error, so check
    if not ok then print_("Could not register " .. e .. ": " .. tostring(err))
    elseif frame.IsEventRegistered and not frame:IsEventRegistered(e) then print_("Event blocked by the client: " .. e) end
end

registering = "ADDON_LOADED"; Registered("ADDON_LOADED", pcall(frame.RegisterEvent, frame, "ADDON_LOADED"))
registering = "PLAYER_ENTERING_WORLD"; Registered("PLAYER_ENTERING_WORLD", pcall(frame.RegisterEvent, frame, "PLAYER_ENTERING_WORLD"))
registering = "PLAYER_LOGOUT"; Registered("PLAYER_LOGOUT", pcall(frame.RegisterEvent, frame, "PLAYER_LOGOUT"))
registering = "PLAYER_LOGIN"; Registered("PLAYER_LOGIN", pcall(frame.RegisterEvent, frame, "PLAYER_LOGIN"))
registering = "QUEST_LOG_UPDATE"; Registered("QUEST_LOG_UPDATE", pcall(frame.RegisterEvent, frame, "QUEST_LOG_UPDATE"))
registering = "QUEST_ACCEPTED"; Registered("QUEST_ACCEPTED", pcall(frame.RegisterEvent, frame, "QUEST_ACCEPTED"))
registering = "PLAYER_TARGET_CHANGED"; Registered("PLAYER_TARGET_CHANGED", pcall(frame.RegisterEvent, frame, "PLAYER_TARGET_CHANGED"))
registering = "UPDATE_MOUSEOVER_UNIT"; Registered("UPDATE_MOUSEOVER_UNIT", pcall(frame.RegisterEvent, frame, "UPDATE_MOUSEOVER_UNIT"))
registering = "UNIT_QUEST_LOG_CHANGED"; Registered("UNIT_QUEST_LOG_CHANGED", pcall(frame.RegisterEvent, frame, "UNIT_QUEST_LOG_CHANGED"))
-- COMBAT_LOG_EVENT_UNFILTERED is not registered: this client blocks it for addons (nothing is ever delivered)
registering = "NAME_PLATE_UNIT_ADDED"; Registered("NAME_PLATE_UNIT_ADDED", pcall(frame.RegisterEvent, frame, "NAME_PLATE_UNIT_ADDED"))
registering = "NAME_PLATE_UNIT_REMOVED"; Registered("NAME_PLATE_UNIT_REMOVED", pcall(frame.RegisterEvent, frame, "NAME_PLATE_UNIT_REMOVED"))
registering = "UNIT_HEALTH"; Registered("UNIT_HEALTH", pcall(frame.RegisterEvent, frame, "UNIT_HEALTH"))
registering = "LOOT_READY"; Registered("LOOT_READY", pcall(frame.RegisterEvent, frame, "LOOT_READY"))
registering = "LOOT_OPENED"; Registered("LOOT_OPENED", pcall(frame.RegisterEvent, frame, "LOOT_OPENED"))
registering = "LOOT_CLOSED"; Registered("LOOT_CLOSED", pcall(frame.RegisterEvent, frame, "LOOT_CLOSED"))
registering = "CHAT_MSG_LOOT"; Registered("CHAT_MSG_LOOT", pcall(frame.RegisterEvent, frame, "CHAT_MSG_LOOT"))
registering = "CHAT_MSG_COMBAT_XP_GAIN"; Registered("CHAT_MSG_COMBAT_XP_GAIN", pcall(frame.RegisterEvent, frame, "CHAT_MSG_COMBAT_XP_GAIN"))
registering = "QUEST_TURNED_IN"; Registered("QUEST_TURNED_IN", pcall(frame.RegisterEvent, frame, "QUEST_TURNED_IN"))
registering = "CHAT_MSG_SYSTEM"; Registered("CHAT_MSG_SYSTEM", pcall(frame.RegisterEvent, frame, "CHAT_MSG_SYSTEM"))
registering = "CHAT_MSG_COMBAT_FACTION_CHANGE"; Registered("CHAT_MSG_COMBAT_FACTION_CHANGE", pcall(frame.RegisterEvent, frame, "CHAT_MSG_COMBAT_FACTION_CHANGE"))
registering = "CHAT_MSG_MONEY"; Registered("CHAT_MSG_MONEY", pcall(frame.RegisterEvent, frame, "CHAT_MSG_MONEY"))
registering = "ZONE_CHANGED_NEW_AREA"; Registered("ZONE_CHANGED_NEW_AREA", pcall(frame.RegisterEvent, frame, "ZONE_CHANGED_NEW_AREA"))
pcall(frame.RegisterEvent, frame, "QUEST_WATCH_LIST_CHANGED")
-- vendor, auction house, mail, bank and trade windows: where an item came from when no corpse was looted.
-- Quietly skipped if this client lacks one of them.
for e in pairs(WINDOWS) do pcall(frame.RegisterEvent, frame, e) end

-- per-session lookup tables would otherwise grow with every mob ever seen
local function PruneCaches(now)
    for guid, t in pairs(counted) do if now - t > 600 then counted[guid] = nil end end
    for guid, t in pairs(engaged) do if now - t > 600 then engaged[guid] = nil end end
    local n = 0
    for _ in pairs(guidNames) do n = n + 1 end
    if n > 1000 then wipe(guidNames) end
    for title, p in pairs(pending) do   -- unmatched-mob holding area: keep it small
        local c = 0
        for _ in pairs(p) do c = c + 1 end
        if c > 200 then wipe(p) end
    end
end

local acc, sincePrune = 0, 0
frame:SetScript("OnUpdate", function(_, dt)
    if not db then return end
    acc = acc + dt
    if acc >= 1 then
        local now, inCombat = GetTime(), UnitAffectingCombat("player")
        sincePrune = sincePrune + acc
        if sincePrune >= 120 then sincePrune = 0; PruneCaches(now) end
        -- UNIT_HEALTH is sparse on this client, so also look at the target once a second
        local tg = UnitExists("target") and UGuid("target")
        if tg and not counted[tg] then pcall(OnTargetHealth, true) end
        pcall(CheckAllPlates)
        local st = SuperTrackedId()
        local lockedTo = db.focus and db.focus ~= "" and db.focus:lower() or nil
        for _, s in ipairs(ActiveSessions()) do
            s.idle = s.idle or 0
            -- the quest you focused (game tracker, or /qmt focus) and that is on show is the one you are working on, even before any kill or drop
            local focused = s == picked and ((st and st ~= 0 and s.questId == st) or (lockedTo and s.title:lower():find(lockedTo, 1, true)))
            if focused and not s.started and not s.completeAt then s.started = true end
            if not s.completeAt then   -- timers freeze once the objectives are done
                -- only the quest on show runs; any other quest is paused until it is focused again
                local working = s.started and s == picked and (focused or inCombat or (s.lastActive and now - s.lastActive < IDLE_AFTER))
                if working then s.elapsed = s.elapsed + acc else s.idle = s.idle + acc end
            end
        end
        acc = 0
        Refresh()
    end
end)

---------------------------------------------------------------------------
-- Settings window (gear button, /qmt config, and an entry in the game's AddOns options)
---------------------------------------------------------------------------
-- clears every tracked session, and the in-memory stats of mobs not yet tied to a quest
local function ResetSessions()
    db.quests = {}
    wipe(pending)
    ScanQuests()
    Refresh()
    print_("All sessions reset.")
end

local config
OpenConfig = function()
    if config then config:SetShown(not config:IsShown()); return end
    config = CreateFrame("Frame", "QMTConfig", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    config:SetSize(300, 402)
    config:SetPoint("CENTER")
    config:SetFrameStrata("DIALOG")
    config:SetMovable(true); config:EnableMouse(true); config:SetClampedToScreen(true)
    config:RegisterForDrag("LeftButton")
    config:SetScript("OnDragStart", config.StartMoving)
    config:SetScript("OnDragStop", config.StopMovingOrSizing)
    config:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    config:SetBackdropColor(0.06, 0.07, 0.09, 0.96)
    config:SetBackdropBorderColor(0, 0, 0, 1)
    table.insert(UISpecialFrames, "QMTConfig")   -- Escape closes it

    local line = config:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    line:SetPoint("TOPLEFT"); line:SetPoint("TOPRIGHT"); line:SetHeight(2)
    local title = Text(config, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -14); title:SetText("Quest Mob Tracker")
    title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    local x = CreateFrame("Button", nil, config, "UIPanelCloseButton")
    x:SetPoint("TOPRIGHT", 2, 0)

    local function Slider(name, label, y, lo, hi, step, get, set)
        local sl = CreateFrame("Slider", "QMTConfig" .. name, config, "OptionsSliderTemplate")
        sl:SetPoint("TOPLEFT", 20, y); sl:SetWidth(260)
        sl:SetMinMaxValues(lo, hi); sl:SetValueStep(step)
        if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
        local function Part(k) local v = sl[k] or _G[sl:GetName() .. k]; return type(v) == "table" and v or nil end
        local text, low, high = Part("Text"), Part("Low"), Part("High")
        if low then low:SetText(lo) end
        if high then high:SetText(hi) end
        sl:SetValue(get())
        if text then text:SetText(string.format("%s: %.2f", label, get())) end
        sl:SetScript("OnValueChanged", function(_, v)
            v = math.floor(v / step + 0.5) * step
            set(v)
            if text then text:SetText(string.format("%s: %.2f", label, v)) end
        end)
    end
    Slider("Scale", "Size", -58, 0.4, 2, 0.05, function() return db.scale or 0.85 end,
        function(v) db.scale = v; ui:SetScale(v) end)
    Slider("Alpha", "Background", -104, 0, 1, 0.05, function() return db.alpha or 0.6 end,
        function(v)
            db.alpha = v
            ui:SetBackdropColor(0.06, 0.07, 0.09, v)
            ui:SetBackdropBorderColor(0, 0, 0, math.min(1, v + 0.2))
        end)

    local function Check(name, label, y, get, set, x)
        local cb = CreateFrame("CheckButton", "QMTConfig" .. name, config, "UICheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x or 14, y); cb:SetSize(26, 26)
        local text = cb.Text or _G[cb:GetName() .. "Text"]
        if type(text) ~= "table" then text = nil end
        if text then text:SetText(label); text:SetFontObject("GameFontHighlight") end
        cb:SetChecked(get())
        cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
        cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)   -- it may have changed elsewhere
        return cb
    end
    Check("Lock", "Lock window position", -140, function() return db.locked end, function(v) db.locked = v end)
    Check("Chat", "Show chat messages", -168, function() return not db.quiet end, function(v) db.quiet = not v end)
    Check("Minimap", "Show minimap button", -196, function() return not db.hideMinimap end,
        function(v) db.hideMinimap = not v; if UpdateMinimapButton then UpdateMinimapButton() end end)
    -- Questie settings: always listed, greyed out without Questie. "Track every quest" works either way.
    local zoneCb, pauseCb, trackCb, otherCb
    local function UpdateQuestieChecks()
        local has = QuestieProfile() ~= nil
        local function SetUsable(cb, on)
            if on then cb:Enable() else cb:Disable() end
            local text = cb.Text or _G[cb:GetName() .. "Text"]
            if type(text) == "table" then
                local c = on and 1 or 0.5
                text:SetTextColor(c, c, c)
            end
        end
        zoneCb:SetChecked(has and QuestieZoneOnly())
        pauseCb:SetChecked(PauseInEmptyZones())
        trackCb:SetChecked(db.trackZoneQuests and true or false)
        SetUsable(zoneCb, has)
        SetUsable(pauseCb, has and QuestieZoneOnly())
        SetUsable(trackCb, true)
        otherCb:SetChecked(db.untrackOtherZones and true or false)
        SetUsable(otherCb, db.trackZoneQuests and true or false)
    end
    local function Tip(cb, title, body, worksWithout)
        if cb.SetMotionScriptsWhileDisabled then cb:SetMotionScriptsWhileDisabled(true) end   -- tooltip even when greyed
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(title)
            GameTooltip:AddLine(body, 1, 1, 1, true)
            if not worksWithout and not QuestieProfile() then GameTooltip:AddLine("Needs Questie.", 1, 0.3, 0.3) end
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    zoneCb = Check("Zone", "Questie tracker: this zone only", -224, QuestieZoneOnly,
        function(v) SetQuestieZoneOnly(v); UpdateQuestieChecks(); Refresh() end)
    Tip(zoneCb, "Only Show Quests In Current Zone",
        "Questie's own tracker setting. Its tracker lists only the tracked quests of the zone you're in; the others "
        .. "stay tracked and on the map. This window then shows one of this zone's quests when nothing else is going on.")
    pauseCb = Check("ZonePause", "Show all quests in towns", -252, PauseInEmptyZones,
        function(v) db.pauseInTown = v; UpdateZone() end, 34)
    Tip(pauseCb, "Show all quests in towns",
        "In a zone with none of your tracked quests, like a city, \"this zone only\" would leave Questie's tracker "
        .. "empty. With this on it lists every quest there instead, and goes back to this zone only in the next zone "
        .. "that has one.")
    trackCb = Check("ZoneTrack", "Track every quest in the zone", -280, function() return db.trackZoneQuests end,
        function(v) db.trackZoneQuests = v; UpdateQuestieChecks(); if v then zt.stripped = nil; UpdateZone() end end)
    Tip(trackCb, "Track every quest in the zone",
        "Tracks every quest of the zone you enter, and untracks them again when you leave. Quests you tracked "
        .. "yourself, and the quest you have focused, stay as they are, unless the game's limit on tracked quests is "
        .. "reached: then the lowest-level quests from other zones are untracked, only as many as this zone needs. With Questie it also tracks quests from other zones with an open objective "
        .. "or their hand-in there.", true)
    otherCb = Check("ZoneOther", "Untrack quests from other zones", -308, function() return db.untrackOtherZones end,
        function(v) db.untrackOtherZones = v or nil; if v then zt.stripped = nil; UpdateZone() end end, 34)
    Tip(otherCb, "Untrack quests from other zones",
        "When you enter a zone, untracks every quest that isn't this zone's, including ones you tracked yourself, so "
        .. "only this zone's quests are tracked. The quest you have focused stays. A quest you track by hand afterwards "
        .. "stays until you enter another zone.", true)
    zoneCb:SetScript("OnShow", UpdateQuestieChecks)   -- Questie's setting may have changed in its own options
    UpdateQuestieChecks()

    local reset = CreateFrame("Button", nil, config, "UIPanelButtonTemplate")
    reset:SetSize(150, 24); reset:SetPoint("BOTTOMLEFT", 18, 16)
    reset:SetText("Reset all sessions")
    StaticPopupDialogs["QMT_RESET"] = {
        text = "Reset all tracked quest sessions?\nKills, drops, XP, gold and times are cleared.",
        button1 = YES or "Yes", button2 = NO or "No",
        OnAccept = function() ResetSessions() end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    reset:SetScript("OnClick", function() StaticPopup_Show("QMT_RESET") end)
    local hint = Text(config, "GameFontNormalSmall")
    hint:SetPoint("BOTTOMLEFT", 18, 48); hint:SetTextColor(0.5, 0.52, 0.58)
    hint:SetText("Drag the window to move it.")
    local ver = Text(config, "GameFontNormalSmall")
    ver:SetPoint("BOTTOMRIGHT", -14, 6); ver:SetTextColor(0.5, 0.52, 0.58)
    ver:SetText("Version " .. tostring(Version()))
end

RegisterOptions = function()
    local panel = CreateFrame("Frame")
    panel.name = "Quest Mob Tracker"
    local btn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    btn:SetSize(170, 24); btn:SetPoint("TOPLEFT", 16, -16)
    btn:SetText("Open settings")
    btn:SetScript("OnClick", function() OpenConfig() end)
    if Settings and Settings.RegisterCanvasLayoutCategory then
        Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel, panel.name))
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

---------------------------------------------------------------------------
-- Minimap button: click toggles the window, right-click opens its menu (turn-in run, settings), drag to move it round the minimap
---------------------------------------------------------------------------
local minimapBtn
local function PlaceMinimapButton()
    local a = math.rad(db.minimapAngle or 215)
    local r = (Minimap:GetWidth() / 2) + 5
    minimapBtn:ClearAllPoints()
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

UpdateMinimapButton = function()
    if not Minimap then return end
    if not minimapBtn then
        minimapBtn = CreateFrame("Button", "QMTMinimapButton", Minimap)
        minimapBtn:SetSize(31, 31)
        minimapBtn:SetFrameStrata("MEDIUM"); minimapBtn:SetFrameLevel(8)
        minimapBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        minimapBtn:RegisterForDrag("LeftButton")
        local icon = minimapBtn:CreateTexture(nil, "ARTWORK")
        icon:SetTexture("Interface\\AddOns\\QuestMobTracker\\icon")
        icon:SetSize(20, 20); icon:SetPoint("CENTER", 0, 1)
        local ring = minimapBtn:CreateTexture(nil, "OVERLAY")
        ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
        ring:SetSize(53, 53); ring:SetPoint("TOPLEFT")
        minimapBtn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
        minimapBtn:SetScript("OnClick", function(self, button)
            if button == "RightButton" then
                -- a small menu; without the game's menu API (older clients), straight to settings
                if not (MenuUtil and MenuUtil.CreateContextMenu) then pcall(OpenConfig); return end
                MenuUtil.CreateContextMenu(self, function(_, root)
                    root:CreateTitle("Quest Mob Tracker")
                    root:CreateCheckbox("Show the window", function() return ui:IsShown() end, function()
                        db.hidden = ui:IsShown(); ui:SetShown(not db.hidden)
                    end)
                    if db.turnInRun then
                        root:CreateButton("Stop the turn-in run", function() zt.EndRun("Turn-in run stopped.") end)
                    else
                        local b = root:CreateButton(completeCount > 0
                            and string.format("Start a turn-in run (%d to hand in)", completeCount)
                            or "Start a turn-in run (nothing to hand in)", function() zt.StartRun() end)
                        if b and b.SetEnabled then b:SetEnabled(completeCount > 0) end
                    end
                    root:CreateButton("Settings", function() pcall(OpenConfig) end)
                end)
            elseif ui:IsShown() then
                db.hidden = true; ui:Hide()
            else
                db.hidden = false; ui:Show()
            end
        end)
        minimapBtn:SetScript("OnDragStart", function(self)
            self:SetScript("OnUpdate", function()
                local mx, my = Minimap:GetCenter()
                local px, py = GetCursorPosition()
                local s = Minimap:GetEffectiveScale()   -- GetCenter is in the minimap's own scale
                db.minimapAngle = math.deg(math.atan2(py / s - my, px / s - mx))
                PlaceMinimapButton()
            end)
        end)
        minimapBtn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
        minimapBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine("Quest Mob Tracker", ACCENT[1], ACCENT[2], ACCENT[3])
            GameTooltip:AddLine("Click: show or hide the window", 0.8, 0.8, 0.8)
            GameTooltip:AddLine((MenuUtil and MenuUtil.CreateContextMenu) and "Right-click: menu (turn-in run, settings)"
                or "Right-click: settings", 0.8, 0.8, 0.8)
            if db.turnInRun then GameTooltip:AddLine("Turn-in run in progress", 0.4, 0.9, 0.5) end
            GameTooltip:AddLine("Drag: move this button", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        minimapBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    PlaceMinimapButton()
    minimapBtn:SetShown(not db.hideMinimap)
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_QMT1 = "/qmt"
SlashCmdList["QMT"] = function(input)
    local cmd = (input or ""):match("^(%S*)"):lower()
    if cmd == "reset" then
        ResetSessions()
    elseif cmd == "zone" then
        local on = not QuestieZoneOnly()
        if SetQuestieZoneOnly(on) then
            print_("Questie tracker: " .. (on and "only quests in your current zone." or "quests from every zone."))
            if on and db.zoneOnlyPaused then print_("None of your tracked quests are here, so all of them show until you reach a zone with one.") end
            Refresh()
        else
            print_("Needs Questie.")
        end
    elseif cmd == "config" or cmd == "settings" or cmd == "options" then
        local ok, err = pcall(OpenConfig)
        if not ok then print_("Could not open settings: " .. tostring(err)) end
    elseif cmd == "show" then
        db.hidden = false; ui:Show()
    elseif cmd == "hide" then
        db.hidden = true; ui:Hide()
    elseif cmd == "debug" then
        Debug()
    elseif cmd == "zonedebug" then
        ZoneDebug()
    elseif cmd == "turnins" or cmd == "turnin" then
        if db.turnInRun then zt.EndRun("Turn-in run stopped.") else zt.StartRun() end
    elseif cmd == "kills" then
        local t, k = {}, {}
        print_("Quest Mob Tracker v" .. Version())
        for n, v in pairs(cleuSeen) do t[#t + 1] = n .. "=" .. v end
        for n, v in pairs(killVia) do k[#k + 1] = n .. "=" .. v end
        table.sort(t); table.sort(k)
        print_("Combat log events received: " .. (#t > 0 and table.concat(t, ", ") or "none"))
        print_("Kills counted by: " .. (#k > 0 and table.concat(k, ", ") or "nothing yet"))
        local d = {}
        for n, v in pairs(dbg) do d[#d + 1] = n .. "=" .. tostring(v) end
        table.sort(d)
        print_("Detail: " .. (#d > 0 and table.concat(d, ", ") or "no events yet"))
    elseif cmd == "trace" then
        db.traceLoot = not db.traceLoot
        print_("Trace " .. (db.traceLoot and "ON: prints each kill (and the path that counted it) and each money line." or "off"))
    elseif cmd == "scale" then
        local v = tonumber((input or ""):match("^%S+%s+(%S+)"))
        if v and v >= 0.4 and v <= 2 then
            db.scale = v; ui:SetScale(v)
        else
            print_("Usage: /qmt scale 0.4-2 (now " .. (db.scale or 0.85) .. ")")
        end
    elseif cmd == "alpha" then
        local v = tonumber((input or ""):match("^%S+%s+(%S+)"))
        if v and v >= 0 and v <= 1 then
            db.alpha = v
            ui:SetBackdropColor(0.06, 0.07, 0.09, v)
            ui:SetBackdropBorderColor(0, 0, 0, math.min(1, v + 0.2))
        else
            print_("Usage: /qmt alpha 0-1 (now " .. (db.alpha or 0.6) .. ")")
        end
    elseif cmd == "focus" then
        local name = (input or ""):match("^%S+%s+(.+)$")
        db.focus = name
        print_(name and ("Locked on quest matching '" .. name .. "'.") or "Auto-picking the quest you're working on.")
    elseif cmd == "history" then
        if #db.history == 0 then print_("No finished quests yet.") end
        for _, s in ipairs(db.history) do
            local k, x, c = 0, 0, 0
            for name in pairs(s.members) do
                local m = s.mobs[name]
                if m then k = k + m.kills; x = x + m.xp; c = c + m.copper end
            end
            print_(string.format("%s: %s, %d kills, %d xp, %s", s.title, FormatTime(s.elapsed), k, x, Money(c)))
        end
    else
        print_("/qmt show | hide | config | focus [quest] | turnins | scale <n> | alpha <n> | reset | history | kills | debug | trace")
    end
    Refresh()
end
