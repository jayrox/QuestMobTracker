-- Quest Mob Tracker: The window, the level bar and their tooltips

local _, ns = ...
local completedQuests, login, print_, QuestDescription = ns.completedQuests, ns.login, ns.print_, ns.QuestDescription

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ACCENT = { 1.0, 0.72, 0.25 }
local W, PAD, MAX_MOBS, MAX_OBJ = 372, 12, 5, 5
ns.scrollOffset, ns.scrollTitle = 0, nil   -- source list scroll position
local OBJ_H = 20   -- an objective line and the thin progress bar under it
local TILE_H = 22
local CARD_TOP = 40 + TILE_H + 8   -- the objectives card's top, under the tiles

-- red -> orange -> yellow -> green, the tracker's quest-difficulty colors; green only when complete
local PROGRESS_STOPS = { { 1, 0.20, 0.20 }, { 1, 0.50, 0.15 }, { 1, 0.82, 0.10 }, { 0.40, 1, 0.40 } }
-- red at 0, through orange to yellow at three quarters, yellow until done; green only at 1, so nearly done never
-- looks done
local function ProgressRGB(frac)
    frac = math.min(1, math.max(0, frac))
    if frac >= 1 then local c = PROGRESS_STOPS[4]; return c[1], c[2], c[3] end
    local t = math.min(2, frac / 0.75 * 2)   -- 0..2 over red -> orange -> yellow
    local i = math.min(2, math.floor(t) + 1)
    local a, b, f = PROGRESS_STOPS[i], PROGRESS_STOPS[i + 1], t - (i - 1)
    return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
end
local function ProgressColor(frac)
    local r, g, b = ProgressRGB(frac)
    return string.format("|cff%02x%02x%02x", math.floor(r * 255), math.floor(g * 255), math.floor(b * 255))
end
-- the level bar's colour for a quest in progress: grey before anything is done, then as ProgressRGB
local function QuestBarRGB(frac)
    if frac <= 0 then return 0.55, 0.56, 0.6 end
    return ProgressRGB(frac)
end
local ROW_H = 18
-- ns.picked: the session on show

-- Inline icon for world-object rows: Questie's own object icon when installed, else a plain box.
local function ObjectIcon()
    local path
    if type(Questie) == "table" then
        -- the icon Questie itself draws for objects (honours its icon options), else its stock object icon
        local used = type(Questie.usedIcons) == "table" and Questie.ICON_TYPE_OBJECT and Questie.usedIcons[Questie.ICON_TYPE_OBJECT]
        path = used or (type(Questie.icons) == "table" and Questie.icons["object"])
    end
    if type(path) ~= "string" then path = "Interface\\Icons\\INV_Box_01" end
    return "|T" .. path .. ":12:12:0:0|t "
end

local function ShortMoney(c)
    c = math.floor(c or 0)
    local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    if g > 0 then return string.format("|cffffd700%dg|r |cffc7c7cf%ds|r", g, s) end
    if s > 0 then return string.format("|cffc7c7cf%ds|r |cffeda55f%dc|r", s, cc) end
    return string.format("|cffeda55f%dc|r", cc)
end

local function Ago(t)
    if not t then return "" end
    local d = time() - t
    if d < 60 then return "" end   -- "just now" is implied
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    return math.floor(d / 3600) .. "h ago"
end

-- coin text with the gold/silver/copper icons, like the game's own item tooltips
-- Reputation standing (1 Hated .. 8 Exalted) per faction name, read from the reputation list. Factions under a
-- collapsed header aren't listed, so what was seen before is kept.
local standingSeen = {}
local function FactionStandings()
    local function Note(name, standing)
        if type(name) == "string" and type(standing) == "number" and standing > 0 then standingSeen[name] = standing end
    end
    if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
        for i = 1, C_Reputation.GetNumFactions() do
            local d = C_Reputation.GetFactionDataByIndex(i)
            if d and not d.isHeader or (d and d.isHeaderWithRep) then Note(d.name, d.reaction) end
        end
    elseif GetNumFactions and GetFactionInfo then
        for i = 1, GetNumFactions() do
            local name, _, standing, _, _, _, _, _, isHeader, _, hasRep = GetFactionInfo(i)
            if not isHeader or hasRep then Note(name, standing) end
        end
    end
    return standingSeen
end
-- the reputation window's bar colours: red for Hated and Hostile, orange Unfriendly, yellow Neutral, green above
local STANDING_COLORS = {
    { r = 0.8, g = 0.3, b = 0.22 }, { r = 0.8, g = 0.3, b = 0.22 }, { r = 0.75, g = 0.27, b = 0 },
    { r = 0.9, g = 0.7, b = 0 }, { r = 0, g = 0.6, b = 0.1 }, { r = 0, g = 0.6, b = 0.1 },
    { r = 0, g = 0.6, b = 0.1 }, { r = 0, g = 0.6, b = 0.1 },
}
local function StandingColor(standing)
    if not standing then return nil end
    local c = type(FACTION_BAR_COLORS) == "table" and FACTION_BAR_COLORS[standing]
    if type(c) == "table" and c.r then return c end
    return STANDING_COLORS[standing]
end

local function CoinText(c)
    c = math.floor((c or 0) + 0.5)
    -- Auctionator's padded format (62 [s] 02 [c]) when it's installed, so the numbers line up with its tooltips
    if Auctionator and Auctionator.Utilities and Auctionator.Utilities.CreatePaddedMoneyString then
        local ok, t = pcall(Auctionator.Utilities.CreatePaddedMoneyString, c)
        if ok and t then return t end
    end
    if GetCoinTextureString then
        local ok, t = pcall(GetCoinTextureString, c)
        if ok and t then return t end
    end
    return ShortMoney(c)
end

-- Per-item worth in copper: vendor sell price (game) and auction price (Auctionator, if installed).
local function ItemWorth(link, name)
    local vendor, ah
    local ref = link or name
    if ref then
        local ok, sell = pcall(function() return select(11, GetItemInfo(ref)) end)
        if ok and type(sell) == "number" then vendor = sell end
    end
    local API = Auctionator and Auctionator.API and Auctionator.API.v1
    if API and link then
        if API.GetAuctionPriceByItemLink then
            local ok, p = pcall(API.GetAuctionPriceByItemLink, "QuestMobTracker", link)
            if ok and type(p) == "number" and p > 0 then ah = p end
        end
    end
    return vendor, ah
end

-- totals over a loot table { [name] = {count=, link=} }: vendor value, and AH value (vendor where no AH data)
local function LootWorth(loot, vendorTotal, ahTotal, haveAH)
    for name, e in pairs(loot or {}) do
        local v, a = ItemWorth(e.link, name)
        vendorTotal = vendorTotal + (v or 0) * e.count
        if a then haveAH = true end
        ahTotal = ahTotal + (a or v or 0) * e.count
    end
    return vendorTotal, ahTotal, haveAH
end

local function Panel(parent, w, h, alpha)
    local f = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(w, h)
    f:SetBackdrop({ bgFile = WHITE })
    f:SetBackdropColor(1, 1, 1, alpha or 0.06)
    return f
end

local function Text(parent, font, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormalSmall")
    t:SetJustifyH(justify or "LEFT")
    return t
end

-- ns.Refresh (Window.lua) redraws the window; ns.OpenConfig, ns.RegisterOptions and ns.UpdateMinimapButton (Settings.lua)
-- are the settings window, its AddOns-options entry and the minimap button

local function BuildUI()
    ns.ui = CreateFrame("Frame", "QMTFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    ns.ui:SetSize(W, 300)
    ns.ui:SetPoint("CENTER", UIParent, "CENTER", 400, 100)
    ns.ui:SetMovable(true)
    ns.ui:EnableMouse(true)
    ns.ui:SetClampedToScreen(true)
    ns.ui:RegisterForDrag("LeftButton")
    ns.ui:SetScript("OnDragStart", function(self) if not ns.db.locked then self:StartMoving() end end)
    ns.ui:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        ns.db.pos = { p, rp, x, y }
    end)
    ns.ui:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    ns.ui:SetBackdropColor(0.06, 0.07, 0.09, ns.db.alpha or 0.6)
    ns.ui:SetBackdropBorderColor(0, 0, 0, math.min(1, (ns.db.alpha or 0.6) + 0.2))
    ns.ui:SetScale(ns.db.scale or 0.85)

    -- accent line along the top
    local line = ns.ui:CreateTexture(nil, "ARTWORK")
    ns.ui.accent = line   -- in the shown quest's progress colour (Refresh)
    line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    line:SetPoint("TOPLEFT", 0, 0); line:SetPoint("TOPRIGHT", 0, 0); line:SetHeight(3)

    -- header
    ns.ui.icon = ns.ui:CreateTexture(nil, "ARTWORK")
    ns.ui.icon:SetSize(22, 22)
    ns.ui.icon:SetPoint("TOPLEFT", PAD, -10)
    ns.ui.icon:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon")
    ns.ui.title = Text(ns.ui, "GameFontNormalLarge")
    ns.ui.title:SetPoint("LEFT", ns.ui.icon, "RIGHT", 8, 0)
    ns.ui.title:SetWidth(W - 150)
    ns.ui.title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    -- over the icon and title: Ctrl-click opens the quest in DungeonJournal (the level bar has no quest parts at max
    -- level without a faction on it). Dragging still moves the window.
    local titleBtn = CreateFrame("Button", nil, ns.ui)
    titleBtn:SetPoint("TOPLEFT", ns.ui.icon, "TOPLEFT", 0, 0)
    titleBtn:SetPoint("BOTTOMRIGHT", ns.ui.icon, "BOTTOMRIGHT", W - 150 + 8, 0)
    titleBtn:RegisterForDrag("LeftButton")
    titleBtn:SetScript("OnDragStart", function() if not ns.db.locked then ns.ui:StartMoving() end end)
    titleBtn:SetScript("OnDragStop", function()
        ns.ui:StopMovingOrSizing()
        local p, _, rp, x, y = ns.ui:GetPoint()
        ns.db.pos = { p, rp, x, y }
    end)
    local function TitleDungeon()
        local s = ns.picked
        return s and s.questId and ns.DJDungeon and ns.DJDungeon(s.questId), s
    end
    titleBtn:SetScript("OnClick", function()
        local dungeon, s = TitleDungeon()
        if dungeon and IsControlKeyDown and IsControlKeyDown() then ns.DJOpen(s.questId) end
    end)
    titleBtn:SetScript("OnEnter", function(self)
        local dungeon = TitleDungeon()
        if not dungeon then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(dungeon)
        GameTooltip:AddLine("Ctrl-click to open it in DungeonJournal", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    titleBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    ns.ui.titleBtn = titleBtn
    -- close button, then the gear to its left, the pin star to its left, then the timer
    ns.ui.close = CreateFrame("Button", nil, ns.ui, "UIPanelCloseButton")
    ns.ui.close:SetPoint("TOPRIGHT", 2, 0)
    ns.ui.close:HookScript("OnClick", function() ns.db.hidden = true end)
    ns.ui.gear = CreateFrame("Button", nil, ns.ui)
    ns.ui.gear:SetSize(16, 16)
    ns.ui.gear:SetPoint("RIGHT", ns.ui.close, "LEFT", -2, 0)
    ns.ui.pin = CreateFrame("Button", nil, ns.ui)
    ns.ui.pin:SetSize(16, 16)
    ns.ui.pin:SetPoint("RIGHT", ns.ui.gear, "LEFT", -4, 0)
    ns.ui.pin.tex = ns.ui.pin:CreateTexture(nil, "ARTWORK")
    ns.ui.pin.tex:SetAllPoints()
    ns.ui.pin.tex:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    ns.ui.pin:SetScript("OnClick", function()
        local s = ns.picked
        if s and s.questId then
            local on = ns.SetPinned(s.questId, s.title, not ns.Pinned(s.questId))
            ns.print_((on and "Pinned '" or "Unpinned '") .. s.title .. "'.")
            ns.ShowPin()
        end
    end)
    ns.ui.pin:SetScript("OnEnter", function(self)
        local s = ns.picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        if ns.Pinned(s.questId) then
            GameTooltip:AddLine("Pinned")
            GameTooltip:AddLine("Always tracked, and the pin moves to the next quest of its chain. Click to unpin.", 1, 1, 1, true)
        else
            GameTooltip:AddLine("Pin this quest")
            GameTooltip:AddLine("Keeps it tracked in every zone and through turn-in runs.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    ns.ui.pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- the star: bright when the shown quest is pinned, faint when not, hidden for a party member's quest
    ns.ShowPin = function()
        local s = ns.picked
        if not (s and s.questId and s.active ~= false and not ns.watchMember) then ns.ui.pin:Hide(); return end
        ns.ui.pin:Show()
        local on = ns.Pinned(s.questId)
        ns.ui.pin.tex:SetDesaturated(not on)
        ns.ui.pin.tex:SetAlpha(on and 1 or 0.35)
    end
    ns.ui.timer = Text(ns.ui, "GameFontHighlight", "RIGHT")
    ns.ui.timer:SetPoint("RIGHT", ns.ui.pin, "LEFT", -8, 0)
    ns.ui.idle = Text(ns.ui, "GameFontNormalSmall", "RIGHT")
    ns.ui.idle:SetPoint("TOPRIGHT", ns.ui.timer, "BOTTOMRIGHT", 0, -3)
    ns.ui.idle:SetTextColor(0.5, 0.52, 0.58)
    ns.ui.idleHit = CreateFrame("Frame", nil, ns.ui)
    ns.ui.idleHit:SetSize(110, 14)
    ns.ui.idleHit:SetPoint("TOPRIGHT", ns.ui.idle, "TOPRIGHT", 0, 1)
    ns.ui.idleHit:EnableMouse(true)
    ns.ui.idleHit:SetScript("OnEnter", function(self)
        local s = ns.picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Quest accepted")
        if s.acceptedAt then
            GameTooltip:AddLine(date("%A, %d %B %Y  %H:%M", s.acceptedAt), 1, 1, 1)
            local ago = math.max(0, time() - s.acceptedAt)
            local d, h, m = math.floor(ago / 86400), math.floor(ago % 86400 / 3600), math.floor(ago % 3600 / 60)
            GameTooltip:AddLine((d > 0 and (d .. "d ") or "") .. (ago >= 3600 and (h .. "h ") or "") .. m .. "m ago", 0.6, 0.6, 0.6)
        else
            GameTooltip:AddLine("Not recorded (accepted before this was tracked)", 0.6, 0.6, 0.6, true)
        end
        GameTooltip:Show()
    end)
    ns.ui.idleHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- the hover area must not stop the window being dragged from this spot
    ns.ui.idleHit:RegisterForDrag("LeftButton")
    ns.ui.idleHit:SetScript("OnDragStart", function() if not ns.db.locked then ns.ui:StartMoving() end end)
    ns.ui.idleHit:SetScript("OnDragStop", function() ns.ui:GetScript("OnDragStop")(ns.ui) end)
    ns.ui.gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
    ns.ui.gear:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton")
    ns.ui.gear:GetHighlightTexture():SetAlpha(0.5)
    ns.ui.gear:SetScript("OnClick", function() ns.OpenConfig() end)
    ns.ui.gear:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM"); GameTooltip:AddLine("Settings"); GameTooltip:Show()
    end)
    ns.ui.gear:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- stat tiles: four slim boxes, one line each ("108 kills 54/hr"); the rate shows when it fits (Refresh), and
    -- every tile's tooltip has it
    local labels = { "kills", "drops", "xp", "" }
    local tw = (W - PAD * 2 - 6 * 3) / 4
    ns.ui.tiles = {}
    for i, label in ipairs(labels) do
        local t = Panel(ns.ui, tw, TILE_H)
        t:SetPoint("TOPLEFT", PAD + (i - 1) * (tw + 6), -40)
        t.value = Text(t, "GameFontHighlight"); t.value:SetPoint("LEFT", 7, 0)
        t.label = Text(t, "GameFontNormalSmall"); t.label:SetPoint("LEFT", t.value, "RIGHT", 4, 0)
        t.label:SetTextColor(0.62, 0.64, 0.7); t.label:SetText(label)
        t.sub = Text(t, "GameFontNormalSmall"); t.sub:SetPoint("LEFT", t.label, "RIGHT", 4, 0)
        t.sub:SetTextColor(0.45, 0.47, 0.53)
        t.w = tw
        ns.ui.tiles[i] = t
    end
    -- Kills tile tooltip: the count and the rate, which may not fit on the tile
    ns.ui.tiles[1]:EnableMouse(true)
    ns.ui.tiles[1]:SetScript("OnEnter", function(self)
        if not ns.picked then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(ns.picked.fishing and "Catches" or "Kills", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("So far", tostring(self.qmtCount or 0), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Per hour", string.format("%d", self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    ns.ui.tiles[1]:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Drops tile tooltip: what we saw drop vs what the quest log says
    ns.ui.tiles[2]:EnableMouse(true)
    ns.ui.tiles[2]:SetScript("OnEnter", function(self)
        local s = ns.picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        if not self.qmtLog or self.qmtLog == 0 and (self.qmtTracked or 0) == 0 then
            GameTooltip:AddLine("Drops", 1, 0.82, 0)
            GameTooltip:AddDoubleLine("So far", tostring(self.qmtDrops or 0), 1, 1, 1, 1, 1, 1)
            if self.qmtRate then GameTooltip:AddDoubleLine("Drop rate", self.qmtRate, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7) end
            GameTooltip:Show()
            return
        end
        GameTooltip:AddLine("Quest items", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("In quest log", tostring(self.qmtLog), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Seen dropping", tostring(self.qmtTracked or 0), 1, 1, 1, 1, 1, 1)
        if self.qmtLog > (self.qmtTracked or 0) then
            GameTooltip:AddLine((self.qmtLog - self.qmtTracked) .. " picked up before tracking or from an unseen source", 0.6, 0.6, 0.6, true)
        end
        if self.qmtRate then GameTooltip:AddDoubleLine("Drop rate", self.qmtRate, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7) end
        GameTooltip:Show()
    end)
    ns.ui.tiles[2]:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- XP tile tooltip: mobs + quest reward = total
    ns.ui.tiles[3]:EnableMouse(true)
    ns.ui.tiles[3]:SetScript("OnEnter", function(self)
        local s = ns.picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        local rep = self.qmtRep
        if self.qmtRepBy then   -- max level, no faction on the bar: every faction's reputation from this quest's mobs
            GameTooltip:AddLine("Reputation from this quest's mobs", 1, 0.82, 0)
            GameTooltip:AddLine("The tile and column show the faction with the most.", 0.6, 0.6, 0.6, true)
            local names = {}
            for f in pairs(self.qmtRepBy) do names[#names + 1] = f end
            table.sort(names)
            for _, f in ipairs(names) do
                GameTooltip:AddDoubleLine(f, string.format("%+d", self.qmtRepBy[f]), 1, 1, 1, 0.4, 0.9, 0.5)
            end
            if #names == 0 then GameTooltip:AddLine("None yet", 0.6, 0.6, 0.6) end
            GameTooltip:AddDoubleLine("Per hour", string.format("%d", self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
            GameTooltip:AddLine("Show a faction as your experience bar to follow just that one.", 0.6, 0.6, 0.6, true)
            GameTooltip:Show()
            return
        end
        if rep then   -- max level: reputation with the watched faction
            GameTooltip:AddLine("Quest reputation: " .. rep.name, 1, 0.82, 0)
            GameTooltip:AddDoubleLine("From mobs", tostring(self.qmtXP or 0), 1, 1, 1, 1, 1, 1)
            local reward = s.questId and ns.QuestRepReward and ns.QuestRepReward(s.questId, rep.id, rep.name) or 0
            if reward > 0 then
                GameTooltip:AddDoubleLine("Quest reward", tostring(reward), 1, 1, 1, 1, 1, 1)
                GameTooltip:AddDoubleLine("Total so far + reward", tostring((self.qmtXP or 0) + reward), 1, 0.82, 0, 1, 0.82, 0)
            else
                GameTooltip:AddLine("Quest reward unknown until you turn it in once", 0.6, 0.6, 0.6, true)
            end
            GameTooltip:AddDoubleLine("Per hour", string.format("%d", self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
            GameTooltip:Show()
            return
        end
        GameTooltip:AddLine("Quest XP", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("From mobs", tostring(self.qmtXP or 0), 1, 1, 1, 1, 1, 1)
        if s.rewardXP then
            GameTooltip:AddDoubleLine("Quest reward", tostring(s.rewardXP), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Total so far + reward", tostring((self.qmtXP or 0) + s.rewardXP), 1, 0.82, 0, 1, 0.82, 0)
        else
            GameTooltip:AddLine("Quest reward XP not available", 0.6, 0.6, 0.6)
        end
        GameTooltip:AddDoubleLine("Per hour", string.format("%d", self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    ns.ui.tiles[3]:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Gold tile tooltip: mob gold + quest reward
    ns.ui.tiles[4]:EnableMouse(true)
    ns.ui.tiles[4]:SetScript("OnEnter", function(self)
        local s = ns.picked
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Quest gold", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("From mobs", CoinText(self.qmtCopper or 0), 1, 1, 1, 1, 1, 1)
        local vt, at, haveAH = 0, 0, false
        for _, m in pairs(s.mobs) do vt, at, haveAH = LootWorth(m.loot, vt, at, haveAH) end
        if vt > 0 or at > 0 then
            GameTooltip:AddDoubleLine("Vendor", CoinText(vt), 1, 0.82, 0, 1, 1, 1)
            if haveAH then GameTooltip:AddDoubleLine("Auction", CoinText(at), 1, 0.82, 0, 1, 1, 1) end
        end
        if s.rewardMoney then
            GameTooltip:AddDoubleLine("Quest reward", CoinText(s.rewardMoney), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Total so far + reward", CoinText((self.qmtCopper or 0) + s.rewardMoney), 1, 0.82, 0, 1, 0.82, 0)
        else
            GameTooltip:AddLine("Quest reward gold not available", 0.6, 0.6, 0.6)
        end
        GameTooltip:AddDoubleLine("Per hour", CoinText(self.qmtPerHr or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    ns.ui.tiles[4]:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- latest find card
    ns.ui.card = Panel(ns.ui, W - PAD * 2, 46, 0.08)
    ns.ui.card:SetPoint("TOPLEFT", PAD, -CARD_TOP)
    local bar = ns.ui.card:CreateTexture(nil, "ARTWORK")
    ns.ui.cardBar = bar   -- gold; green once the quest is complete (set in Refresh)
    bar:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    bar:SetPoint("TOPLEFT"); bar:SetPoint("BOTTOMLEFT"); bar:SetWidth(3)
    ns.ui.cardTitle = Text(ns.ui.card, "GameFontHighlight"); ns.ui.cardTitle:SetPoint("TOPLEFT", 14, -9)
    ns.ui.cardSub = Text(ns.ui.card, "GameFontNormalSmall"); ns.ui.cardSub:SetPoint("TOPLEFT", 14, -26)
    ns.ui.cardSub:SetTextColor(0.62, 0.64, 0.7)
    -- with a hand-in location showing, a click puts a waypoint on it (Window.lua turns the mouse on then)
    ns.ui.card:SetScript("OnMouseUp", function(self, button)
        local s = self.qmtDest
        if self.qmtDragged then self.qmtDragged = nil; return end
        if button ~= "LeftButton" or not s then return end
        if ns.HasHandInPoint(s.questId) then ns.SetHandInWaypoint(s.questId, s.title)
        elseif ns.DJOpen then ns.DJOpen(s.questId) end   -- inside a dungeon: DungeonJournal's page for it
    end)
    ns.ui.card:RegisterForDrag("LeftButton")   -- dragging it still moves the window
    ns.ui.card:SetScript("OnDragStart", function(self) self.qmtDragged = true; if not ns.db.locked then ns.ui:StartMoving() end end)
    ns.ui.card:SetScript("OnDragStop", function() ns.ui:GetScript("OnDragStop")(ns.ui) end)
    ns.ui.card:SetScript("OnEnter", function(self)
        if not self.qmtDest then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if not ns.HasHandInPoint(self.qmtDest.questId) then
            GameTooltip:AddLine("Click to open it in DungeonJournal")
            GameTooltip:AddLine("Opens the quest's page there.", 1, 1, 1, true)
        else
            GameTooltip:AddLine("Click to mark the hand-in")
            GameTooltip:AddLine(TomTom and "Puts a pin on the world map and a TomTom arrow."
                or "Puts a pin on the world map, with the game's arrow pointing to it.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    ns.ui.card:SetScript("OnLeave", function() GameTooltip:Hide() end)
    ns.ui.cardDest = Text(ns.ui.card, "GameFontNormalSmall")   -- "Hand in: ..." under cardSub once a quest is complete
    ns.ui.cardDest:SetTextColor(0.62, 0.64, 0.7); ns.ui.cardDest:SetWordWrap(true); ns.ui.cardDest:Hide()
    ns.ui.cardTimer = Text(ns.ui.card, "GameFontNormalSmall"); ns.ui.cardTimer:SetPoint("TOPLEFT", 14, -9)
    ns.ui.cardTimer:Hide()

    -- objective list (inside the card, above the latest line; positioned in Refresh)
    ns.ui.objFS, ns.ui.objBar = {}, {}
    for i = 1, MAX_OBJ do
        local fs = Text(ns.ui.card, "GameFontHighlightSmall")
        fs:SetWidth(W - PAD * 2 - 24)
        ns.ui.objFS[i] = fs
        -- a thin bar under the line, filled in the objective's progress colour (Refresh)
        local track = ns.ui.card:CreateTexture(nil, "ARTWORK")
        track:SetColorTexture(1, 1, 1, 0.08)
        track:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -2); track:SetSize(W - PAD * 2 - 24, 3)
        local fill = ns.ui.card:CreateTexture(nil, "OVERLAY")
        fill:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0); fill:SetHeight(3)
        -- after the fill, in blue: the items still needed that are in the bank (Bank.lua)
        local bank = ns.ui.card:CreateTexture(nil, "OVERLAY")
        bank:SetColorTexture(0.35, 0.6, 1, 1); bank:SetHeight(3)
        track:Hide(); fill:Hide(); bank:Hide()
        ns.ui.objBar[i] = { track = track, fill = fill, bank = bank }
    end

    -- mob table (columns are offsets from the left of the row)
    -- number columns packed to the right so the name column gets the room (right edge at 348)
    local colX = { kills = 172, drops = 208, xp = 246, gold = 290 }
    local colW = { kills = 32, drops = 34, xp = 40, gold = 58 }
    local function Cols(row, header)
        local font = header and "GameFontNormalSmall" or "GameFontHighlightSmall"
        row.name = Text(row, font)
        row.name:SetPoint("LEFT", 0, 0); row.name:SetWidth(166)
        row.name:SetWordWrap(true); row.name:SetMaxLines(2)   -- a long name wraps onto a second line; the row grows to fit (see Refresh)
        row.cols = {}
        for _, k in ipairs({ "kills", "drops", "xp", "gold" }) do
            local fs = Text(row, font, "RIGHT")
            fs:SetPoint("LEFT", colX[k], 0); fs:SetWidth(colW[k])
            row.cols[k] = fs
        end
    end
    ns.ui.headRow = CreateFrame("Frame", nil, ns.ui)
    ns.ui.headRow:SetSize(W - PAD * 2, ROW_H)
    ns.ui.headRow:SetPoint("TOPLEFT", PAD, -(CARD_TOP + 54))
    Cols(ns.ui.headRow, true)
    ns.ui.headRow.name:SetText("Source"); ns.ui.headRow.name:SetTextColor(0.62, 0.64, 0.7)
    for k, label in pairs({ kills = "Kills", drops = "Drops", xp = "XP", gold = "Gold" }) do
        ns.ui.headRow.cols[k]:SetText(label); ns.ui.headRow.cols[k]:SetTextColor(0.62, 0.64, 0.7)
    end
    ns.ui.rows = {}
    for i = 1, MAX_MOBS do
        local r = CreateFrame("Frame", nil, ns.ui)
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            local s, name = ns.picked, self.srcName
            if not s or not name then return end
            local m = s.mobs[name]
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(name, 1, 0.82, 0)
            if m then
                local isSpot = s.fishing and s.isObject and s.isObject[name]
                GameTooltip:AddDoubleLine(isSpot and "Catches" or "Kills", tostring(m.kills), 0.7, 0.7, 0.7, 1, 1, 1)
                GameTooltip:AddDoubleLine("Drops", tostring(m.drops), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            local list = {}
            for itemName, e in pairs(m and m.loot or {}) do list[#list + 1] = { name = itemName, e = e } end
            table.sort(list, function(a, b)
                if a.e.count ~= b.e.count then return a.e.count > b.e.count end
                return a.name < b.name
            end)
            if #list == 0 then
                GameTooltip:AddLine("No items recorded yet", 0.6, 0.6, 0.6)
            else
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Items dropped", 0.62, 0.64, 0.7)
                -- laid out like Auctionator's own item tooltip: link, then Vendor / Auction lines
                local hasAuctionator = Auctionator and Auctionator.API and Auctionator.API.v1
                for _, it in ipairs(list) do
                    local v, a = ItemWorth(it.e.link, it.name)
                    local n = it.e.count
                    local suffix = n > 1 and (" |cffffffff(x" .. n .. ")|r") or ""
                    GameTooltip:AddLine(it.e.link or it.name)
                    if v and v > 0 then
                        GameTooltip:AddDoubleLine("Vendor" .. suffix, "|cffffffff" .. CoinText(v * n) .. "|r")
                    end
                    if hasAuctionator then
                        GameTooltip:AddDoubleLine("Auction" .. suffix,
                            "|cffffffff" .. (a and CoinText(a * n) or "Unknown  ") .. "|r")
                    end
                end
                local vt, at, haveAH = LootWorth(m.loot, 0, 0, false)
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Total vendor", "|cffffffff" .. CoinText(vt) .. "|r")
                if haveAH then
                    GameTooltip:AddDoubleLine("Total auction", "|cffffffff" .. CoinText(at) .. "|r")
                end
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetSize(W - PAD * 2, ROW_H)
        r:SetPoint("TOPLEFT", PAD, -(CARD_TOP + 54) - ROW_H * i)
        Cols(r, false)
        ns.ui.rows[i] = r
    end
    ns.ui.more = Text(ns.ui, "GameFontNormalSmall"); ns.ui.more:SetTextColor(0.5, 0.52, 0.58)
    ns.ui:EnableMouseWheel(true)
    ns.ui:SetScript("OnMouseWheel", function(_, delta)
        ns.scrollOffset = ns.scrollOffset - delta
        ns.Refresh()
    end)

    -- footer
    ns.ui.foot = Text(ns.ui, "GameFontNormalSmall")
    ns.ui.foot:SetTextColor(0.5, 0.52, 0.58)

    -- level progress bar: [current xp | xp from completed quests | remaining]
    local bw = W - PAD * 2
    ns.ui.xpBar = CreateFrame("Frame", nil, ns.ui)
    ns.ui.xpBar:SetSize(bw, 6)
    ns.ui.xpBar:EnableMouse(true)
    ns.ui.xpBar.bg = ns.ui.xpBar:CreateTexture(nil, "BACKGROUND")
    ns.ui.xpBar.bg:SetAllPoints(); ns.ui.xpBar.bg:SetColorTexture(1, 1, 1, 0.08)
    ns.ui.xpBar.cur = ns.ui.xpBar:CreateTexture(nil, "ARTWORK")
    ns.ui.xpBar.cur:SetColorTexture(0.25, 0.55, 1, 0.95)
    ns.ui.xpBar.cur:SetPoint("TOPLEFT"); ns.ui.xpBar.cur:SetPoint("BOTTOMLEFT")
    ns.ui.xpBar.pend = ns.ui.xpBar:CreateTexture(nil, "ARTWORK")
    ns.ui.xpBar.pend:SetColorTexture(0.3, 0.85, 0.4, 0.95)
    ns.ui.xpBar.pend:SetPoint("TOPLEFT", ns.ui.xpBar.cur, "TOPRIGHT"); ns.ui.xpBar.pend:SetPoint("BOTTOMLEFT", ns.ui.xpBar.cur, "BOTTOMRIGHT")
    ns.ui.xpBar.mine = ns.ui.xpBar:CreateTexture(nil, "ARTWORK", nil, 1)   -- the shown quest's share of the green, when it's complete
    ns.ui.xpBar.mine:SetColorTexture(0.6, 1, 0.65, 0.95)
    ns.ui.xpBar.mine:Hide()
    ns.ui.xpBar.prog = {}   -- one per quest in progress, after the green: its reward, coloured by how far along it is
    ns.ui.xpBar.div = {}
    -- The bar's tooltips sit beside the window, on the side toward the middle of the screen, so they never cover the
    -- bar's parts. Placed once when shown: moving a tooltip every frame left it blank on this client.
    local function AnchorBeside(self)
        GameTooltip:SetOwner(self, "ANCHOR_NONE")
        local mx, my = ns.ui:GetCenter()
        local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
        if type(mx) ~= "number" or type(my) ~= "number" or type(sw) ~= "number" or type(sh) ~= "number" then
            GameTooltip:SetOwner(self, "ANCHOR_TOP"); return
        end
        -- grow down from the window's top in the top half of the screen, up from its bottom in the bottom half
        local v = my > sh / 2 and "TOP" or "BOTTOM"
        if mx < sw / 2 then
            GameTooltip:SetPoint(v .. "LEFT", ns.ui, v .. "RIGHT", 4, 0)
        else
            GameTooltip:SetPoint(v .. "RIGHT", ns.ui, v .. "LEFT", -4, 0)
        end
        if GameTooltip.SetClampedToScreen then GameTooltip:SetClampedToScreen(true) end   -- a long list still stays on screen
    end
    local function ShowXPTooltip(self)
        local xp, mx = UnitXP("player"), UnitXPMax("player")
        local rep = ns.barRepShown   -- max level: the faction shown as the experience bar
        if rep then xp, mx = rep.value - rep.min, rep.max - rep.min end
        -- max level with no faction on the bar: nothing to fill it with, so say how to pick one
        local chain = ns.barChain   -- the shown quest is pinned and in a chain: the bar shows that instead
        local noFaction = not rep and not chain and ns.AtMaxLevel and ns.AtMaxLevel()
        if not noFaction and not chain and (not mx or mx <= 0) then return end
        AnchorBeside(self)
        if chain then
            GameTooltip:AddLine("Quest chain: " .. chain[#chain].title, 1, 0.82, 0)
        elseif noFaction then
            GameTooltip:AddLine("No reputation on the bar", 1, 0.82, 0)
            GameTooltip:AddLine("At max level the bar can follow a faction: open the reputation window, pick one and "
                .. "tick \"Show as Experience Bar\".", 1, 1, 1, true)
        else
            if rep then
                local label = rep.standing and _G["FACTION_STANDING_LABEL" .. rep.standing]
                local c = StandingColor(rep.standing) or { r = 0.4, g = 0.7, b = 1 }
                GameTooltip:AddDoubleLine(rep.name, label or "", 1, 0.82, 0, c.r, c.g, c.b)
                GameTooltip:AddDoubleLine("Current", string.format("%d / %d (%.0f%%)", xp, mx, xp / mx * 100), c.r, c.g, c.b, 1, 1, 1)
            else
                GameTooltip:AddLine("Level " .. (UnitLevel("player") or "?") .. " progress", 1, 0.82, 0)
                GameTooltip:AddDoubleLine("Current", string.format("%d / %d (%.0f%%)", xp, mx, xp / mx * 100), 0.4, 0.7, 1, 1, 1, 1)
            end
            GameTooltip:AddDoubleLine("Completed quests", string.format("+%d (%.0f%%)", ns.pendingXP, ns.pendingXP / mx * 100), 0.4, 0.9, 0.5, 1, 1, 1)
            if #completedQuests > 0 then
                if IsShiftKeyDown() then
                    -- the completed quests by zone, in quest log order, with what each one pays
                    local lastZone
                    GameTooltip:AddLine(" ")
                    for _, c in ipairs(completedQuests) do
                        local zone = c.zone or "Other"
                        if zone ~= lastZone then
                            GameTooltip:AddLine(zone, 0.62, 0.64, 0.7)
                            lastZone = zone
                        end
                        local reward = {}
                        if rep then
                            if (c.rep or 0) ~= 0 then reward[#reward + 1] = string.format("%+d rep", c.rep) end
                        elseif c.xp > 0 then reward[#reward + 1] = "+" .. c.xp .. " XP" end
                        if c.copper > 0 then reward[#reward + 1] = CoinText(c.copper) end
                        GameTooltip:AddDoubleLine("  " .. c.title, #reward > 0 and table.concat(reward, "   ") or "-", 0.85, 0.85, 0.85, 0.4, 0.9, 0.5)
                    end
                    GameTooltip:AddLine(" ")
                end
            end
            GameTooltip:AddDoubleLine("After turn-ins", string.format("%d / %d", xp + ns.pendingXP, mx), 0.7, 0.7, 0.7, 1, 1, 1)
            if ns.focusXP > 0 then
                GameTooltip:AddDoubleLine("If shown quest is done", string.format("+%d -> %d / %d", ns.focusXP, xp + ns.pendingXP + ns.focusXP, mx), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            if ns.trackedXP > ns.focusXP then
                GameTooltip:AddDoubleLine("If all quests on the bar are done", string.format("+%d -> %d / %d", ns.trackedXP, xp + ns.pendingXP + ns.trackedXP, mx), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            GameTooltip:AddDoubleLine("Remaining", tostring(math.max(0, mx - xp - ns.pendingXP)), 0.7, 0.7, 0.7, 1, 1, 1)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("This session (quest related)", 1, 0.82, 0)
        GameTooltip:AddDoubleLine("Quests completed", string.format("%d (%d turned in)", ns.completeCount + login.turnedIn, login.turnedIn), 0.7, 0.7, 0.7, 1, 1, 1)
        local maxed = ns.AtMaxLevel and ns.AtMaxLevel()
        if not (ns.barRepShown or noFaction or (chain and maxed)) then   -- at max level there's no XP to earn: reputation and gold only
            GameTooltip:AddDoubleLine("XP earned", tostring(login.xp), 0.7, 0.7, 0.7, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("Gold earned", CoinText(login.copper), 0.7, 0.7, 0.7, 1, 1, 1)
        local factions = {}
        for name in pairs(login.rep) do factions[#factions + 1] = name end
        if #factions == 0 then
            GameTooltip:AddDoubleLine("Reputation gained", "none yet", 0.7, 0.7, 0.7, 0.5, 0.52, 0.58)
        else
            table.sort(factions, function(a, b)
                if login.rep[a] ~= login.rep[b] then return login.rep[a] > login.rep[b] end
                return a < b
            end)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Reputation gained", 1, 0.82, 0)
            local standings = FactionStandings()
            for _, name in ipairs(factions) do
                local v = login.rep[name]
                local c = StandingColor(standings[name])
                local text = (v >= 0 and "+" or "") .. v
                if c then
                    GameTooltip:AddDoubleLine(name, text, c.r, c.g, c.b, c.r, c.g, c.b)
                else   -- standing unknown (its header is collapsed in the reputation window)
                    GameTooltip:AddDoubleLine(name, text, 0.7, 0.7, 0.7, v >= 0 and 0.4 or 1, v >= 0 and 0.9 or 0.4, v >= 0 and 0.5 or 0.4)
                end
            end
        end
        local hintShift = #completedQuests > 0 and not IsShiftKeyDown()
        local hintAlt = self.segs and #self.segs > 0
        if hintShift or hintAlt then GameTooltip:AddLine(" ") end
        if hintShift then GameTooltip:AddLine("Hold Shift to list the completed quests", 0.5, 0.52, 0.58) end
        if hintAlt then
            GameTooltip:AddLine("Hover a quest's part of the bar for its details", 0.5, 0.52, 0.58)
            GameTooltip:AddLine("Right-click a quest's part to open it in the quest log", 0.5, 0.52, 0.58)
        end
        GameTooltip:Show()
    end
    -- the quest share (segment) of the bar under the cursor
    local function SegmentAt(self)
        local segs = self.segs
        if not segs or not GetCursorPosition then return end
        local cx = GetCursorPosition()
        local left, scale = self:GetLeft(), self:GetEffectiveScale()
        if type(cx) ~= "number" or type(left) ~= "number" or type(scale) ~= "number" or scale <= 0 then return end
        local x = cx / scale - left
        for i, g in ipairs(segs) do
            if x >= g.x0 and x < g.x1 then return i, g end
        end
    end
    -- a quest's part of the bar: that quest's details
    local function ShowSegmentTooltip(self, g)
        local s = ns.db.quests[g.title]
        AnchorBeside(self)
        GameTooltip:AddLine(g.title, 1, 0.82, 0)
        local dungeon = ns.DJDungeon and ns.DJDungeon(g.questId or (s and s.questId))
        if s and s.zone and s.zone ~= dungeon then GameTooltip:AddLine(s.zone, 0.62, 0.64, 0.7) end
        if dungeon then GameTooltip:AddLine("Dungeon: " .. dungeon, 0.62, 0.64, 0.7) end
        local chain, at = ns.QuestChain and ns.QuestChain(g.questId)   -- not pinned (or the bar would show it)
        if chain then
            GameTooltip:AddLine(string.format("Quest chain: step %d of %d%s. Pin it to show the chain on the bar.", at, #chain,
                chain.learned and "+" or ""),
                0.62, 0.64, 0.7, true)
        end
        if g.progress then
            local r, gr, b = QuestBarRGB(g.frac or 0)
            GameTooltip:AddLine(string.format("In progress: %d%% done", math.floor((g.frac or 0) * 100 + 0.5)), r, gr, b)
        else
            GameTooltip:AddLine("Complete, ready to hand in", 0.4, 0.9, 0.5)
        end
        if s and s.complete and s.destination then GameTooltip:AddLine("Hand in: " .. s.destination, 0.85, 0.85, 0.85, true) end
        local desc = QuestDescription(g.questId or (s and s.questId))
        if desc then
            desc = desc:gsub("%s+", " ")
            if #desc > 320 then desc = desc:sub(1, 320):gsub("%s+%S*$", "") .. "..." end   -- the first few lines
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(desc, 0.75, 0.72, 0.62, true)
            GameTooltip:AddLine(" ")
        end
        if s then
            for _, o in ipairs(s.objectives or {}) do
                local a, b = (o.text or ""):match("(%d+)%s*/%s*(%d+)")
                local done = s.complete or (a and tonumber(a) >= tonumber(b))
                GameTooltip:AddLine("  " .. (o.text or o.name or ""), done and 0.4 or 0.85, done and 0.9 or 0.85, done and 0.5 or 0.85, true)
            end
            if s.otherText and not s.complete then GameTooltip:AddLine(s.otherText, 0.85, 0.85, 0.85, true) end
        end
        local reward = {}
        if (g.xp or 0) > 0 then reward[#reward + 1] = ns.barRepShown and string.format("+%d %s", g.xp, ns.barRepShown.name) or ("+" .. g.xp .. " XP") end
        local money = s and s.rewardMoney or 0
        if money > 0 then reward[#reward + 1] = CoinText(money) end
        if #reward > 0 then GameTooltip:AddDoubleLine("Reward", table.concat(reward, "   "), 0.7, 0.7, 0.7, 0.4, 0.9, 0.5) end
        GameTooltip:AddLine(" ")
        if g.shown then
            GameTooltip:AddLine("Shown in the window", 0.5, 0.52, 0.58)
            if ns.QuestieFocusId and ns.QuestieFocusId() == g.questId then
                GameTooltip:AddLine("Alt-click to unfocus it in Questie", 0.5, 0.52, 0.58)
            end
        else
            GameTooltip:AddLine("Alt-click to focus this quest", 0.5, 0.52, 0.58)
        end
        GameTooltip:AddLine("Right-click to open it in the quest log", 0.5, 0.52, 0.58)
        if dungeon then GameTooltip:AddLine("Ctrl-click to open it in DungeonJournal", 0.5, 0.52, 0.58) end
        GameTooltip:Show()
    end
    -- Questie's own focus (its tracker's focus button), through its API from 12.21.0: nil without one
    local function QuestieAPI(fn)
        local api = Questie and Questie.API
        return api and api.isReady and type(api[fn]) == "function" and api[fn] or nil
    end
    -- Questie's Journey window, opened on one quest the way its own links do it (not Questie's public API, so
    -- checked each time, and listed by /qmt questie). Nil without it.
    local function Journey()
        if not (QuestieLoader and QuestieLoader.ImportModule) then return nil end
        local ok, j, w = pcall(function()
            return QuestieLoader:ImportModule("QuestieJourney"), QuestieLoader:ImportModule("JourneyWindow")
        end)
        if ok and type(j) == "table" and type(w) == "table" and type(j.OpenTab) == "function"
            and type(w.OpenLink) == "function" then return j, w end
    end
    ns.CanOpenJourney = function() return Journey() ~= nil end
    -- false when it couldn't (no Journey, Questie still loading, in combat: Questie says why)
    ns.OpenInJourney = function(questId)
        local j, w = Journey()
        if not (j and questId) then return false end
        local ok, shown = pcall(j.OpenTab, "quests")
        if not (ok and shown) then return false end
        return (pcall(w.OpenLink, "quest", questId))
    end
    ns.QuestieFocusId = function()
        local ok, id = pcall(function() return Questie.db.char.TrackerFocus end)
        return ok and type(id) == "number" and id or nil
    end
    -- focus a quest everywhere: Questie's focus (which fades the other quests on the map and sets the game's too),
    -- else the game's tracker focus. False when neither could.
    ns.FocusEverywhere = function(id)
        if not id then return false end
        local setFocus = QuestieAPI("SetFocusQuest")
        if setFocus and select(2, pcall(setFocus, id)) == true then return true end   -- false: no locations for it
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then C_SuperTrack.SetSuperTrackedQuestID(id); return true end
        if SetSuperTrackedQuestID then SetSuperTrackedQuestID(id); return true end
        return false
    end
    -- the game's focus set somewhere else (another addon's quest log, the map) is passed on to Questie, unless
    -- Questie follows it itself. Not the focus the game gives a quest you just accepted: Questie drops that one.
    -- Checked a moment later, as QUEST_ACCEPTED comes after the focus change it causes.
    local function GameFocusId()
        local id = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()
        return id and id ~= 0 and id or nil
    end
    ns.SyncFocus = function()
        if ns.syncDue then return end
        ns.syncDue = true
        C_Timer.After(0.3, function()
            ns.syncDue = nil
            local before, id = ns.lastGameFocus, GameFocusId()
            ns.lastGameFocus = id
            if ns.acceptedAt and GetTime() - ns.acceptedAt < 1 then return end
            local ok, follows = pcall(function() return Questie.db.profile.trackerFollowSuperTracking end)
            if ok and follows then return end
            local qf = ns.QuestieFocusId()
            if id and id ~= qf then
                local setFocus = QuestieAPI("SetFocusQuest")
                if setFocus then pcall(setFocus, id) end
            elseif not id and qf and qf == before then   -- unfocused elsewhere
                local clear = QuestieAPI("ClearFocusQuest")
                if clear then pcall(clear) end
            end
            ns.Refresh()
        end)
    end
    -- focus a quest from the bar, everywhere; with a /qmt focus quest set, the window moves to it as well
    local function FocusQuest(title)
        local s = ns.db.quests[title]
        local focused = ns.FocusEverywhere(s and s.questId)
        if (ns.db.focus and ns.db.focus ~= "") or not focused then ns.db.focus = title end
        ns.Refresh()
    end
    -- open the quest log on a quest. Forever's log lives on the world map, and opening it there from addon code taints
    -- the map, so select the quest and open the map to it (as Questie does); a standalone log is opened and scrolled.
    local function OpenQuestInLog(questId)
        if not questId then return end
        if InCombatLockdown and InCombatLockdown() then print_("Can't open the quest log in combat."); return end
        if InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() then
            print_("Can't open the quest log from an addon in controller mode."); return
        end
        local forever = WOW_PROJECT_CAMELOT and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
        local logFrame = QuestLogExFrame or ClassicQuestLog or QuestLogFrame
        if forever and C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(questId)
            local map = GetQuestUiMapID and GetQuestUiMapID(questId)
            if (not map or map == 0) and C_QuestLog.GetNextWaypoint then map = C_QuestLog.GetNextWaypoint(questId) end
            if (not map or map == 0) and C_Map and C_Map.GetBestMapForUnit then map = C_Map.GetBestMapForUnit("player") end
            if not map or map == 0 then return end
            if C_Map and C_Map.OpenWorldMap then C_Map.OpenWorldMap(map)
            elseif WorldMapFrame then WorldMapFrame:Show(); WorldMapFrame:SetMapID(map) end
        elseif QuestMapFrame_OpenToQuestDetails and not logFrame then
            QuestMapFrame_OpenToQuestDetails(questId)
        elseif logFrame then
            local index = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questId))
                or (GetQuestLogIndexByID and GetQuestLogIndexByID(questId))
            if not index or index == 0 then return end
            if SelectQuestLogEntry then SelectQuestLogEntry(index) end
            if QuestLog_SetSelection then pcall(QuestLog_SetSelection, index) end
            local bar = (QuestLogListScrollFrame and QuestLogListScrollFrame.ScrollBar) or QuestLogListScrollFrameScrollBar
            if bar and bar.GetValueStep then
                local step = bar:GetValueStep()
                bar:SetValue(math.max(0, index * step - step * 3))   -- a few lines of context above it
            end
            if not logFrame:IsShown() then ShowUIPanel(logFrame) end
            if QuestLog_UpdateQuestDetails then pcall(QuestLog_UpdateQuestDetails) end
            if QuestLog_Update then pcall(QuestLog_Update) end
        end
    end
    -- a step of the chain the bar shows: the chain, step by step, with this step pointed out. Your step lists its
    -- quests when there are several side by side, each with how far along it is.
    local TICK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t "
    local function ShowChainTooltip(self, g)
        local steps, at = g.chain, g.at
        AnchorBeside(self)
        GameTooltip:AddLine(steps[#steps].title, 1, 0.82, 0)
        GameTooltip:AddLine(string.format("Quest chain: step %d of %d%s", at, #steps, steps.learned and "+" or ""), 0.62, 0.64, 0.7)
        if steps.learned then GameTooltip:AddLine("Learned from your turn-ins: more steps may follow", 0.5, 0.52, 0.58) end
        GameTooltip:AddLine(" ")
        local function Line(text, v, pointed, indent)
            local mark = (pointed and "> " or "   ") .. (indent and "   " or "")
            if v == true then
                GameTooltip:AddLine(mark .. TICK .. text, 0.4, 0.9, 0.5)
            elseif type(v) == "number" then
                local r, gr, b = QuestBarRGB(v)
                GameTooltip:AddDoubleLine(mark .. text, v >= 1 and "ready" or string.format("%d%%", math.floor(v * 100 + 0.5)), 1, 1, 1, r, gr, b)
            else
                GameTooltip:AddLine(mark .. text, 0.5, 0.52, 0.58)
            end
        end
        for i, st in ipairs(steps) do
            if i == at and #st.quests > 1 then
                Line(st.title, nil, false)
                for _, q in ipairs(st.quests) do Line(q.title, g.status[q.id], g.questId == q.id, true) end
            elseif i == at then
                Line(st.title, g.status[st.quests[1].id] or 0, g.step == i)
            else
                Line(st.title, i < at or nil, g.step == i)
            end
        end
        GameTooltip:AddLine(" ")
        if g.step == at and type(g.status[g.questId]) == "number" then
            GameTooltip:AddLine("Alt-click to focus it, right-click to open it in the quest log", 0.5, 0.52, 0.58, true)
        elseif ns.CanOpenJourney and ns.CanOpenJourney() then
            local q = g.step == at and g.title or steps[g.step].quests[1].title
            GameTooltip:AddLine("Right-click to open " .. q .. " in Questie's Journey", 0.5, 0.52, 0.58, true)
        end
        GameTooltip:AddLine("Hold Shift for the session totals", 0.5, 0.52, 0.58)
        GameTooltip:Show()
    end
    -- over a quest's part: its details; elsewhere, or with Shift held, the level tooltip
    local function ShowBarTooltip(self)
        local _, g
        if not IsShiftKeyDown() then _, g = SegmentAt(self) end
        if g and g.chain then ShowChainTooltip(self, g)
        elseif g then ShowSegmentTooltip(self, g) else ShowXPTooltip(self) end
    end
    ns.ui.xpBar:SetScript("OnEnter", function(self)
        self.qmtHover, self.qmtShift = true, IsShiftKeyDown() and true or false
        self.qmtSeg = not self.qmtShift and SegmentAt(self) or nil
        ShowBarTooltip(self)
    end)
    ns.ui.xpBar:SetScript("OnLeave", function(self) self.qmtHover = false; GameTooltip:Hide() end)
    -- pressing or releasing Shift while hovering switches tooltips, and so does moving onto or off a quest's share.
    -- Checked every frame while hovered: MODIFIER_STATE_CHANGED isn't reliably delivered on this client.
    ns.ui.xpBar:SetScript("OnUpdate", function(self)
        if not self.qmtHover then return end
        local shift = IsShiftKeyDown() and true or false
        local seg = not shift and SegmentAt(self) or nil
        if shift ~= self.qmtShift or seg ~= self.qmtSeg then
            self.qmtShift, self.qmtSeg = shift, seg
            ShowBarTooltip(self)
        end
    end)
    -- Alt-click a quest's share to focus it
    ns.ui.xpBar:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then   -- right-click a quest's share to open it in the quest log
            local _, g = SegmentAt(self)
            if g and (not g.chain or type(g.status[g.questId]) == "number") then OpenQuestInLog(g.questId)
            elseif g and ns.OpenInJourney then ns.OpenInJourney(g.questId) end   -- a chain quest not in the log: Questie's Journey
            return
        end
        if button == "LeftButton" and IsControlKeyDown and IsControlKeyDown() then   -- Ctrl-click: DungeonJournal
            local _, g = SegmentAt(self)
            if g and ns.DJOpen then ns.DJOpen(g.questId) end
            return
        end
        if button ~= "LeftButton" or not (IsAltKeyDown and IsAltKeyDown()) then return end
        local _, g = SegmentAt(self)
        if g and g.chain and not g.shown and type(g.status[g.questId]) ~= "number" then return end   -- not in the log: nothing to focus
        if g and not g.shown then
            FocusQuest(g.title)
            self.qmtSeg = nil   -- redraw the tooltip on the next frame
        elseif g and g.shown and g.questId and ns.QuestieFocusId() == g.questId and QuestieAPI("ClearFocusQuest") then
            pcall(QuestieAPI("ClearFocusQuest"))   -- the shown quest is Questie's focus: Alt-click again unfocuses it
            self.qmtSeg = nil
            ns.Refresh()
        end
    end)

    if ns.db.pos then
        ns.ui:ClearAllPoints()
        ns.ui:SetPoint(ns.db.pos[1], UIParent, ns.db.pos[2], ns.db.pos[3], ns.db.pos[4])
    end
    if ns.db.hidden then ns.ui:Hide() end
end

-- all mobs we associate with this quest (matched + Questie-listed)
local function QuestMobNames(s)
    local set, names = {}, {}
    for name in pairs(s.members) do set[name] = true end
    if s.known then for name in pairs(s.known) do set[name] = true end end
    if s.knownObjs then for name in pairs(s.knownObjs) do set[name] = true end end
    for name in pairs(set) do names[#names + 1] = name end
    -- the sources still needed: those for objectives not yet done (Questie says which serve which; a creature
    -- objective is its own source). The rest stay listed, after them.
    local needed, src = {}, ns.QuestieObjSources and ns.QuestieObjSources(s.questId)
    local anyDone = false
    for _, o in ipairs(s.objectives or {}) do
        local have, need = (o.text or ""):match("(%d+)/(%d+)")
        if have and tonumber(have) >= tonumber(need) then anyDone = true
        else
            if o.type == "monster" then needed[o.name] = true end
            for n in pairs(src and src[o.name] or {}) do needed[n] = true end
        end
    end
    if not anyDone or not next(needed) then needed = nil end   -- nothing to tell apart
    table.sort(names, function(a, b)
        if needed and (needed[a] or false) ~= (needed[b] or false) then return needed[a] or false end
        -- most drops first, then most kills
        local ma, mb = s.mobs[a] or {}, s.mobs[b] or {}
        local ia, ib = ma.items or 0, mb.items or 0
        if ia ~= ib then return ia > ib end
        local da, db_ = ma.drops or 0, mb.drops or 0
        if da ~= db_ then return da > db_ end
        local ka, kb = ma.kills or 0, mb.kills or 0
        if ka ~= kb then return ka > kb end
        return a < b
    end)
    return names
end

-- for the addon's other files
ns.BuildUI, ns.QuestMobNames, ns.WHITE, ns.ACCENT, ns.W = BuildUI, QuestMobNames, WHITE, ACCENT, W
ns.PAD, ns.MAX_MOBS, ns.MAX_OBJ, ns.OBJ_H, ns.PROGRESS_STOPS = PAD, MAX_MOBS, MAX_OBJ, OBJ_H, PROGRESS_STOPS
ns.ProgressRGB, ns.CARD_TOP = ProgressRGB, CARD_TOP
ns.ProgressColor, ns.QuestBarRGB, ns.ROW_H, ns.ObjectIcon, ns.ShortMoney = ProgressColor, QuestBarRGB, ROW_H, ObjectIcon, ShortMoney
ns.Ago, ns.FactionStandings, ns.Text, ns.StandingColor = Ago, FactionStandings, Text, StandingColor
