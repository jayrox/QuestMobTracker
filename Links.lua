-- Quest Mob Tracker: quest chains learned from your own turn-ins, for when Questie isn't there to say
--
-- When a quest has a follow-up, the game usually offers it straight after the hand-in: the reward screen goes
-- directly to the next quest's text, without the NPC's greeting or quest list in between. Only that counts here:
--   reward screen for quest A (QUEST_COMPLETE), you hand it in (GetQuestReward), then quest B is offered
--   (QUEST_DETAIL) by the same NPC within a few seconds, with no greeting, quest list or gossip in between.
-- Then "A leads to B" is saved (db.links[A] = B). A quest picked from a list is never linked, even if it is the
-- real follow-up: that leaves gaps in a chain rather than linking the quests a busy hub hands out together.
-- `/qmt links log` prints each step of that as it happens, to check the rule against this client.
-- ns.LearnedChain builds a chain from the links, in the same shape as Questie's (Quests.lua QuestChain).

local _, ns = ...
local print_, UGuid, UName = ns.print_, ns.UGuid, ns.UName

local OFFER_WINDOW = 5   -- seconds from the hand-in to the next quest's text
local LISTS = { QUEST_GREETING = "quest list", GOSSIP_SHOW = "gossip", QUEST_PROGRESS = "another quest's progress" }

local reward    -- the reward screen on show: { id, title, npc }
local handedIn  -- after the hand-in, until a direct offer, a list or the time runs out: { id, title, npc, t }

local function Log(msg) if ns.db and ns.db.linkLog then print_("Links: " .. msg) end end
local function Title(id, t)
    return (type(t) == "string" and t ~= "" and t) or (ns.db and ns.db.linkTitles and ns.db.linkTitles[id])
        or (ns.titleById and ns.titleById[id]) or ("quest " .. tostring(id))
end
local function QuestIdNow()
    local id = GetQuestID and GetQuestID()
    return type(id) == "number" and id > 0 and id or nil
end
local function TitleNow() local t = GetTitleText and GetTitleText() return type(t) == "string" and t or nil end
local function NpcNow() return UGuid("npc") or UName("npc") end

local function Learn(a, aTitle, b, bTitle)
    local db = ns.db
    db.links, db.linkTitles = db.links or {}, db.linkTitles or {}
    local old = db.links[a]
    db.links[a] = b
    db.linkTitles[a], db.linkTitles[b] = Title(a, aTitle), Title(b, bTitle)
    if old == b then Log(Title(a) .. " leads to " .. Title(b) .. " (already known)")
    elseif old then Log(Title(a) .. " leads to " .. Title(b) .. " (was " .. Title(old) .. ")")
    else Log(Title(a) .. " leads to " .. Title(b) .. ": learned") end
    if ns.Refresh then pcall(ns.Refresh) end
end

-- the quest window's events, in the order the client sends them
local function OnEvent(event)
    if not ns.db then return end
    if event == "QUEST_COMPLETE" then
        reward = { id = QuestIdNow(), title = TitleNow(), npc = NpcNow() }
        Log("reward screen for " .. Title(reward.id, reward.title) .. (reward.npc and "" or " (no NPC)"))
    elseif event == "QUEST_DETAIL" then
        local id, title, npc = QuestIdNow(), TitleNow(), NpcNow()
        local h = handedIn
        handedIn = nil
        if not h then return end
        if not id then Log((title or "a quest") .. " offered, but the game gave no quest id: no link")
        elseif id == h.id then Log(Title(id, title) .. " offered again: no link")
        elseif GetTime() - h.t > OFFER_WINDOW then Log(Title(id, title) .. " offered too late after the hand-in: no link")
        elseif not (h.npc and npc and h.npc == npc) then Log(Title(id, title) .. " offered by another NPC: no link")
        else Learn(h.id, h.title, id, title) end
    elseif LISTS[event] then
        if handedIn then Log(LISTS[event] .. " shown after handing in " .. Title(handedIn.id, handedIn.title) .. ": no link") end
        handedIn = nil
    elseif event == "QUEST_FINISHED" then
        if handedIn then Log("quest window closed") end   -- comes between the reward and the offer: not an end
    end
end

-- the hand-in itself: the reward screen's Complete button
local function OnHandIn()
    if not (ns.db and reward and reward.id) then return end
    handedIn = { id = reward.id, title = reward.title, npc = reward.npc, t = GetTime() }
    reward = nil
    Log("handed in " .. Title(handedIn.id, handedIn.title) .. ", watching for a direct offer")
end

local frame = CreateFrame("Frame")
for _, e in ipairs({ "QUEST_COMPLETE", "QUEST_DETAIL", "QUEST_GREETING", "GOSSIP_SHOW", "QUEST_PROGRESS", "QUEST_FINISHED" }) do
    pcall(frame.RegisterEvent, frame, e)
end
frame:SetScript("OnEvent", function(_, event) pcall(OnEvent, event) end)
if hooksecurefunc then pcall(hooksecurefunc, "GetQuestReward", function() pcall(OnHandIn) end) end

-- a chain from the links: back while some quest leads here, on while this one leads somewhere. One quest a step.
-- Nil for fewer than two quests. steps.learned marks it, as more steps may follow that haven't been seen yet.
local function LearnedChain(questId)
    local links = ns.db and ns.db.links
    if not (questId and links and next(links)) then return nil end
    local prev = {}
    for a, b in pairs(links) do if not prev[b] or a < prev[b] then prev[b] = a end end   -- the same pick each time
    local seen, ids = { [questId] = true }, { questId }
    local cur = questId
    while prev[cur] and not seen[prev[cur]] and #ids < 100 do
        cur = prev[cur]; seen[cur] = true; table.insert(ids, 1, cur)
    end
    local at = #ids
    cur = questId
    while links[cur] and not seen[links[cur]] and #ids < 150 do
        cur = links[cur]; seen[cur] = true; ids[#ids + 1] = cur
    end
    if #ids < 2 then return nil end
    local steps = { learned = true }
    for i, id in ipairs(ids) do
        local t = Title(id)
        steps[i] = { title = t, quests = { { id = id, title = t } } }
    end
    return steps, at
end

-- /qmt links [log | clear]
local function LinksCommand(arg)
    arg = (arg or ""):lower()
    if arg == "log" then
        ns.db.linkLog = not ns.db.linkLog or nil
        print_("Links log " .. (ns.db.linkLog and "ON: prints each hand-in and whether the next quest was linked." or "off"))
    elseif arg == "clear" then
        ns.db.links, ns.db.linkTitles = nil, nil
        print_("Learned quest links cleared.")
        if ns.Refresh then pcall(ns.Refresh) end
    else
        local n = 0
        for a, b in pairs(ns.db.links or {}) do
            n = n + 1
            if n <= 20 then print_("  " .. Title(a) .. " -> " .. Title(b)) end
        end
        print_(n == 0 and "No quest links learned yet. They're learned when an NPC offers the next quest straight after a hand-in."
            or (n .. " quest link" .. (n == 1 and "" or "s") .. " learned" .. (n > 20 and " (first 20 shown)" or "")
                .. ". `/qmt links log` shows them being learned, `/qmt links clear` forgets them."))
    end
end

ns.LearnedChain, ns.LinksCommand = LearnedChain, LinksCommand
ns.LinkEvent, ns.LinkHandIn = OnEvent, OnHandIn   -- for the tests
