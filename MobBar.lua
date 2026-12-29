-- Quest Mob Tracker: the mob bar: a button for each mob of the quest the window shows
--
-- Left-click (or its keybind) targets the mob by name and puts its marker on it. Right-click does the same, then goes
-- back to your previous target. Marking is protected, so the buttons' macros do it (/tm); `/qmt bar mark` turns it off.
-- Each slot has its own marker: skull, cross, square, ...
-- The portrait is the mob's own model, from its NPC id (Questie's, or learned from a nameplate, target or mouseover).
-- An icon dims while no living one has a nameplate near you. A mob the quest no longer needs leaves the bar (in combat
-- it greys out with a tick until the fight ends). The bar shows only where its mobs spawn (Questie), else in the quest's
-- zone or dungeon, and not once it's complete. Unlocked, a grip on its left drags it.
--
-- The buttons are secure (targeting needs it), so they can only be laid out out of combat: a change to the list during
-- a fight waits for PLAYER_REGEN_ENABLED. The dimming, counts, ticks and portraits are plain textures and models,
-- and update in combat too.

local _, ns = ...
local UGuid, UName, NotSecret, print_ = ns.UGuid, ns.UName, ns.NotSecret, ns.print_

local MAX = 8
local SIZE = 40
local GAP = 4
local TICK = 0.25   -- seconds between updates
local MARKERS = { 8, 7, 6, 4, 3, 2, 1, 5 }   -- skull, cross, square, triangle, diamond, circle, star, moon
local MARKER_TEX = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_"
local NO_PORTRAIT = "Interface\\Icons\\INV_Misc_QuestionMark"
local DONE_TEX = "Interface\\RaidFrame\\ReadyCheck-Ready"

local bar, driver
local buttons = {}
local plates = {}        -- nameplate unit -> name seen when it appeared (a name can turn secret in combat)
local layoutKey          -- the mob list the secure buttons were last laid out for
local layoutDue = false  -- a new list came in during combat

BINDING_HEADER_QUESTMOBTRACKER = "Quest Mob Tracker"
for i = 1, MAX do
    _G["BINDING_NAME_CLICK QMTMobButton" .. i .. ":LeftButton"] = "Mob " .. i .. ": target and mark"
    _G["BINDING_NAME_CLICK QMTMobButton" .. i .. ":RightButton"] = "Mob " .. i .. ": mark, keep target"
    -- "ping" is a button name of its own, for the keybind only: middle-click is left to the game's ping
    _G["BINDING_NAME_CLICK QMTMobButton" .. i .. ":ping"] = "Mob " .. i .. ": target, mark and ping"
end

-- the ping Alt-click and its keybind send (/ping [@target] <type>); "" is the game's own pick for what's under it
local PING_TYPES = { attack = true, warning = true, assist = true, onmyway = true, [""] = true }
local PING_LIST = { { "attack", "Attack" }, { "warning", "Warning" }, { "assist", "Assist" }, { "onmyway", "On my way" },
                    { "", "Auto (the game's pick)" } }
local MARKER_NAMES = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }

local function InCombat() return InCombatLockdown and InCombatLockdown() end

local function Settings()
    ns.db.mobBar = ns.db.mobBar or {}
    return ns.db.mobBar
end

-- the raid marker a slot puts on its mob: the default order, or the one picked in settings. 0: none.
local function SlotMarker(i)
    local m = Settings().markers
    local v = m and m[i]
    if v == nil then return MARKERS[i] end
    return v
end

---------------------------------------------------------------------------
-- NPC ids, for the portraits
---------------------------------------------------------------------------
local function NpcIdFromGuid(guid)
    if not NotSecret(guid) or type(guid) ~= "string" then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

-- remembers the NPC id of a unit by its name, for mobs Questie doesn't know
local function Learn(unit)
    if not ns.db or not UnitExists(unit) or UnitIsPlayer(unit) then return end
    local id, name = NpcIdFromGuid(UGuid(unit)), UName(unit)
    if id and name then
        ns.db.npcIds = ns.db.npcIds or {}
        ns.db.npcIds[name] = id
    end
end

-- Questie: name -> NPC id for every creature the quest involves. Cached per quest; nil until Questie's DB is ready.
local idCache = {}
local function QuestieNpcIds(questId)
    if not questId then return nil end
    if idCache[questId] ~= nil then return idCache[questId] or nil end
    if not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    local ok, out = pcall(function()
        local DB = QuestieLoader:ImportModule("QuestieDB")
        if not DB or not DB.QueryQuestSingle or not DB.QueryNPCSingle then return nil end
        local objectives = DB.QueryQuestSingle(questId, "objectives")
        if type(objectives) ~= "table" then return nil end
        local t = {}
        local function add(id)
            local n = id and DB.QueryNPCSingle(id, "name")
            if type(n) == "string" and not t[n] then t[n] = id end
        end
        local function drops(itemId)
            return itemId and DB.QueryItemSingle and DB.QueryItemSingle(itemId, "npcDrops") or {}
        end
        for _, o in ipairs(objectives[1] or {}) do add(o[1]) end                   -- creatures to kill
        for _, o in ipairs(objectives[5] or {}) do                                  -- kill credit
            for _, id in ipairs(type(o[1]) == "table" and o[1] or {}) do add(id) end
        end
        for _, o in ipairs(objectives[3] or {}) do                                  -- items they drop
            for _, id in ipairs(drops(o[1])) do add(id) end
        end
        local req = DB.QueryQuestSingle(questId, "requiredSourceItems")
        for _, itemId in ipairs(type(req) == "table" and req or {}) do
            for _, id in ipairs(drops(itemId)) do add(id) end
        end
        local extra = DB.QueryQuestSingle(questId, "extraObjectives")
        for _, o in ipairs(type(extra) == "table" and extra or {}) do
            for _, ref in ipairs(type(o) == "table" and type(o[5]) == "table" and o[5] or {}) do
                if ref[1] == "monster" or ref[1] == "killcredit" then add(ref[2]) end
            end
        end
        return t
    end)
    if not ok or out == nil then return nil end
    idCache[questId] = out
    return out
end

local function NpcId(s, name)
    local q = QuestieNpcIds(s.questId)
    return (q and q[name]) or (ns.db.npcIds and ns.db.npcIds[name])
end

-- whether any of the bar's mobs spawns in the zone you're in, by Questie's spawn data, and the list without the
-- mobs that spawn only in other zones (a quest across several zones shows just this zone's mobs; mobs with no
-- spawns listed stay). here is nil when it can't tell (no Questie, no zone, or none of them has spawns listed).
-- Kept a few seconds per list and zone.
local spawnCache = {}
local function MobsHere(s, list)
    if #list == 0 or not QuestieLoader or not QuestieLoader.ImportModule then return nil, list end
    local ok, zoneId = pcall(function() return QuestieLoader:ImportModule("QuestiePlayer"):GetCurrentZoneId() end)
    if not ok or not zoneId or zoneId == 0 then return nil, list end
    local key, now = zoneId .. "\n" .. table.concat(list, "\n"), GetTime()
    local c = spawnCache[key]
    if c and now - c.at < 3 then return c.here, c.list end
    local here, kept = nil, {}
    local ok2, DB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    for _, name in ipairs(list) do
        local id = NpcId(s, name)
        local okS, spawns
        if id and ok2 and DB and DB.QueryNPCSingle then okS, spawns = pcall(DB.QueryNPCSingle, id, "spawns") end
        if okS and type(spawns) == "table" and next(spawns) then
            if spawns[zoneId] then here = true; kept[#kept + 1] = name
            elseif here == nil then here = false end
        else
            kept[#kept + 1] = name
        end
    end
    spawnCache[key] = { here = here, list = kept, at = now }
    return here, kept
end

---------------------------------------------------------------------------
-- The quest's mobs
---------------------------------------------------------------------------
local function ObjectiveDone(o)
    local have, need = (o.text or ""):match("(%d+)/(%d+)")
    if have then return tonumber(have) >= tonumber(need) end
    return o.finished == true or o.finished == 1
end

-- the sources still needed (a set), or nil when nothing says which source serves which objective
local function Needed(s)
    if s.complete then return {} end
    local src = ns.QuestieObjSources and ns.QuestieObjSources(s.questId)
    local needed, mapped = {}, false
    for _, o in ipairs(s.objectives or {}) do
        local done = ObjectiveDone(o)
        if o.type == "monster" and o.name then
            mapped = true
            if not done then needed[o.name] = true end
        end
        if src and o.name and src[o.name] then
            mapped = true
            if not done then for n in pairs(src[o.name]) do needed[n] = true end end
        end
    end
    return mapped and needed or nil
end

local function IsObject(s, name)
    return (s.knownObjs and s.knownObjs[name]) or (s.isObject and s.isObject[name])
end

-- the creatures a quest still needs (QuestMobNames' order), at most MAX
local function MobList(s)
    local list = {}
    if not s or not ns.QuestMobNames then return list end
    local needed = Needed(s)   -- nil when nothing says which mob serves which objective: then all of them
    for _, name in ipairs(ns.QuestMobNames(s)) do
        if not IsObject(s, name) and (not needed or needed[name]) then list[#list + 1] = name end
        if #list >= MAX then break end
    end
    return list
end

local function ShownQuest()
    if not ns.db or not ns.ActiveSessions then return nil end
    if ns.PickQuest then return ns.PickQuest(ns.ActiveSessions()) end
    return ns.picked
end

---------------------------------------------------------------------------
-- Nameplates: which of the mobs are near
---------------------------------------------------------------------------
local function Alive(unit)
    local ok, dead = pcall(UnitIsDead, unit)
    if not ok or not NotSecret(dead) then return true end
    return not dead
end

local function PlateName(unit)
    return UName(unit) or plates[unit]
end

local function NearbyCounts()
    local counts = {}
    for unit in pairs(plates) do
        if UnitExists(unit) and Alive(unit) then
            local n = PlateName(unit)
            if n then counts[n] = (counts[n] or 0) + 1 end
        end
    end
    return counts
end

---------------------------------------------------------------------------
-- The bar
---------------------------------------------------------------------------
local function SavePosition()
    local point, _, rel, x, y = bar:GetPoint()
    local st = Settings()
    st.point, st.rel, st.x, st.y = point, rel, x, y
end

local function Place()
    local st = Settings()
    bar:ClearAllPoints()
    bar:SetPoint(st.point or "CENTER", UIParent, st.rel or "CENTER", st.x or 0, st.y or -180)
    bar:SetScale(st.scale or 1)
end

local function HotkeyText(i)
    local key = GetBindingKey and GetBindingKey("CLICK QMTMobButton" .. i .. ":LeftButton")
    if not key then return "" end
    if GetBindingText then key = GetBindingText(key, "KEY_", true) or key end
    return key
end

local function UpdateHotkeys()
    for i, b in ipairs(buttons) do b.hotkey:SetText(HotkeyText(i)) end
end

local function ButtonTooltip(self)
    if not self.mob then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(self.mob)
    if self.quest then GameTooltip:AddLine(self.quest, 1, 0.82, 0) end
    for _, text in ipairs(self.objs or {}) do GameTooltip:AddLine("  " .. text, 0.9, 0.9, 0.9) end
    if self.done then
        GameTooltip:AddLine("No longer needed for this quest", 0.5, 0.9, 0.5)
    end
    GameTooltip:AddLine(self.near > 0 and (self.near .. " near you") or "None with a nameplate near you", 0.8, 0.8, 0.8)
    if Settings().noMark then
        GameTooltip:AddLine("Click: target it", 1, 1, 1)
    else
        GameTooltip:AddLine("Left-click: target and mark", 1, 1, 1)
        GameTooltip:AddLine("Right-click: mark it, keep your target", 1, 1, 1)
    end
    local ping = Settings().pingType or "attack"
    GameTooltip:AddLine("Alt-click: also ping it (" .. (ping ~= "" and ping or "the game's pick") .. ")", 1, 1, 1)
    GameTooltip:AddLine("Shift-drag: move the bar", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function SetPortrait(b, id)
    if b.npcId == id then return end
    b.npcId = id
    if id then
        b.model:Show()
        b.model:SetCreature(id)
        b.model:SetPortraitZoom(1)
        b.icon:Hide()
    else
        b.model:ClearModel()
        b.model:Hide()
        b.icon:Show()
    end
end

-- one click per press: key-down when "Cast on key down" (ActionButtonUseKeyDown) is on, else key-up. Listening
-- for both ran the macro twice on a mouse click, once on the press and again on the release.
local function ClickMode()
    local ok, down = pcall(function() return GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") end)
    return ok and down and "AnyDown" or "AnyUp"
end
local clickMode
local function SetClickMode()
    if InCombatLockdown and InCombatLockdown() then return false end
    clickMode = ClickMode()
    for _, b in ipairs(buttons) do b:RegisterForClicks(clickMode) end
    return true
end

local function MakeButton(i)
    local b = CreateFrame("Button", "QMTMobButton" .. i, bar, "SecureActionButtonTemplate")
    b:SetID(i)
    b:SetSize(SIZE, SIZE)
    clickMode = ClickMode()
    b:RegisterForClicks(clickMode)            -- see SetClickMode
    b:SetAttribute("type1", "macro")
    b:SetAttribute("type2", "macro")
    b:SetAttribute("type-ping", "macro")      -- the ping keybind (CLICK QMTMobButtonN:ping): target, mark and ping
    b:SetAttribute("alt-type1", "macro")      -- Alt-click: the same
    b.near = 0

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.6)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.icon:SetTexture(NO_PORTRAIT)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    b.model = CreateFrame("PlayerModel", nil, b)
    b.model:SetPoint("TOPLEFT", 2, -2); b.model:SetPoint("BOTTOMRIGHT", -2, 2)
    b.model:Hide()
    -- a model forgets its creature while hidden: set it again when it shows
    b.model:SetScript("OnShow", function(self)
        if b.npcId then self:SetCreature(b.npcId); self:SetPortraitZoom(1) end
    end)

    -- everything drawn over the portrait sits on a frame above the model
    local top = CreateFrame("Frame", nil, b)
    top:SetAllPoints()
    top:SetFrameLevel(b.model:GetFrameLevel() + 2)
    b.dim = top:CreateTexture(nil, "BACKGROUND")
    b.dim:SetPoint("TOPLEFT", 2, -2); b.dim:SetPoint("BOTTOMRIGHT", -2, 2)
    b.dim:SetColorTexture(0, 0, 0, 1)
    b.dim:SetAlpha(0)
    b.marker = top:CreateTexture(nil, "OVERLAY")
    b.marker:SetSize(14, 14); b.marker:SetPoint("TOPLEFT", 1, -1)
    b.marker:SetTexture(MARKER_TEX .. MARKERS[i])   -- Layout sets the slot's own
    b.check = top:CreateTexture(nil, "OVERLAY")
    b.check:SetSize(22, 22); b.check:SetPoint("CENTER")
    b.check:SetTexture(DONE_TEX)
    b.check:Hide()
    b.count = top:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -2, 2)
    b.hotkey = top:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmallGray")
    b.hotkey:SetPoint("TOPRIGHT", -2, -2)

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.15)

    b:SetScript("OnEnter", ButtonTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", function()
        if IsShiftKeyDown() and not InCombat() and not Settings().locked then bar:StartMoving() end
    end)
    b:SetScript("OnDragStop", function() bar:StopMovingOrSizing(); SavePosition() end)
    return b
end

local function Build()
    if bar then return end
    bar = CreateFrame("Frame", "QMTMobBar", UIParent)
    bar:SetSize(SIZE, SIZE)
    bar:SetMovable(true)
    bar:SetClampedToScreen(true)
    for i = 1, MAX do
        local b = MakeButton(i)
        b:SetPoint("LEFT", bar, "LEFT", (i - 1) * (SIZE + GAP), 0)
        b:Hide()
        buttons[i] = b
    end
    -- a grip to drag the bar by, shown while it's unlocked
    local grip = CreateFrame("Frame", nil, bar)
    grip:SetSize(12, SIZE)
    grip:SetPoint("RIGHT", bar, "LEFT", -2, 0)
    grip:EnableMouse(true)
    grip:RegisterForDrag("LeftButton")
    local gt = grip:CreateTexture(nil, "ARTWORK")
    gt:SetAllPoints(); gt:SetColorTexture(1, 0.82, 0, 0.35)
    grip:SetScript("OnDragStart", function() if not InCombat() then bar:StartMoving() end end)
    grip:SetScript("OnDragStop", function() bar:StopMovingOrSizing(); SavePosition() end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Mob bar")
        GameTooltip:AddLine("Drag to move it. Lock it in settings to hide this.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bar.grip = grip
    Place()
    bar:Hide()
    UpdateHotkeys()
end

-- the secure part: which mob each button targets, which buttons show. Out of combat only.
local function Layout(list)
    for i, b in ipairs(buttons) do
        local name = list[i]
        b.mob = name
        if name then
            -- marking is protected too, so the macro does it (/tm): clear first, so a miss leaves nothing to mark
            local find = "/cleartarget\n/targetexact " .. name .. "\n/cleartarget [dead]"
            if Settings().noMark then
                b:SetAttribute("macrotext1", find)
                b:SetAttribute("macrotext2", find)
            else
                if SlotMarker(i) ~= 0 then find = find .. "\n/tm [exists] " .. SlotMarker(i) end
                b:SetAttribute("macrotext1", find)
                b:SetAttribute("macrotext2", find .. "\n/targetlasttarget")
            end
            local ping = Settings().pingType or "attack"
            local pinged = find .. "\n/ping [@target,exists]" .. (ping ~= "" and (" " .. ping) or "")
            b:SetAttribute("macrotext-ping", pinged)
            b:SetAttribute("alt-macrotext1", pinged)
            local mk = SlotMarker(i)
            if mk ~= 0 and not Settings().noMark then b.marker:SetTexture(MARKER_TEX .. mk); b.marker:Show()
            else b.marker:Hide() end
            b:Show()
        else
            b:SetAttribute("macrotext1", nil)
            b:SetAttribute("macrotext2", nil)
            b:SetAttribute("macrotext-ping", nil)
            b:SetAttribute("alt-macrotext1", nil)
            b:Hide()
        end
    end
    bar:SetWidth(math.max(1, #list) * (SIZE + GAP) - GAP)
    if #list > 0 and not Settings().hidden then bar:Show() else bar:Hide() end
end

-- the plain part: portraits, dimming, counts, ticks. Safe in combat.
-- the quest's objectives a mob serves: the ones naming it, or (Questie) whose items it drops
local function ObjectivesFor(s, name)
    local src = ns.QuestieObjSources and ns.QuestieObjSources(s.questId)
    local out = {}
    for _, o in ipairs(s.objectives or {}) do
        if o.name == name or (src and o.name and src[o.name] and src[o.name][name]) then
            out[#out + 1] = o.text or o.name
        end
    end
    return out
end

local function Decorate(s)
    local needed = s and Needed(s)
    local counts = NearbyCounts()
    for _, b in ipairs(buttons) do
        if b.mob then
            SetPortrait(b, s and NpcId(s, b.mob))
            b.quest = s and s.title
            b.objs = s and ObjectivesFor(s, b.mob)
            b.done = needed ~= nil and not needed[b.mob]
            b.near = counts[b.mob] or 0
            b.check:SetShown(b.done)
            b.count:SetText(b.near > 0 and not b.done and b.near or "")
            if b.done then b.dim:SetAlpha(0.65)
            elseif b.near == 0 then b.dim:SetAlpha(0.45)
            else b.dim:SetAlpha(0) end
        end
    end
end

local function Update()
    if not bar or not ns.db then return end
    local s = ShownQuest()
    -- shown only where the quest has work: its zone, its dungeon, or an open objective there (Questie). Nothing left
    -- to kill once it's complete.
    local here = s and not s.complete and (not ns.QuestHere or ns.QuestHere(s.questId, s.zone))
    local list = (Settings().hidden or not s or s.complete) and {} or MobList(s)
    -- only where its mobs are: Questie's spawns for them, else the quest's zone, dungeon or open objective
    local mobsHere, kept = MobsHere(s, list)
    local inDungeon = s and ns.DJDungeon and GetRealZoneText and ns.DJDungeon(s.questId) == GetRealZoneText()
    if mobsHere then list = kept end   -- a quest across zones: only this zone's mobs
    if not inDungeon and (mobsHere == false or (mobsHere == nil and not here)) then list = {} end
    bar.grip:SetShown(not Settings().locked)
    local key = table.concat(list, "\n")
    if key ~= layoutKey then
        if InCombat() then layoutDue = true
        else layoutKey, layoutDue = key, false; Layout(list) end
    end
    Decorate(s)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
driver = CreateFrame("Frame")
local since = 0
driver:SetScript("OnUpdate", function(_, elapsed)
    since = since + (elapsed or 0)
    if since < TICK then return end
    since = 0
    local ok, err = pcall(Update)
    if not ok and not ns.mobBarErrShown then ns.mobBarErrShown = true; print_("Mob bar error: " .. tostring(err)) end
end)
driver:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_LOGIN" then
        if not InCombat() then pcall(Build) else layoutDue = true end   -- a /reload in combat builds it afterwards
    elseif event == "PLAYER_REGEN_ENABLED" then
        if not bar then pcall(Build) end
        if layoutDue then layoutKey = nil; pcall(Update) end
        if bar and clickMode ~= ClickMode() then pcall(SetClickMode) end
    elseif event == "NAME_PLATE_UNIT_ADDED" and unit then
        plates[unit] = UName(unit) or false
        Learn(unit)
    elseif event == "NAME_PLATE_UNIT_REMOVED" and unit then
        plates[unit] = nil
    elseif event == "PLAYER_TARGET_CHANGED" then
        Learn("target")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        Learn("mouseover")
    elseif event == "UPDATE_BINDINGS" and bar then
        UpdateHotkeys()
    elseif event == "CVAR_UPDATE" and bar then
        pcall(SetClickMode)   -- in combat: after it (PLAYER_REGEN_ENABLED)
    end
end)
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED",
                     "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "UPDATE_BINDINGS", "CVAR_UPDATE" }) do
    pcall(driver.RegisterEvent, driver, e)
end

---------------------------------------------------------------------------
-- /qmt bar
---------------------------------------------------------------------------
-- "share" turned off: each repeated marker stays on its first slot, the later ones get unused markers (or none)
local function UnshareMarkers(st)
    local used, again = {}, {}
    for i = 1, MAX do
        local mk = SlotMarker(i)
        if mk ~= 0 then if used[mk] then again[#again + 1] = i else used[mk] = true end end
    end
    for _, i in ipairs(again) do
        local free = 0
        for _, mk in ipairs(MARKERS) do if not used[mk] then free = mk break end end
        st.markers = st.markers or {}
        st.markers[i] = free
        if free ~= 0 then used[free] = true end
    end
    for j = 1, MAX do if st.markers and st.markers[j] == MARKERS[j] then st.markers[j] = nil end end
    if st.markers and not next(st.markers) then st.markers = nil end
end

-- the settings window's checkboxes: "shown", "locked", "marks". With no value, reads it; with one, sets it and
-- returns true, or false when it can't change (in combat).
ns.MobBarOption = function(key, on)
    local st = Settings()
    if on == nil then
        if key == "shown" then return not st.hidden end
        if key == "marks" then return not st.noMark end
        if key == "share" then return st.shareMarkers and true or false end
        return st.locked and true or false
    end
    if key ~= "locked" and InCombat() then print_("The mob bar can't change during combat.") return false end
    if key == "shown" then st.hidden = (not on) or nil
    elseif key == "marks" then st.noMark = (not on) or nil
    elseif key == "share" then
        st.shareMarkers = on or nil
        if not on then UnshareMarkers(st) end
    else st.locked = on or nil end
    layoutKey = nil
    return true
end

-- settings window: the ping Alt-click sends. With no value, reads it; with one, sets it (false in combat).
ns.MOB_BAR_PINGS, ns.MOB_BAR_MARKER_NAMES, ns.MOB_BAR_MARKER_TEX = PING_LIST, MARKER_NAMES, MARKER_TEX
ns.MobBarPing = function(t)
    local st = Settings()
    if t == nil then return st.pingType or "attack" end
    if not PING_TYPES[t] then return false end
    if InCombat() then print_("The mob bar can't change during combat.") return false end
    st.pingType = t ~= "attack" and t or nil
    layoutKey = nil
    return true
end

-- settings window: slot i's raid marker (1-8, 0 for none). By default each marker is on one slot: picking one another
-- slot has swaps the two. With "share" on, slots can share one; a marker is only ever on one unit, so clicking another
-- slot with it moves it there (one X for "kill this one").
ns.MobBarMarker = function(i, idx)
    if idx == nil then return SlotMarker(i) end
    if InCombat() then print_("The mob bar can't change during combat.") return false end
    local st = Settings()
    st.markers = st.markers or {}
    if idx ~= 0 and not st.shareMarkers then
        local old = SlotMarker(i)
        for j = 1, MAX do if j ~= i and SlotMarker(j) == idx then st.markers[j] = old end end
    end
    st.markers[i] = idx
    for j = 1, MAX do if st.markers[j] == MARKERS[j] then st.markers[j] = nil end end   -- the default isn't saved
    if not next(st.markers) then st.markers = nil end
    layoutKey = nil
    return true
end

ns.MobBarCommand = function(rest)
    local st = Settings()
    local sub, arg = (rest or ""):match("^(%S*)%s*(.-)%s*$")
    sub = (sub or ""):lower()
    if InCombat() and sub ~= "" then print_("The mob bar can't change during combat.") return end
    if sub == "" or sub == "toggle" then
        st.hidden = not st.hidden
        print_("Mob bar " .. (st.hidden and "hidden." or "shown."))
    elseif sub == "lock" then
        st.locked = not st.locked
        print_("Mob bar " .. (st.locked and "locked." or "unlocked: Shift-drag a button to move it."))
    elseif sub == "mark" then
        st.noMark = not st.noMark
        print_("Mob bar " .. (st.noMark and "only targets: no raid markers." or "marks what it targets."))
    elseif sub == "ping" then
        local t = (arg or ""):lower()
        if t == "auto" or t == "default" then t = "" end
        if arg == nil or arg == "" or not PING_TYPES[t] then
            print_("/qmt bar ping <attack | warning | assist | onmyway | auto>: now " .. (st.pingType == "" and "auto" or st.pingType or "attack") .. ".")
            return
        end
        if not ns.MobBarPing(t) then return end
        print_("Mob bar pings: " .. (t == "" and "auto (the game's pick)" or t) .. ".")
    elseif sub == "reset" then
        st.point, st.rel, st.x, st.y, st.scale, st.markers = nil, nil, nil, nil, nil, nil
        if bar then Place() end
        print_("Mob bar moved back to the middle of the screen, with the default markers.")
    elseif sub == "scale" then
        local n = tonumber(arg)
        if not n or n < 0.5 or n > 2 then print_("/qmt bar scale <0.5 to 2>") return end
        st.scale = n
        if bar then Place() end
    else
        print_("/qmt bar [mark | ping <type> | lock | reset | scale <n>]: no option shows or hides it.")
        return
    end
    layoutKey = nil   -- lay out again on the next tick
end

ns.mobBar = { driver = driver, buttons = buttons, Bar = function() return bar end }   -- for tests/smoke.py
