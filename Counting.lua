-- Quest Mob Tracker: Events: kills, loot, XP, money, reputation and turn-ins

local _, ns = ...
local ActiveSessions, AddLoot, ADDON, Adopt, ArchiveSession = ns.ActiveSessions, ns.AddLoot, ns.ADDON, ns.Adopt, ns.ArchiveSession
local BuildUI, cleuSeen, CountTurnIn, CRAFTED, CreditOther = ns.BuildUI, ns.cleuSeen, ns.CountTurnIn, ns.CRAFTED, ns.CreditOther
local dbg, Dbg, FactionStandings, FishingSpotHere, frame = ns.dbg, ns.Dbg, ns.FactionStandings, ns.FishingSpotHere, ns.frame
local GP, guidNames, IDLE_AFTER, IsBobber, ItemFamily = ns.GP, ns.guidNames, ns.IDLE_AFTER, ns.IsBobber, ns.ItemFamily
local lastLoot, login, Mob, NotSecret, OnWindowEvent = ns.lastLoot, ns.login, ns.Mob, ns.NotSecret, ns.OnWindowEvent
local pending, print_, QuestieItemSources, QuestRewardSeen, recentChatItem = ns.pending, ns.print_, ns.QuestieItemSources, ns.QuestRewardSeen, ns.recentChatItem
local Related, ScanQuests, Stat, SuperTrackedId, titleById = ns.Related, ns.ScanQuests, ns.Stat, ns.SuperTrackedId, ns.titleById
local Try, UGuid, UName, UpdateZone, UpdateZoneSoon = ns.Try, ns.UGuid, ns.UName, ns.UpdateZone, ns.UpdateZoneSoon
local WINDOWS, WindowSource = ns.WINDOWS, ns.WindowSource

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function BuildPatterns()
    ns.lootPatterns = {}
    -- the "x%d" forms first: the single form's (.+) would also match "[Iron Bar]x12" and count it as one
    for _, g in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF" }) do
        if _G[g] then ns.lootPatterns[#ns.lootPatterns + 1] = GP(_G[g], true) end
    end
    -- "You create: X." from a profession (or from using an item)
    ns.createdPatterns = {}
    for _, g in ipairs({ "LOOT_ITEM_CREATED_SELF_MULTIPLE", "LOOT_ITEM_CREATED_SELF" }) do
        if _G[g] then
            local p = GP(_G[g], true)
            ns.lootPatterns[#ns.lootPatterns + 1] = p
            ns.createdPatterns[p] = true
        end
    end
    ns.xpPattern = GP(COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."):gsub("%$$", "")
    ns.moneyPatterns = {
        gold   = GP(GOLD_AMOUNT or "%d Gold"),
        silver = GP(SILVER_AMOUNT or "%d Silver"),
        copper = GP(COPPER_AMOUNT or "%d Copper"),
    }
    -- the game's own turn-in messages: "<quest> completed.", "Experience gained: N.", "Received <money>."
    ns.questDonePat = GP(ERR_QUEST_COMPLETE_S or "%s completed.", true)
    ns.questExpPat = GP(ERR_QUEST_REWARD_EXP_I or "Experience gained: %d.", true)
    ns.questMoneyPat = GP(ERR_QUEST_REWARD_MONEY_S or "Received %s.", true)
    ns.slainSuffix = (QUEST_MONSTERS_KILLED or "%s slain: %d/%d"):match("%%s(.-):")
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
    if ns.db.traceLoot then print_("kill trace: " .. name .. " counted via " .. tostring(via)) end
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
    local g = tonumber(text:match(ns.moneyPatterns.gold)) or 0
    local sv = tonumber(text:match(ns.moneyPatterns.silver)) or 0
    local c = tonumber(text:match(ns.moneyPatterns.copper)) or 0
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
                    if ns.db.traceLoot then print_("fishing trace: catch at " .. spot .. " for '" .. s.title .. "'") end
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
    if name then ns.lastLootSrc = { name = name, at = GetTime() } end
    if name and not lastLoot.isObject then lastSource = { name = name, at = GetTime() } end
end

local function OnLootClosed()
    local t = lastLoot.token
    C_Timer.After(1.5, function()
        if lastLoot.token == t then lastLoot.guid, lastLoot.name, lastLoot.isObject = nil, nil, nil end
    end)
end

local function OnChatLoot(msg)
    for _, p in ipairs(ns.lootPatterns) do
        local link, count = msg:match(p)
        if link then
            local itemName = link:match("%[(.-)%]")
            count = tonumber(count) or 1
            if ns.db.traceLoot then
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
                via = ns.createdPatterns[p] and CRAFTED or WindowSource()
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
    local name, amount = msg:match(ns.xpPattern)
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
        if ns.db.traceLoot then print_("kill trace: " .. name .. " counted via xp message (CHAT_MSG_COMBAT_XP_GAIN)") end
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
    if sign > 0 and ns.RepGained then pcall(ns.RepGained, name, n) end   -- a turn-in's reward, learned for next time
    -- a kill a moment ago (and no turn-in): the reputation is that mob's, like its XP
    if sign > 0 and not (ns.TurnInNear and ns.TurnInNear()) then
        local mob, at = nil, now - 2
        for k, t in pairs(lastKillAt) do if t > at then mob, at = k, t end end
        for k, t in pairs(xpCounted) do if t > at then mob, at = k, t end end
        if mob then
            for _, s in ipairs(ActiveSessions()) do
                local m = Stat(s, mob)
                m.rep = m.rep or {}
                m.rep[name] = (m.rep[name] or 0) + n
            end
        end
    end
    pcall(FactionStandings)   -- note its standing now, in case its header is collapsed later
    if ns.db.traceLoot then print_("rep trace: " .. name .. " " .. (sign * n)) end
end

local function OnQuestMsg(msg)
    if not (ns.questDonePat and msg) then return false end
    local title = msg:match(ns.questDonePat)
    if title then
        CountTurnIn(title, "completed message")
        return true
    end
    local xp = tonumber(msg:match(ns.questExpPat))
    if xp then
        QuestRewardSeen()
        login.xp = login.xp + xp
        Dbg("quest xp seen", (dbg["quest xp seen"] or 0) + xp)
        if ns.db.traceLoot then print_("turn-in trace: +" .. xp .. " xp") end
        return true
    end
    local money = msg:match(ns.questMoneyPat)
    if money then
        local total = MoneyIn(money)
        if total > 0 then QuestRewardSeen() end
        -- the same line can reach both chat events; count it once
        if total > 0 and not (lastQuestMoney.amount == total and GetTime() - lastQuestMoney.at < 1) then
            lastQuestMoney.amount, lastQuestMoney.at = total, GetTime()
            login.copper = login.copper + total
            if ns.db.traceLoot then print_("turn-in trace: +" .. total .. " copper") end
        end
        return true
    end
    return false
end

local function OnChatMoney(msg)
    if OnQuestMsg(msg) then return end   -- quest reward money is not mob gold
    local g = tonumber(msg:match(ns.moneyPatterns.gold)) or 0
    local sv = tonumber(msg:match(ns.moneyPatterns.silver)) or 0
    local c = tonumber(msg:match(ns.moneyPatterns.copper)) or 0
    local total = g * 10000 + sv * 100 + c
    if total <= 0 then return end
    -- The money line can arrive a second or more after the loot window closed (and lastLoot is
    -- cleared), so fall back to the last corpse we opened.
    local src = lastLoot.name
    local entry = TakePending(nil, total)   -- the loot window listed this exact amount against a corpse
    local pname = entry and NameForGuid(entry.guid)
    if pname then src = pname end
    if not src and ns.lastLootSrc and GetTime() - ns.lastLootSrc.at < 10 then src = ns.lastLootSrc.name end
    if ns.db.traceLoot then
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
        ns.db = QuestMobTrackerDB
        ns.db.quests = ns.db.quests or {}
        ns.db.history = ns.db.history or {}
        -- older versions left finished quests in db.quests for good: move them to the history list
        for title, s in pairs(ns.db.quests) do
            if not s.active then ArchiveSession(title, s) end
        end
        -- "Next quest" used to save a temporary focus; it must not turn into a permanent lock
        if ns.db.focusSoft then ns.db.focus = nil end
        ns.db.focusSoft, ns.db.focusAt = nil, nil
        BuildPatterns()
        BuildUI()
        pcall(ns.RegisterOptions)
        pcall(ns.UpdateMinimapButton)
    elseif not ns.db then
        return
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        UpdateZone()
    elseif event == "QUEST_WATCH_LIST_CHANGED" then
        UpdateZoneSoon()
        -- the level bar lists the tracked quests: scan again once a burst of changes (a turn-in run ending) settles
        if not ns.watchScanDue then
            ns.watchScanDue = true
            C_Timer.After(0.2, function() ns.watchScanDue = nil; pcall(ScanQuests) end)
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(3, UpdateZone)   -- once Questie has loaded its settings
        -- session totals survive /reload but start fresh on a new login
        local initial, reloading = ...
        if reloading and type(ns.db.session) == "table" then
            local s = ns.db.session
            login.xp, login.copper = tonumber(s.xp) or 0, tonumber(s.copper) or 0
            login.turnedIn = tonumber(s.turnedIn) or 0
            login.rep = type(s.rep) == "table" and s.rep or {}
        elseif initial then
            ns.db.session = nil
        end
        -- lastActive is a GetTime() value, which counts from when the computer started: one saved before a
        -- restart can lie in the future, so it only means something within the same game session
        if initial then
            for _, s in pairs(ns.db.quests) do s.lastActive = nil end
        end
    elseif event == "PLAYER_LOGOUT" then
        ns.db.session = { xp = login.xp, copper = login.copper, turnedIn = login.turnedIn, rep = login.rep }
    elseif event == "QUEST_TURNED_IN" then
        local questId = ...
        pcall(function() CountTurnIn(TitleFor(questId), "QUEST_TURNED_IN event") end)
    elseif event == "PLAYER_LOGIN" or event == "QUEST_LOG_UPDATE" or event == "QUEST_ACCEPTED"
        or event == "UNIT_QUEST_LOG_CHANGED" then
        if event == "QUEST_ACCEPTED" then ns.acceptedAt = GetTime() end
        pcall(HookQuestie)
        UpdateZoneSoon()   -- a quest picked up or handed in can fill or empty the zone
        local ok, err = pcall(ScanQuests)
        if not ok and not ns.scanErrShown then ns.scanErrShown = true; print_("Scan error: " .. tostring(err)) end
    elseif event == "SUPER_TRACKING_CHANGED" then
        if ns.SyncFocus then pcall(ns.SyncFocus) end
    elseif event == "PLAYER_TARGET_CHANGED" then
        pcall(RememberUnit, "target")
        ns.Refresh()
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
pcall(frame.RegisterEvent, frame, "SUPER_TRACKING_CHANGED")   -- not on clients without the game's focus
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
    if not ns.db then return end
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
        local lockedTo = ns.db.focus and ns.db.focus ~= "" and ns.db.focus:lower() or nil
        for _, s in ipairs(ActiveSessions()) do
            s.idle = s.idle or 0
            -- the quest you focused (game tracker, or /qmt focus) and that is on show is the one you are working on, even before any kill or drop
            local focused = s == ns.picked and ((st and st ~= 0 and s.questId == st) or (lockedTo and s.title:lower():find(lockedTo, 1, true)))
            if focused and not s.started and not s.completeAt then s.started = true end
            if not s.completeAt then   -- timers freeze once the objectives are done
                -- only the quest on show runs; any other quest is paused until it is focused again
                local working = s.started and s == ns.picked and (focused or inCombat or (s.lastActive and now - s.lastActive < IDLE_AFTER))
                if working then s.elapsed = s.elapsed + acc else s.idle = s.idle + acc end
            end
        end
        acc = 0
        ns.Refresh()
    end
end)

-- for the addon's other files
ns.killVia = killVia
