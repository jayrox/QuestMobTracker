-- Quest Mob Tracker: Settings window, minimap button and slash commands

local _, ns = ...
local ACCENT, cleuSeen, dbg, Debug, FormatTime = ns.ACCENT, ns.cleuSeen, ns.dbg, ns.Debug, ns.FormatTime
local killVia, Money, PauseInEmptyZones, pending, print_ = ns.killVia, ns.Money, ns.PauseInEmptyZones, ns.pending, ns.print_
local QuestieProfile, QuestieZoneOnly, ScanQuests, SetQuestieZoneOnly, Text = ns.QuestieProfile, ns.QuestieZoneOnly, ns.ScanQuests, ns.SetQuestieZoneOnly, ns.Text
local UpdateZone, Version, WHITE, ZoneDebug, zt = ns.UpdateZone, ns.Version, ns.WHITE, ns.ZoneDebug, ns.zt

---------------------------------------------------------------------------
-- Settings window (gear button, /qmt config, and an entry in the game's AddOns options)
---------------------------------------------------------------------------
-- clears every tracked session, and the in-memory stats of mobs not yet tied to a quest
local function ResetSessions()
    ns.db.quests = {}
    wipe(pending)
    ScanQuests()
    ns.Refresh()
    print_("All sessions reset.")
end

local config
ns.OpenConfig = function()
    if config then config:SetShown(not config:IsShown()); return end
    config = CreateFrame("Frame", "QMTConfig", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    config:SetSize(300, 690)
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
    Slider("Scale", "Size", -58, 0.4, 2, 0.05, function() return ns.db.scale or 0.85 end,
        function(v) ns.db.scale = v; ns.ui:SetScale(v) end)
    Slider("Alpha", "Background", -104, 0, 1, 0.05, function() return ns.db.alpha or 0.6 end,
        function(v)
            ns.db.alpha = v
            ns.ui:SetBackdropColor(0.06, 0.07, 0.09, v)
            ns.ui:SetBackdropBorderColor(0, 0, 0, math.min(1, v + 0.2))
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
    Check("Lock", "Lock window position", -140, function() return ns.db.locked end, function(v) ns.db.locked = v end)
    Check("Chat", "Show chat messages", -168, function() return not ns.db.quiet end, function(v) ns.db.quiet = not v end)
    Check("Minimap", "Show minimap button", -196, function() return not ns.db.hideMinimap end,
        function(v) ns.db.hideMinimap = not v; if ns.UpdateMinimapButton then ns.UpdateMinimapButton() end end)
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
        trackCb:SetChecked(ns.db.trackZoneQuests and true or false)
        SetUsable(zoneCb, has)
        SetUsable(pauseCb, has and QuestieZoneOnly())
        SetUsable(trackCb, true)
        otherCb:SetChecked(ns.db.untrackOtherZones and true or false)
        SetUsable(otherCb, ns.db.trackZoneQuests and true or false)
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
        function(v) SetQuestieZoneOnly(v); UpdateQuestieChecks(); ns.Refresh() end)
    Tip(zoneCb, "Only Show Quests In Current Zone",
        "Questie's own tracker setting. Its tracker lists only the tracked quests of the zone you're in; the others "
        .. "stay tracked and on the map. This window then shows one of this zone's quests when nothing else is going on.")
    pauseCb = Check("ZonePause", "Show all quests in towns", -252, PauseInEmptyZones,
        function(v) ns.db.pauseInTown = v; UpdateZone() end, 34)
    Tip(pauseCb, "Show all quests in towns",
        "In a zone with none of your tracked quests, like a city, \"this zone only\" would leave Questie's tracker "
        .. "empty. With this on it lists every quest there instead, and goes back to this zone only in the next zone "
        .. "that has one.")
    trackCb = Check("ZoneTrack", "Track every quest in the zone", -280, function() return ns.db.trackZoneQuests end,
        function(v) ns.db.trackZoneQuests = v; UpdateQuestieChecks(); if v then zt.stripped = nil; UpdateZone() end end)
    Tip(trackCb, "Track every quest in the zone",
        "Tracks every quest of the zone you enter, and untracks them again when you leave. Quests you tracked "
        .. "yourself, and the quest you have focused, stay as they are, unless the game's limit on tracked quests is "
        .. "reached: then the lowest-level quests from other zones are untracked, only as many as this zone needs. With Questie it also tracks quests from other zones with an open objective "
        .. "or their hand-in there.", true)
    otherCb = Check("ZoneOther", "Untrack quests from other zones", -308, function() return ns.db.untrackOtherZones end,
        function(v) ns.db.untrackOtherZones = v or nil; if v then zt.stripped = nil; UpdateZone() end end, 34)
    Tip(otherCb, "Untrack quests from other zones",
        "When you enter a zone, untracks every quest that isn't this zone's, including ones you tracked yourself, so "
        .. "only this zone's quests are tracked. The quest you have focused stays. A quest you track by hand afterwards "
        .. "stays until you enter another zone.", true)
    local runCb = Check("RunStrict", "Turn-in runs: keep quests in progress off", -336,
        function() return not ns.db.runLetTrack end,
        function(v) ns.db.runLetTrack = (not v) or nil; if v and ns.db.turnInRun then UpdateZone() end end)
    Tip(runCb, "Turn-in runs: keep quests in progress off",
        "During a turn-in run, the game and Questie track a quest again when you accept it or make progress on it. "
        .. "With this on, those are untracked again so the tracker lists only hand-ins, including any quest in "
        .. "progress you track by hand. Either way, the quests you had tracked come back when the run ends.", true)
    local resumeCb = Check("Resume", "Resume abandoned quests", -364,
        function() return ns.db.resumeAbandoned ~= false end,
        function(v) ns.db.resumeAbandoned = (not v) and false or nil end)
    Tip(resumeCb, "Resume abandoned quests",
        "A quest you abandon and pick up again carries on with its time, kills and drops so far. A quest you turned "
        .. "in starts fresh. /qmt fresh starts the shown quest over.", true)
    local djCb = Check("DungeonJournal", "Use DungeonJournal", -392,
        function() return ns.DJInstalled() and ns.db.dungeonJournal ~= false end,
        function(v) ns.db.dungeonJournal = (not v) and false or nil; pcall(ns.ScanQuests); ns.Refresh() end)
    if not ns.DJInstalled() then
        djCb:Disable()
        local text = djCb.Text or _G[djCb:GetName() .. "Text"]
        if type(text) == "table" then text:SetTextColor(0.5, 0.5, 0.5) end
    end
    Tip(djCb, "Use DungeonJournal",
        "With the DungeonJournal addon: names the dungeon of a dungeon quest, lists the bosses its objective names "
        .. "as sources when Questie doesn't know the quest's mobs, and Ctrl-clicking the quest's title or its part of the "
        .. "level bar opens it in DungeonJournal.", true)
    -- the mob bar's options; MobBar.lua refuses some in combat, so the box goes back to what it was
    local function BarCheck(name, key, label, y, tip)
        local cb
        cb = Check(name, label, y, function() return ns.MobBarOption and ns.MobBarOption(key) end,
            function(v) if ns.MobBarOption and not ns.MobBarOption(key, v) then cb:SetChecked(not v) end end)
        Tip(cb, label, tip, true)
    end
    BarCheck("MobBarShown", "shown", "Show the mob bar", -420,
        "A button for each mob the shown quest still needs, where those mobs are. Also /qmt bar.")
    BarCheck("MobBarLocked", "locked", "Lock the mob bar", -448,
        "Unlocked, the bar has a gold grip on its left: drag it to move the bar. /qmt bar reset moves it back.")
    BarCheck("MobBarMarks", "marks", "Mob bar: mark what it targets", -476,
        "Clicking a mob bar button puts that slot's raid marker on the mob, and right-click goes back to your target. "
        .. "Off, both clicks only target. Also /qmt bar mark.")
    -- a menu of choices (the game's menu where there is one, else each click picks the next)
    local function Pick(owner, title, list, get, set, after)
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(owner, function(_, root)
                root:CreateTitle(title)
                for _, c in ipairs(list) do
                    root:CreateRadio(c[2], function() return get() == c[1] end,
                        function() if set(c[1]) ~= false then after() end end)
                end
            end)
        else
            local at = 1
            for k, c in ipairs(list) do if get() == c[1] then at = k end end
            if set(list[at % #list + 1][1]) ~= false then after() end
        end
    end

    -- the ping Alt-click and its keybind send
    local pingLabel = Text(config, "GameFontHighlight")
    pingLabel:SetPoint("TOPLEFT", 20, -512); pingLabel:SetText("Mob bar ping")
    local pingBtn = CreateFrame("Button", "QMTConfigMobBarPing", config, "UIPanelButtonTemplate")
    pingBtn:SetSize(150, 22); pingBtn:SetPoint("TOPRIGHT", -18, -508)
    local function PingText()
        local cur = ns.MobBarPing and ns.MobBarPing() or "attack"
        for _, c in ipairs(ns.MOB_BAR_PINGS or {}) do if c[1] == cur then pingBtn:SetText(c[2]) return end end
        pingBtn:SetText(cur)
    end
    pingBtn:SetScript("OnClick", function(self)
        if not ns.MobBarPing then return end
        Pick(self, "Ping on Alt-click", ns.MOB_BAR_PINGS, ns.MobBarPing, ns.MobBarPing, PingText)
    end)
    pingBtn:SetScript("OnShow", PingText)
    PingText()
    Tip(pingBtn, "Mob bar ping",
        "Alt-click a mob bar button (or use its keybind) to target and mark the mob, then ping it for your party. "
        .. "The ping shows on the minimap too. Also /qmt bar ping <type>.", true)

    -- each slot's raid marker
    local mkLabel = Text(config, "GameFontHighlight")
    mkLabel:SetPoint("TOPLEFT", 20, -544); mkLabel:SetText("Mob bar markers, by slot")
    local markerList = { { 0, "None" } }
    for idx = 8, 1, -1 do
        markerList[#markerList + 1] = { idx, "|T" .. (ns.MOB_BAR_MARKER_TEX or "") .. idx .. ":14|t "
            .. ((ns.MOB_BAR_MARKER_NAMES or {})[idx] or idx) }
    end
    local slots = {}
    local function SlotIcons()
        for i, b in ipairs(slots) do
            local mk = ns.MobBarMarker and ns.MobBarMarker(i) or 0
            if mk ~= 0 then b.icon:SetTexture(ns.MOB_BAR_MARKER_TEX .. mk); b.none:Hide()
            else b.icon:SetTexture(nil); b.none:Show() end
        end
    end
    for i = 1, 8 do
        local b = CreateFrame("Button", "QMTConfigMobBarMarker" .. i, config, BackdropTemplateMixin and "BackdropTemplate" or nil)
        b:SetSize(28, 28); b:SetPoint("TOPLEFT", 18 + (i - 1) * 33, -564)
        if b.SetBackdrop then
            b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
            b:SetBackdropColor(0, 0, 0, 0.5); b:SetBackdropBorderColor(0.3, 0.3, 0.35, 1)
        end
        b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetPoint("TOPLEFT", 4, -4); b.icon:SetPoint("BOTTOMRIGHT", -4, 4)
        b.none = Text(b, "GameFontDisableSmall"); b.none:SetPoint("CENTER"); b.none:SetText("-")
        local num = Text(b, "NumberFontNormalSmallGray"); num:SetPoint("BOTTOMRIGHT", -1, 1); num:SetText(i)
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.15)
        b:SetScript("OnClick", function(self)
            if not ns.MobBarMarker then return end
            Pick(self, "Slot " .. i .. " marker", markerList, function() return ns.MobBarMarker(i) end,
                function(v) return ns.MobBarMarker(i, v) end, SlotIcons)
        end)
        Tip(b, "Mob bar slot " .. i, "The raid marker this slot puts on its mob. Picking one another slot has swaps the two, "
            .. "unless \"slots can share a marker\" is on. /qmt bar reset puts back skull, cross, square and on.", true)
        slots[i] = b
    end
    slots[1]:SetScript("OnShow", SlotIcons)
    SlotIcons()
    local shareCb
    shareCb = Check("MobBarShare", "Mob bar: slots can share a marker", -598,
        function() return ns.MobBarOption and ns.MobBarOption("share") end,
        function(v)
            if ns.MobBarOption and not ns.MobBarOption("share", v) then shareCb:SetChecked(not v) return end
            SlotIcons()
        end)
    Tip(shareCb, "Mob bar: slots can share a marker",
        "Off, each marker is on one slot: picking one another slot has swaps the two. On, slots can share one, "
        .. "such as a cross on every slot: a marker is only on one mob at a time, so clicking another slot with it "
        .. "moves it there. Turning this off keeps each marker on its first slot and gives the others unused markers.", true)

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

ns.RegisterOptions = function()
    local panel = CreateFrame("Frame")
    panel.name = "Quest Mob Tracker"
    local btn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    btn:SetSize(170, 24); btn:SetPoint("TOPLEFT", 16, -16)
    btn:SetText("Open settings")
    btn:SetScript("OnClick", function() ns.OpenConfig() end)
    if Settings and Settings.RegisterCanvasLayoutCategory then
        Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel, panel.name))
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

---------------------------------------------------------------------------
-- Minimap button: click toggles the window, right-click opens its menu (completed only, settings), drag to move it round the minimap
---------------------------------------------------------------------------
local minimapBtn
local function PlaceMinimapButton()
    local a = math.rad(ns.db.minimapAngle or 215)
    local r = (Minimap:GetWidth() / 2) + 5
    minimapBtn:ClearAllPoints()
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

ns.UpdateMinimapButton = function()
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
                if not (MenuUtil and MenuUtil.CreateContextMenu) then pcall(ns.OpenConfig); return end
                MenuUtil.CreateContextMenu(self, function(_, root)
                    root:CreateTitle("Quest Mob Tracker")
                    root:CreateCheckbox("Show the window", function() return ns.ui:IsShown() end, function()
                        ns.db.hidden = ns.ui:IsShown(); ns.ui:SetShown(not ns.db.hidden)
                    end)
                    -- a turn-in run: only the completed quests tracked while it's ticked
                    local b = root:CreateCheckbox(ns.completeCount > 0
                        and string.format("Completed Only (%d to hand in)", ns.completeCount)
                        or "Completed Only (nothing to hand in)",
                        function() return ns.db.turnInRun ~= nil end, function()
                            if ns.db.turnInRun then zt.EndRun("Turn-in run stopped.") else zt.StartRun() end
                        end)
                    if b and b.SetEnabled then b:SetEnabled(ns.db.turnInRun ~= nil or ns.completeCount > 0) end
                    root:CreateButton("Settings", function() pcall(ns.OpenConfig) end)
                end)
            elseif ns.ui:IsShown() then
                ns.db.hidden = true; ns.ui:Hide()
            else
                ns.db.hidden = false; ns.ui:Show()
            end
        end)
        minimapBtn:SetScript("OnDragStart", function(self)
            self:SetScript("OnUpdate", function()
                local mx, my = Minimap:GetCenter()
                local px, py = GetCursorPosition()
                local s = Minimap:GetEffectiveScale()   -- GetCenter is in the minimap's own scale
                ns.db.minimapAngle = math.deg(math.atan2(py / s - my, px / s - mx))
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
            if ns.db.turnInRun then GameTooltip:AddLine("Turn-in run in progress", 0.4, 0.9, 0.5) end
            GameTooltip:AddLine("Drag: move this button", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        minimapBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    PlaceMinimapButton()
    minimapBtn:SetShown(not ns.db.hideMinimap)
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
            if on and ns.db.zoneOnlyPaused then print_("None of your tracked quests are here, so all of them show until you reach a zone with one.") end
            ns.Refresh()
        else
            print_("Needs Questie.")
        end
    elseif cmd == "config" or cmd == "settings" or cmd == "options" then
        local ok, err = pcall(ns.OpenConfig)
        if not ok then print_("Could not open settings: " .. tostring(err)) end
    elseif cmd == "show" then
        ns.db.hidden = false; ns.ui:Show()
    elseif cmd == "hide" then
        ns.db.hidden = true; ns.ui:Hide()
    elseif cmd == "debug" then
        Debug()
        if ns.QuestieStatus then print_(ns.QuestieStatus()) end
    elseif cmd == "questie" then
        if ns.QuestieCommand then ns.QuestieCommand() end
    elseif cmd == "links" then
        if ns.LinksCommand then ns.LinksCommand((input or ""):match("^%S*%s*(.*)$")) end
    elseif cmd == "bank" then
        if ns.BankCommand then ns.BankCommand((input or ""):match("^%S*%s*(.*)$"))
        else print_("Bank.lua isn't loaded: restart the game (a new file needs a restart, not just /reload).") end
    elseif cmd == "zonedebug" then
        ZoneDebug()
    elseif cmd == "party" then
        ns.party.Report()
    elseif cmd == "tip" then
        ns.party.TipDump()
    elseif cmd == "partytest" then
        ns.partyDemo = not ns.partyDemo or nil
        print_(ns.partyDemo and "Party preview on: four made-up party members on the shown quest (a mage partway, a paladin done, a priest who turned it in, a rogue still on the quest before it). /qmt partytest again to stop."
            or "Party preview off.")
        ns.Refresh()
    elseif cmd == "fresh" then
        local s = ns.picked
        if s and ns.StartFresh(s) then
            print_("'" .. s.title .. "' starts over from zero. The time and counts so far are in /qmt history.")
            ns.Refresh()
        else
            print_("No quest of yours shown to start over.")
        end
    elseif cmd == "pin" then
        local arg = (input or ""):match("^%S+%s+(.+)$")
        ns.db.pinned = ns.db.pinned or {}
        if arg == "list" then
            local inLog = {}
            for _, q in ipairs(ns.ReadQuestLog()) do if q.questId then inLog[q.questId] = true end end
            if not next(ns.db.pinned) then print_("No pinned quests. Click the star by the gear, or /qmt pin <quest>.") end
            for id, title in pairs(ns.db.pinned) do
                print_("  " .. tostring(title) .. (inLog[id] and "" or " (left your log: waiting for the next quest of its chain)"))
            end
        elseif arg == "clear" then
            wipe(ns.db.pinned)
            print_("Unpinned every quest.")
        else
            local s
            if arg then
                local lower = arg:lower()
                for _, q in ipairs(ns.ReadQuestLog()) do
                    if q.questId and q.title:lower():find(lower, 1, true) then s = { questId = q.questId, title = q.title }; break end
                end
                if not s then print_("No quest in your log matches '" .. arg .. "'.") end
            else
                s = ns.picked
                if not (s and s.questId) then print_("No quest shown to pin. /qmt pin <quest> names one.") end
            end
            if s and s.questId then
                local on = ns.SetPinned(s.questId, s.title, not ns.Pinned(s.questId))
                print_((on and "Pinned '" or "Unpinned '") .. s.title .. "'.")
            end
        end
        if ns.ShowPin then pcall(ns.ShowPin) end
    elseif cmd == "turnins" or cmd == "turnin" then
        if ns.db.turnInRun then zt.EndRun("Turn-in run stopped.") else zt.StartRun() end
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
        ns.db.traceLoot = not ns.db.traceLoot
        print_("Trace " .. (ns.db.traceLoot and "ON: prints each kill (and the path that counted it) and each money line." or "off"))
    elseif cmd == "scale" then
        local v = tonumber((input or ""):match("^%S+%s+(%S+)"))
        if v and v >= 0.4 and v <= 2 then
            ns.db.scale = v; ns.ui:SetScale(v)
        else
            print_("Usage: /qmt scale 0.4-2 (now " .. (ns.db.scale or 0.85) .. ")")
        end
    elseif cmd == "alpha" then
        local v = tonumber((input or ""):match("^%S+%s+(%S+)"))
        if v and v >= 0 and v <= 1 then
            ns.db.alpha = v
            ns.ui:SetBackdropColor(0.06, 0.07, 0.09, v)
            ns.ui:SetBackdropBorderColor(0, 0, 0, math.min(1, v + 0.2))
        else
            print_("Usage: /qmt alpha 0-1 (now " .. (ns.db.alpha or 0.6) .. ")")
        end
    elseif cmd == "focus" then
        local name = (input or ""):match("^%S+%s+(.-)%s*$")
        local id = name and tonumber(name:match("^(%d+)$"))
        if id then   -- a quest id: focus that quest's title
            local title
            for _, q in ipairs(ns.ReadQuestLog()) do if q.questId == id then title = q.title end end
            if title then
                ns.db.focus = title
                ns.FocusEverywhere(id)
                print_("Focused '" .. title .. "' (quest " .. id .. ").")
            else
                local ok, qn = pcall(function() return QuestieLoader:ImportModule("QuestieDB").QueryQuestSingle(id, "name") end)
                print_("Quest " .. id .. (ok and type(qn) == "string" and (" (" .. qn .. ")") or "") .. " isn't in your log.")
            end
        else
            ns.db.focus = name ~= "" and name or nil
            if ns.db.focus then   -- the first quest in the log it matches, as the window picks it
                for _, q in ipairs(ns.ReadQuestLog()) do
                    if q.questId and q.title:lower():find(name:lower(), 1, true) then ns.FocusEverywhere(q.questId); break end
                end
            end
            print_(ns.db.focus and ("Focused quest matching '" .. name .. "'.") or "Auto-picking the quest you're working on.")
        end
        if ns.Refresh then ns.Refresh() end
    elseif cmd == "bar" then
        if ns.MobBarCommand then ns.MobBarCommand((input or ""):match("^%S*%s*(.*)$")) end
    elseif cmd == "history" then
        if #ns.db.history == 0 then print_("No finished quests yet.") end
        for _, s in ipairs(ns.db.history) do
            local k, x, c = 0, 0, 0
            for name in pairs(s.members) do
                local m = s.mobs[name]
                if m then k = k + m.kills; x = x + m.xp; c = c + m.copper end
            end
            print_(string.format("%s: %s, %d kills, %d xp, %s", s.title, FormatTime(s.elapsed), k, x, Money(c)))
        end
    else
        print_("/qmt show | hide | bar | config | focus [quest | id] | pin [quest | list | clear] | fresh | turnins | scale <n> | alpha <n> | reset | history | kills | debug | questie | links [log | clear] | bank [word] | trace | party | partytest")
    end
    ns.Refresh()
end
