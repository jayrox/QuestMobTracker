-- Quest Mob Tracker: Questie's version, and whether the parts of Questie QMT reads are still there
--
-- Nothing about quests is hardcoded: mobs, sources, chains, rewards and hand-ins all come from Questie at runtime.
-- What QMT keeps between sessions is each quest's Questie mob lists (s.known, s.knownObjs, s.sourceItems,
-- s.objectiveOnly), so when Questie's version changes those are dropped and read again. The other Questie caches
-- (chains, objective sources, NPC ids) only live in memory and start empty every session anyway.
--
-- Questie can also rename or reshape what QMT reads (its modules, functions and quest fields aren't a public API). A
-- check runs once per Questie version (and QMT version), when Questie's database is ready: anything missing is named
-- in chat with the version, and again on each login while it's still missing. `/qmt questie` runs it again.

local _, ns = ...
local print_, Notice = ns.print_, ns.Notice

local WAIT_STEP, WAIT_MAX = 2, 120   -- seconds between looks for Questie's database, and how long to keep looking
local SCAN_LIMIT = 6000              -- quests looked at to find each quest field at least once

local function GetMeta(addon, key)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ok, v = pcall(get, addon, key)
    return ok and type(v) == "string" and v ~= "" and v or nil
end

local function QuestieLoaded()
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    local ok, on = pcall(loaded, "Questie")
    return ok and on and QuestieLoader and QuestieLoader.ImportModule and true or false
end

local function QuestieVersion() return GetMeta("Questie", "Version") end

-- Questie's ImportModule makes an empty module for a name it doesn't know, so checks look for functions, not modules
local function Mod(name)
    local ok, m = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
    return ok and type(m) == "table" and m or nil
end
local function Fn(t, k) return t ~= nil and type(t[k]) == "function" end

local function DBReady()
    local DB = Mod("QuestieDB")
    return DB and type(DB.QuestPointers) == "table" and next(DB.QuestPointers) ~= nil and DB or nil
end

---------------------------------------------------------------------------
-- The check: what QMT reads from Questie, and the feature each part is for
---------------------------------------------------------------------------
-- quest fields, and the type each should give for at least one quest
local FIELDS = {
    { "name", "string", "quest names" },
    { "objectives", "table", "quest mob lists and sources" },
    { "nextQuestInChain", "number", "quest chains" },
    { "preQuestSingle", "table", "quest chains and party \"behind you\"" },
    { "preQuestGroup", "table", "quest chains (steps done side by side)" },
    { "requiredSourceItems", "table", "mobs for items a quest needs" },
    { "extraObjectives", "table", "mobs from Questie's extra objectives" },
    { "finishedBy", "table", "hand-in places" },
    { "reputationReward", "table", "reputation rewards" },
}

-- looks through Questie's quests until each field and each part of the objectives layout has turned up once
local function ScanFields(DB, problems)
    local found, left = {}, #FIELDS
    local layout = { npc = false, item = false, object = false, spawns = false }
    local layoutLeft = 4
    local n = 0
    for k, v in pairs(DB.QuestPointers) do
        local q = type(k) == "number" and k or v
        if type(q) == "number" then
            n = n + 1
            for _, f in ipairs(FIELDS) do
                if not found[f[1]] then
                    local ok, val = pcall(DB.QueryQuestSingle, q, f[1])
                    if ok and type(val) == f[2] then found[f[1]] = true; left = left - 1 end
                end
            end
            if layoutLeft > 0 then
                local ok, obj = pcall(DB.QueryQuestSingle, q, "objectives")
                if ok and type(obj) == "table" then
                    local c, o, it = obj[1] and obj[1][1], obj[2] and obj[2][1], obj[3] and obj[3][1]
                    if type(c) == "table" and type(c[1]) == "number" then
                        if not layout.npc then
                            local okN, name = pcall(DB.QueryNPCSingle, c[1], "name")
                            if okN and type(name) == "string" then layout.npc = true; layoutLeft = layoutLeft - 1 end
                        end
                        if not layout.spawns then
                            local okS, sp = pcall(DB.QueryNPCSingle, c[1], "spawns")
                            if okS and type(sp) == "table" then layout.spawns = true; layoutLeft = layoutLeft - 1 end
                        end
                    end
                    if not layout.object and type(o) == "table" and type(o[1]) == "number" then
                        local okO, name = pcall(DB.QueryObjectSingle, o[1], "name")
                        if okO and type(name) == "string" then layout.object = true; layoutLeft = layoutLeft - 1 end
                    end
                    if not layout.item and type(it) == "table" and type(it[1]) == "number" then
                        local okI, name = pcall(DB.QueryItemSingle, it[1], "name")
                        local okD, drops = pcall(DB.QueryItemSingle, it[1], "npcDrops")
                        if okI and type(name) == "string" and okD and (drops == nil or type(drops) == "table") then
                            layout.item = true; layoutLeft = layoutLeft - 1
                        end
                    end
                end
            end
            if (left == 0 and layoutLeft == 0) or n >= SCAN_LIMIT then break end
        end
    end
    for _, f in ipairs(FIELDS) do
        if not found[f[1]] then problems[#problems + 1] = "quest field \"" .. f[1] .. "\" (" .. f[3] .. ")" end
    end
    if not layout.npc then problems[#problems + 1] = "creatures in quest objectives (quest mob lists)" end
    if not layout.item then problems[#problems + 1] = "items in quest objectives (drop sources)" end
    if not layout.object then problems[#problems + 1] = "objects in quest objectives (object sources)" end
    if not layout.spawns then problems[#problems + 1] = "creature spawns (hand-in places, mob bar zones)" end
end

-- { test, what it's for }. Optional ones (newer Questie only, or a fallback) are listed by /qmt questie but not
-- announced.
local function Checks(DB)
    return {
        { function() return Fn(DB, "QueryQuestSingle") and Fn(DB, "QueryNPCSingle") and Fn(DB, "QueryItemSingle")
            and Fn(DB, "QueryObjectSingle") end, "QuestieDB queries (everything Questie-based)" },
        { function() return type(DB.QuestPointers) == "table" end, "QuestieDB.QuestPointers (quest chains)" },
        { function() local c = Mod("QuestieCorrections") return c and type(c.hiddenQuests) == "table" end,
            "QuestieCorrections.hiddenQuests (quest chains skip hidden quests)" },
        { function() return Fn(Mod("QuestiePlayer"), "GetCurrentZoneId") end,
            "QuestiePlayer:GetCurrentZoneId (zone tracking, mob bar zones)" },
        { function() return Fn(Mod("ActiveQuests"), "Get") end, "ActiveQuests.Get (Questie's zone rule)" },
        { function() return Fn(Mod("TrackerUtils"), "GetQuestGroupName") end,
            "TrackerUtils.GetQuestGroupName (turn-in runs open collapsed zones)" },
        { function() local t = Mod("QuestieTracker") return Fn(t, "Update") and Fn(t, "IsTrackedByQuestie") end,
            "QuestieTracker (zone filter, tracking and turn-in runs)" },
        { function() local z = Mod("ZoneDB") return Fn(z, "GetAreaIdByUiMapId") and Fn(z, "GetUiMapIdByAreaId") end,
            "ZoneDB map lookups (hand-in pins)" },
        { function() return Fn(Mod("QuestieReputation"), "GetReputationReward") end,
            "QuestieReputation.GetReputationReward (reputation rewards)" },
        { function() local c = Mod("QuestieComms") return c and type(c.remoteQuestLogs) == "table" end,
            "QuestieComms.remoteQuestLogs (party progress)" },
        { function() return type(Questie) == "table" and type(Questie.db) == "table" and type(Questie.db.profile) == "table"
            and type(Questie.db.char) == "table" end, "Questie.db (its settings, focus and completed quests)" },
        { function() return Fn(Mod("QuestXP"), "GetQuestLogRewardXP") end, "QuestXP (XP rewards, a fallback)", true },
        { function() return Fn(Mod("QuestieJourney"), "OpenTab") and Fn(Mod("JourneyWindow"), "OpenLink") end,
            "Questie's Journey (right-click a chain quest not in your log)", true },
        { function() return type(Questie.API) == "table" and Fn(Questie.API, "RegisterForQuestUpdates") end,
            "Questie.API (turn-ins and focus, Questie 12.21.0 and later)", true },
    }
end

local function RunCheck(DB)
    local problems, optional = {}, {}
    for _, c in ipairs(Checks(DB)) do
        local ok, good = pcall(c[1])
        if not (ok and good) then
            if c[3] then optional[#optional + 1] = c[2] else problems[#problems + 1] = c[2] end
        end
    end
    if Fn(DB, "QueryQuestSingle") and type(DB.QuestPointers) == "table" then
        local ok, err = pcall(ScanFields, DB, problems)
        if not ok then problems[#problems + 1] = "quest data scan failed: " .. tostring(err) end
    end
    return problems, optional
end

local function SayProblems(st, full)
    if #st.problems == 0 then return end
    print_(string.format("Questie %s: %d thing%s QMT uses %s missing or changed. These may not work until QMT is updated:",
        st.version or "?", #st.problems, #st.problems == 1 and "" or "s", #st.problems == 1 and "is" or "are"))
    for i, p in ipairs(st.problems) do
        if not full and i > 5 then print_("  ...and " .. (#st.problems - 5) .. " more: /qmt questie") break end
        print_("  - " .. p)
    end
end

---------------------------------------------------------------------------
-- Version changes: drop what was read from the old Questie
---------------------------------------------------------------------------
local function Rebuild()
    local n = 0
    for _, s in pairs(ns.db.quests or {}) do
        if s.known or s.knownObjs or s.sourceItems or s.objectiveOnly or s.knownV then n = n + 1 end
        s.known, s.knownObjs, s.sourceItems, s.objectiveOnly, s.knownV, s.knownDJ = nil, nil, nil, nil, nil, nil
    end
    if ns.ScanQuests then pcall(ns.ScanQuests) end   -- reads them from the new Questie
    if ns.Refresh then pcall(ns.Refresh) end
    return n
end

-- once Questie's database is ready: rebuild if its version (or QMT's) changed, check, and say what's missing
local function OnReady(DB, forced)
    local st = ns.db.questie or {}
    ns.db.questie = st
    local version, qmt = QuestieVersion(), ns.Version()
    local changed = st.version ~= version
    if changed then
        local n = Rebuild()
        if st.version and n > 0 then
            Notice(string.format("Questie updated from %s to %s: quest data read again for %d quest%s.",
                st.version, version or "?", n, n == 1 and "" or "s"))
        end
    end
    if changed or forced or st.qmt ~= qmt or not st.problems then
        st.problems, st.optional = RunCheck(DB)
        st.version, st.qmt, st.checkedAt = version, qmt, time()
        SayProblems(st, forced)
    elseif #st.problems > 0 then
        print_(string.format("Questie %s: %d thing%s QMT uses still missing. /qmt questie for the list.",
            st.version or "?", #st.problems, #st.problems == 1 and "" or "s"))
    end
    if forced then
        if #st.problems == 0 then print_("Questie " .. (version or "?") .. ": everything QMT uses is there.") end
        for _, o in ipairs(st.optional or {}) do print_("  (not in this Questie: " .. o .. ")") end
    end
end

-- Questie builds its database a while after login: look for it every few seconds
local function WaitForQuestie(forced, waited)
    if not ns.db or not QuestieLoaded() then
        if forced then print_("Questie isn't loaded.") end
        return
    end
    local DB = DBReady()
    if DB then
        local ok, err = pcall(OnReady, DB, forced)
        if not ok then print_("Questie check error: " .. tostring(err)) end
    elseif (waited or 0) < WAIT_MAX and C_Timer and C_Timer.After then
        if forced and not waited then print_("Waiting for Questie's database...") end
        C_Timer.After(WAIT_STEP, function() WaitForQuestie(forced, (waited or 0) + WAIT_STEP) end)
    elseif forced then
        print_("Questie's database didn't load in " .. WAIT_MAX .. " seconds.")
    end
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function() WaitForQuestie(false) end)
pcall(frame.RegisterEvent, frame, "PLAYER_LOGIN")

-- /qmt questie: run the check again and list everything
ns.QuestieCommand = function() WaitForQuestie(true) end

-- for /qmt debug
ns.QuestieStatus = function()
    local st = ns.db and ns.db.questie
    if not st then return "Questie: not checked yet" end
    return string.format("Questie %s, checked %s: %d missing, %d optional not present", st.version or "?",
        st.checkedAt and date("%Y-%m-%d %H:%M", st.checkedAt) or "never", #(st.problems or {}), #(st.optional or {}))
end
