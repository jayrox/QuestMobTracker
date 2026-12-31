-- Quest Mob Tracker: DungeonJournal (ForeverDungeonJournal), optional
-- For Forever's dungeons Questie often has no data on a quest's mobs. DungeonJournal lists each dungeon's
-- quests (by quest id, with the objective text) and bosses, so it can name the dungeon, the bosses the
-- objective names, and open its page for the quest. Off with "Use DungeonJournal" in the settings.

local _, ns = ...

local index   -- questId -> { dungeon = name, i = index in its quests, quest = entry }, built once

local function FDJ()
    if ns.db and ns.db.dungeonJournal == false then return nil end
    local fdj = _G.ForeverDungeonJournal_NS
    return type(fdj) == "table" and type(fdj.DB) == "table" and fdj or nil
end

local function Entry(questId)
    local fdj = questId and FDJ()
    if not fdj then return nil end
    if not index then
        index = {}
        pcall(function()
            for name, page in pairs(fdj.DB) do
                for i, q in ipairs(type(page) == "table" and type(page.quests) == "table" and page.quests or {}) do
                    if type(q) == "table" and type(q.id) == "number" and not index[q.id] then
                        index[q.id] = { dungeon = name, i = i, quest = q }
                    end
                end
            end
        end)
    end
    return index[questId]
end

-- the dungeon a quest belongs to, by DungeonJournal
local function DJDungeon(questId)
    local e = Entry(questId)
    return e and e.dungeon or nil
end

-- the dungeon's bosses that the quest's objective names ("Put the spirit of Faldrim Anvilmar to rest"): a set of
-- names, or nil
local function DJBosses(questId)
    local e = Entry(questId)
    local objective = e and type(e.quest.objective) == "string" and e.quest.objective:lower()
    if not objective then return nil end
    local page = FDJ().DB[e.dungeon]
    local set
    for _, b in ipairs(type(page.bosses) == "table" and page.bosses or {}) do
        if type(b) == "table" and type(b.name) == "string" then
            local names = { b.name }
            for _, a in ipairs(type(b.aliases) == "table" and b.aliases or {}) do names[#names + 1] = a end
            for _, n in ipairs(names) do
                if type(n) == "string" and n ~= "" and objective:find(n:lower(), 1, true) then
                    set = set or {}; set[b.name] = true
                    break
                end
            end
        end
    end
    return set
end

-- open DungeonJournal on the quest's page. False when it isn't one of its quests or the journal can't
local function DJOpen(questId)
    local e = Entry(questId)
    local fdj = e and FDJ()
    if not (fdj and type(fdj.OpenSearchResult) == "function") then return false end
    local journal = _G.ForeverDungeonJournalFrame
    if journal and not journal:IsShown() then
        if type(fdj.ToggleJournal) == "function" then pcall(fdj.ToggleJournal)
        elseif type(_G.ForeverDungeonJournal_Toggle) == "function" then pcall(_G.ForeverDungeonJournal_Toggle)
        else journal:Show() end
    elseif not journal and type(_G.ForeverDungeonJournal_Toggle) == "function" then
        pcall(_G.ForeverDungeonJournal_Toggle)
    end
    return (pcall(fdj.OpenSearchResult, { kind = "quest", mode = "quests", dungeonName = e.dungeon,
        questIndex = e.i, questFaction = e.quest.faction }))
end

-- where the quest is handed in inside a dungeon, from DungeonJournal's map pins (a spot marked "end"):
-- { name = "Monument of Franclorn Forgewright", dungeon = "Blackrock Depths", floor = 2 }, or nil
local handIns   -- questId -> that, built once
local function DJHandIn(questId)
    local fdj = questId and FDJ()
    if not fdj then return nil end
    if not handIns then
        handIns = {}
        pcall(function()
            for dungeon, pins in pairs(type(fdj.MAP_QUEST_PINS) == "table" and fdj.MAP_QUEST_PINS or {}) do
                for _, pin in ipairs(type(pins) == "table" and pins or {}) do
                    for _, spot in ipairs(type(pin) == "table" and type(pin.spots) == "table" and pin.spots or {}) do
                        for _, q in ipairs(type(spot) == "table" and type(spot.quests) == "table" and spot.quests or {}) do
                            local isEnd = false
                            for _, a in ipairs(type(q) == "table" and type(q.acts) == "table" and q.acts or {}) do
                                if a == "end" then isEnd = true end
                            end
                            if isEnd and type(q.id) == "number" and not handIns[q.id] then
                                handIns[q.id] = { name = type(spot.name) == "string" and spot.name or nil,
                                    dungeon = type(q.dungeon) == "string" and q.dungeon or dungeon, floor = pin.floor }
                            end
                        end
                    end
                end
            end
        end)
    end
    return handIns[questId]
end

ns.DJReset = function() index, handIns = nil, nil end   -- for tests: DungeonJournal's data is fixed once loaded
ns.DJInstalled = function() return type(_G.ForeverDungeonJournal_NS) == "table" end
ns.DJDungeon, ns.DJBosses, ns.DJOpen, ns.DJHandIn = DJDungeon, DJBosses, DJOpen, DJHandIn
