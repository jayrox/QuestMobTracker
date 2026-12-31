-- Quest Mob Tracker: Quest log: Questie lookups, rewards, turn-in detection, timers and the quest scan

local _, ns = ...
local AddLoot, Adopt, cleuSeen, FormatTime, Mob = ns.AddLoot, ns.Adopt, ns.cleuSeen, ns.FormatTime, ns.Mob
local NewSession, Notice, pending, print_, Related = ns.NewSession, ns.Notice, ns.pending, ns.print_, ns.Related
local Version = ns.Version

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
        if ns.slainSuffix and name:sub(-#ns.slainSuffix) == ns.slainSuffix then
            name = name:sub(1, #name - #ns.slainSuffix)
        end
    end
    return name
end

-- Optional: Questie's database. Returns a set of mob names (or nil) for a quest.
local function QuestieMobs(questId)
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    local ok, result, result2, result3, result4 = pcall(function()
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
        local fromMain, elsewhere, extraNpc = {}, {}, false   -- which creatures only the main objective names
        local function addNpc(id, main)
            local name = id and DB.QueryNPCSingle(id, "name")
            if not name then return end
            if main then fromMain[name] = true else elsewhere[name] = true end
            if not names[name] then names[name] = true; count = count + 1 end
        end
        for _, o in ipairs(objectives[1] or {}) do addNpc(o[1], true) end      -- creature objectives
        for _, o in ipairs(objectives[5] or {}) do                              -- kill credit objectives
            for _, id in ipairs(type(o[1]) == "table" and o[1] or {}) do addNpc(id) end
            addNpc(o[2])
        end
        -- Questie's extra objectives: mobs it names on its own ("Slay ghouls to free Darrowshire spirits")
        local extra = DB.QueryQuestSingle(questId, "extraObjectives")
        for _, o in ipairs(type(extra) == "table" and extra or {}) do
            for _, ref in ipairs(type(o) == "table" and type(o[5]) == "table" and o[5] or {}) do
                if ref[1] == "monster" or ref[1] == "killcredit" then addNpc(ref[2]); extraNpc = true
                elseif ref[1] == "object" then addObj(ref[2]) end
            end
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
        -- with mobs to kill from an extra objective, a creature only the main objective names is what you
        -- collect, not fight (the Darrowshire spirits you free): shown as "objective" until it gets a kill
        local objOnly
        if extraNpc then
            for name in pairs(fromMain) do
                if not elsewhere[name] then objOnly = objOnly or {}; objOnly[name] = true end
            end
        end
        return count > 0 and names or nil, ocount > 0 and objects or nil, scount > 0 and srcItems or nil, objOnly
    end)
    if not ok then return nil end
    return result, result2, result3, result4
end

-- Optional (Questie): which sources serve which objective, keyed by the objective's name as the quest log gives it
-- (the item, or the creature): name -> { source name = true }. The source list puts the ones for unfinished objectives
-- first. Cached in memory per quest.
-- the quest chain a quest is part of, from Questie, as steps first to last. A step is one quest, or several done side
-- by side (the three drakes of the Test of Skulls) when the quest after them needs them all (preQuestGroup). Returns
-- the steps, each { title=, quests = { {id=, title=}, ... } }, and the index of the step the quest is in; nil when it
-- isn't in a chain of three or more steps. The structure is kept per quest; who has done what is up to the caller.
local chainCache, chainNext, chainNextFrom = {}, nil, nil
local function ChainDB()
    local DB = QuestieLoader:ImportModule("QuestieDB")
    if not DB or not DB.QueryQuestSingle then return nil end
    if type(DB.QuestPointers) == "table" and not next(DB.QuestPointers) then return nil end   -- not loaded yet
    local okC, corr = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieCorrections")
    local hidden = okC and type(corr) == "table" and type(corr.hiddenQuests) == "table" and corr.hiddenQuests or {}
    return DB, hidden
end
-- quests that name a quest as their prerequisite, for chains whose next step isn't recorded (built once, on demand)
local function FollowersOf(DB, hidden, id)
    -- built again if Questie's quest list is replaced (it's empty until its DB is ready)
    if not chainNext or chainNextFrom ~= DB.QuestPointers then
        chainNext, chainNextFrom = {}, DB.QuestPointers
        for k, v in pairs(DB.QuestPointers or {}) do
            local q = type(k) == "number" and k or v
            if type(q) == "number" and not hidden[q] then
                for _, field in ipairs({ "preQuestGroup", "preQuestSingle" }) do
                    local pre = DB.QueryQuestSingle(q, field)
                    for _, p in ipairs(type(pre) == "table" and pre or {}) do
                        if type(p) == "number" then
                            chainNext[p] = chainNext[p] or {}
                            table.insert(chainNext[p], q)
                        end
                    end
                end
            end
        end
    end
    return chainNext[id] or {}
end
local function ChainPart(DB, hidden, id)
    local function Group(q)   -- prerequisites all needed, when there are several
        local g = DB.QueryQuestSingle(q, "preQuestGroup")
        if type(g) ~= "table" or #g < 2 then return nil end
        for _, x in ipairs(g) do if type(x) ~= "number" then return nil end end
        return g
    end
    local function Next(q)
        local nextOf = DB.GetNextQuestInChain or function(x) return DB.QueryQuestSingle(x, "nextQuestInChain") end
        local nx = nextOf(q)
        if type(nx) == "number" and nx ~= 0 then return nx end
        local f = FollowersOf(DB, hidden, q)
        for _, x in ipairs(f) do local g = Group(x) if g then return x end end   -- joins a group back together first
        return f[1]
    end
    local function Prev(q)
        local g = Group(q)
        if g then return g[1] end
        local pre = DB.QueryQuestSingle(q, "preQuestSingle")
        if type(pre) ~= "table" or #pre == 0 then return nil end
        for _, p in ipairs(pre) do if DB.QueryQuestSingle(p, "nextQuestInChain") == q then return p end end
        return type(pre[1]) == "number" and pre[1] or nil
    end
    -- the quests done side by side with q: the group the quest after it needs, if q is in it
    local function StageOf(q)
        local nx = Next(q)
        local g = nx and Group(nx)
        if g then for _, x in ipairs(g) do if x == q then return g, nx end end end
        return { q }, nx
    end
    return StageOf, Prev
end
local function QuestieChain(questId)
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    local c = chainCache[questId]
    if c == nil then
        local ok, out = pcall(function()
            local DB, hidden = ChainDB()
            if not DB then return nil end
            local StageOf, Prev = ChainPart(DB, hidden, questId)
            local seen, stages = {}, {}
            local function Mark(st) for _, q in ipairs(st) do if seen[q] then return false end end
                for _, q in ipairs(st) do seen[q] = true end return true end
            local here, nx = StageOf(questId)
            Mark(here)
            local back, cur = {}, here
            while #back < 50 do   -- back to the first step
                local p = Prev(cur[1])
                if not p then break end
                local st = StageOf(p)
                if not Mark(st) then break end
                table.insert(back, 1, st)
                cur = st
            end
            for _, st in ipairs(back) do stages[#stages + 1] = st end
            stages[#stages + 1] = here
            local at = #stages
            while nx and #stages < 100 do   -- on to the last
                local st, after = StageOf(nx)
                if not Mark(st) then break end
                stages[#stages + 1] = st
                nx = after
            end
            local steps = {}
            for i, st in ipairs(stages) do
                local qs = {}
                for j, q in ipairs(st) do
                    local t = DB.QueryQuestSingle(q, "name")
                    qs[j] = { id = q, title = type(t) == "string" and t or ("Quest " .. q) }
                end
                local title = qs[1].title
                if #qs > 1 then   -- what the names share: "The Test of Skulls"
                    title = title:match("^(.-),") or title
                    for _, q in ipairs(qs) do if q.title:sub(1, #title) ~= title then title = qs[1].title break end end
                end
                steps[i] = { title = title, quests = qs }
            end
            return { steps = steps, at = at }
        end)
        if not ok or out == nil then return nil end   -- Questie not ready: ask again later
        c = #out.steps >= 3 and out or false
        chainCache[questId] = c
    end
    if not c then return nil end
    return c.steps, c.at
end
-- Questie's chain, else one learned from your own turn-ins (Links.lua)
local function QuestChain(questId)
    local steps, at = QuestieChain(questId)
    if steps then return steps, at end
    if ns.LearnedChain then return ns.LearnedChain(questId) end
end

local objSrcCache = {}
local function QuestieObjSources(questId)
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    if objSrcCache[questId] ~= nil then return objSrcCache[questId] or nil end
    local ok, out = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        if not DB or not DB.QueryQuestSingle or not DB.QueryNPCSingle then return nil end
        local objectives = DB.QueryQuestSingle(questId, "objectives")
        if type(objectives) ~= "table" then return nil end
        local t, any = {}, false
        local function add(key, src)
            if type(key) ~= "string" or type(src) ~= "string" then return end
            t[key] = t[key] or {}; t[key][src] = true; any = true
        end
        local function npc(id) return id and DB.QueryNPCSingle(id, "name") end
        for _, o in ipairs(objectives[1] or {}) do                              -- creatures to kill
            local n = npc(o[1]); add(n, n); add(o[2], n)
        end
        for _, o in ipairs(objectives[5] or {}) do                              -- kill credit
            local credit = npc(o[2])
            for _, id in ipairs(type(o[1]) == "table" and o[1] or {}) do
                local n = npc(id); add(credit, n); add(o[3], n)
            end
        end
        for _, o in ipairs(objectives[3] or {}) do                              -- items, from creatures and objects
            local iname = o[1] and DB.QueryItemSingle and DB.QueryItemSingle(o[1], "name")
            if type(iname) == "string" then
                for _, id in ipairs(DB.QueryItemSingle(o[1], "npcDrops") or {}) do add(iname, npc(id)) end
                for _, id in ipairs(DB.QueryItemSingle(o[1], "objectDrops") or {}) do
                    add(iname, DB.QueryObjectSingle and DB.QueryObjectSingle(id, "name"))
                end
            end
        end
        return any and t or false   -- false: Questie has the quest, with nothing to link
    end)
    if not ok or out == nil then return nil end   -- nil until Questie's DB is ready: asked again next time
    objSrcCache[questId] = out
    return out or nil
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

-- Optional (Questie): where the quest is handed in, as "Name" and a second line "Continent, Zone · x, y". Inside a
-- dungeon Questie usually has no position: then the second line names the dungeon, from DungeonJournal's map
-- ("Blackrock Depths · on DungeonJournal's map, floor 2") or Questie's zone names. Without Questie, DungeonJournal's
-- spot alone. Cached; a failed lookup (database not ready, or no data) is retried after 30s.
local destCache, destFailedAt, destPoint = {}, {}, {}   -- destPoint: questId -> {map=, x=, y=, name=} (x, y 0-1)
local function QuestieZoneName(areaId)
    local l10n = QuestieLoader:ImportModule("l10n")
    for _, zones in pairs(l10n and type(l10n.zoneLookup) == "table" and l10n.zoneLookup or {}) do
        if type(zones) == "table" and type(zones[areaId]) == "string" then return zones[areaId] end
    end
end
local function QuestDestination(questId)
    if not questId then return nil end
    if destCache[questId] then return destCache[questId] end
    if destFailedAt[questId] and GetTime() - destFailedAt[questId] < 30 then return nil end
    local ok, text = pcall(function()
        local name, spawns
        if QuestieLoader and QuestieLoader.ImportModule then
            local DB = QuestieLoader:ImportModule("QuestieDB")
            local fin = DB and DB.QueryQuestSingle and DB.QueryQuestSingle(questId, "finishedBy")
            if type(fin) == "table" then
                local npcId = type(fin[1]) == "table" and fin[1][1] or nil
                local objId = type(fin[2]) == "table" and fin[2][1] or nil
                if npcId then
                    name, spawns = DB.QueryNPCSingle(npcId, "name"), DB.QueryNPCSingle(npcId, "spawns")
                elseif objId then
                    name, spawns = DB.QueryObjectSingle(objId, "name"), DB.QueryObjectSingle(objId, "spawns")
                end
            end
        end
        local dj = ns.DJHandIn and ns.DJHandIn(questId)
        name = name or (dj and dj.name)
        if not name then return nil end
        local parts = { name }
        local areaId, anyArea
        for id, pts in pairs(type(spawns) == "table" and spawns or {}) do   -- lowest area id with a real point, so the choice is stable
            if type(pts) == "table" and pts[1] and (pts[1][1] or -1) > 0 and (not areaId or id < areaId) then areaId = id end
            if not anyArea or id < anyArea then anyArea = id end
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
            if mapId then destPoint[questId] = { map = mapId, x = pt[1] / 100, y = pt[2] / 100, name = name } end
        else
            -- no position: the dungeon it's in
            local dungeon = (dj and dj.dungeon) or (anyArea and QuestieZoneName(anyArea)) or (ns.DJDungeon and ns.DJDungeon(questId))
            if dungeon then parts[#parts + 1] = "inside " .. dungeon end
            if dj then parts[#parts + 1] = "on DungeonJournal's map" .. (dj.floor and (", floor " .. dj.floor) or "") end
        end
        return parts[1] .. (parts[2] and ("\n" .. table.concat(parts, "  ·  ", 2)) or "")
    end)
    if ok and text then destCache[questId] = text; return text end
    destFailedAt[questId] = GetTime()
end

-- Puts a pin on the world map at where the quest is handed in, with an arrow: TomTom's when it's loaded, otherwise the
-- game's own, by focusing the pin. While the game's arrow points at it, the quest still counts as focused (ns.pinQuestId).
local lastTomTom
local function SetHandInWaypoint(questId, title)
    local p = questId and destPoint[questId]
    if not p then return false end
    local did = {}
    if TomTom and TomTom.AddWaypoint then
        pcall(function()
            if lastTomTom and TomTom.RemoveWaypoint then TomTom:RemoveWaypoint(lastTomTom) end
            lastTomTom = nil
            lastTomTom = TomTom:AddWaypoint(p.map, p.x, p.y, { title = p.name .. (title and (" (" .. title .. ")") or ""),
                from = "Quest Mob Tracker", persistent = false, minimap = true, world = true })
        end)
        if lastTomTom then did[#did + 1] = "TomTom arrow" end
    end
    if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
        local ok = pcall(function()
            if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(p.map) then error("no pins on this map") end
            C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(p.map, p.x, p.y))
        end)
        if ok then
            did[#did + 1] = "map pin"
            if did[1] ~= "TomTom arrow" and C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                ns.pinQuestId = questId
                if pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) then
                    did[#did] = "map pin and arrow"
                    -- the game's arrow only shows with its in-game navigation setting on, which can be off
                    local get = (C_CVar and C_CVar.GetCVarBool) or GetCVarBool
                    local okNav, on = pcall(get, "showInGameNavigation")
                    if okNav and on == false then
                        print_("The game's arrow is hidden: turn on in-game navigation with /console showInGameNavigation 1")
                    end
                end
            end
        end
    end
    if #did == 0 then
        print_("Couldn't place a waypoint: this client has no map pins, and TomTom isn't loaded.")
    else
        print_(string.format("%s set for %s, %.1f, %.1f.", table.concat(did, " and "), p.name, p.x * 100, p.y * 100))
    end
    return #did > 0
end
local function HasHandInPoint(questId) return questId and destPoint[questId] ~= nil end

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

-- At max level, with a faction shown as the experience bar, the level bar tracks that reputation in place of XP:
-- { name =, id =, standing =, min =, max =, value = }, or nil.
local function AtMaxLevel()
    local lvl, cap = UnitLevel("player"), GetMaxPlayerLevel and GetMaxPlayerLevel()
    return (IsPlayerAtEffectiveMaxLevel and IsPlayerAtEffectiveMaxLevel())
        or (type(lvl) == "number" and type(cap) == "number" and cap > 0 and lvl >= cap)
        or (not cap and UnitXPMax and (UnitXPMax("player") or 0) <= 0)   -- no XP left to earn
        or false
end
local function WatchedRep()
    if not AtMaxLevel() then return nil end
    if C_Reputation and C_Reputation.GetWatchedFactionData then
        local d = C_Reputation.GetWatchedFactionData()
        if type(d) == "table" and type(d.name) == "string" and d.name ~= "" and d.factionID and d.factionID > 0 then
            return { name = d.name, id = d.factionID, standing = d.reaction, min = d.currentReactionThreshold or 0,
                max = d.nextReactionThreshold or 0, value = d.currentStanding or 0 }
        end
    end
    if GetWatchedFactionInfo then
        local name, standing, mn, mx, value, id = GetWatchedFactionInfo()
        if type(name) == "string" and name ~= "" then
            return { name = name, id = id, standing = standing, min = mn or 0, max = mx or 0, value = value or 0 }
        end
    end
end
-- Optional (Questie): the reputation a quest gives a faction, with Questie's bonuses (Diplomat and the like); its raw
-- database value if that fails. Also returns why the first try failed, for /qmt debug.
local function QuestRepReward(questId, factionId, factionName)
    -- what the quest gave when you last turned it in wins: it's what the game paid, and it covers quests Questie lacks
    local learned = questId and factionName and ns.db and ns.db.repLearned and ns.db.repLearned[questId]
    if learned and learned[factionName] then return learned[factionName], nil, true end
    if not questId or not factionId or not QuestieLoader or not QuestieLoader.ImportModule then return 0 end
    local function Sum(list)
        local n = 0
        for _, e in ipairs(type(list) == "table" and list or {}) do
            if type(e) == "table" and e[1] == factionId and type(e[2]) == "number" then n = n + e[2] end
        end
        return n
    end
    local ok, total = pcall(function()
        local QR = QuestieLoader:ImportModule("QuestieReputation")
        return Sum(QR.GetReputationReward(questId))
    end)
    if ok then return total end
    local ok2, raw = pcall(function()
        return Sum(QuestieLoader:ImportModule("QuestieDB").QueryQuestSingle(questId, "reputationReward"))
    end)
    return ok2 and raw or 0, tostring(total)
end

ns.pendingXP = 0   -- reward XP of every completed quest in the log (not yet turned in); reputation, in rep mode
local pendingList = {}  -- reward XP of each completed quest, for the bar dividers
local pendingTitles = {}  -- the title of each pendingList entry, to light up the shown quest's segment
local pendingIds = {}  -- the quest ID of each pendingList entry, to open it in the quest log
local completedQuests = {}  -- {title=, zone=, xp=, copper=} of each completed quest, for the Shift tooltip
ns.focusXP = 0   -- reward XP of the shown quest when it is not complete yet
local inProgress = {}   -- quests not yet complete, in log order: {title=, xp=, frac=, watched=}, for the bar's progress segments
ns.trackedXP = 0   -- reward XP of the in-progress quests shown on the bar
ns.completeCount = 0   -- quests in the log that are complete (not yet turned in)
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

-- Reputation a turn-in gave, learned from the reputation lines that come with it, for quests Questie has no reward
-- for (Forever's own, like the Scourge invasion ones): saved as questId -> faction -> amount. The lines can come
-- just before or after the turn-in; a mob kill's few points nearby lose to the larger quest reward.
local repNear, lastTurnIn, learning = {}, nil, {}   -- learning: questId -> factions already seen at this turn-in
local function LearnRep(questId, name, n)
    if not questId or not name or not n or n <= 0 then return end
    ns.db.repLearned = ns.db.repLearned or {}
    local t = ns.db.repLearned[questId] or {}
    ns.db.repLearned[questId] = t
    local seen = learning[questId] or {}
    learning[questId] = seen
    t[name] = seen[name] and math.max(t[name] or 0, n) or n   -- a new turn-in replaces what the last one gave
    seen[name] = true
end
local function RepGained(name, n)
    local now = GetTime()
    if lastTurnIn and now - lastTurnIn.at < PAIR_WINDOW then
        LearnRep(lastTurnIn.id, name, n)
    else
        for i = #repNear, 1, -1 do if now - repNear[i].at > PAIR_WINDOW then table.remove(repNear, i) end end
        repNear[#repNear + 1] = { name = name, n = n, at = now }
    end
end

local function CountTurnIn(title, via)
    local now = GetTime()
    -- counted already: a late signal for the same turn-in can follow a minute later
    if turns.at[title] then return end
    if not turns.inLog[title] then
        Dbg("turn-ins skipped (not in the log this session)")
        if ns.db and ns.db.traceLoot then print_("turn-in trace: '" .. tostring(title) .. "' via " .. via .. " skipped, not in the log this session") end
        return
    end
    turns.at[title] = now
    lastTurnInAt = now
    -- marked, so picking the quest up again (a repeatable) starts afresh instead of resuming this session
    local done = ns.db and ns.db.quests and ns.db.quests[title]
    if done then
        done.turnedIn = true
    elseif ns.db and ns.db.history then
        for i = #ns.db.history, 1, -1 do
            if ns.db.history[i].title == title then ns.db.history[i].turnedIn = true; break end
        end
    end
    local qid
    for id, t in pairs(titleById) do if t == title and id > 0 then qid = id end end
    if qid then
        learning[qid] = nil
        lastTurnIn = { id = qid, at = now }
        for _, r in ipairs(repNear) do if now - r.at < PAIR_WINDOW then LearnRep(qid, r.name, r.n) end end
        wipe(repNear)
    end
    -- a reward line belonging to this turn-in must not be matched with some other quest leaving the log
    if now - reward.at < PAIR_WINDOW then reward.used = true end
    for i = #left, 1, -1 do if left[i].title == title then table.remove(left, i) end end
    login.turnedIn = login.turnedIn + 1
    Dbg("turn-ins")
    if ns.db and ns.db.traceLoot then print_("turn-in trace: '" .. tostring(title) .. "' counted via " .. via) end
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
    ns.db.history[#ns.db.history + 1] = s
    while #ns.db.history > 20 do table.remove(ns.db.history, 1) end
    if ns.db.quests[title] == s then ns.db.quests[title] = nil end
    pending[title] = nil
end

-- A quest abandoned (a wipe, an escort gone wrong) and picked up again carries on with its old session: the latest
-- one in the history with its title, unless that one was turned in. Sessions archived before turn-ins were marked
-- count as turned in when Questie has the quest as completed.
local function Resume(title, questId)
    if ns.db.resumeAbandoned == false then return nil end   -- "Resume abandoned quests" turned off
    local h = ns.db.history or {}
    for i = #h, 1, -1 do
        local old = h[i]
        if old.title == title then
            if old.turnedIn then return nil end
            local ok, c = pcall(function() return Questie.db.char.complete[questId or old.questId] end)
            if ok and c then return nil end
            table.remove(h, i)
            old.active, old.resumeChecked, old.lastActive = true, true, nil
            return old
        end
    end
end
-- anything counted yet: kills, drops or items
local function Counted(s)
    for _, m in pairs(s.mobs or {}) do
        if (m.kills or 0) + (m.drops or 0) + (m.items or 0) > 0 then return true end
    end
    return false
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
    ns.completeCount = 0
    local rep = WatchedRep()
    ns.barRep = rep
    -- what a quest adds to the bar: its XP, or in rep mode the reputation it gives the watched faction
    local function BarAmount(questId)
        if rep then return (QuestRepReward(questId, rep.id, rep.name)) end
        return QuestRewardXP(questId) or 0
    end
    for _, q in ipairs(log) do
        titleById[q.questId or 0] = q.title
        turns.inLog[q.title] = true
        -- still in the log well after it was counted: picked up again (a repeatable), so it can count again
        if turns.at[q.title] and GetTime() - turns.at[q.title] > 15 then turns.at[q.title] = nil end
        if q.complete then
            ns.completeCount = ns.completeCount + 1
            local r = BarAmount(q.questId)
            local money = QuestRewardMoney(q.questId)   -- also warms the cache while the quest is still in the log
            completedQuests[#completedQuests + 1] = { title = q.title, zone = q.zone, xp = QuestRewardXP(q.questId) or 0,
                rep = rep and r or nil, copper = money or 0 }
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
            local r = BarAmount(q.questId)
            if r > 0 then
                inProgress[#inProgress + 1] = { title = q.title, questId = q.questId, xp = r, frac = n > 0 and sum / n or 0, watched = q.watched }
            end
        end
    end
    ns.pendingXP = pend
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
            local s = ns.db.quests[title]
            if not s or not s.active then
                if s then ArchiveSession(title, s) end
                s = Resume(title, q.questId)
                if s then
                    Notice("Picked up '" .. title .. "' again: carrying on from " .. FormatTime(s.elapsed) .. ". /qmt fresh to start over.")
                else
                    s = NewSession(title)
                    s.resumeChecked = true
                    Notice("Tracking '" .. title .. "'.")
                end
                ns.db.quests[title] = s
            elseif not s.resumeChecked then
                -- a session from before resuming existed: if nothing's counted on it yet, the abandoned one takes over
                s.resumeChecked = true
                local old = not Counted(s) and Resume(title, q.questId)
                if old then
                    old.elapsed, old.idle = old.elapsed + s.elapsed, (old.idle or 0) + (s.idle or 0)
                    s = old
                    ns.db.quests[title] = s
                    Notice("Picked up '" .. title .. "' again: carrying on from " .. FormatTime(s.elapsed) .. ". /qmt fresh to start over.")
                end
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
            -- knownV 4: also required items' sources, Questie's extra objectives and the objective-only creatures,
            -- so sessions saved before that are read again
            if s.knownV ~= 4 or (not s.known and not s.knownObjs) then
                local k, ko, si, oo = QuestieMobs(q.questId)   -- nil until Questie's DB is ready
                if k or ko or si then
                    s.known, s.knownObjs, s.sourceItems, s.objectiveOnly, s.knownV = k, ko, si, oo, 4
                    s.knownDJ = nil
                end
            end
            -- no Questie data on its mobs: the bosses DungeonJournal's objective for it names (Forever's dungeons)
            if s.knownV ~= 4 and (not s.known or s.knownDJ) then
                local bosses = ns.DJBosses and ns.DJBosses(q.questId)
                s.known, s.knownDJ = bosses, bosses and true or nil
            end
            for _, o in ipairs(objs) do
                -- with Questie data, ignore "monster" objectives that aren't real mobs
                if o.type == "monster" and (not s.known or s.knownDJ or s.known[o.name]) then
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

    for title, s in pairs(ns.db.quests) do
        if s.active and not seen[title] then
            s.active = false
            QuestLeftLog(title)
            Notice("'" .. title .. "' left your log. Total time in log " .. FormatTime(s.elapsed + (s.idle or 0))
                .. " (active " .. FormatTime(s.elapsed) .. ").")
            ArchiveSession(title, s)
        end
    end
    if ns.PinScan then pcall(ns.PinScan, log) end   -- Zones.lua: pins move along their quest chains
end

-- /qmt fresh: the shown quest starts over from zero; its session so far goes to the history
local function StartFresh(s)
    if not (s and s.active ~= false and s.title and ns.db.quests[s.title] == s) then return false end
    local title = s.title
    ArchiveSession(title, s)
    local new = NewSession(title)
    new.resumeChecked, new.questId, new.objectives, new.zone = true, s.questId, s.objectives, s.zone
    new.known, new.knownObjs, new.sourceItems, new.objectiveOnly, new.knownV = s.known, s.knownObjs, s.sourceItems, s.objectiveOnly, s.knownV
    ns.db.quests[title] = new
    pcall(ScanQuests)
    return true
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
        local rep = WatchedRep()
        if rep then
            local n, err, learned = QuestRepReward(q.questId, rep.id, rep.name)
            print_(string.format("    %s reputation: %d%s%s", rep.name, n, learned and " (learned from a turn-in)" or "",
                err and (" (Questie's bonus calculation failed: " .. err .. ")") or ""))
        end
    end
end

-- for the addon's other files
ns.QuestieObjSources = QuestieObjSources
ns.QuestChain = QuestChain
ns.QuestieItemSources, ns.ItemsNotLooted, ns.IsBobber, ns.FishingSpotHere, ns.QuestDescription = QuestieItemSources, ItemsNotLooted, IsBobber, FishingSpotHere, QuestDescription
ns.ReadQuestLog, ns.Try, ns.pendingList, ns.pendingTitles, ns.pendingIds = ReadQuestLog, Try, pendingList, pendingTitles, pendingIds
ns.completedQuests, ns.inProgress, ns.login, ns.dbg, ns.Dbg = completedQuests, inProgress, login, dbg, Dbg
ns.titleById, ns.CountTurnIn, ns.QuestRewardSeen, ns.TimeLeft, ns.WINDOWS = titleById, CountTurnIn, QuestRewardSeen, TimeLeft, WINDOWS
ns.CRAFTED, ns.recentChatItem, ns.OnWindowEvent, ns.WindowSource, ns.CreditOther = CRAFTED, recentChatItem, OnWindowEvent, WindowSource, CreditOther
ns.RepGained, ns.StartFresh, ns.QuestRepReward, ns.AtMaxLevel = RepGained, StartFresh, QuestRepReward, AtMaxLevel
-- a turn-in a moment ago: reputation lines now are its reward, not a kill's
ns.TurnInNear = function() return GetTime() - lastTurnInAt < PAIR_WINDOW end
ns.ArchiveSession, ns.ScanQuests, ns.Debug, ns.WatchedRep = ArchiveSession, ScanQuests, Debug, WatchedRep
ns.SetHandInWaypoint, ns.HasHandInPoint, ns.QuestDestination = SetHandInWaypoint, HasHandInPoint, QuestDestination
