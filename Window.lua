-- Quest Mob Tracker: Which quest the window shows, and drawing it

local _, ns = ...
local ACCENT, ActiveSessions, Ago, FormatTime, inProgress = ns.ACCENT, ns.ActiveSessions, ns.Ago, ns.FormatTime, ns.inProgress
local ItemsNotLooted, MAX_MOBS, MAX_OBJ, OBJ_H, ObjectIcon = ns.ItemsNotLooted, ns.MAX_MOBS, ns.MAX_OBJ, ns.OBJ_H, ns.ObjectIcon
local PAD, pendingIds, pendingList, pendingTitles, PROGRESS_STOPS = ns.PAD, ns.pendingIds, ns.pendingList, ns.pendingTitles, ns.PROGRESS_STOPS
local ProgressColor, QuestBarRGB, QuestieZoneOnly, QuestMobNames, ROW_H = ns.ProgressColor, ns.QuestBarRGB, ns.QuestieZoneOnly, ns.QuestMobNames, ns.ROW_H
local ShortMoney, SuperTrackedId, TimeLeft, UName, W = ns.ShortMoney, ns.SuperTrackedId, ns.TimeLeft, ns.UName, ns.W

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

    local rowsShown = 0
    local barColor = (s and s.complete) and PROGRESS_STOPS[4] or ACCENT   -- green once the quest is complete
    ns.ui.cardBar:SetColorTexture(barColor[1], barColor[2], barColor[3], 1)
    local objectiveText = false   -- card shows the quest's objective text instead of kill/drop lines
    if not s then
        ns.ui.title:SetText("Quest Mob Tracker")
        ns.ui.timer:SetText("")
        ns.ui.idle:SetText("")
        ns.ui.tiles[1].label:SetText("Kills"); ns.ui.headRow.cols.kills:SetText("Kills")
        for _, t in ipairs(ns.ui.tiles) do t.value:SetText("-"); t.sub:SetText("") end
        ns.ui.cardTitle:SetText("No tracked quest")
        ns.ui.cardSub:SetText("Needs a quest with kill, item or object objectives")
        ns.ui.foot:SetText("")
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

        ns.ui.title:SetText(s.title)
        ns.ui.timer:SetText((s.completeAt and "|cff66ff66done|r  " or "") .. FormatTime(s.elapsed))
        ns.ui.idle:SetText((s.started and "idle " or "in log ") .. FormatTime(s.idle))

        local T = ns.ui.tiles
        ns.ui.headRow.cols.kills:SetText(s.fishing and "Catch" or "Kills")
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
        ns.ui.foot:SetText(string.format("%d source(s) known%s", #names, (ns.db.focus and ns.db.focus ~= "") and "  ·  locked (/qmt focus to unlock)" or ""))
        if #names > MAX_MOBS then
            ns.ui.more:SetText(string.format("%d-%d of %d  ·  scroll for more",
                ns.scrollOffset + 1, ns.scrollOffset + MAX_MOBS, #names))
        else
            ns.ui.more:SetText("")
        end
    end
    if not s then for i = 1, MAX_MOBS do ns.ui.rows[i]:Hide() end end

    -- objective list under the card
    local nObj = s and math.min(#s.objectives, MAX_OBJ) or 0
    for i = 1, MAX_OBJ do
        local fs = ns.ui.objFS[i]
        local o = i <= nObj and s.objectives[i]
        if o then
            local text = o.text or o.name
            local have, need = text:match("(%d+)/(%d+)")
            local frac = have and tonumber(need) > 0 and tonumber(have) / tonumber(need)
            fs:SetText((frac and ProgressColor(frac) or "|cffdddddd") .. text .. "|r")
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", ns.ui.card, "TOPLEFT", 14, -9 - (i - 1) * OBJ_H)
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
        ns.ui.cardTimer:SetText(c .. "Time remaining: " .. FormatTime(left) .. "|r")
        ns.ui.cardTimer:ClearAllPoints(); ns.ui.cardTimer:SetPoint("TOPLEFT", ns.ui.card, "TOPLEFT", 14, -9 - nObj * OBJ_H)
        ns.ui.cardTimer:Show()
    else
        ns.ui.cardTimer:Hide()
    end
    local objBlock = (nObj > 0 and (nObj * OBJ_H + 6) or 0) + timerH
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
        objBlock = math.max(-14, math.ceil(ns.ui.cardTitle:GetStringHeight()) + subH + 24 - 46) + timerH
    end
    ns.ui.card:SetHeight(46 + objBlock + destH)
    -- clickable while it shows a hand-in we have a map point for
    local dest = s and s.destination and (showDest or objectiveText) and ns.HasHandInPoint(s.questId) and s or nil
    if ns.ui.card.qmtDest ~= dest then
        ns.ui.card.qmtDest = dest
        ns.ui.card:EnableMouse(dest and true or false)
        if not dest and GameTooltip:GetOwner() == ns.ui.card then GameTooltip:Hide() end
    end
    ns.ui.cardTitle:ClearAllPoints(); ns.ui.cardTitle:SetPoint("TOPLEFT", 14, objectiveText and (-9 - timerH) or (-9 - objBlock))
    ns.ui.cardSub:ClearAllPoints()
    if objectiveText then ns.ui.cardSub:SetPoint("TOPLEFT", ns.ui.cardTitle, "BOTTOMLEFT", 0, -6)
    else ns.ui.cardSub:SetPoint("TOPLEFT", 14, -26 - objBlock) end
    ns.ui.cardDest:ClearAllPoints(); ns.ui.cardDest:SetPoint("TOPLEFT", ns.ui.cardSub, "BOTTOMLEFT", 0, -6)
    local top = -158 - objBlock - destH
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
    local height = -y + PAD
    local xp, mx = UnitXP("player"), UnitXPMax("player")
    if xp and mx and mx > 0 then
        local bw = W - PAD * 2
        local curW = bw * math.min(1, xp / mx)
        local pendW = math.min(bw - curW, bw * ns.pendingXP / mx)
        ns.ui.xpBar.cur:SetWidth(math.max(0.001, curW))
        ns.ui.xpBar.pend:SetWidth(math.max(0.001, pendW))
        ns.ui.xpBar.pend:SetShown(pendW > 0.5)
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
