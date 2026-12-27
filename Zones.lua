-- Quest Mob Tracker: Zone tracking, Questie's zone filter and turn-in runs

local _, ns = ...
local Notice, print_, ReadQuestLog = ns.Notice, ns.print_, ns.ReadQuestLog

local function SuperTrackedId()
    local id
    if C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID then id = C_SuperTrack.GetSuperTrackedQuestID()
    elseif GetSuperTrackedQuestID then id = GetSuperTrackedQuestID() end
    -- while the game's arrow points at a hand-in pin we placed, that quest counts as the focused one
    if (not id or id == 0) and ns.pinQuestId and C_SuperTrack and C_SuperTrack.IsSuperTrackingUserWaypoint
        and C_SuperTrack.IsSuperTrackingUserWaypoint() then
        return ns.pinQuestId
    end
    return id
end

-- Questie's tracker setting "Only Show Quests In Current Zone": read, and switched from our settings or /qmt zone.
local function QuestieProfile()
    return Questie and type(Questie.db) == "table" and type(Questie.db.profile) == "table" and Questie.db.profile or nil
end
-- On in Questie, or on but paused by us in a zone without any of your quests (see UpdateZonePause)
local function QuestieZoneOnly()
    local p = QuestieProfile()
    return p and (p.trackerShowOnlyCurrentZoneQuests or (ns.db and ns.db.zoneOnlyPaused)) and true or false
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

-- whether a quest has work in the zone you're in: filed under it in the quest log, its DungeonJournal dungeon, or
-- (Questie) an open objective there. Unknown zone: true. Questie's answer is kept a few seconds per quest and zone.
local hereCache = {}
local function QuestHere(questId, questZone)
    local zone = GetRealZoneText and GetRealZoneText()
    if not zone or zone == "" or questZone == zone then return true end
    if questId and ns.DJDungeon and ns.DJDungeon(questId) == zone then return true end
    if not questId or not QuestieLoader or not QuestieLoader.ImportModule then return false end
    local ok, zoneId = pcall(function() return QuestieLoader:ImportModule("QuestiePlayer"):GetCurrentZoneId() end)
    if not ok or not zoneId or zoneId == 0 then return false end
    local key, now = questId .. ":" .. zoneId, GetTime()
    local c = hereCache[key]
    if c and now - c.at < 3 then return c.here end
    local ok2, here = pcall(QuestieWorkHere, questId, false, zoneId)
    here = ok2 and here and true or false
    hereCache[key] = { here = here, at = now }
    return here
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
-- Questie's tracker keeps its own list. With its "auto track" on (the default) it lists every quest you haven't
-- untracked in Questie, including ones the game doesn't watch, like those past the game's limit on tracked quests.
-- So "shown" means watched by the game or listed by Questie, and hiding a quest has to tell both.
local function QuestieTrackerModule()
    local p = QuestieProfile()
    if not (p and p.trackerEnabled) then return nil end
    local ok, T = pcall(function() return QuestieLoader:ImportModule("QuestieTracker") end)
    if ok and type(T) == "table" and T.IsTrackedByQuestie then return T end
end
local function QuestieLists(questId)
    local T = QuestieTrackerModule()
    if not T then return false end
    local ok, r = pcall(T.IsTrackedByQuestie, questId)
    return ok and r and true or false
end
local function Shown(questId) return Watched(questId) or QuestieLists(questId) end
local function Unshow(questId)
    if C_QuestLog and C_QuestLog.RemoveQuestWatch and C_QuestLog.GetQuestWatchType and Watched(questId) then
        pcall(C_QuestLog.RemoveQuestWatch, questId)   -- Questie's hook on this untracks it there too, when it can
    end
    if QuestieLists(questId) then
        local T = QuestieTrackerModule()
        if T.UntrackQuestId then pcall(T.UntrackQuestId, T, questId) end
    end
end
-- list a quest in Questie's tracker without a game watch (past the game's limit). True when it changed anything.
local function QuestieList(questId)
    if not QuestieTrackerModule() or QuestieLists(questId) then return false end
    local p, c = QuestieProfile(), Questie.db.char
    if type(c) ~= "table" then return false end
    if p.autoTrackQuests then
        if type(c.AutoUntrackedQuests) == "table" then c.AutoUntrackedQuests[questId] = nil end
    else
        if type(c.TrackedQuests) ~= "table" then c.TrackedQuests = {} end
        c.TrackedQuests[questId] = true
    end
    return true
end

-- Pinned quests (the star by the gear, /qmt pin): always tracked, and never untracked by zone tracking, making room
-- or turn-in runs. ns.db.pinned: questId -> title. A pinned quest that left the log stays pinned until the next quest
-- of its chain is picked up (Questie's data says which), and the pin moves to that one.
local function Pinned(id) return id and ns.db and ns.db.pinned and ns.db.pinned[id] and true or false end
local function TrackPinned()
    if not (ns.db and ns.db.pinned and next(ns.db.pinned)) then return end
    if not (C_QuestLog and C_QuestLog.AddQuestWatch and C_QuestLog.GetQuestWatchType) then return end
    local listed = false
    for _, q in ipairs(ReadQuestLog()) do
        if Pinned(q.questId) and not Shown(q.questId) then
            pcall(C_QuestLog.AddQuestWatch, q.questId)
            if not Watched(q.questId) and QuestieList(q.questId) then listed = true end
        end
    end
    if listed then UpdateQuestieTracker() end
end
-- the quests that follow a quest in Questie's data: its nextQuestInChain, and quests naming it as a prerequisite
local function FollowsPin(newId, pinId)
    local ok, r = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        if DB.QueryQuestSingle(pinId, "nextQuestInChain") == newId then return true end
        for _, key in ipairs({ "preQuestSingle", "preQuestGroup" }) do
            for _, pre in ipairs(DB.QueryQuestSingle(newId, key) or {}) do
                if pre == pinId then return true end
            end
        end
    end)
    return ok and r or false
end
-- called after each quest log scan: move pins along their chains
local pinSeen = {}   -- questIds in the log at the last scan
local function PinScan(log)
    local pins = ns.db and ns.db.pinned
    if not pins or not next(pins) then wipe(pinSeen); for _, q in ipairs(log) do if q.questId then pinSeen[q.questId] = true end end; return end
    if #log == 0 then return end   -- the log can read empty while loading
    local now, gone = {}, {}
    for _, q in ipairs(log) do
        if q.questId then
            now[q.questId] = true
            if pins[q.questId] then pins[q.questId] = q.title end   -- keep the title current
        end
    end
    for id in pairs(pins) do if not now[id] then gone[#gone + 1] = id end end
    local moved = false
    if #gone > 0 then
        for _, q in ipairs(log) do
            if q.questId and not pinSeen[q.questId] and not pins[q.questId] then
                for _, id in ipairs(gone) do
                    if pins[id] and FollowsPin(q.questId, id) then
                        pins[id] = nil
                        pins[q.questId] = q.title
                        moved = true
                        Notice("Pinned '" .. q.title .. "', next in the chain.")
                    end
                end
            end
        end
    end
    pinSeen = now
    if moved then pcall(TrackPinned) end
end
-- pin or unpin; questId and title of a quest in the log. Returns whether it's pinned now.
local function SetPinned(questId, title, on)
    if not questId then return false end
    ns.db.pinned = ns.db.pinned or {}
    ns.db.pinned[questId] = on and (title or true) or nil
    if on then
        if ns.db.autoTracked then ns.db.autoTracked[questId] = nil end   -- yours now, not zone tracking's
        pcall(TrackPinned)
    end
    if ns.Refresh then pcall(ns.Refresh) end   -- a pinned chain takes over the level bar
    return on and true or false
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
    if not (ns.db and ns.db.trackZoneQuests) then return end
    if not (C_QuestLog and C_QuestLog.AddQuestWatch and C_QuestLog.GetQuestWatchType) then return end
    local zone = GetRealZoneText and GetRealZoneText()
    if not zone or zone == "" then return end   -- still loading
    local inLog, log = {}, ReadQuestLog()
    if #log == 0 then return end   -- the log can read empty while loading: don't forget anything then
    for _, q in ipairs(log) do if q.questId then inLog[q.questId] = true end end
    ns.db.autoTracked = ns.db.autoTracked or {}
    local auto, here, list = ns.db.autoTracked, {}, QuestsHere()
    for _, q in ipairs(list) do here[q.questId] = true end
    -- untrack the last zone's quests first: the game caps how many quests can be watched
    local focused = SuperTrackedId()
    for id in pairs(auto) do
        if not inLog[id] or not Watched(id) then
            auto[id] = nil   -- handed in, abandoned, or untracked by you
        elseif not here[id] and id ~= focused and not Pinned(id) then   -- the focused quest stays tracked on the way to its zone
            if C_QuestLog.RemoveQuestWatch then pcall(C_QuestLog.RemoveQuestWatch, id) end
            auto[id] = nil
        end
    end
    -- "Untrack quests from other zones": on arriving, untrack every quest that isn't this zone's, tracked by hand or
    -- not, except the focused one. Once per visit, so a quest you track by hand afterwards stays.
    if ns.db.untrackOtherZones and zt.stripped ~= zone and C_QuestLog.RemoveQuestWatch then
        zt.stripped = zone
        local n = 0
        for _, q in ipairs(log) do
            if q.questId and not here[q.questId] and q.questId ~= focused and not Pinned(q.questId) and Shown(q.questId) then
                Unshow(q.questId)
                if not Shown(q.questId) then auto[q.questId] = nil; n = n + 1 end
            end
        end
        if n > 0 then Notice(string.format("Untracked %d quest%s from other zones.", n, n == 1 and "" or "s")) end
    end
    TrackPinned()   -- before this zone's quests, so they can't fill the list first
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
        if q.questId and not here[q.questId] and q.questId ~= focused and not Pinned(q.questId) and Watched(q.questId) then
            others[#others + 1] = q
        end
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
        tostring(ns.db.trackZoneQuests), tostring(QuestieZoneOnly()), tostring(ns.db.zoneOnlyPaused)))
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
                ns.db.autoTracked and ns.db.autoTracked[q.questId] and " (auto)" or ""))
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
                ns.db.autoTracked and ns.db.autoTracked[q.questId] and "  (auto)" or "", ok and "" or ("  error: " .. tostring(err))))
        end
    end
end

-- "Show all quests in towns", on unless turned off in settings
local function PauseInEmptyZones()
    return ns.db.pauseInTown ~= false
end
local function UpdateZonePause()
    local p = QuestieProfile()
    if not p then return end
    if not QuestieZoneOnly() then ns.db.zoneOnlyPaused = nil; return end
    local any = not PauseInEmptyZones()   -- turned off: always filter, ending any pause
    if not any then
        for _, q in ipairs(QuestsHere()) do
            if Watched(q.questId) then any = true; break end
        end
    end
    if p.trackerShowOnlyCurrentZoneQuests ~= any then
        p.trackerShowOnlyCurrentZoneQuests = any
        ns.db.zoneOnlyPaused = (not any) or nil
        UpdateQuestieTracker()
    end
end

local function UpdateZone()
    if ns.db.turnInRun then pcall(zt.RunUpdate); return end   -- zone tracking waits until the run is over
    pcall(TrackZoneQuests)
    pcall(TrackPinned)
    pcall(UpdateZonePause)
end

-- quest log updates come in bursts: look at the zone once they settle
local zoneUpdateDue
local function UpdateZoneSoon()
    if zoneUpdateDue or not (QuestieZoneOnly() or ns.db.trackZoneQuests or ns.db.turnInRun
        or (ns.db.pinned and next(ns.db.pinned))) then return end
    zoneUpdateDue = true
    C_Timer.After(1, function() zoneUpdateDue = nil; UpdateZone() end)
end

local function SetQuestieZoneOnly(on)
    local p = QuestieProfile()
    if not p then return false end
    p.trackerShowOnlyCurrentZoneQuests = on and true or false
    ns.db.zoneOnlyPaused = nil
    if on then UpdateZone() end
    UpdateQuestieTracker()
    return true
end

-- Turn-in run (/qmt turnins): every completed quest in the log is tracked and every one in progress untracked, from
-- all zones, so the tracker lists only hand-ins. Questie's "current zone only" filter is off meanwhile. Quests that
-- complete during the run are tracked as they do. The run ends by itself once nothing is left to hand in, or with
-- /qmt turnins again: then the quests you had tracked come back and zone tracking takes over again.
-- Returns how many quests it tracked and how many the game's limit kept out.
-- Questie's tracker header a quest is listed under (its collapsedZones key), or nil without Questie
function zt.QuestieGroup(questId)
    local ok, g = pcall(function()
        local a = QuestieLoader:ImportModule("ActiveQuests").Get(questId)
        return QuestieLoader:ImportModule("TrackerUtils").GetQuestGroupName(a.quest)
    end)
    if ok and type(g) == "string" then return g end
end

-- a collapsed header in Questie's tracker would hide a hand-in: open it for the run, and close it again afterwards
function zt.ExpandForRun(run)
    local c = Questie and Questie.db and Questie.db.char and Questie.db.char.collapsedZones
    if type(c) ~= "table" then return end
    run.expanded = run.expanded or {}
    local any = false
    for id in pairs(run.added) do
        local g = zt.QuestieGroup(id)
        if g and c[g] then c[g] = nil; run.expanded[g] = true; any = true end
    end
    if any then UpdateQuestieTracker() end
end

function zt.RunUpdate(starting)
    local run = ns.db.turnInRun
    if not run then return 0, 0 end
    local log = ReadQuestLog()
    if #log == 0 then return 0, 0 end   -- the log can read empty while loading
    local W = C_QuestLog
    run.added = run.added or {}
    -- untrack quests in progress first: the game caps how many quests can be watched. The game and Questie track a
    -- quest again when you accept it or make progress on it; unless the settings allow that, those are untracked
    -- again on later updates too, and come back when the run ends.
    run.tracked = run.tracked or {}
    local had = {}
    for _, id in ipairs(run.tracked) do had[id] = true end
    local focus = SuperTrackedId()   -- the quest focused in the game's tracker stays tracked, and is tracked if it isn't
    local listed = false   -- quests listed in Questie's tracker directly: it needs an update
    for _, q in ipairs(log) do
        -- the focused quest and pinned ones stay tracked through the run, and are tracked if they aren't
        if q.questId and (q.questId == focus or Pinned(q.questId)) and not q.complete and not Shown(q.questId) then
            pcall(W.AddQuestWatch, q.questId)
            if not Watched(q.questId) and QuestieList(q.questId) then listed = true end
        end
        -- Shown, not just watched: Questie's tracker lists quests the game doesn't watch (see QuestieLists)
        if (starting or not ns.db.runLetTrack) and q.questId and q.questId ~= focus and not Pinned(q.questId)
            and not q.complete and Shown(q.questId) then
            Unshow(q.questId)
            if not had[q.questId] then had[q.questId] = true; run.tracked[#run.tracked + 1] = q.questId end
        end
    end
    local done, n, refused, full = 0, 0, 0, false
    for _, q in ipairs(log) do
        if q.questId and q.complete then
            done = done + 1
            -- each one only once, so a quest you untrack yourself stays untracked; after one refusal, stop asking the
            -- game until a hand-in makes room (each refused add puts an error on screen). Questie's tracker can
            -- still list the rest.
            if not run.added[q.questId] and not Shown(q.questId) then
                if not full then
                    pcall(W.AddQuestWatch, q.questId)
                    if not Watched(q.questId) then full = true end
                end
                if not Watched(q.questId) and QuestieList(q.questId) then listed = true end
            end
            if Shown(q.questId) then
                if not run.added[q.questId] then n = n + 1 end
                run.added[q.questId] = true
            elseif not run.added[q.questId] then
                refused = refused + 1
            end
        end
    end
    if listed then UpdateQuestieTracker() end
    pcall(zt.ExpandForRun, run)
    if done == 0 and not starting then zt.EndRun("Turn-in run done: nothing left to hand in.") end
    return n, refused
end

function zt.StartRun()
    local W = C_QuestLog
    if not (W and W.AddQuestWatch and W.RemoveQuestWatch and W.GetQuestWatchType) then
        print_("Turn-in runs need the game's quest tracking functions, which this client doesn't have."); return
    end
    local any, tracked, focus = false, {}, SuperTrackedId()
    for _, q in ipairs(ReadQuestLog()) do
        if q.questId then
            if q.complete then any = true
            elseif Shown(q.questId) and q.questId ~= focus and not Pinned(q.questId) then tracked[#tracked + 1] = q.questId end
        end
    end
    if not any then print_("No completed quests in your log to hand in."); return end
    ns.db.turnInRun = { tracked = tracked, zoneOnly = QuestieZoneOnly(), added = {} }
    local p = QuestieProfile()
    if p and ns.db.turnInRun.zoneOnly then
        p.trackerShowOnlyCurrentZoneQuests = false
        ns.db.zoneOnlyPaused = nil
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
    local run = ns.db.turnInRun
    if not run then return end
    ns.db.turnInRun = nil
    local W, inLog = C_QuestLog, {}
    for _, q in ipairs(ReadQuestLog()) do if q.questId then inLog[q.questId] = true end end
    -- back to how it was: the run's quests untracked, yours tracked again
    for id in pairs(run.added or {}) do
        if inLog[id] and Shown(id) and not Pinned(id) then Unshow(id) end
    end
    local full = false
    for _, id in ipairs(run.tracked or {}) do
        if inLog[id] and not Shown(id) then
            if not full then
                pcall(W.AddQuestWatch, id)
                full = not Watched(id)
            end
            -- past the game's limit: listed in Questie's tracker if it's on, otherwise left untracked
            if not Watched(id) then QuestieList(id) end
        end
    end
    local c = Questie and Questie.db and Questie.db.char and Questie.db.char.collapsedZones
    if type(c) == "table" then for g in pairs(run.expanded or {}) do c[g] = true end end   -- headers we opened
    local p = QuestieProfile()
    if p and run.zoneOnly then p.trackerShowOnlyCurrentZoneQuests = true end
    UpdateZone()
    UpdateQuestieTracker()
    if msg then print_(msg) end
end

-- for the addon's other files
ns.QuestHere = QuestHere
ns.SuperTrackedId, ns.QuestieProfile, ns.QuestieZoneOnly, ns.zt, ns.ZoneDebug = SuperTrackedId, QuestieProfile, QuestieZoneOnly, zt, ZoneDebug
ns.Pinned, ns.SetPinned, ns.PinScan, ns.TrackPinned = Pinned, SetPinned, PinScan, TrackPinned
ns.PauseInEmptyZones, ns.UpdateZone, ns.UpdateZoneSoon, ns.SetQuestieZoneOnly = PauseInEmptyZones, UpdateZone, UpdateZoneSoon, SetQuestieZoneOnly
