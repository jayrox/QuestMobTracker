-- Quest Mob Tracker: Which quest the window shows, and drawing it

local _, ns = ...
local ACCENT, ActiveSessions, Ago, FormatTime, inProgress = ns.ACCENT, ns.ActiveSessions, ns.Ago, ns.FormatTime, ns.inProgress
local ItemsNotLooted, MAX_MOBS, MAX_OBJ, OBJ_H, ObjectIcon = ns.ItemsNotLooted, ns.MAX_MOBS, ns.MAX_OBJ, ns.OBJ_H, ns.ObjectIcon
local PAD, pendingIds, pendingList, pendingTitles = ns.PAD, ns.pendingIds, ns.pendingList, ns.pendingTitles
local ProgressColor, QuestBarRGB, QuestieZoneOnly, QuestMobNames, ROW_H = ns.ProgressColor, ns.QuestBarRGB, ns.QuestieZoneOnly, ns.QuestMobNames, ns.ROW_H
local ShortMoney, SuperTrackedId, TimeLeft, UName, W = ns.ShortMoney, ns.SuperTrackedId, ns.TimeLeft, ns.UName, ns.W

-- With Questie's tracker on current zone only, a quest filed under the zone you're in (its quest log header)
local function InCurrentZone(s)
    local zone = GetRealZoneText and GetRealZoneText()
    return zone and zone ~= "" and s.zone == zone
end

local Version, print_ = ns.Version, ns.print_

-- Party members on the shown quest ----------------------------------------------------------------------------------
-- The game sends every party member's objective counts on a quest (as the mob tooltips show), and Questie shares them
-- too when they run it. Party members running this addon also answer
-- whether they have the quest, have turned it in before, or never had it (the game can't tell us that about others).
local party = { hist = {}, asked = {}, ver = {} }   -- hist: name -> questId -> "L" in log, "D" turned in, "N" never
                                                    -- ver: name -> their Quest Mob Tracker version
local PREFIX = "QuestMobTrk"
local function QuestState(id)
    local idx = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(id))
        or (GetQuestLogIndexByID and GetQuestLogIndexByID(id))
    if idx and idx > 0 then return "L" end
    local done = (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(id))
        or (IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(id))
    return done and "D" or "N"
end
local function Send(msg)
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
    if send and IsInGroup and IsInGroup() and not (IsInRaid and IsInRaid()) then pcall(send, PREFIX, msg, "PARTY") end
end
-- ask the party about a quest, at most once a minute per quest (and again when the party changes)
-- Messages, each with the sender's version last: "A:<quest>:<ver>" asks about a quest, "R:<quest>:<L|D|N>:<ver>"
-- answers; "H:0:<ver>" says hello (from /qmt party), answered with "V:0:<ver>".
local function AskParty(id)
    if not id or (party.asked[id] and GetTime() - party.asked[id] < 60) then return end
    party.asked[id] = GetTime()
    Send("A:" .. id .. ":" .. Version())
end
party.frame = CreateFrame("Frame")
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
elseif RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, PREFIX) end
pcall(party.frame.RegisterEvent, party.frame, "CHAT_MSG_ADDON")
pcall(party.frame.RegisterEvent, party.frame, "GROUP_ROSTER_UPDATE")
pcall(party.frame.RegisterEvent, party.frame, "PLAYER_TARGET_CHANGED")
pcall(party.frame.RegisterEvent, party.frame, "UPDATE_MOUSEOVER_UNIT")
party.frame:SetScript("OnEvent", function(_, event, prefix, msg, _, sender)
    if event == "GROUP_ROSTER_UPDATE" then party.asked = {}; return end
    if event == "PLAYER_TARGET_CHANGED" or event == "UPDATE_MOUSEOVER_UNIT" then   -- what party members are on, from the mob's tooltip
        local unit = event == "PLAYER_TARGET_CHANGED" and "target" or "mouseover"
        if party.Learn and C_TooltipInfo and C_TooltipInfo.GetUnit and UnitExists(unit) then
            local data = C_TooltipInfo.GetUnit(unit)
            pcall(party.Learn, data)
            pcall(party.LearnSources, unit, data)
        end
        return
    end
    if prefix ~= PREFIX or type(msg) ~= "string" or type(sender) ~= "string" then return end
    local name = Ambiguate and Ambiguate(sender, "none") or sender:match("^[^-]+")
    if name == UName("player") then return end
    local kind, id, rest = msg:match("^(%a):(%d+):?(.*)$")
    id = tonumber(id)
    if not id then return end
    local state, ver = rest:match("^(%a):(.+)$")
    if rest:match("^%a$") then state = rest elseif not state then ver = rest ~= "" and rest or nil end
    if ver and ver:find("^[%w%.%-]+$") and party.ver[name] ~= ver then
        party.ver[name] = ver
        if ns.Refresh then ns.Refresh() end
    end
    if kind == "H" then
        Send("V:0:" .. Version())
    elseif kind == "A" then
        local ok, st = pcall(QuestState, id)
        if ok then Send("R:" .. id .. ":" .. st .. ":" .. Version()) end
    elseif kind == "R" and (state == "L" or state == "D" or state == "N") then
        party.hist[name] = party.hist[name] or {}
        if party.hist[name][id] ~= state then
            party.hist[name][id] = state
            if ns.Refresh then ns.Refresh() end
        end
    end
end)

-- The quests that lead to this one (Questie's pre-quests), nearest first, up to three steps back: a party member
-- on one of them is behind you on the chain. Cached; nil without Questie.
local chainCache = {}
local function EarlierQuests(questId)
    if chainCache[questId] then return chainCache[questId] end
    local list, seen = {}, { [questId] = true }
    local ok = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        local level = { questId }
        for _ = 1, 3 do
            local nextLevel = {}
            for _, id in ipairs(level) do
                for _, key in ipairs({ "preQuestSingle", "preQuestGroup" }) do
                    for _, pre in ipairs(DB.QueryQuestSingle(id, key) or {}) do
                        pre = math.abs(pre)
                        if not seen[pre] and #list < 12 then
                            seen[pre] = true
                            list[#list + 1] = { id = pre, name = DB.QueryQuestSingle(pre, "name") or ("quest " .. pre) }
                            nextLevel[#nextLevel + 1] = pre
                        end
                    end
                end
            end
            level = nextLevel
        end
    end)
    if ok then chainCache[questId] = list end
    return list
end

-- Returns per party member { name=, r=, g=, b=, objs= (Questie's, or nil), frac=, done=, behind=, turnedIn=, none= }
-- /qmt partytest: four made-up party members, one of each kind, to see the dots without a party
local function DemoParty(s)
    local function C(cls, r, g, b)
        local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
        if c then return c.r, c.g, c.b end
        return r, g, b
    end
    local n = math.max(1, #(s.objectives or {}))
    local function Objs(f)
        local t = {}
        for i = 1, n do
            local need = tonumber((((s.objectives or {})[i] or {}).text or ""):match("%d+/(%d+)")) or 8
            local have = f(i, need)
            t[i] = { fulfilled = have, required = need, finished = have >= need }
        end
        return t
    end
    local out = {}
    local r, g, b = C("MAGE", 0.25, 0.78, 0.92)
    out[1] = { name = "Frostia", r = r, g = g, b = b, qmt = Version(), questie = true,
        objs = Objs(function(i, need) return math.max(0, math.min(need, math.floor(need * 0.4))) end) }
    r, g, b = C("PALADIN", 0.96, 0.55, 0.73)
    out[2] = { name = "Lightbringa", r = r, g = g, b = b, done = true, questie = true, objs = Objs(function(_, need) return need end) }
    r, g, b = C("PRIEST", 1, 1, 1)
    out[3] = { name = "Mendwell", r = r, g = g, b = b, turnedIn = true, qmt = Version() }
    r, g, b = C("ROGUE", 1, 0.96, 0.41)
    local before = s.questId and EarlierQuests(s.questId)[1]
    out[4] = { name = "Shadowstep", r = r, g = g, b = b, none = true, behind = before and before.name or "the quest before this one" }
    for _, p in ipairs(out) do
        if p.objs then
            local have, need = 0, 0
            for _, o in ipairs(p.objs) do have = have + o.fulfilled; need = need + o.required end
            p.frac = need > 0 and have / need or 0
        end
    end
    return out
end

-- whether Questie has shared any quest of this member's (its own list of party members isn't reachable)
function party.QuestieShares(full, short)
    local found = false
    pcall(function()
        for _, players in pairs(QuestieLoader:ImportModule("QuestieComms").remoteQuestLogs or {}) do
            if (full and players[full]) or (short and players[short]) then found = true; return end
        end
    end)
    return found
end

-- what a member runs, for the tooltip and /qmt party: each addon in light green when found, grey when not
local FOUND, NOT_FOUND = "|cff8fe08f", "|cff80858f"
function party.AddonsText(p)
    local qmt = p.qmt and (FOUND .. "Quest Mob Tracker " .. p.qmt) or (NOT_FOUND .. "Quest Mob Tracker")
    local questie = (p.questie and FOUND or NOT_FOUND) .. "Questie"
    return qmt .. "|r" .. NOT_FOUND .. " · |r" .. questie .. "|r"
end

-- The game's own party progress, the same the mob tooltips show: no addon needed on their side. Tooltip data lists a
-- QuestTitle line per quest, a QuestPlayer line per member on it, then that member's QuestObjective lines (with counts).
local function SecretVal(v) return issecretvalue and issecretvalue(v) end
local function Surface(x) if TooltipUtil and TooltipUtil.SurfaceArgs then pcall(TooltipUtil.SurfaceArgs, x) end end
-- Reads tooltip data into questId -> (guid and name) -> { objs = {fulfilled, required, finished, text}, complete =,
-- notOn = }, and questId -> title. Members before any QuestTitle line go under 0. Nil if the data can't be read.
local function ReadQuestLines(data)
    local LT = Enum and Enum.TooltipDataLineType
    if not (LT and LT.QuestPlayer and LT.QuestObjective) or type(data) ~= "table" or SecretVal(data) then return nil end
    Surface(data)
    local lines = data.lines
    if type(lines) ~= "table" or SecretVal(lines) then return nil end
    local out, titles, qid, member = {}, {}, 0, nil
    for _, line in ipairs(lines) do
        if type(line) ~= "table" or SecretVal(line) then return nil end
        Surface(line)
        local kind = line.type
        if SecretVal(kind) then return nil end
        if kind == LT.QuestTitle then
            local id, t = line.id, line.leftText
            if SecretVal(id) or SecretVal(t) then return nil end
            qid, member = type(id) == "number" and id or -1, nil
            if type(t) == "string" then titles[qid] = (t:gsub("^%[[^%]]*%]%s*", "")) end   -- without a "[51] " level
        elseif kind == LT.QuestPlayer then
            member = { objs = {} }
            out[qid] = out[qid] or {}
            local guid, name = line.guid, line.leftText
            if type(guid) == "string" and not SecretVal(guid) then out[qid][guid] = member end
            if type(name) == "string" and not SecretVal(name) then out[qid][name] = member end
        elseif kind == LT.QuestObjective and member then
            local text, have, need, done = line.leftText, line.numFulfilled, line.numRequired, line.completed
            if SecretVal(text) or SecretVal(have) or SecretVal(need) or SecretVal(done) then return nil end
            local counted = type(have) == "number" and type(need) == "number" and need > 0
            -- matched loosely: the line can carry a colour code or a dash
            local plain = type(text) == "string" and text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):lower() or ""
            local notOn = (type(QUEST_PROGRESS_TOOLTIP_QUEST_NOT_ON_QUEST) == "string" and QUEST_PROGRESS_TOOLTIP_QUEST_NOT_ON_QUEST or "Not on quest"):lower()
            if plain:find(notOn, 1, true) or plain:find("not on quest", 1, true) then
                member.notOn = true   -- the game lists them, but they don't have the quest
            elseif (QUEST_PROGRESS_TOOLTIP_QUEST_ON_QUEST and text == QUEST_PROGRESS_TOOLTIP_QUEST_ON_QUEST) or (done and not counted) then
                member.complete = true   -- as Questie reads it: "On quest", or ready to hand in with nothing to count
            elseif type(text) == "string" then
                member.objs[#member.objs + 1] = { fulfilled = counted and have or (done and 1 or 0), required = counted and need or 1,
                    finished = (done and true) or (counted and have >= need) or false, text = text }
            end
        end
    end
    return out, titles
end
-- the party's progress on one quest: guid or name -> member, as above
local function NativeProgress(questId)
    local T = C_TooltipInfo
    if not (T and T.GetQuestPartyProgress) then return nil end
    local out = ReadQuestLines(T.GetQuestPartyProgress(questId, true, false))
    return out and (out[0] or out[questId] or {})
end

-- Quests party members are on, yours or not, learned from the tooltips of the mobs you target or mouse over:
-- name -> questId -> { title =, objs =, complete =, notOn =, at = when last seen }. Alt-clicking a member who isn't on
-- the shown quest watches the one they're working on: an unfinished one first, then the one seen last.
party.quests = {}
function party.Learn(data)
    if not (IsInGroup and IsInGroup()) or (IsInRaid and IsInRaid()) then return end
    local out, titles = ReadQuestLines(data)
    if not out then return end
    local byKey = {}
    for i = 1, 4 do
        local u = "party" .. i
        if UnitExists(u) then
            local full = GetUnitName and GetUnitName(u, true)
            local n, g = UName(u) or full, ns.UGuid(u)   -- the short name, as the party row uses
            if n then
                byKey[n] = n
                if full then byKey[full] = n; byKey[(full:match("^[^-]+"))] = n end
                if g then byKey[g] = n end
            end
        end
    end
    local now = GetTime()
    for qid, ms in pairs(out) do
        if qid > 0 then
            for key, m in pairs(ms) do
                local name = byKey[key]
                if name then
                    party.quests[name] = party.quests[name] or {}
                    party.quests[name][qid] = { title = titles[qid], objs = m.objs, complete = m.complete, notOn = m.notOn, at = now }
                end
            end
        end
    end
end
-- A mob whose tooltip names one of your quests is one of its sources, even when Questie lists another
-- (the ghouls you kill to free Darrowshire spirits): it joins the quest's list, with any kills held for it.
-- the quest ids a unit's tooltip names; secret lines (a unit in combat) are skipped, not the whole tooltip
local function TooltipQuestIds(data)
    local LT, ids = Enum and Enum.TooltipDataLineType, {}
    if not (LT and LT.QuestTitle) or type(data) ~= "table" or SecretVal(data) then return ids end
    Surface(data)
    local lines = data.lines
    if type(lines) ~= "table" or SecretVal(lines) then return ids end
    for _, line in ipairs(lines) do
        if type(line) == "table" and not SecretVal(line) then
            Surface(line)
            local kind, id = line.type, line.id
            if not SecretVal(kind) and kind == LT.QuestTitle and not SecretVal(id) and type(id) == "number" then ids[id] = true end
        end
    end
    return ids
end
function party.LearnSources(unit, data)
    if not (UnitCanAttack and UnitCanAttack("player", unit)) or UnitIsPlayer(unit) then return end
    local name = UName(unit)
    if type(name) ~= "string" or name == "" then return end
    local ids = TooltipQuestIds(data)
    for _, s in ipairs(ActiveSessions()) do
        if s.questId and ids[s.questId] and not ns.Related(s, name) then   -- not one already listed, by Questie or the log
            s.members[name] = true
            ns.Adopt(s, name)
            print_(name .. " added to known mobs for " .. s.title)
            if ns.Refresh then pcall(ns.Refresh) end
        end
    end
end
-- /qmt tip: what the game's tooltip data for your target holds, to see why a mob isn't picked up
function party.TipDump()
    local u = UnitExists("target") and "target" or (UnitExists("mouseover") and "mouseover")
    if not u then print_("Target a mob first."); return end
    if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then print_("C_TooltipInfo.GetUnit isn't available."); return end
    local data = C_TooltipInfo.GetUnit(u)
    local function show(v) if SecretVal(v) then return "<secret>" end return tostring(v) end
    print_("Tooltip of " .. show(UName(u)) .. ": attackable " .. show(UnitCanAttack and UnitCanAttack("player", u))
        .. ", in combat " .. show(InCombatLockdown and InCombatLockdown()))
    if type(data) ~= "table" or SecretVal(data) then print_("  data: " .. show(data)); return end
    Surface(data)
    if type(data.lines) ~= "table" or SecretVal(data.lines) then print_("  lines: " .. show(data.lines)); return end
    for i, line in ipairs(data.lines) do
        if type(line) ~= "table" or SecretVal(line) then print_("  " .. i .. ": " .. show(line))
        else
            Surface(line)
            print_(string.format("  %d: type %s, id %s, %s", i, show(line.type), show(line.id), show(line.leftText)))
        end
    end
    local t = {}
    for id in pairs(TooltipQuestIds(data)) do t[#t + 1] = tostring(id) end
    print_("  quest ids read: " .. (#t > 0 and table.concat(t, ", ") or "none"))
end
local function AllDone(objs, complete)
    if complete then return true end
    if not objs or #objs == 0 then return false end
    for _, o in ipairs(objs) do if not o.finished then return false end end
    return true
end
function party.LatestQuest(name)
    local bestId, best
    for id, r in pairs(party.quests[name] or {}) do
        if not r.notOn then
            local d, bd = AllDone(r.objs, r.complete), best and AllDone(best.objs, best.complete)
            if not best or (bd and not d) or (bd == d and r.at > best.at) then bestId, best = id, r end
        end
    end
    return bestId, best
end

local function PartyOnQuest(s)
    local out = {}
    if ns.partyDemo and s then return DemoParty(s) end
    if not (s and s.questId) or not (UnitExists and GetNumGroupMembers and not (IsInRaid and IsInRaid())) then return out end
    AskParty(s.questId)
    local all = {}
    pcall(function() all = QuestieLoader:ImportModule("QuestieComms").remoteQuestLogs or {} end)
    local logs = all[s.questId]
    local earlier = EarlierQuests(s.questId)
    for i = 1, math.min(2, #earlier) do AskParty(earlier[i].id) end   -- the nearest ones, for copies of this addon
    local okN, native = pcall(NativeProgress, s.questId)
    if not okN then native = nil end
    for i = 1, 4 do
        local unit = "party" .. i
        if UnitExists(unit) then
            local full = GetUnitName and GetUnitName(unit, true)
            local short = UName(unit) or full
            local guid = ns.UGuid(unit)
            local nat = native and ((guid and native[guid]) or (full and native[full]) or (short and native[short]))
            local natOff = nat and nat.notOn
            if natOff then nat = nil end
            local qobjs = logs and ((full and logs[full]) or (short and logs[short]))
            local objs = (nat and (#nat.objs > 0 or nat.complete) and nat.objs) or qobjs   -- the game's own counts first, then Questie's
            local said = short and party.hist[short] and party.hist[short][s.questId]
            local qmt, questie = short and party.ver[short], qobjs ~= nil or party.QuestieShares(full, short)
            local on = objs ~= nil or said == "L"
            if not on and said == nil and not natOff then   -- the game already said they're not on it
                local ok, v = pcall(function()
                    if C_QuestLog and C_QuestLog.IsUnitOnQuest then return C_QuestLog.IsUnitOnQuest(unit, s.questId) end
                    local idx = GetQuestLogIndexByID and GetQuestLogIndexByID(s.questId)
                    if idx and idx > 0 and IsUnitOnQuest then return IsUnitOnQuest(idx, unit) end
                end)
                on = ok and v and v ~= 0
            end
            if short then
                local _, cls = UnitClass(unit)
                local c = (C_ClassColor and C_ClassColor.GetClassColor and cls and C_ClassColor.GetClassColor(cls))
                    or (RAID_CLASS_COLORS and cls and RAID_CLASS_COLORS[cls]) or { r = 0.8, g = 0.8, b = 0.8 }
                local p = { name = short, unit = unit, r = c.r, g = c.g, b = c.b, objs = objs, turnedIn = not on and said == "D",
                    none = not on and said ~= "D", qmt = qmt, questie = questie }
                if objs then
                    p.done = next(objs) ~= nil
                    local have, need = 0, 0
                    for _, o in pairs(objs) do
                        if not o.finished then p.done = false end
                        have = have + math.min(o.fulfilled or 0, o.required or 0); need = need + (o.required or 0)
                    end
                    if nat and nat.complete then p.done = true end
                    p.frac = p.done and 1 or (need > 0 and have / need or 0)
                elseif p.none then
                    -- not on it: still on a quest that leads here?
                    for _, q in ipairs(earlier) do
                        local l = all[q.id]
                        local h = party.hist[short] and party.hist[short][q.id]
                        if (l and ((full and l[full]) or l[short])) or h == "L" then p.behind = q.name; break end
                    end
                end
                out[#out + 1] = p
            end
        end
    end
    return out
end

-- The tooltip's lines are shared with every other tooltip, so a line made small here is put back on leaving
local smallLines, pendingSmall = {}, {}   -- smallLines: font string -> its own font, to put back
local function RestoreTooltipFonts()
    for fs, f in pairs(smallLines) do fs:SetFont(f[1], f[2], f[3]) end
    smallLines = {}
end
-- the game sets each line's font again when the tooltip is shown, so the size is changed after Show (ShowSmallLines)
local function AddSmallLine(text, r, g, b)
    GameTooltip:AddLine(text, r, g, b)
    local n = GameTooltip.NumLines and GameTooltip:NumLines()
    local fs = type(n) == "number" and _G["GameTooltipTextLeft" .. n]
    if fs and fs.SetFont and fs.GetFont then pendingSmall[#pendingSmall + 1] = fs end
end
local function ShowSmallLines()
    GameTooltip:Show()
    if #pendingSmall == 0 then return end
    for _, fs in ipairs(pendingSmall) do
        local path, size, flags = fs:GetFont()
        if path and size then
            if not smallLines[fs] then smallLines[fs] = { path, size, flags } end
            local own = smallLines[fs]
            fs:SetFont(own[1], math.max(7, math.floor(own[2] * 0.5 + 0.5)), own[3])   -- half the tooltip's size
        end
    end
    pendingSmall = {}
    GameTooltip:Show()   -- fit the tooltip to the smaller lines
end

-- one line per member for the tooltip of their segment
local function MemberTooltip(self)
    local p = self.member
    if not p then return end
    RestoreTooltipFonts()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(p.name, p.r, p.g, p.b)
    if p.turnedIn then GameTooltip:AddLine("Already turned in", 0.6, 0.6, 0.6)
    elseif p.done then GameTooltip:AddLine("Done", 0.4, 0.9, 0.5)
    elseif p.behind then GameTooltip:AddLine("Behind you: still on " .. p.behind, 1, 0.67, 0.2, true)
    elseif p.none then GameTooltip:AddLine("Not on this quest", 0.6, 0.6, 0.6)
    elseif not p.objs then GameTooltip:AddLine("On this quest", 0.85, 0.85, 0.85) end
    local s = ns.picked
    local objs = s and s.objectives or {}
    if p.objs then
        for i, o in ipairs(p.objs) do
            local label = objs[i] and objs[i].name or ("Objective " .. i)
            local line = o.text or string.format("%s/%s %s", tostring(o.fulfilled or 0), tostring(o.required or "?"), label)
            if o.finished then GameTooltip:AddLine(line, 0.4, 0.9, 0.5) else GameTooltip:AddLine(line, 0.85, 0.85, 0.85) end
        end
    elseif not p.turnedIn and not p.none then
        GameTooltip:AddLine("Progress not shared yet", 0.6, 0.6, 0.6, true)
    end
    AddSmallLine(" ")   -- a small gap
    AddSmallLine(party.AddonsText(p), 0.5, 0.52, 0.58)
    ShowSmallLines()
end

-- Whose progress the window's objective lines show after Alt-clicking a member: on the shown quest, that; otherwise the
-- quest they're working on, kept current from your target's tooltip, the game's party progress and Questie's log.
local function WatchedMember(members)
    local name = ns.watchMember
    if not name then return nil end
    local p
    for _, m in ipairs(members) do if m.name == name then p = m end end
    if not p then ns.watchMember = nil; return nil end   -- left the party
    if not p.none and not p.turnedIn then return p end
    if C_TooltipInfo and C_TooltipInfo.GetUnit and UnitExists("target") then pcall(party.Learn, C_TooltipInfo.GetUnit("target")) end
    local qid, rec = party.LatestQuest(name)
    if not qid then ns.watchMember = nil; return nil end
    local ok, nat = pcall(NativeProgress, qid)
    local guid = p.unit and ns.UGuid(p.unit)
    local n = ok and nat and ((guid and nat[guid]) or nat[name])
    if n and not n.notOn and (#n.objs > 0 or n.complete) then rec.objs, rec.complete = n.objs, n.complete end
    local objs = rec.objs
    if (not objs or #objs == 0) and not rec.complete then
        pcall(function()
            local l = QuestieLoader:ImportModule("QuestieComms").remoteQuestLogs[qid]
            objs = (l and l[name]) or objs
        end)
    end
    local has = objs and next(objs) ~= nil
    return { name = p.name, r = p.r, g = p.g, b = p.b, objs = has and objs or nil, done = AllDone(objs, rec.complete),
        title = rec.title or ("quest " .. qid) }
end

-- In a party, a row just above the level bar: one segment per party member, filled in their class colour as far as
-- they've got on the shown quest. Full: done. Grey: turned it in before. Faint: on it, progress not shared.
-- Empty: not on it. Hover a segment for that member. Returns the y below the row.
local PARTY_H = 5
local function LayoutPartyRow(s, y, members)
    local ui = ns.ui
    members = members or PartyOnQuest(s)
    if not ns.partyRow then
        local f = CreateFrame("Frame", nil, ui)
        ns.partyRow = f
        f:SetHeight(PARTY_H)
        f.slots = {}
    end
    local f = ns.partyRow
    f.members = members
    if #members == 0 then f:Hide(); return y end
    local bw, gap = W - PAD * 2, 4
    local sw = (bw - gap * 3) / 4   -- four slots, whatever the party size, so a segment keeps its width
    f:SetWidth(bw)
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", ui, "TOPLEFT", PAD, y - 2)
    for i, p in ipairs(members) do
        local g = f.slots[i]
        if not g then
            g = CreateFrame("Frame", nil, f)
            g:SetHeight(PARTY_H)
            g.bg = g:CreateTexture(nil, "BACKGROUND"); g.bg:SetAllPoints(); g.bg:SetColorTexture(1, 1, 1, 0.08)
            g.fill = g:CreateTexture(nil, "ARTWORK"); g.fill:SetPoint("TOPLEFT"); g.fill:SetPoint("BOTTOMLEFT")
            g.fill:SetTexture("Interface\\Buttons\\WHITE8X8")
            g:EnableMouse(true)
            g:SetScript("OnEnter", MemberTooltip)
            g:SetScript("OnLeave", function() GameTooltip:Hide(); RestoreTooltipFonts() end)
            g:RegisterForDrag("LeftButton")   -- still drags the window
            g:SetScript("OnDragStart", function() if not ns.db.locked then ui:StartMoving() end end)
            g:SetScript("OnDragStop", function() ui:GetScript("OnDragStop")(ui) end)
            -- Alt-click: their progress in the window in place of yours; again to go back
            g:SetScript("OnMouseUp", function(self, button)
                if button ~= "LeftButton" or not (IsAltKeyDown and IsAltKeyDown()) then return end
                local m = self.member
                if not m then return end
                if (m.none or m.turnedIn) and ns.watchMember ~= m.name and not party.LatestQuest(m.name) then
                    print_(m.name .. " isn't on this quest, and no other quest of theirs has been seen yet: target or mouse over a mob they're questing on.")
                    return
                end
                ns.watchMember = ns.watchMember ~= m.name and m.name or nil
                ns.Refresh()
                if GameTooltip:IsOwned(self) then MemberTooltip(self) end
            end)
            f.slots[i] = g
        end
        g.member = p
        -- a dim shade of their class colour until progress fills it; the one you're watching stands out
        g.bg:SetColorTexture(p.r or 1, p.g or 1, p.b or 1, p.name == ns.watchMember and 0.4 or 0.15)
        g:SetWidth(sw)
        g:ClearAllPoints(); g:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * (sw + gap), 0)
        local frac, a, r, gr, b = p.frac or 0, 0.95, p.r, p.g, p.b
        if p.turnedIn then frac, r, gr, b = 1, 0.5, 0.5, 0.5
        elseif p.done then frac = 1
        elseif p.none then frac = 0
        elseif not p.objs then frac, a = 1, 0.25 end   -- on it, progress unknown
        g.fill:SetVertexColor(r, gr, b, a)
        g.fill:SetWidth(math.max(0.001, sw * math.min(1, frac)))
        g.fill:SetShown(frac > 0)
        g:Show()
    end
    for i = #members + 1, #f.slots do f.slots[i]:Hide() end
    f:Show()
    return y - 2 - PARTY_H
end
-- /qmt party: who in the party runs Quest Mob Tracker and Questie. Says hello first, so copies of this addon answer
-- even with no quest on show, then lists everyone a moment later.
function party.Report()
    local function Line(p)
        local hex = string.format("|cff%02x%02x%02x", (p.r or 1) * 255, (p.g or 1) * 255, (p.b or 1) * 255)
        print_(hex .. p.name .. "|r: " .. party.AddonsText(p))
    end
    if ns.partyDemo then
        print_("Party (preview):")
        for _, p in ipairs(DemoParty(ns.picked or { objectives = {} })) do Line(p) end
        return
    end
    if not (IsInGroup and IsInGroup()) or (IsInRaid and IsInRaid()) then print_("You're not in a party."); return end
    Send("H:0:" .. Version())
    local function List()
        print_("Party:")
        for i = 1, 4 do
            local unit = "party" .. i
            if UnitExists(unit) then
                local full = GetUnitName and GetUnitName(unit, true)
                local short = UName(unit) or full
                if short then
                    local _, cls = UnitClass(unit)
                    local c = (RAID_CLASS_COLORS and cls and RAID_CLASS_COLORS[cls]) or { r = 0.8, g = 0.8, b = 0.8 }
                    Line({ name = short, r = c.r, g = c.g, b = c.b, qmt = party.ver[short], questie = party.QuestieShares(full, short) })
                end
            end
        end
    end
    if C_Timer and C_Timer.After then C_Timer.After(1.5, List) else List() end
end
ns.party = party

-- Which quest are we "currently working on"?
--   1. /qmt focus <name> override
--   2. the quest focused in the game's tracker
--   3. the mob you have targeted belongs to a quest in your log
--   4. a quest whose mob you killed / looted in the last 5 minutes (most recent wins)
--   5. the most recently active one, else first alphabetically
-- a chain step's quest: true once turned in, its progress (0 to 1) while in the log, nil before you've taken it
local function ChainStatus(id, sessions)
    local complete = Questie and Questie.db and Questie.db.char and Questie.db.char.complete
    if complete and complete[id] then return true end
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        local ok, d = pcall(C_QuestLog.IsQuestFlaggedCompleted, id)
        if ok and d == true then return true end
    end
    local q = sessions[id]
    if not q then return nil end
    if q.complete then return 1 end
    local sum, n = 0, 0
    for _, o in ipairs(q.objectives or {}) do
        local have, need = (o.text or ""):match("(%d+)/(%d+)")
        if have and tonumber(need) > 0 then sum, n = sum + math.min(1, tonumber(have) / tonumber(need)), n + 1 end
    end
    return n > 0 and math.min(sum / n, 0.99) or 0
end

-- a pinned quest in a chain: the bar shows the chain, a part per step. Steps behind you green; yours split
-- between its quests when there are several side by side, each in its progress colour (green once turned in, the
-- shown one lighter); the ones ahead left empty. Returns the parts, for the tooltip and the clicks.
local function DrawChain(s, steps, at, bw)
    local bar = ns.ui.xpBar
    bar.cur:SetWidth(0.001); bar.pend:Hide(); bar.mine:Hide()
    local sessions = {}
    for _, x in ipairs(ActiveSessions and ActiveSessions() or {}) do if x.questId then sessions[x.questId] = x end end
    local status = {}
    for _, q in ipairs(steps[at].quests) do status[q.id] = ChainStatus(q.id, sessions) end
    local segs, w, np = {}, bw / #steps, 0
    local function Part(x0, x1, r, g, b)
        np = np + 1
        local tex = bar.prog[np]
        if not tex then tex = bar:CreateTexture(nil, "ARTWORK"); bar.prog[np] = tex end
        tex:SetColorTexture(r, g, b, 0.9)
        tex:ClearAllPoints(); tex:SetPoint("TOPLEFT", bar, "TOPLEFT", x0, 0)
        tex:SetSize(math.max(0.001, x1 - x0), 6)
        tex:Show()
    end
    for i, st in ipairs(steps) do
        local x0 = (i - 1) * w
        local qs = st.quests
        local qw = i == at and w / #qs or w
        for j, q in ipairs(i == at and qs or { qs[1] }) do
            local a, z = x0 + (j - 1) * qw, x0 + j * qw
            local shown = i == at and q.id == s.questId
            segs[#segs + 1] = { x0 = a, x1 = z, title = i == at and q.title or st.title, questId = q.id, chain = steps,
                                step = i, at = at, status = status, shown = shown }
            local v, r, g, b = i < at or status[q.id]
            if v == true then r, g, b = 0.3, 0.85, 0.4
            elseif type(v) == "number" then
                if v <= 0 then r, g, b = 0.72, 0.58, 1 else r, g, b = QuestBarRGB(v) end
            end
            if r and shown then r, g, b = r + (1 - r) * 0.35, g + (1 - g) * 0.35, b + (1 - b) * 0.35 end
            if r then Part(a, z, r, g, b) end
        end
    end
    for i = np + 1, #bar.prog do bar.prog[i]:Hide() end
    return segs
end

local function PickQuest(list)
    if ns.db.focus and ns.db.focus ~= "" then
        local f = ns.db.focus:lower()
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

ns.Refresh = function()
    if not ns.ui or not ns.ui:IsShown() or not ns.db then return end
    local list = ActiveSessions()
    local s = PickQuest(list)
    ns.picked = s
    if ns.ShowPin then pcall(ns.ShowPin) end

    local rowsShown = 0
    -- the top line and the card's edge take the quest's progress colour: the mean of its objectives,
    -- green only once it's complete (the level bar's colours)
    local pr, pg, pb = ACCENT[1], ACCENT[2], ACCENT[3]
    if s then
        local sum, n = 0, 0
        for _, o in ipairs(s.objectives) do
            local have, need = (o.text or ""):match("(%d+)/(%d+)")
            if have and tonumber(need) > 0 then sum, n = sum + math.min(1, tonumber(have) / tonumber(need)), n + 1 end
        end
        local frac = s.complete and 1 or (n > 0 and math.min(sum / n, 0.99)) or nil
        if frac then pr, pg, pb = QuestBarRGB(frac) end
    end
    ns.ui.accent:SetColorTexture(pr, pg, pb, 1)
    ns.ui.cardBar:SetColorTexture(pr, pg, pb, 1)
    local objectiveText = false   -- card shows the quest's objective text instead of kill/drop lines
    if not s then
        ns.ui.title:SetText("Quest Mob Tracker")
        ns.ui.timer:SetText("")
        ns.ui.idle:SetText("")
        ns.ui.tiles[1].label:SetText("kills"); ns.ui.headRow.cols.kills:SetText("Kills")
        for _, t in ipairs(ns.ui.tiles) do t.value:SetText("-"); t.sub:SetText("") end
        ns.ui.cardTitle:SetText("No tracked quest")
        ns.ui.cardSub:SetText("Needs a quest with kill, item or object objectives")
        ns.ui.foot:SetText("")
    else
        local names = QuestMobNames(s)
        local hasItem = false
        for _, o in ipairs(s.objectives) do if o.type == "item" then hasItem = true end end

        -- at max level the XP tile and column show reputation with the watched faction instead
        -- with no faction on the bar, still max level: the faction this quest's mobs gave the most reputation.
        -- Factions are never added together.
        local repF = ns.barRep and ns.barRep.name
        local allRep = not repF and ns.AtMaxLevel and ns.AtMaxLevel() or false
        local repBy = {}   -- faction -> reputation from this quest's mobs, for the tile's tooltip
        for _, name in ipairs(names) do
            local m = s.mobs[name]
            for f, v in pairs(m and m.rep or {}) do repBy[f] = (repBy[f] or 0) + v end
        end
        if allRep then
            for f, v in pairs(repBy) do
                if not repF or v > repBy[repF] or (v == repBy[repF] and f < repF) then repF = f end
            end
        end
        local function Gain(m)
            if repF then return m.rep and m.rep[repF] or 0 end
            return allRep and 0 or m.xp
        end
        local kills, drops, items, xp, copper = 0, 0, 0, 0, 0
        for _, name in ipairs(names) do
            local m = s.mobs[name]
            if m then
                kills = kills + m.kills; drops = drops + m.drops; items = items + m.items
                xp = xp + Gain(m); copper = copper + m.copper
            end
        end
        local hours = math.max(s.elapsed, 60) / 3600

        ns.ui.title:SetText(s.title)
        ns.ui.timer:SetText((s.completeAt and "|cff66ff66done|r  " or "") .. FormatTime(s.elapsed))
        ns.ui.idle:SetText((s.started and "idle " or "in log ") .. FormatTime(s.idle))

        local T = ns.ui.tiles
        ns.ui.headRow.cols.kills:SetText(s.fishing and "Catch" or "Kills")
        T[1].label:SetText(s.fishing and "catches" or "kills"); T[1].value:SetText(kills);  T[1].sub:SetText(string.format("%d/hr", kills / hours))
        T[1].qmtCount, T[1].qmtPerHr = kills, kills / hours
        -- the quest log's own count is authoritative; ours can miss items picked up before
        -- tracking started or from a source we couldn't see
        local logItems = 0
        for _, o in ipairs(s.objectives) do
            if o.type == "item" then logItems = logItems + (tonumber((o.text or ""):match("(%d+)/%d+")) or 0) end
        end
        T[2].qmtTracked, T[2].qmtLog = items, logItems
        T[2].value:SetText(hasItem and math.max(items, logItems) or drops)
        T[2].label:SetText(hasItem and "items" or "drops")
        T[2].qmtDrops = drops
        T[2].qmtRate = kills > 0 and string.format("%.0f%%", drops / kills * 100) or nil
        T[2].sub:SetText("")
        local repLabel = (repF or allRep) and "Rep" or "XP"
        T[3].label:SetText(repLabel:lower()); ns.ui.headRow.cols.xp:SetText(repLabel)
        T[3].value:SetText(xp)
        -- no faction on the bar: the sub line names the faction shown
        T[3].sub:SetText((allRep and repF) and repF or string.format("%d/hr", xp / hours))
        T[3].qmtXP, T[3].qmtPerHr, T[3].qmtRep = xp, xp / hours, ns.barRep
        T[3].qmtRepBy = allRep and repBy or nil
        T[4].value:SetText(ShortMoney(copper))
        T[4].sub:SetText(ShortMoney(copper / hours) .. "/hr")
        T[4].qmtCopper, T[4].qmtPerHr = copper, copper / hours
        -- a tile's rate shows when it fits on the one line; its tooltip always has it
        for _, t in ipairs(T) do
            local used = 14 + t.value:GetStringWidth() + 4 + t.label:GetStringWidth() + 4 + t.sub:GetStringWidth()
            if used > t.w then t.sub:SetText("") end
        end

        if hasItem and s.latest then
            ns.ui.cardTitle:SetText(string.format("%s |cffaaaaaax%d|r", s.latest.item, s.latest.count))
            local ago = Ago(s.latest.at)
            local how = (s.other and s.other[s.latest.mob]) and "Latest item · " or "Latest drop · "
            ns.ui.cardSub:SetText(how .. s.latest.mob .. (ago ~= "" and (" · " .. ago) or ""))
        elseif not hasItem and s.latestKill then
            ns.ui.cardTitle:SetText(s.latestKill.name)
            local ago = Ago(s.latestKill.at)
            ns.ui.cardSub:SetText("Latest kill" .. (ago ~= "" and (" · " .. ago) or ""))
        else
            if #s.objectives == 0 and s.otherText then
                -- nothing to count: show what the quest asks for instead of "No kills yet"
                local c = s.complete and "|cff66ff66" or "|cffdddddd"
                ns.ui.cardTitle:SetText(c .. s.otherText .. "|r")
                ns.ui.cardSub:SetText(s.destination or "")   -- hand-in location, a small gap below the objective
                objectiveText = true
            else
                ns.ui.cardTitle:SetText(hasItem and "No drops yet" or "No kills yet")
                ns.ui.cardSub:SetText(#names > 0 and (s.fishing and "Fish at a listed spot below" or (s.knownObjs and not s.known) and "Loot a listed source below" or "Kill a listed mob below")
                    or ItemsNotLooted(s) and "Buy, craft or trade for these items" or "Waiting for a matching mob")
            end
        end

        if ns.scrollTitle ~= s.title then ns.scrollTitle, ns.scrollOffset = s.title, 0 end
        ns.scrollOffset = math.max(0, math.min(ns.scrollOffset, #names - MAX_MOBS))
        for i = 1, MAX_MOBS do
            local r, name = ns.ui.rows[i], names[i + ns.scrollOffset]
            r.srcName = name
            if name then
                local m = s.mobs[name] or { kills = 0, drops = 0, items = 0, xp = 0, copper = 0 }
                local isObj = (s.isObject and s.isObject[name]) or (s.knownObjs and s.knownObjs[name] and not (s.known and s.known[name]))
                r.name:SetText(isObj and (ObjectIcon() .. name) or name)
                local other = s.other and s.other[name]   -- vendor, crafted, mail...
                if s.objectiveOnly and s.objectiveOnly[name] and m.kills == 0 and m.drops == 0 and m.items == 0 then
                    -- what the objective counts, not a mob to fight: no numbers to show
                    r.cols.kills:SetText(""); r.cols.drops:SetText(""); r.cols.xp:SetText("")
                    r.cols.gold:SetText("|cff8c919eobjective|r")
                else
                    r.cols.kills:SetText(((isObj or other) and m.kills == 0) and "-" or m.kills)   -- objects: fishing catches
                    r.cols.drops:SetText(hasItem and m.items or "-")
                    r.cols.xp:SetText(Gain(m))
                    r.cols.gold:SetText((m.copper or 0) > 0 and ShortMoney(m.copper) or "-")
                end
                local dim = (m.kills == 0 and m.items == 0)
                r.name:SetTextColor(dim and 0.55 or 1, dim and 0.57 or 1, dim and 0.62 or 1)
                r:Show()
                rowsShown = rowsShown + 1
            else
                r:Hide()
            end
        end
        local dungeon = ns.DJDungeon and ns.DJDungeon(s.questId)
        ns.ui.foot:SetText(string.format("%d source(s) known%s%s", #names, dungeon and ("  ·  " .. dungeon) or "",
            (ns.db.focus and ns.db.focus ~= "") and "  ·  focused (/qmt focus to clear)" or ""))
        if #names > MAX_MOBS then
            ns.ui.more:SetText(string.format("%d-%d of %d  ·  scroll for more",
                ns.scrollOffset + 1, ns.scrollOffset + MAX_MOBS, #names))
        else
            ns.ui.more:SetText("")
        end
    end
    if not s then for i = 1, MAX_MOBS do ns.ui.rows[i]:Hide() end end

    -- objective list under the card: yours, or a party member's after Alt-clicking their segment of the party row
    local okP, members = pcall(PartyOnQuest, s)
    if not okP then members = {} end
    local okW, watch = pcall(WatchedMember, members)
    if not okW then watch = nil end
    local objLines, objFrac, objBank = {}, {}, {}
    if watch then
        local hex = string.format("|cff%02x%02x%02x", math.floor(watch.r * 255), math.floor(watch.g * 255), math.floor(watch.b * 255))
        objLines[1] = hex .. (watch.title and (watch.name .. ": " .. watch.title) or (watch.name .. "'s progress"))
            .. "|r  |cff80858f(Alt-click them to stop)|r"
        if watch.objs and #watch.objs > 0 then
            for i, o in ipairs(watch.objs) do
                local mine = not watch.title and s.objectives[i]
                local label = o.text or string.format("%d/%d %s", o.fulfilled or 0, o.required or 0,
                    mine and mine.name or ("Objective " .. i))
                local frac = (o.finished and 1) or ((o.required or 0) > 0 and (o.fulfilled or 0) / o.required) or 0
                objLines[#objLines + 1] = "|cffe6e6e6" .. label .. "|r"   -- the bar under it carries the colour
                objFrac[#objLines] = frac
            end
        elseif watch.done then
            objLines[2] = ProgressColor(1) .. "Ready to hand in|r"
        else
            objLines[2] = "|cff999999Progress not shared yet|r"
        end
        ns.ui.cardBar:SetColorTexture(watch.r, watch.g, watch.b, 1)
    elseif s then
        for _, o in ipairs(s.objectives) do
            local text = o.text or o.name
            local have, need = text:match("(%d+)/(%d+)")
            local frac = have and tonumber(need) > 0 and tonumber(have) / tonumber(need)
            objLines[#objLines + 1] = "|cffe6e6e6" .. text .. "|r"   -- the bar under it carries the colour
            objFrac[#objLines] = frac
            local bank = ns.BankNote and ns.BankNote(o)   -- the quest log counts only the bags: the bank's share in blue
            objBank[#objLines] = bank and frac and bank / tonumber(need) or nil
        end
    end
    local nObj = math.min(#objLines, MAX_OBJ)
    for i = 1, MAX_OBJ do
        local fs = ns.ui.objFS[i]
        if i <= nObj then
            fs:SetText(objLines[i])
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", ns.ui.card, "TOPLEFT", 14, -9 - (i - 1) * OBJ_H)
            fs:Show()
        else
            fs:Hide()
        end
        local bar, frac = ns.ui.objBar[i], i <= nObj and objFrac[i]
        local banked = frac and objBank[i]
        if frac then
            local w = W - PAD * 2 - 24   -- the track's width
            local fillW = w * math.min(1, frac)
            bar.fill:SetWidth(math.max(1, fillW))
            bar.fill:SetColorTexture(ns.ProgressRGB(frac))
            bar.track:Show()
            if frac > 0 then bar.fill:Show() else bar.fill:Hide() end
            if banked then
                bar.bank:ClearAllPoints(); bar.bank:SetPoint("TOPLEFT", bar.track, "TOPLEFT", frac > 0 and fillW or 0, 0)
                bar.bank:SetWidth(math.max(1, w * math.min(banked, 1 - math.min(1, frac))))
                bar.bank:Show()
            else bar.bank:Hide() end
        else
            bar.track:Hide(); bar.fill:Hide(); bar.bank:Hide()
        end
    end
    -- time limit ("Time remaining: 1:52:30") as the last line of the objective block; amber, red in the last five minutes
    local left = s and TimeLeft(s.title)   -- stays up after the objectives are done: the quest is timed until it's handed in
    local timerH = left and OBJ_H or 0
    if left then
        local c = left < 300 and "|cffff5555" or "|cffffc83d"
        ns.ui.cardTimer:SetText(c .. "Time remaining: " .. FormatTime(left) .. "|r")
        ns.ui.cardTimer:ClearAllPoints(); ns.ui.cardTimer:SetPoint("TOPLEFT", ns.ui.card, "TOPLEFT", 14, -9 - nObj * OBJ_H)
        ns.ui.cardTimer:Show()
    else
        ns.ui.cardTimer:Hide()
    end
    local listH = nObj > 0 and (nObj * OBJ_H + 6) or 0   -- with only quest text, these are a watched member's lines
    local objBlock = listH + timerH
    local textW = W - PAD * 2 - 24
    -- a finished quest also shows where to hand it in, under the usual line
    local showDest = s and s.complete and s.destination and not objectiveText
    local destH = 0
    ns.ui.cardTitle:SetWidth(objectiveText and textW or 0)
    ns.ui.cardSub:SetWidth(objectiveText and textW or 0)
    if showDest then
        ns.ui.cardDest:SetWidth(textW)
        ns.ui.cardDest:SetText("|cff66ff66Hand in:|r " .. s.destination)
        ns.ui.cardDest:Show()
        destH = math.ceil(ns.ui.cardDest:GetStringHeight()) + 6   -- 6px gap above it
    else
        ns.ui.cardDest:Hide()
    end
    if objectiveText then
        ns.ui.cardTitle:SetWordWrap(true); ns.ui.cardSub:SetWordWrap(true)
        local subH = s.destination and (math.ceil(ns.ui.cardSub:GetStringHeight()) + 6) or 0
        objBlock = math.max(-14, math.ceil(ns.ui.cardTitle:GetStringHeight()) + subH + 24 - 46) + timerH + listH
    end
    ns.ui.card:SetHeight(46 + objBlock + destH)
    -- clickable while it shows a hand-in we have a map point for, or one on DungeonJournal's map
    local dest = s and s.destination and (showDest or objectiveText)
        and (ns.HasHandInPoint(s.questId) or (ns.DJHandIn and ns.DJHandIn(s.questId))) and s or nil
    if ns.ui.card.qmtDest ~= dest then
        ns.ui.card.qmtDest = dest
        ns.ui.card:EnableMouse(dest and true or false)
        if not dest and GameTooltip:GetOwner() == ns.ui.card then GameTooltip:Hide() end
    end
    ns.ui.cardTitle:ClearAllPoints(); ns.ui.cardTitle:SetPoint("TOPLEFT", 14, objectiveText and (-9 - timerH - listH) or (-9 - objBlock))
    ns.ui.cardSub:ClearAllPoints()
    if objectiveText then ns.ui.cardSub:SetPoint("TOPLEFT", ns.ui.cardTitle, "BOTTOMLEFT", 0, -6)
    else ns.ui.cardSub:SetPoint("TOPLEFT", 14, -26 - objBlock) end
    ns.ui.cardDest:ClearAllPoints(); ns.ui.cardDest:SetPoint("TOPLEFT", ns.ui.cardSub, "BOTTOMLEFT", 0, -6)
    local top = -(ns.CARD_TOP + 54) - objBlock - destH
    ns.ui.headRow:ClearAllPoints(); ns.ui.headRow:SetPoint("TOPLEFT", PAD, top)
    local rowY = top - ROW_H   -- rows grow when a long name wraps onto a second line
    for i = 1, MAX_MOBS do
        local r = ns.ui.rows[i]
        local rh = ROW_H
        if r:IsShown() then rh = math.max(ROW_H, math.ceil(r.name:GetStringHeight()) + 6) end
        r:SetHeight(rh)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", PAD, rowY)
        if r:IsShown() then rowY = rowY - rh end
    end

    -- layout below the table
    local y = rowY - 4
    ns.ui.more:ClearAllPoints(); ns.ui.more:SetPoint("TOPLEFT", PAD, y)
    if ns.ui.more:GetText() and ns.ui.more:GetText() ~= "" then y = y - 16 end
    ns.ui.foot:ClearAllPoints(); ns.ui.foot:SetPoint("TOPLEFT", PAD, y - 6)
    y = y - 6 - 14   -- bottom of the footer line
    local okRow, rowEnd = pcall(LayoutPartyRow, s, y, members)
    if okRow and rowEnd then y = rowEnd end
    local height = -y + PAD
    local xp, mx = UnitXP("player"), UnitXPMax("player")
    -- at max level with a faction shown as the experience bar: that reputation, and what each quest gives it
    local rep = ns.WatchedRep and ns.WatchedRep()
    if (rep and rep.id) ~= (ns.barRep and ns.barRep.id) and not ns.repScanDue then   -- another faction: read the rewards again
        ns.repScanDue = true
        C_Timer.After(0, function() ns.repScanDue = nil; pcall(ns.ScanQuests) end)
    end
    if rep then xp, mx = rep.value - rep.min, rep.max - rep.min end
    local c = rep and ns.StandingColor(rep.standing)
    if c then ns.ui.xpBar.cur:SetColorTexture(c.r, c.g, c.b, 0.95) else ns.ui.xpBar.cur:SetColorTexture(0.25, 0.55, 1, 0.95) end
    ns.barRepShown = rep
    local chain, chainAt
    -- pinned and in a chain (any level): the chain takes over the bar, from XP or reputation
    if s and ns.QuestChain and ns.Pinned and ns.Pinned(s.questId) then chain, chainAt = ns.QuestChain(s.questId) end
    ns.barChain = chain
    if chain then ns.barRepShown = nil; xp, mx = 1, 1 end
    if xp and mx and mx > 0 then
        local bw = W - PAD * 2
        local segs
        if chain then segs = DrawChain(s, chain, chainAt, W - PAD * 2) else
        local curW = bw * math.min(1, xp / mx)
        local pendW = math.min(bw - curW, bw * ns.pendingXP / mx)
        ns.ui.xpBar.cur:SetWidth(math.max(0.001, curW))
        ns.ui.xpBar.pend:SetWidth(math.max(0.001, pendW))
        ns.ui.xpBar.pend:SetShown(pendW > 0.5)
        -- where each quest's share sits, for the colours, the dividers, the Alt tooltip and Alt-click
        segs = {}; local sx = curW
        for i = 1, #pendingList do
            local w = bw * pendingList[i] / mx
            local x1 = math.min(sx + w, curW + pendW)
            if x1 > sx then segs[#segs + 1] = { x0 = sx, x1 = x1, title = pendingTitles[i], questId = pendingIds[i], xp = pendingList[i] } end
            sx = sx + w
        end
        -- after the green: the quests in progress, the shown one first, then the tracked ones, each coloured by progress
        local order = {}
        ns.focusXP = 0
        for _, p in ipairs(inProgress) do
            if s and p.title == s.title then table.insert(order, 1, p); ns.focusXP = p.xp
            elseif p.watched then order[#order + 1] = p end
        end
        ns.trackedXP = 0
        sx = curW + pendW
        local np = 0
        for _, p in ipairs(order) do
            local x1 = math.min(bw, sx + bw * p.xp / mx)
            if x1 - sx > 0.5 then
                ns.trackedXP = ns.trackedXP + p.xp
                local shownQuest = s and p.title == s.title
                segs[#segs + 1] = { x0 = sx, x1 = x1, title = p.title, questId = p.questId, xp = p.xp, frac = p.frac, progress = true, shown = shownQuest }
                np = np + 1
                local tex = ns.ui.xpBar.prog[np]
                if not tex then tex = ns.ui.xpBar:CreateTexture(nil, "ARTWORK"); ns.ui.xpBar.prog[np] = tex end
                local r, g, b = QuestBarRGB(p.frac)
                if shownQuest then
                    if p.frac <= 0 then r, g, b = 0.72, 0.58, 1   -- nothing done yet: purple
                    else r, g, b = r + (1 - r) * 0.45, g + (1 - g) * 0.45, b + (1 - b) * 0.45 end   -- lighter, like the shown completed quest's green
                end
                tex:SetColorTexture(r, g, b, 0.9)
                tex:ClearAllPoints(); tex:SetPoint("TOPLEFT", ns.ui.xpBar, "TOPLEFT", sx, 0)
                tex:SetSize(x1 - sx, 6)
                tex:Show()
            end
            sx = x1
            if sx >= bw then break end
        end
        for i = np + 1, #ns.ui.xpBar.prog do ns.ui.xpBar.prog[i]:Hide() end
        -- lighter green: the shown quest's share, when it's one of the completed ones
        local mine
        if s and s.complete then
            for _, g in ipairs(segs) do if not g.progress and g.title == s.title then mine = g; break end end
        end
        if mine and mine.x1 - mine.x0 > 0.5 then
            ns.ui.xpBar.mine:ClearAllPoints()
            ns.ui.xpBar.mine:SetPoint("TOPLEFT", ns.ui.xpBar, "TOPLEFT", mine.x0, 0)
            ns.ui.xpBar.mine:SetSize(mine.x1 - mine.x0, 6)
            ns.ui.xpBar.mine:Show()
        else
            ns.ui.xpBar.mine:Hide()
        end
        for _, g in ipairs(segs) do if g.shown or g == mine then g.shown = true end end
        end
        ns.ui.xpBar.segs = segs
        -- thin dark divider after each quest's share (except the last)
        local shown = 0
        for i = 1, #segs - 1 do
            local x = segs[i].x1
            shown = shown + 1
            local d = ns.ui.xpBar.div[shown]
            if not d then
                d = ns.ui.xpBar:CreateTexture(nil, "OVERLAY")
                d:SetColorTexture(0, 0, 0, 0.55)
                d:SetSize(1, 6)
                ns.ui.xpBar.div[shown] = d
            end
            d:ClearAllPoints(); d:SetPoint("TOPLEFT", ns.ui.xpBar, "TOPLEFT", x, 0)
            d:Show()
        end
        for i = shown + 1, #ns.ui.xpBar.div do ns.ui.xpBar.div[i]:Hide() end
        ns.ui.xpBar:ClearAllPoints(); ns.ui.xpBar:SetPoint("TOPLEFT", ns.ui, "TOPLEFT", PAD, y - 2)
        ns.ui.xpBar:Show()
        height = height + 2 + 6
    else
        ns.ui.xpBar:Hide()   -- max level
    end
    ns.ui:SetHeight(height)
end
-- for the mob bar (MobBar.lua): the quest the window would show, also while it is hidden
ns.PickQuest = PickQuest
