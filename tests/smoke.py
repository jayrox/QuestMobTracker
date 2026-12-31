"""Smoke tests for Quest Mob Tracker. Not part of the release package (see .pkgmeta).

Runs the addon's Lua against stubbed WoW APIs and checks kill, drop and loot attribution,
turn-in counting and the settings window. Needs Python with the `lupa` package:

    pip install lupa
    py tests/smoke.py
"""
import os
try:
    import lupa.lua51 as lupa   # the Lua version WoW runs: catches its limits, like 60 upvalues a function
except ImportError:
    import lupa

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))   # the addon files are read from the repo root
l=lupa.LuaRuntime()
l.execute(r'''
local t0=0
local failures, lines = {}, {}
local realprint = print
function print(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end lines[#lines+1] = table.concat(t, " "); end
function check(name, ok) if ok then realprint("ok    " .. name) else realprint("FAIL  " .. name); failures[#failures+1] = name end end
function sawLine(text) for _, ln in ipairs(lines) do if ln:find(text, 1, true) then return true end end return false end
local function stub()
  return setmetatable({},{__index=function(t,k)
      if k=="GetText" then return function() return "" end end
      if k=="IsShown" then return function() return true end end
      if k=="GetOwner" then return function() return nil end end
      if k=="GetStringHeight" or k=="GetStringWidth" then return function() return 12 end end
      return function(self,...) return self end end})
end
local frames={}
function CreateFrame()
  local f=stub()
  f.SetScript=function(self,ev,fn) local t=rawget(self,'_s'); if not t then t={}; rawset(self,'_s',t) end; t[ev]=fn end
  f.CreateTexture=function() return stub() end
  f.CreateFontString=function() return stub() end
  f.GetPoint=function() return "CENTER",nil,"CENTER",0,0 end
  table.insert(frames,f); return f
end
UIParent=stub(); GameTooltip=stub(); GameTooltip.IsShown=function() return false end
BackdropTemplateMixin=true
function GetTime() return t0 end
function time() return 1000+t0 end
local target={exists=false}
function UnitExists() return target.exists end
function UnitName() return target.name end
function UnitGUID() return target.guid end
function UnitIsPlayer() return false end
function UnitIsDead() return target.dead end
function UnitAffectingCombat() return false end
function UnitXP() return 100 end
function UnitXPMax() return 1000 end
function UnitLevel() return 10 end
C_Timer={After=function() end}
function wipe(t) for k in pairs(t) do t[k]=nil end return t end
function GetCoinTextureString(c) return c.."c" end
function GetItemInfo() return "x",nil,nil,nil,nil,nil,nil,nil,nil,nil,50 end
C_QuestLog={
 GetNumQuestLogEntries=function() return 1 end,
 GetInfo=function(i) return {title="Feathers",questID=1,isHeader=false} end,
 IsComplete=function() return false end,
 GetQuestObjectives=function() return {{type="item",text="0/4 Buzzard Feather"}} end}
QuestieLoader={ImportModule=function(self,m)
  if m=="ZoneDB" then return {GetAreaIdByUiMapId=function(self,map) return map==1 and 357 or 33 end} end
  if m=="QuestiePlayer" then return {GetCurrentZoneId=function() return GetRealZoneText()=="Feralas" and 357 or 3 end} end
  if m=="TrackerUtils" then return {GetQuestGroupName=function(q) return q.zoneOrSort==400 and "Hinterlands" or "Elsewhere" end} end
  if m=="ActiveQuests" then return {Get=function(id) return activeQuests and activeQuests[id] end} end
  if m~="QuestieDB" then return nil end
  return {QueryQuestSingle=function(id,k)
            if k=="requiredSourceItems" then return id==95 and {700} or nil end
            if k=="extraObjectives" then return id==95 and {{nil, "slay", "Slay ghouls", 1, {{"monster", 335}}}} or nil end
            if id==95 then return {[1]={{336}},[3]={{701}}} end
            if id==50 then return {[3]={{200},{201}}} elseif id==60 then return {[3]={{400}}} end return {[3]={{100}}} end,
          QueryItemSingle=function(id,k)
            if id==400 then return k=="name" and "Thick Leather" or nil end
            if id==700 then if k=="name" then return "Enchanted Sea Kelp" elseif k=="npcDrops" then return {333} end return nil end
            if id==701 then if k=="name" then return "Hand of Dagun" elseif k=="npcDrops" then return {334} end return nil end
            if id==200 then if k=="name" then return "Feralas Ahi" elseif k=="objectDrops" then return {900} end return nil end
            if id==201 then if k=="name" then return "Misty Reed Mahi Mahi" elseif k=="objectDrops" then return {901} end return nil end
            if k=="name" then return "Buzzard Feather" end
            if k=="npcDrops" then return {1} end end,
          QueryNPCSingle=function(id,k) if id==333 then return "Mirefin Oracle" elseif id==334 then return "Dagun the Ravenous" elseif id==335 then return "Diseased Flayer" elseif id==336 then return "Darrowshire Spirit" elseif id==111 then return "Mob Alpha" elseif id==222 then return "Mob Beta" end return "Some Other Buzzard" end,
          QueryObjectSingle=function(id,k)
            if k=="spawns" then if id==900 then return {[357]={{60,40}}} elseif id==901 then return {[33]={{20,20}}} end end
            if id==900 and k=="name" then return "Feralas Ahi Fishing Location" end if id==901 and k=="name" then return "Misty Reed Mahi Mahi Fishing Location" end return nil end}
end}
LOOT_ITEM_SELF="You receive loot: %s."
LOOT_ITEM_PUSHED_SELF="You receive item: %s."
LOOT_ITEM_CREATED_SELF="You create: %s."
LOOT_ITEM_PUSHED_SELF_MULTIPLE="You receive item: %sx%d."
COMBATLOG_XPGAIN_FIRSTPERSON="%s dies, you gain %d experience."
SlashCmdList={}
table.pack=table.pack or function(...) return {n=select("#",...),...} end; table.unpack=table.unpack or unpack
local pc=pcall
function pcall(f,...) local a={...}; local r=table.pack(xpcall(function() return f(table.unpack(a)) end, debug.traceback)); if not r[1] then print("PCALL ERR",r[2]) end return table.unpack(r,1,r.n) end

local qcbs={}
Questie={API={Enums={QuestUpdateTriggerReason={QUEST_ACCEPTED=1,QUEST_UPDATED=2,QUEST_TURNED_IN=3,QUEST_ABANDONED=4}},
  RegisterForQuestUpdates=function(cb) table.insert(qcbs,cb) end}}
function GetNumQuestLogRewards() return 0 end
-- the addon's files, in the order the TOC lists them, sharing one table as in the game
local ns = {}
for line in io.lines("QuestMobTracker.toc") do
  local file = line:match("^([%w_]+%.lua)%s*$")
  if file then assert((loadstring or load)(io.open(file):read("*a"), "@" .. file))("QuestMobTracker", ns) end
end
local f=frames[1]; local ev=f._s.OnEvent
QuestMobTrackerDB=nil
Minimap=stub(); Minimap.GetWidth=function() return 140 end
ev(f,"ADDON_LOADED","QuestMobTracker"); ev(f,"QUEST_LOG_UPDATE")
local s=QuestMobTrackerDB.quests.Feathers
print("known:", s.known and next(s.known))
-- kill of a mob Questie doesn't list, via target death
target={exists=true,name="Plains Buzzard",guid="C-1",dead=true}
ev(f,"UNIT_HEALTH","target")
ev(f,"CHAT_MSG_COMBAT_XP_GAIN","Plains Buzzard dies, you gain 40 experience.")
local m=s.mobs["Plains Buzzard"]; print("before drop:", m and m.kills, m and m.xp)
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:1::::::::|h[Buzzard Feather]|h|r.")
m=s.mobs["Plains Buzzard"]; check("kill, xp and drop credited", m and m.kills==1 and m.xp==40 and m.items==1)
-- another kill of that mob now counts straight away
target={exists=true,name="Plains Buzzard",guid="C-2",dead=true}
ev(f,"UNIT_HEALTH","target"); ev(f,"CHAT_MSG_COMBAT_XP_GAIN","Plains Buzzard dies, you gain 40 experience.")
m=s.mobs["Plains Buzzard"]; check("a second kill counts straight away", m.kills==2 and m.xp==80)


print("== area loot: two corpses in one window, never targeted")
local slots={{g="Creature-0-1-1-1-111-0000A",link="|cffffffff|Hitem:1::::::::|h[Buzzard Feather]|h|r"},
              {g="Creature-0-1-1-1-222-0000B",link="|cffffffff|Hitem:2::::::::|h[Junk Rag]|h|r"},
              {g="Creature-0-1-1-1-222-0000B",link=nil,coin="3 Silver"}}
function GetNumLootItems() return #slots end
function GetLootSourceInfo(i) return slots[i].g, 1 end
function GetLootSlotLink(i) return slots[i].link end
function GetLootSlotInfo(i) return nil, slots[i].coin or "x", 1 end
target={exists=true,name="Unrelated Target",guid="C-OTHER",dead=false}
ev(f,"LOOT_OPENED")
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:2::::::::|h[Junk Rag]|h|r.")
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:1::::::::|h[Buzzard Feather]|h|r.")
local a=s.mobs["Mob Alpha"]; local b=s.mobs["Mob Beta"]
check("area loot: objective item goes to its own corpse", a and a.items==1 and a.loot and a.loot["Buzzard Feather"])
check("area loot: the other corpse gets no feather", not (b and b.loot and b.loot["Buzzard Feather"]))
check("an unrelated target is not credited", not s.mobs["Unrelated Target"])
ev(f,"LOOT_CLOSED"); QuestMobTrackerDB.traceLoot=true
ev(f,"CHAT_MSG_MONEY","You loot 3 Silver.")
check("coin goes to the corpse that held it", sawLine("source=Mob Beta") and (a.copper or 0) == 0)

print("== the window is read on LOOT_READY and LOOT_OPENED: two corpses in a row each count a drop")
local dropsBefore = a.drops
for _, g in ipairs({"Creature-0-1-1-1-111-0000C", "Creature-0-1-1-1-111-0000D"}) do
  slots={{g=g,link="|cffffffff|Hitem:1::::::::|h[Buzzard Feather]|h|r"}}
  ev(f,"LOOT_READY"); ev(f,"LOOT_OPENED")
  ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:1::::::::|h[Buzzard Feather]|h|r.")
  ev(f,"LOOT_CLOSED"); t0=t0+5
end
check("each corpse counts its own drop", a.drops == dropsBefore + 2 and a.items == 3)

print("== ore mined from a vein right after a kill is not that mob's loot")
slots={{g="GameObject-0-1-1-1-999-00011",link="|cffffffff|Hitem:500::::::::|h[Mithril Ore]|h|r"}}
ev(f,"LOOT_READY"); ev(f,"LOOT_OPENED")
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:500::::::::|h[Mithril Ore]|h|r.")
ev(f,"LOOT_CLOSED")
check("mined ore is not credited to the last mob", not (a.loot and a.loot["Mithril Ore"]))

print("== a lastActive saved before a PC restart is cleared on a fresh login")
s.lastActive = 1e9
ev(f,"PLAYER_ENTERING_WORLD", true, false)
check("lastActive cleared on login", s.lastActive == nil)
QuestMobTrackerDB.traceLoot=true
local qlog={}
for n,id in ipairs{"Feathers","Abandoned","XPFirst","LeftFirst","Msg","Distract","QuestieOnly"} do qlog[n]={title=id,id=n} end
C_QuestLog.GetNumQuestLogEntries=function() return #qlog end
C_QuestLog.GetInfo=function(i) local q=qlog[i]; return {title=q.title,questID=q.id,isHeader=false} end
C_QuestLog.IsComplete=function() return false end
local function leave(title) for i,q in ipairs(qlog) do if q.title==title then table.remove(qlog,i) break end end; ev(f,"QUEST_LOG_UPDATE") end
local function count() SlashCmdList["QMT"]("kills") end
ev(f,"QUEST_LOG_UPDATE"); t0=t0+20
print("--1 abandon, no payout"); leave("Abandoned"); t0=t0+10
print("--2 XP line first, then leaves log"); ev(f,"CHAT_MSG_SYSTEM","Experience gained: 300."); leave("XPFirst"); t0=t0+10
print("--3 leaves log first, then XP line"); leave("LeftFirst"); ev(f,"CHAT_MSG_SYSTEM","Experience gained: 250."); t0=t0+10
print("--4 completed msg + XP line, then an abandon right after (must not count)")
ev(f,"CHAT_MSG_SYSTEM","Msg completed."); ev(f,"CHAT_MSG_SYSTEM","Experience gained: 100."); leave("Msg"); leave("Distract"); t0=t0+10
print("--5 Questie API signal for a quest the game never messaged")
for _,cb in ipairs(qcbs) do cb(7,nil,3) end
print("--6 Questie says abandoned: ignored")
for _,cb in ipairs(qcbs) do cb(8,nil,4) end
print("--7 late signals at login for a quest from the last session: ignored")
ev(f,"QUEST_TURNED_IN",99); for _,cb in ipairs(qcbs) do cb(99,nil,3) end
ev(f,"CHAT_MSG_SYSTEM","Old Quest completed.")
check("a turn-in for a quest not in the log this session is skipped", sawLine("skipped, not in the log this session"))
print("--8 the same turn-in's late event a minute later: not counted twice")
t0=t0+60; ev(f,"QUEST_TURNED_IN",5)
count()
local inHistory = false
for _, h in ipairs(QuestMobTrackerDB.history) do if h.title == "Abandoned" then inHistory = true end end
check("a quest that left the log moves to history", inHistory and QuestMobTrackerDB.quests.Abandoned == nil)
print("== an abandoned quest picked up again carries on with its session")
local hist = QuestMobTrackerDB.history
local function histFind(title) for i = #hist, 1, -1 do if hist[i].title == title then return hist[i] end end end
local ab = histFind("Abandoned")
ab.mobs = {Wolf={kills=3,xp=0,copper=0,drops=1,items=1}}; ab.members = {Wolf=true}; ab.elapsed = 100
check("a turned-in quest's session is marked", histFind("Msg") and histFind("Msg").turnedIn and not ab.turnedIn)
table.insert(qlog, {title="Abandoned", id=2}); table.insert(qlog, {title="Msg", id=5})
ev(f,"QUEST_LOG_UPDATE")
local abNow = QuestMobTrackerDB.quests.Abandoned
check("the abandoned quest's old session comes back", abNow == ab and abNow.active and abNow.mobs.Wolf.kills == 3
  and abNow.elapsed >= 100 and histFind("Abandoned") == nil and sawLine("Picked up 'Abandoned' again: carrying on from"))
check("a quest turned in before starts afresh", QuestMobTrackerDB.quests.Msg ~= histFind("Msg")
  and not QuestMobTrackerDB.quests.Msg.turnedIn and QuestMobTrackerDB.quests.Msg.elapsed == 0)
-- picked up again before this was in: the new session, with nothing counted yet, gives way to the old one
local lg = {title="Legacy", active=false, elapsed=50, idle=0, mobs={Bear={kills=2,xp=0,copper=0,drops=0,items=0}}, members={Bear=true},
  objectives={}, dropGUIDs={}, totalXP=0, totalCopper=0}
hist[#hist + 1] = lg
local fresh = {title="Legacy", active=true, elapsed=30, idle=5, mobs={}, members={}, objectives={}, dropGUIDs={}, totalXP=0, totalCopper=0}
QuestMobTrackerDB.quests.Legacy = fresh
table.insert(qlog, {title="Legacy", id=21}); ev(f,"QUEST_LOG_UPDATE")
check("a session started before resuming existed gives way to the abandoned one",
  QuestMobTrackerDB.quests.Legacy == lg and lg.elapsed >= 80 and lg.mobs.Bear.kills == 2 and histFind("Legacy") == nil)
check("the message says how to start over", sawLine("/qmt fresh to start over."))
ns.picked = abNow; SlashCmdList.QMT("fresh")
local abFresh = QuestMobTrackerDB.quests.Abandoned
check("/qmt fresh starts the shown quest from zero", abFresh ~= ab and abFresh.elapsed == 0 and next(abFresh.mobs) == nil
  and histFind("Abandoned") == ab and sawLine("'Abandoned' starts over from zero."))
ev(f,"QUEST_LOG_UPDATE")
check("and the old session doesn't come back on the next scan", QuestMobTrackerDB.quests.Abandoned == abFresh)
-- with "Resume abandoned quests" off, picking a quest up again starts fresh
QuestMobTrackerDB.resumeAbandoned = false
for i, q in ipairs(qlog) do if q.title == "Legacy" then table.remove(qlog, i) break end end
ev(f,"QUEST_LOG_UPDATE")
table.insert(qlog, {title="Legacy", id=21}); ev(f,"QUEST_LOG_UPDATE")
check("with the setting off, an abandoned quest starts fresh", QuestMobTrackerDB.quests.Legacy ~= lg
  and QuestMobTrackerDB.quests.Legacy.elapsed == 0)
QuestMobTrackerDB.resumeAbandoned = nil
for _, t in ipairs({"Abandoned", "Msg", "Legacy"}) do
  for i, q in ipairs(qlog) do if q.title == t then table.remove(qlog, i) break end end
end
ev(f,"QUEST_LOG_UPDATE"); t0=t0+20

print("== fishing: the catch goes to the quest's fishing location, not the bobber")
qlog={{title="Nat Pagle",id=50}}
C_QuestLog.GetQuestObjectives=function(id) if id==50 then return {{type="item",text="Feralas Ahi: 0/1"},{type="item",text="Misty Reed Mahi Mahi: 0/1"}} end return {} end
ev(f,"QUEST_LOG_UPDATE")
slots={{g="GameObject-0-1-1-1-35591-0000F",link="|cffffffff|Hitem:200::::::::|h[Feralas Ahi]|h|r"}}
target={exists=false}
ev(f,"LOOT_READY"); ev(f,"LOOT_OPENED")
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:200::::::::|h[Feralas Ahi]|h|r.")
ev(f,"LOOT_CLOSED")
local nat=QuestMobTrackerDB.quests["Nat Pagle"]
local loc=nat and nat.mobs["Feralas Ahi Fishing Location"]
check("a fished catch goes to its fishing location", loc and loc.items==1 and loc.drops==1 and nat.isObject["Feralas Ahi Fishing Location"])
print("== fishing: a junk catch counts as a catch at the spot in the zone you're in")
C_Map={GetBestMapForUnit=function() return 2 end, GetPlayerMapPosition=function() return {GetXY=function() return 0.2,0.2 end} end}
slots={{g="GameObject-0-1-1-1-35591-00010",link="|cffffffff|Hitem:300::::::::|h[Raw Mithril Head Trout]|h|r"}}
ev(f,"LOOT_READY"); ev(f,"LOOT_OPENED")
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:300::::::::|h[Raw Mithril Head Trout]|h|r.")
ev(f,"LOOT_CLOSED")
local mahi=nat.mobs["Misty Reed Mahi Mahi Fishing Location"]
check("junk catch counts once at the zone's spot", mahi and mahi.kills==1 and mahi.items==0 and mahi.loot and mahi.loot["Raw Mithril Head Trout"] and loc.kills==0)

print("== items that aren't looted: bought, crafted, taken from the mail")
local timers={}
C_Timer.After=function(_,fn) timers[#timers+1]=fn end
local function flush() local t=timers; timers={}; for _,fn in ipairs(t) do fn() end end
ev(f,"LOOT_CLOSED"); flush()   -- the loot window's source is forgotten after it closes
t0=t0+200
local have=0
qlog={{title="Key Ingredients",id=60}}
C_QuestLog.GetQuestObjectives=function(id) if id==60 then return {{type="item",text="Thick Leather: "..have.."/6"}} end return {} end
ev(f,"QUEST_LOG_UPDATE")
local ki=QuestMobTrackerDB.quests["Key Ingredients"]
local leather="|cffffffff|Hitem:400::::::::|h[Thick Leather]|h|r"
ev(f,"MERCHANT_SHOW"); ev(f,"CHAT_MSG_LOOT","You receive item: "..leather..".")
have=1; ev(f,"QUEST_LOG_UPDATE"); ev(f,"MERCHANT_CLOSED"); t0=t0+10; flush()
ev(f,"CHAT_MSG_LOOT","You create: "..leather..".")
have=2; ev(f,"QUEST_LOG_UPDATE"); t0=t0+10; flush()
ev(f,"MAIL_SHOW"); have=4; ev(f,"QUEST_LOG_UPDATE"); t0=t0+1; flush()
-- an auction win taken from the mail, as a stack with its own loot line: counted once, at its full size
ev(f,"CHAT_MSG_LOOT","You receive item: "..leather.."x3."); have=7; ev(f,"QUEST_LOG_UPDATE"); t0=t0+1; flush()
ev(f,"MAIL_CLOSED")
t0=t0+10
local v, c, mb = ki.mobs.Vendor, ki.mobs.Crafted, ki.mobs.Mailbox
check("a bought item counts for the vendor", v and v.items==1 and ki.other.Vendor)
check("a crafted item counts as crafted", c and c.items==1 and ki.other.Crafted)
check("items taken from the mail count for the mailbox", mb and mb.items==5)
check("a stack's loot line counts the whole stack", mb and mb.drops==2 and mb.loot["Thick Leather"].count==5)
check("no unknown source", not ki.mobs["Unknown source"])

print("== the quest focused in the game's tracker stays on show while another quest is busy")
qlog={{title="Focused",id=80},{title="Busy",id=81}}
C_QuestLog.GetQuestObjectives=function() return {{type="monster",text="Mob Alpha slain: 0/5"}} end
ev(f,"QUEST_LOG_UPDATE")
local fq, bq = QuestMobTrackerDB.quests.Focused, QuestMobTrackerDB.quests.Busy
local function tick(n) for _=1,n do t0=t0+1; f._s.OnUpdate(f,1) end end
C_SuperTrack={GetSuperTrackedQuestID=function() return 80 end}
bq.started=true; bq.lastActive=t0+5; tick(5)
local fe, be = fq.elapsed, bq.elapsed
tick(3)
check("a focused quest isn't switched away from", fq.elapsed > fe and bq.elapsed == be)
C_SuperTrack=nil; tick(3)
check("without a focus the busy quest shows", bq.elapsed > be)

print("== /qmt zone switches Questie's 'Only Show Quests In Current Zone'")
SlashCmdList.QMT("zone")
check("without Questie's settings it says so", sawLine("Needs Questie."))
Questie.db={profile={trackerShowOnlyCurrentZoneQuests=false}}
function GetRealZoneText() return "Feralas" end
local entries={{title="Feralas",isHeader=true},{title="Woodpaw",questID=70},{title="Ogres",questID=71},
               {title="Badlands",isHeader=true},{title="Reagent Run",questID=72},
               {title="Thousand Needles",isHeader=true},{title="Mobs in Feralas",questID=73},{title="Done in Feralas",questID=74}}
-- 73: filed elsewhere, but an open objective's mobs are in Feralas (357); 74: its Feralas objective is finished
activeQuests={[73]={quest={zoneOrSort=400,Objectives={{Completed=false,spawnList={{Spawns={[357]={{1,1}}}}}}}}},
              [74]={quest={zoneOrSort=400,Objectives={{Completed=true,spawnList={{Spawns={[357]={{1,1}}}}}}}}}}
local watched={[71]=true}
C_QuestLog.GetNumQuestLogEntries=function() return #entries end
C_QuestLog.GetInfo=function(i) return entries[i] end
C_QuestLog.GetQuestWatchType=function(id) return watched[id] and 0 or nil end
C_QuestLog.AddQuestWatch=function(id) watched[id]=true end
C_QuestLog.RemoveQuestWatch=function(id) watched[id]=nil end
SlashCmdList.QMT("zone")
check("/qmt zone turns it on", Questie.db.profile.trackerShowOnlyCurrentZoneQuests == true and sawLine("only quests in your current zone"))
ev(f,"ZONE_CHANGED_NEW_AREA")
check("quests aren't tracked unless that option is on", not watched[70])
QuestMobTrackerDB.trackZoneQuests = true; ev(f,"ZONE_CHANGED_NEW_AREA")
check("this zone's quests get tracked, other zones' are left alone", watched[70] and watched[71] and not watched[72])
check("another zone's quest with open work here is tracked", watched[73])
check("one whose work here is done is not", not watched[74])
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("entering another zone tracks its quests", watched[72])
check("leaving a zone untracks the quests it tracked", not watched[70] and not watched[73])
check("a quest you tracked yourself stays tracked", watched[71])
print("== the focused quest stays tracked on the way to its zone")
C_SuperTrack={GetSuperTrackedQuestID=function() return 72 end}
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("the focused quest isn't untracked when you leave its zone", watched[72])
C_SuperTrack=nil
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("once it isn't focused it's untracked as usual", not watched[72])
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
print("== the game's limit on tracked quests")
local cap, tries = 3, 0
local function nWatched() local n=0; for _ in pairs(watched) do n=n+1 end return n end
C_QuestLog.GetNumQuestWatches=nWatched
C_QuestLog.AddQuestWatch=function(id) tries=tries+1; if nWatched() < cap then watched[id]=true end end
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("the last zone's quests are untracked before this zone's are added", watched[70] and watched[73] and not watched[72])
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
-- other zones' quests tracked by hand fill the list: Reagent Run (level 40) and Done in Feralas (level 30)
entries[5].level=40; entries[8].level=30
QuestMobTrackerDB.autoTracked[72]=nil; watched[74]=true; cap=4
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("a full list makes room for this zone's quests", watched[70] and watched[73])
check("by untracking the lowest-level quest elsewhere, only as many as needed", not watched[74] and watched[72])
check("and says which", sawLine("Untracked to make room for this zone's quests: Done in Feralas (30)."))
-- nothing left to untrack (the only other zone's quest is focused): stop after one try, and don't keep trying
C_SuperTrack={GetSuperTrackedQuestID=function() return 72 end}
watched[73]=nil; cap=3; tries=0
ev(f,"QUEST_LOG_UPDATE"); flush()
check("the focused quest is never untracked for room", watched[72] and not watched[73] and tries == 1)
check("says how many didn't fit", sawLine("1 of this zone's quests couldn't be tracked"))
ev(f,"QUEST_LOG_UPDATE"); flush()
check("once the limit is known it doesn't try again", tries == 1)
C_SuperTrack=nil; C_QuestLog.GetNumQuestWatches=nil; entries[5].level=nil; entries[8].level=nil
C_QuestLog.AddQuestWatch=function(id) watched[id]=true end
watched[74]=nil; watched[72]=nil; QuestMobTrackerDB.autoTracked[72]=nil
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
print("== 'Untrack quests from other zones'")
watched[74]=true   -- another zone's quest, tracked by hand
C_SuperTrack={GetSuperTrackedQuestID=function() return 72 end}
QuestMobTrackerDB.untrackOtherZones=true
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("other zones' quests are untracked on arrival, even ones tracked by hand", not watched[74])
check("this zone's quests stay or get tracked", watched[70] and watched[71] and watched[73])
check("the focused quest stays", watched[72])
check("and it says how many", sawLine("Untracked 1 quest from other zones."))
watched[74]=true; ev(f,"QUEST_WATCH_LIST_CHANGED"); ev(f,"QUEST_LOG_UPDATE"); flush()
check("a quest tracked by hand afterwards stays during the visit", watched[74])
QuestMobTrackerDB.untrackOtherZones=nil; C_SuperTrack=nil; watched[74]=nil
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
print("== /qmt turnins: a turn-in run around the world")
check("before: yours and the zone's quests tracked, Questie on this zone", watched[71] and watched[72] and not watched[73]
  and Questie.db.profile.trackerShowOnlyCurrentZoneQuests == true)
SlashCmdList.QMT("turnins")
check("with nothing complete it says so and doesn't start", sawLine("No completed quests in your log") and not QuestMobTrackerDB.turnInRun)
C_QuestLog.IsComplete=function(id) return id==73 or id==74 end
cap=1; C_QuestLog.GetNumQuestWatches=nWatched
C_QuestLog.AddQuestWatch=function(id) if nWatched() < cap then watched[id]=true end end
Questie.db.char={collapsedZones={Hinterlands=true}}
SlashCmdList.QMT("turnins")
check("a collapsed Questie header with a hand-in is opened", Questie.db.char.collapsedZones.Hinterlands == nil)
check("quests in progress are untracked, from every zone", not watched[70] and not watched[71] and not watched[72])
check("completed ones are tracked, as many as the game allows", watched[73] and not watched[74])
check("it says what it did", sawLine("Turn-in run: tracking 1 completed quest, untracked 2 in progress")
  and sawLine("1 more couldn't be tracked"))
check("Questie shows quests from every zone", Questie.db.profile.trackerShowOnlyCurrentZoneQuests == false)
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("zone tracking waits during the run", not watched[70] and not watched[71])
local e7=table.remove(entries,7); watched[73]=nil; ev(f,"QUEST_LOG_UPDATE"); flush()   -- Mobs in Feralas handed in
check("a hand-in makes room for the next one", watched[74])
watched[70]=true; ev(f,"QUEST_LOG_UPDATE"); flush()   -- the game tracks a quest again on progress
check("a quest in progress tracked again during the run is untracked", not watched[70])
QuestMobTrackerDB.runLetTrack=true; watched[70]=true; ev(f,"QUEST_LOG_UPDATE"); flush()
check("with the setting off, it stays tracked", watched[70])
QuestMobTrackerDB.runLetTrack=nil; watched[70]=nil
cap=10; C_SuperTrack={GetSuperTrackedQuestID=function() return 72 end}; ev(f,"QUEST_LOG_UPDATE"); flush()
check("a quest you focus during the run is tracked", watched[72])
watched[72]=true; ev(f,"QUEST_LOG_UPDATE"); flush()
check("and stays tracked", watched[72])
C_SuperTrack=nil
cap=10; local e8=table.remove(entries,7); watched[74]=nil; ev(f,"QUEST_LOG_UPDATE"); flush()   -- Done in Feralas handed in
check("it ends by itself once nothing is left to hand in", not QuestMobTrackerDB.turnInRun and sawLine("Turn-in run done"))
check("your quests are tracked again, and the zone's", watched[71] and watched[70])
check("Questie's zone filter is back", Questie.db.profile.trackerShowOnlyCurrentZoneQuests == true)
check("and the header it opened is collapsed again", Questie.db.char.collapsedZones.Hinterlands == true)
Questie.db.char=nil
print("== stopping a turn-in run by hand")
entries[7]=e7; entries[8]=e8; cap=10; ev(f,"QUEST_LOG_UPDATE"); flush()
local before={}; for id in pairs(watched) do before[id]=true end
SlashCmdList.QMT("turnins"); SlashCmdList.QMT("turnins")
check("it says so", sawLine("Turn-in run stopped."))
local same=true; for id in pairs(before) do if not watched[id] then same=false end end
check("the quests tracked before are tracked again", same and not QuestMobTrackerDB.turnInRun)
print("== a turn-in run with Questie's tracker listing quests the game doesn't watch")
-- Questie's "auto track" lists every quest you haven't untracked in Questie, past the game's limit too
local qLoader, qSavedChar = QuestieLoader, Questie.db.char
local inQLog = {[70]=true,[71]=true,[72]=true,[73]=true,[74]=true}
local QT = {}
function QT.IsTrackedByQuestie(id) return inQLog[id] and not Questie.db.char.AutoUntrackedQuests[id] or false end
function QT:UntrackQuestId(id) Questie.db.char.AutoUntrackedQuests[id] = true end
function QT:Update() end
QuestieLoader = {ImportModule=function(self, m) if m=="QuestieTracker" then return QT end return qLoader:ImportModule(m) end}
Questie.db.profile.trackerEnabled, Questie.db.profile.autoTrackQuests = true, true
Questie.db.char = {AutoUntrackedQuests={[73]=true,[74]=true}, collapsedZones={}}
for id in pairs(watched) do watched[id] = nil end
watched[70] = true; cap = 1   -- the game watches one quest; Questie lists the rest
SlashCmdList.QMT("turnins")
local au = Questie.db.char.AutoUntrackedQuests
check("quests in progress only Questie lists are untracked in Questie too", au[71] and au[72] and not watched[70])
check("a completed quest past the game's limit is listed in Questie", watched[73] and not watched[74] and not au[74])
au[71] = nil; ev(f,"QUEST_LOG_UPDATE"); flush()   -- Questie lists a quest again on progress
check("one Questie lists again during the run is untracked again", au[71])
cap = 1; SlashCmdList.QMT("turnins")
check("after the run the quests come back: in the game's tracker or Questie's", watched[70] and not au[71] and not au[72])
check("and the run's hand-ins are untracked again", not watched[73] and au[74])
QuestieLoader, Questie.db.char = qLoader, qSavedChar
Questie.db.profile.trackerEnabled, Questie.db.profile.autoTrackQuests = nil, nil
for id in pairs(watched) do watched[id] = nil end
for id in pairs(before) do watched[id] = true end
cap = 10
print("== the minimap button's right-click menu")
local mm; for _,fr in ipairs(frames) do if rawget(fr,'_s') and rawget(fr,'_s').OnDragStart and rawget(fr,'_s').OnClick then mm=fr end end
local items
local function root() local r={}; function r:CreateTitle(t) items[#items+1]={text=t} end
  function r:CreateCheckbox(t,get,set) local it={text=t,fn=set,get=get,enabled=true}; items[#items+1]=it
    return {SetEnabled=function(_,v) it.enabled=v end} end
  function r:CreateButton(t,fn) local it={text=t,fn=fn,enabled=true}; items[#items+1]=it
    return {SetEnabled=function(_,v) it.enabled=v end} end
  function r:CreateDivider() end; return r end
local function menu() items={}; mm._s.OnClick(mm,"RightButton"); return items end
local function find(prefix) for _,it in ipairs(items) do if it.text:sub(1,#prefix)==prefix then return it end end end
MenuUtil={CreateContextMenu=function(owner,gen) gen(owner,root()) end}
menu()
local start=find("Completed Only")
check("it offers Completed Only as a checkbox, with how many quests to hand in", start and start.get
  and start.text:find("(2 to hand in)",1,true) and start.enabled and not start.get())
check("and settings", find("Settings") ~= nil)
start.fn()
check("which starts a turn-in run", QuestMobTrackerDB.turnInRun ~= nil)
menu()
local stop=find("Completed Only")
check("while a run is on it's ticked", stop ~= nil and stop.get())
stop.fn()
check("which stops it", QuestMobTrackerDB.turnInRun == nil)
MenuUtil=nil
C_QuestLog.IsComplete=function() return false end; C_QuestLog.GetNumQuestWatches=nil
C_QuestLog.AddQuestWatch=function(id) watched[id]=true end
watched[73]=nil; watched[74]=nil
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
print("== /qmt focus with a quest id")
local sset; local savedST=C_SuperTrack
C_SuperTrack={GetSuperTrackedQuestID=function() return sset or 0 end, SetSuperTrackedQuestID=function(id) sset=id end}
SlashCmdList.QMT("focus 71")
check("/qmt focus <id> locks on that quest's title", QuestMobTrackerDB.focus == "Ogres" and sawLine("Focused 'Ogres' (quest 71)."))
check("and focuses it in the game too", sset == 71)
SlashCmdList.QMT("focus 9999")
check("an id not in the log says so and keeps the lock", QuestMobTrackerDB.focus == "Ogres" and sawLine("Quest 9999") and sawLine("isn't in your log."))
sset=nil; SlashCmdList.QMT("focus ogr")
check("/qmt focus <name> focuses the quest it matches in the game too", sset == 71)
C_SuperTrack=savedST
SlashCmdList.QMT("focus")
check("/qmt focus alone unlocks", QuestMobTrackerDB.focus == nil and sawLine("Auto-picking the quest you're working on."))
print("== pinned quests")
SlashCmdList.QMT("pin Woodpaw")
check("/qmt pin <quest> pins it and tracks it in another zone", QuestMobTrackerDB.pinned[70] == "Woodpaw" and watched[70]
  and sawLine("Pinned 'Woodpaw'."))
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("leaving its zone doesn't untrack it", watched[70] and not watched[73])
QuestMobTrackerDB.untrackOtherZones=true
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("nor does 'Untrack quests from other zones'", watched[70])
QuestMobTrackerDB.untrackOtherZones=nil
watched[70]=nil; ev(f,"QUEST_LOG_UPDATE"); flush()
check("untracked some other way, it's tracked again", watched[70])
C_QuestLog.IsComplete=function(id) return id==72 end
SlashCmdList.QMT("turnins")
check("a turn-in run leaves it tracked", QuestMobTrackerDB.turnInRun and watched[70] and watched[72])
SlashCmdList.QMT("turnins")
check("and doesn't untrack it at the end", watched[70])
C_QuestLog.IsComplete=function() return false end
-- turned in: the pin waits for the next quest of the chain, which Questie's data names
local pinLoader = QuestieLoader
QuestieLoader = {ImportModule=function(self, m)
  if m=="QuestieDB" then return {QueryQuestSingle=function(id, k) if id==76 and k=="preQuestSingle" then return {70} end end} end
  return pinLoader:ImportModule(m) end}
local woodpaw = table.remove(entries, 2); watched[70]=nil
ev(f,"QUEST_LOG_UPDATE"); flush()
SlashCmdList.QMT("pin list")
check("once it leaves the log it waits for the next quest", QuestMobTrackerDB.pinned[70] and sawLine("Woodpaw (left your log: waiting"))
table.insert(entries, 2, {title="Woodpaw Den", questID=76})
ev(f,"QUEST_LOG_UPDATE"); flush()
check("the next quest of the chain gets the pin and is tracked", QuestMobTrackerDB.pinned[76] and not QuestMobTrackerDB.pinned[70]
  and watched[76] and sawLine("Pinned 'Woodpaw Den', next in the chain."))
SlashCmdList.QMT("pin Woodpaw Den")
check("/qmt pin again unpins it", not QuestMobTrackerDB.pinned[76] and sawLine("Unpinned 'Woodpaw Den'."))
SlashCmdList.QMT("pin Woodpaw"); SlashCmdList.QMT("pin clear")
check("/qmt pin clear unpins every quest", next(QuestMobTrackerDB.pinned) == nil)
entries[2] = woodpaw; QuestieLoader = pinLoader; watched[76]=nil; watched[70]=nil
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
print("== tracking the zone's quests without Questie")
local savedQuestie, savedLoader = Questie, QuestieLoader
Questie, QuestieLoader = nil, nil
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("without Questie the zone's quests are tracked", watched[70] and not watched[72])
check("without Questie's data a quest filed elsewhere is left alone", not watched[73])
Questie, QuestieLoader = savedQuestie, savedLoader
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
print("== in a zone with none of your quests, like a city, Questie shows them all")
local qp = Questie.db.profile
GetRealZoneText=function() return "Orgrimmar" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("a zone without quests shows them all", qp.trackerShowOnlyCurrentZoneQuests == false and QuestMobTrackerDB.zoneOnlyPaused)
GetRealZoneText=function() return "Feralas" end; ev(f,"ZONE_CHANGED_NEW_AREA")
check("the next zone with quests filters again", qp.trackerShowOnlyCurrentZoneQuests == true and not QuestMobTrackerDB.zoneOnlyPaused)
GetRealZoneText=function() return "Orgrimmar" end; ev(f,"ZONE_CHANGED_NEW_AREA")
table.insert(entries,{title="Orgrimmar",isHeader=true}); table.insert(entries,{title="Hidden Enemies",questID=75})
ev(f,"QUEST_LOG_UPDATE"); flush()
check("picking up a quest in the city filters again", qp.trackerShowOnlyCurrentZoneQuests == true and watched[75])
table.remove(entries); table.remove(entries); watched[75]=nil
ev(f,"QUEST_LOG_UPDATE"); flush()
check("handing it in shows them all again", qp.trackerShowOnlyCurrentZoneQuests == false)
QuestMobTrackerDB.pauseInTown = false; ev(f,"ZONE_CHANGED_NEW_AREA")
check("with 'show all quests in towns' off, the city filters too", qp.trackerShowOnlyCurrentZoneQuests == true and not QuestMobTrackerDB.zoneOnlyPaused)
QuestMobTrackerDB.pauseInTown = true; ev(f,"ZONE_CHANGED_NEW_AREA")
check("and back on, the city shows them all", qp.trackerShowOnlyCurrentZoneQuests == false)
SlashCmdList.QMT("zone")
check("/qmt zone turns it off while paused", qp.trackerShowOnlyCurrentZoneQuests == false and not QuestMobTrackerDB.zoneOnlyPaused)
SlashCmdList.QMT("zone")
check("turning it on in the city says why all quests show", sawLine("None of your tracked quests are here"))
GetRealZoneText=function() return "Badlands" end; ev(f,"ZONE_CHANGED_NEW_AREA")
SlashCmdList.QMT("zonedebug")
check("/qmt zonedebug lists the zone's quests", sawLine("Zone: Badlands") and sawLine("Reagent Run [72]"))
SlashCmdList.QMT("zone")
check("/qmt zone turns it off again", Questie.db.profile.trackerShowOnlyCurrentZoneQuests == false)
Questie.db.profile.trackerShowOnlyCurrentZoneQuests = true

print("== reputation in the XP bar tooltip is coloured by standing")
local facs={{"Gadgetzan",5},{"Bloodsail Buccaneers",1},{"Durotar Supply and Logistics",4}}
GetNumFactions=function() return #facs end
GetFactionInfo=function(i) return facs[i][1],"",facs[i][2] end
IsShiftKeyDown=function() return false end
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Gadgetzan increased by 250.")
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Bloodsail Buccaneers decreased by 25.")
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Durotar Supply and Logistics increased by 75.")
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Mystery Faction increased by 10.")
local tip={}
GameTooltip.AddDoubleLine=function(self,l,r,lr,lg,lb,rr,rg,rb) tip[l]={r,lr,lg,lb,rr,rg,rb} end
for _,fr in ipairs(frames) do
  local s=rawget(fr,'_s'); if s and s.OnEnter then pc(s.OnEnter, fr) end
  if tip["Gadgetzan"] then break end
end
local function col(name,r,g,b) local t=tip[name]; return t and t[2]==r and t[3]==g and t[4]==b and t[5]==r and t[6]==g and t[7]==b end
check("a friendly faction's gain is green", tip["Gadgetzan"] and tip["Gadgetzan"][1]=="+250" and col("Gadgetzan",0,0.6,0.1))
check("a hated faction's loss is red", tip["Bloodsail Buccaneers"] and tip["Bloodsail Buccaneers"][1]=="-25" and col("Bloodsail Buccaneers",0.8,0.3,0.22))
check("a neutral faction is yellow", col("Durotar Supply and Logistics",0.9,0.7,0))
check("a faction without a known standing stays grey", tip["Mystery Faction"] and tip["Mystery Faction"][2]==0.7)
print("== a quest's required source item (the drop that summons the boss) brings in the mobs that drop it")
C_QuestLog.GetNumQuestLogEntries=function() return 1 end
C_QuestLog.GetInfo=function(i) return {title="The Star, the Hand and the Heart",questID=95,isHeader=false} end
C_QuestLog.IsComplete=function() return false end
C_QuestLog.GetQuestObjectives=function() return {{type="item",text="Hand of Dagun: 0/1"}} end
ev(f,"QUEST_LOG_UPDATE"); flush()
local sh=QuestMobTrackerDB.quests["The Star, the Hand and the Heart"]
check("the mob that drops the summoning item is one of the quest's", sh and sh.known and sh.known["Mirefin Oracle"] and sh.known["Dagun the Ravenous"])
slots={{g="Creature-0-1-1-1-333-0000K",link="|cffffffff|Hitem:700::::::::|h[Enchanted Sea Kelp]|h|r"}}
ev(f,"LOOT_READY"); ev(f,"LOOT_OPENED")
ev(f,"CHAT_MSG_LOOT","You receive loot: |cffffffff|Hitem:700::::::::|h[Enchanted Sea Kelp]|h|r.")
ev(f,"LOOT_CLOSED"); t0=t0+5
local mo=sh.mobs["Mirefin Oracle"]
check("its drop of the summoning item counts", mo and mo.drops==1 and mo.items==1 and sh.latest and sh.latest.item=="Enchanted Sea Kelp")
sh.knownV=nil; sh.known={["Dagun the Ravenous"]=true}
ev(f,"QUEST_LOG_UPDATE")
check("a quest saved before this picks up the new sources", sh.known["Mirefin Oracle"] and sh.knownV==4)
check("and the mobs Questie names in an extra objective", sh.known["Diseased Flayer"])
check("a creature only the main objective names is marked objective-only", sh.objectiveOnly and sh.objectiveOnly["Darrowshire Spirit"]
  and not sh.objectiveOnly["Diseased Flayer"] and not sh.objectiveOnly["Dagun the Ravenous"])
local goldT = {}
for i, r in ipairs(ns.ui.rows) do r.cols.gold.SetText = function(_, t) goldT[i] = t end end
local function goldOf(name) ns.Refresh(); for i, r in ipairs(ns.ui.rows) do if r.srcName == name then return goldT[i] end end end
check("its row says objective in place of numbers", (goldOf("Darrowshire Spirit") or ""):find("objective", 1, true)
  and not (goldOf("Diseased Flayer") or "objective"):find("objective", 1, true))
sh.mobs["Darrowshire Spirit"] = {kills=1, drops=0, items=0, xp=10, copper=0}
check("and goes back to numbers once it has a kill", not (goldOf("Darrowshire Spirit") or "objective"):find("objective", 1, true))
sh.mobs["Darrowshire Spirit"] = nil

print("== hovering a quest's part of the XP bar shows that quest, Alt-click focuses it")
QuestMobTrackerDB.focus=nil
local log2={{title="Tanaris",isHeader=true},{title="Wastewander Justice",questID=90},{title="Water Pouch Bounty",questID=91}}
C_QuestLog.GetNumQuestLogEntries=function() return #log2 end
C_QuestLog.GetInfo=function(i) return log2[i] end
C_QuestLog.IsComplete=function(id) return id==90 or id==91 end
C_QuestLog.GetQuestObjectives=function(id) return {{type="monster",text="Wastewander Bandit slain: 10/10"}} end
GetQuestLogRewardXP=function(id) return id==90 and 200 or 300 end
local superSet
C_SuperTrack={GetSuperTrackedQuestID=function() return superSet or 0 end, SetSuperTrackedQuestID=function(id) superSet=id end}
ev(f,"QUEST_LOG_UPDATE"); flush()
ev(f,"PLAYER_TARGET_CHANGED")   -- redraw the window with the new log
local bar
for _,fr in ipairs(frames) do if rawget(fr,'segs') then bar=fr end end
local segs=bar and rawget(bar,'segs')
check("the bar knows each completed quest's part", segs and #segs==2 and segs[1].title=="Wastewander Justice" and segs[2].title=="Water Pouch Bounty")
local cx=0
GetCursorPosition=function() return cx,0 end
bar.GetLeft=function() return 100 end
bar.GetEffectiveScale=function() return 1 end
local tipLines={}
GameTooltip.AddLine=function(self,l) tipLines[#tipLines+1]=l end
local function tipHas(text) for _,l in ipairs(tipLines) do if tostring(l):find(text,1,true) then return true end end end
local alt,shiftDown=false,false
IsAltKeyDown=function() return alt end
local realShift=IsShiftKeyDown; IsShiftKeyDown=function() return shiftDown end
C_QuestLog.GetLogIndexForQuestID=function(id) return (id==90 or id==91) and 3 or nil end
GetQuestLogQuestText=function(i) if i==3 then return "Bandits stole our water pouches."..string.char(10,10).."Get them back from the Wastewander camps.", "Collect 10." end end
cx=100+(segs[2].x0+segs[2].x1)/2
pc(bar._s.OnEnter, bar)
check("hovering shows the quest under the cursor, no Alt needed", tipHas("Water Pouch Bounty") and tipHas("Complete, ready to hand in") and tipHas("Alt-click to focus"))
tipLines={}; cx=100+(segs[1].x0+segs[1].x1)/2; pc(bar._s.OnUpdate, bar)
check("it shows the quest's description, on one paragraph", tipHas("Bandits stole our water pouches. Get them back from the Wastewander camps."))
check("moving to another part switches the tooltip", tipHas("Wastewander Justice") and not tipHas("Water Pouch Bounty"))
alt=false; pc(bar._s.OnMouseUp, bar, "LeftButton")
check("a plain click doesn't focus", superSet==nil)
local other
for _,g in ipairs(segs) do if not g.shown then other=g end end
cx=100+(other.x0+other.x1)/2
alt=true; pc(bar._s.OnMouseUp, bar, "LeftButton")
check("Alt-click focuses that quest in the game's tracker", superSet==(other.title=="Wastewander Justice" and 90 or 91))
local clicked=superSet
pc(bar._s.OnMouseUp, bar, "LeftButton")
segs=rawget(bar,'segs')
local shownSeg
for _,g in ipairs(segs) do if g.shown then shownSeg=g end end
check("the clicked quest is now the one shown", shownSeg and shownSeg.title==other.title)
print("== with Questie's focus API (12.21.0), Alt-click focuses in Questie")
local savedAPI, savedChar = Questie.API, Questie.db.char
Questie.db.char = Questie.db.char or {}
local qFocus, qCleared, qCan = nil, false, true
Questie.API = {isReady=true,
  SetFocusQuest=function(id) if not qCan then return false end qFocus=id; superSet=id; Questie.db.char.TrackerFocus=id; return true end,
  ClearFocusQuest=function() qCleared=true; Questie.db.char.TrackerFocus=nil; return true end}
local function segBy(shown) for _,g in ipairs(rawget(bar,'segs')) do if (g.shown and true or false)==shown then return g end end end
local fseg = segBy(false); cx=100+(fseg.x0+fseg.x1)/2
pc(bar._s.OnMouseUp, bar, "LeftButton")
check("Alt-click focuses through Questie's API", qFocus==fseg.questId and superSet==fseg.questId)
ns.Refresh(); local nowShown = segBy(true); cx=100+(nowShown.x0+nowShown.x1)/2
tipLines={}; pc(bar._s.OnUpdate, bar)
check("the focused quest's part offers to unfocus it", tipHas("Alt-click to unfocus it in Questie"))
pc(bar._s.OnMouseUp, bar, "LeftButton")
check("Alt-click on it again unfocuses it in Questie", qCleared and Questie.db.char.TrackerFocus==nil)
qCan=false; superSet=nil; ns.Refresh()
local t2 = segBy(false); cx=100+(t2.x0+t2.x1)/2
pc(bar._s.OnMouseUp, bar, "LeftButton")
check("a quest Questie can't focus gets the game's focus instead", superSet==t2.questId and qFocus~=t2.questId)
print("== the game's focus set somewhere else reaches Questie")
qCan=true; qFocus=nil; Questie.db.char.TrackerFocus=nil; t0=t0+5
superSet=fseg.questId; ev(f,"SUPER_TRACKING_CHANGED"); flush()
check("focusing a quest in another addon focuses it in Questie", qFocus==fseg.questId)
qCleared=false; superSet=nil; ev(f,"SUPER_TRACKING_CHANGED"); flush()
check("and unfocusing it there unfocuses it in Questie", qCleared and Questie.db.char.TrackerFocus==nil)
qFocus=nil; superSet=t2.questId; ev(f,"SUPER_TRACKING_CHANGED"); ev(f,"QUEST_ACCEPTED"); flush()
check("the focus the game gives a quest you just accepted isn't passed on", qFocus==nil)
t0=t0+5; local savedProfile=Questie.db.profile; Questie.db.profile={trackerFollowSuperTracking=true}
superSet=fseg.questId; ev(f,"SUPER_TRACKING_CHANGED"); flush()
check("nor anything when Questie follows the game's focus itself", qFocus==nil)
Questie.db.profile=savedProfile
Questie.API, Questie.db.char = savedAPI, savedChar
superSet=clicked; ns.Refresh()
alt=false
tipLines={}; shiftDown=true; pc(bar._s.OnUpdate, bar)
check("Shift over a quest's part still shows the level tooltip", tipHas("progress"))
shiftDown=false
tipLines={}; cx=100+(segs[1].x0+segs[1].x1)/2; pc(bar._s.OnUpdate, bar)
tipLines={}; cx=100-5; pc(bar._s.OnUpdate, bar)
check("off the quest parts it's the level tooltip", tipHas("progress") and tipHas("Hover a quest's part"))
print("== tracked quests in progress get a part of the bar, coloured by progress")
table.insert(log2,{title="Thistleshrub Valley",questID=92})
table.insert(log2,{title="Gadgetzan Water Survey",questID=93})
table.insert(log2,{title="Untracked Errand",questID=94})
C_QuestLog.GetQuestObjectives=function(id)
  if id==92 then return {{type="monster",text="Thistleshrub Dew Collector slain: 0/8"}} end
  if id==93 then return {{type="item",text="Water Sample: 4/8"},{type="event",text="Survey the oasis",finished=false},{type="event",text="Visit the well",finished=true}} end
  if id==94 then return {{type="monster",text="Bandit slain: 2/8"}} end
  return {{type="monster",text="Wastewander Bandit slain: 10/10"}}
end
C_QuestLog.GetQuestWatchType=function(id) if id==92 or id==93 then return 0 end end
local texCols={}
bar.CreateTexture=function() local x=stub(); x.SetColorTexture=function(self,r,g,b) texCols[#texCols+1]={r,g,b} end; return x end
ev(f,"QUEST_LOG_UPDATE"); flush(); ev(f,"PLAYER_TARGET_CHANGED")
segs=rawget(bar,'segs')
local prog={}
for _,g in ipairs(segs) do if g.progress then prog[#prog+1]=g end end
check("each tracked quest in progress has a part, untracked ones don't", #prog==2 and prog[1].title=="Thistleshrub Valley" and prog[2].title=="Gadgetzan Water Survey")
C_QuestLog.GetQuestWatchType=function(id) if id==92 or id==93 or id==94 then return 0 end end
ev(f,"QUEST_WATCH_LIST_CHANGED"); flush(); ev(f,"PLAYER_TARGET_CHANGED")   -- tracked with no quest log event, as when a run ends
local w94=false; for _,p in ipairs(ns.inProgress) do if p.questId==94 then w94=p.watched end end
check("a quest tracked again goes to the level bar without a quest log update", w94)
C_QuestLog.GetQuestWatchType=function(id) if id==92 or id==93 then return 0 end end
ev(f,"QUEST_WATCH_LIST_CHANGED"); flush(); texCols={}; ev(f,"PLAYER_TARGET_CHANGED")
segs=rawget(bar,'segs'); prog={}
for _,g in ipairs(segs) do if g.progress then prog[#prog+1]=g end end
check("progress is the average of the objectives", prog[2] and math.abs(prog[2].frac-0.5)<1e-9 and prog[1].frac==0)
local function near(c,r,g,b) return c and math.abs(c[1]-r)<0.01 and math.abs(c[2]-g)<0.01 and math.abs(c[3]-b)<0.01 end
check("nothing done yet is grey", near(texCols[1],0.55,0.56,0.6))
check("half done is between orange and yellow", near(texCols[2],1,0.6067,0.1333))
tipLines={}; cx=100+(prog[2].x0+prog[2].x1)/2; pc(bar._s.OnUpdate, bar)
check("hovering it says how far along it is", tipHas("Gadgetzan Water Survey") and tipHas("In progress: 50% done"))
local function colOf(title)
  texCols={}; ev(f,"PLAYER_TARGET_CHANGED")
  segs=rawget(bar,'segs'); local k=0
  for _,g in ipairs(segs) do if g.progress then k=k+1; if g.title==title then return texCols[k], g end end end
end
superSet=93
local c93,g93=colOf("Gadgetzan Water Survey")
check("the shown quest in progress is a lighter shade of its colour", g93 and g93.shown and near(c93,1,0.7837,0.5233))
superSet=92
local c92,g92=colOf("Thistleshrub Valley")
check("the shown quest with nothing done is purple", g92 and g92.shown and near(c92,0.72,0.58,1))
print("== right-click a quest's part opens it in the quest log")
local selQ, openedMap
WOW_PROJECT_CAMELOT=99; WOW_PROJECT_ID=99
C_QuestLog.SetSelectedQuest=function(id) selQ=id end
GetQuestUiMapID=function(id) return 1446 end
C_Map={OpenWorldMap=function(m) openedMap=m end}
segs=rawget(bar,'segs')
local tq
for _,g in ipairs(segs) do if g.title=="Thistleshrub Valley" then tq=g end end
cx=100+(tq.x0+tq.x1)/2; alt=false
InCombatLockdown=function() return true end
pc(bar._s.OnMouseUp, bar, "RightButton")
check("not in combat", selQ==nil and sawLine("Can't open the quest log in combat"))
InCombatLockdown=function() return false end
pc(bar._s.OnMouseUp, bar, "RightButton")
check("right-click selects the quest and opens the map to it", selQ==92 and openedMap==1446)
check("right-click doesn't change focus", superSet==92)
selQ=nil
for _,g in ipairs(segs) do if g.title=="Water Pouch Bounty" then tq=g end end
cx=100+(tq.x0+tq.x1)/2
pc(bar._s.OnMouseUp, bar, "RightButton")
check("completed quests open too", selQ==91)
WOW_PROJECT_CAMELOT=nil; WOW_PROJECT_ID=nil; C_Map=nil; GetQuestUiMapID=nil; InCombatLockdown=nil
print("== at max level the bar shows the reputation watched as the experience bar")
local savedRep, savedLvl, savedMaxL, savedQL3, savedDL = C_Reputation, UnitLevel, GetMaxPlayerLevel, QuestieLoader, GameTooltip.AddDoubleLine
UnitLevel=function() return 60 end; GetMaxPlayerLevel=function() return 60 end
C_Reputation={GetWatchedFactionData=function() return {name="Argent Dawn", factionID=529, reaction=5,
  currentReactionThreshold=3000, nextReactionThreshold=9000, currentStanding=3964} end}
local repBy={[90]={{529,250}}, [91]={{529,75},{70,10}}, [92]={{529,500}}}
QuestieLoader={ImportModule=function(self,m)
  if m=="QuestieReputation" then return {GetReputationReward=function(id) return repBy[id] or {} end} end
  return savedQL3:ImportModule(m) end}
local curCol; rawget(bar,'cur').SetColorTexture=function(_,r,g,b) curCol={r,g,b} end
ev(f,"PLAYER_TARGET_CHANGED"); flush(); ev(f,"PLAYER_TARGET_CHANGED")
segs=rawget(bar,'segs')
local function segOf(t) for _,g in ipairs(segs) do if g.title==t then return g end end end
check("completed quests add the reputation they give the faction", ns.pendingXP==325 and segOf("Water Pouch Bounty") and segOf("Water Pouch Bounty").xp==75)
check("a tracked quest's part is its reputation, one with none has no part", segOf("Thistleshrub Valley") and segOf("Thistleshrub Valley").xp==500 and not segOf("Gadgetzan Water Survey"))
local bw=segOf("Wastewander Justice").x1-segOf("Wastewander Justice").x0
check("parts are sized against the standing's range", math.abs(segOf("Wastewander Justice").x0 - bw*964/250)<0.01)
check("the current part takes the standing's colour", curCol and math.abs(curCol[2]-0.6)<0.01 and curCol[1]<0.1)
local dl={}; GameTooltip.AddDoubleLine=function(self,a,b) dl[#dl+1]=tostring(a).." | "..tostring(b) end
local function dlHas(t) for _,l in ipairs(dl) do if l:find(t,1,true) then return true end end end
cx=100-5; pc(bar._s.OnEnter, bar)
check("its tooltip shows the faction and standing", dlHas("Argent Dawn") and dlHas("964 / 6000") and dlHas("+325"))
check("with no XP to earn it leaves out XP earned, keeping gold", not dlHas("XP earned") and dlHas("Gold earned"))
dl={}; local g=segOf("Thistleshrub Valley"); cx=100+(g.x0+g.x1)/2; pc(bar._s.OnUpdate, bar)
check("a quest's part shows its reputation reward", dlHas("+500 Argent Dawn"))
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Argent Dawn increased by 5.")
ev(f,"CHAT_MSG_SYSTEM","Gadgetzan Water Survey completed.")
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Argent Dawn increased by 350.")
check("a turn-in's reputation is learned, not a kill's beside it", QuestMobTrackerDB.repLearned and QuestMobTrackerDB.repLearned[93]
  and QuestMobTrackerDB.repLearned[93]["Argent Dawn"]==350)
ev(f,"QUEST_LOG_UPDATE"); flush(); ev(f,"PLAYER_TARGET_CHANGED"); segs=rawget(bar,'segs')
check("and a quest Questie has no reward for gets its part from it", segOf("Gadgetzan Water Survey") and segOf("Gadgetzan Water Survey").xp==350)
print("== at max level the XP tile and column show reputation")
t0=t0+10
ns.Refresh()
local repMob = ns.ui.rows[1].srcName
local xpCol, t3 = {}, ns.ui.tiles[3]
local savedColSet, savedLblSet, savedValSet = ns.ui.rows[1].cols.xp.SetText, t3.label.SetText, t3.value.SetText
ns.ui.rows[1].cols.xp.SetText=function(_, v) xpCol.row=tostring(v) end
t3.label.SetText=function(_, v) xpCol.label=v end; t3.value.SetText=function(_, v) xpCol.value=tostring(v) end
ev(f,"CHAT_MSG_COMBAT_XP_GAIN", repMob .. " dies, you gain 0 experience.")
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Argent Dawn increased by 5.")
t0=t0+10
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Argent Dawn increased by 7.")   -- long after the kill: no mob's
ns.Refresh()
check("a kill's reputation goes to that mob's row", repMob and xpCol.row == "5")
check("and the tile is labelled rep and adds it up", xpCol.label == "rep" and xpCol.value == "5")
print("== at max level with no faction on the bar")
t0=t0+10
ev(f,"CHAT_MSG_COMBAT_XP_GAIN", repMob .. " dies, you gain 0 experience.")
ev(f,"CHAT_MSG_COMBAT_FACTION_CHANGE","Reputation with Thorium Brotherhood increased by 3.")
local watchedData = C_Reputation.GetWatchedFactionData
C_Reputation.GetWatchedFactionData=function() return nil end
ev(f,"QUEST_LOG_UPDATE"); flush(); ns.Refresh()
local subT; local savedSub = t3.sub.SetText; t3.sub.SetText=function(_, v) subT=v end
ns.Refresh()
check("the tile and column show the faction with the most, not a total", ns.barRep == nil and xpCol.label == "rep"
  and xpCol.value == "5" and xpCol.row == "5" and subT == "Argent Dawn")
t3.sub.SetText = savedSub
local tl={}; local savedAL = GameTooltip.AddLine
GameTooltip.AddLine=function(self,a) tl[#tl+1]=tostring(a) end
dl={}; pc(t3._s.OnEnter, t3)
check("the tile's tooltip lists each faction", dlHas("Argent Dawn | +5") and dlHas("Thorium Brotherhood | +3"))
dl={}; tl={}; ns.Refresh(); cx=100-5; pc(bar._s.OnEnter, bar)
local hint=false; for _,l in ipairs(tl) do if l:find("Show as Experience Bar",1,true) then hint=true end end
check("the bar's tooltip says how to put a faction on it", hint and not dlHas("XP earned") and dlHas("Gold earned"))
GameTooltip.AddLine = savedAL; C_Reputation.GetWatchedFactionData = watchedData
ns.ui.rows[1].cols.xp.SetText, t3.label.SetText, t3.value.SetText = savedColSet, savedLblSet, savedValSet
QuestMobTrackerDB.repLearned=nil
C_Reputation, UnitLevel, GetMaxPlayerLevel, QuestieLoader, GameTooltip.AddDoubleLine = savedRep, savedLvl, savedMaxL, savedQL3, savedDL
ev(f,"PLAYER_TARGET_CHANGED"); flush(); ev(f,"PLAYER_TARGET_CHANGED")
check("below max level it's XP again", ns.barRep==nil and ns.pendingXP==500)
C_QuestLog.GetLogIndexForQuestID=nil; GetQuestLogQuestText=nil
C_SuperTrack=nil; IsAltKeyDown=nil; IsShiftKeyDown=realShift
UISpecialFrames={}; StaticPopupDialogs={}
SlashCmdList.QMT("config"); SlashCmdList.QMT("config"); SlashCmdList.QMT("config")
print("config ok", #UISpecialFrames)
local sl
for _,fr in ipairs(frames) do if rawget(fr,'_s') and rawget(fr,'_s').OnValueChanged then sl=fr; break end end
sl._s.OnValueChanged(sl, 1.23)
print("slider ok")
check("settings window opens and toggles", #UISpecialFrames == 1)
check("turn-ins counted (4 completed)", sawLine("Kills counted by:") and sawLine("turn-ins=4"))
print("== clicking the hand-in to mark it")
local savedL, pin, tt = QuestieLoader
QuestieLoader={ImportModule=function(_,m)
  if m=="QuestieDB" then return {QueryQuestSingle=function(id,k) return k=="finishedBy" and {{555}} or nil end,
    QueryNPCSingle=function(id,k) if k=="name" then return "Theldurin the Lost" end return {[3]={{51.2,76.8}}} end} end
  if m=="ZoneDB" then return {GetUiMapIdByAreaId=function() return 1418 end} end end}
C_Map={GetMapInfo=function() return {name="Badlands",parentMapID=0} end, SetUserWaypoint=function(p) pin=p end}
UiMapPoint={CreateFromCoordinates=function(m,x,y) return {m=m,x=x,y=y} end}
TomTom={AddWaypoint=function(self,m,x,y,o) tt={m,x,y,o.title}; return tt end, RemoveWaypoint=function() end}
local d=ns.QuestDestination(4321)
check("the hand-in has a map point", d and d:find("Theldurin") and ns.HasHandInPoint(4321))
ns.SetHandInWaypoint(4321, "Yagyin's Digest")
check("it pins the world map", pin and pin.m==1418 and math.abs(pin.x-0.512)<1e-6 and math.abs(pin.y-0.768)<1e-6)
check("and sets a TomTom arrow", tt and tt[1]==1418 and tt[4]=="Theldurin the Lost (Yagyin's Digest)")
check("and says so", sawLine("TomTom arrow and map pin set for Theldurin the Lost, 51.2, 76.8."))
TomTom=nil; local superPin
C_SuperTrack={GetSuperTrackedQuestID=function() return superPin and 0 or 72 end,
  SetSuperTrackedUserWaypoint=function(v) superPin=v end, IsSuperTrackingUserWaypoint=function() return superPin end}
ns.SetHandInWaypoint(4321, "Yagyin's Digest")
check("without TomTom, the game's arrow points at the pin", superPin == true and sawLine("map pin and arrow set for Theldurin"))
check("and the quest still counts as focused", ns.SuperTrackedId() == 4321)
GetCVarBool=function(k) return false end; ns.SetHandInWaypoint(4321, "Yagyin's Digest"); GetCVarBool=nil
check("with the game's navigation off, it says how to turn it on", sawLine("/console showInGameNavigation 1"))
superPin=false
check("until you focus something else", ns.SuperTrackedId() == 72)
QuestieLoader=savedL; C_Map=nil; UiMapPoint=nil; C_SuperTrack=nil
print("== party members on the shown quest")
local savedUE, savedL2 = UnitExists, QuestieLoader
local qid = ns.picked and ns.picked.questId
UnitExists=function(u) return u=="party1" or u=="party2" or (u=="target" and target.exists) end
GetNumGroupMembers=function() return 3 end
GetUnitName=function(u) return u=="party1" and "Mia" or "Grok" end
local savedUN = UnitName; UnitName=function(u) if u=="party1" then return "Mia" elseif u=="party2" then return "Grok" end return savedUN(u) end
UnitClass=function(u) return "x", u=="party1" and "MAGE" or "PALADIN" end
RAID_CLASS_COLORS={MAGE={r=0.25,g=0.78,b=0.92}, PALADIN={r=0.96,g=0.55,b=0.73}}
QuestieLoader={ImportModule=function(_,m) if m=="QuestieComms" then
  return {remoteQuestLogs={[qid]={Mia={{fulfilled=5,required=8,finished=false}}}}} end end}
ns.Refresh()
local pf = ns.partyRow
local function M(n) for _,m in ipairs(pf.members) do if m.name==n then return m end end end
check("a segment per party member, in their class colour", pf and pf.members and #pf.members==2
  and M("Mia").r==0.25 and math.abs(M("Mia").frac-5/8)<1e-9 and M("Grok").none)
local o1 = ns.picked.objectives[1]; local savedText = o1 and o1.text
if o1 then o1.text = "7/8 " .. o1.name end; ns.Refresh()
check("a few counts apart is not behind", not M("Mia").behind)
if o1 then o1.text = "8/8 " .. o1.name end; ns.Refresh()
check("nor finishing an objective before them", not M("Mia").behind)
QuestieLoader={ImportModule=function(_,m)
  if m=="QuestieComms" then return {remoteQuestLogs={[555]={Mia={{fulfilled=1,required=4,finished=false}}}}} end
  if m=="QuestieDB" then return {QueryQuestSingle=function(id,k)
    if id==qid and k=="preQuestSingle" then return {555} end
    if id==555 and k=="name" then return "The Step Before" end end} end end}
ns.Refresh()
check("still on the quest before yours: behind", M("Mia").behind == "The Step Before" and M("Mia").none)
if o1 then o1.text = savedText end
QuestieLoader={ImportModule=function(_,m) if m=="QuestieComms" then
  return {remoteQuestLogs={[qid]={Mia={{fulfilled=8,required=8,finished=true}}}}} end end}
ns.Refresh()
check("a member with everything is done", M("Mia").done == true and M("Mia").frac == 1)
local savedEnum = Enum
Enum = Enum or {}; Enum.TooltipDataLineType = {QuestTitle=1, QuestObjective=2, QuestPlayer=3}
C_TooltipInfo = {GetQuestPartyProgress=function(id) if id==qid then return {lines={
  {type=3, leftText="Grok", guid="Player-1-GROK"},
  {type=2, leftText="3/4 Bear Organs", numFulfilled=3, numRequired=4, completed=false},
  {type=2, leftText="1/1 Den found", numFulfilled=1, numRequired=1, completed=true}}} end end}
ns.Refresh()
check("without Questie on their side, the game's own counts are used", M("Grok").objs and #M("Grok").objs==2
  and not M("Grok").none and math.abs(M("Grok").frac-4/5)<1e-9 and M("Grok").objs[1].text=="3/4 Bear Organs" and not M("Grok").questie)
C_TooltipInfo = {GetQuestPartyProgress=function(id) if id==qid then return {lines={
  {type=3, leftText="Grok", guid="Player-1-GROK"}, {type=2, leftText="Ready to hand in", completed=true}}} end end}
ns.Refresh()
check("and the game saying they're ready to hand in is done", M("Grok").done == true and M("Grok").frac == 1)
C_TooltipInfo = {GetQuestPartyProgress=function(id) if id==qid then return {lines={
  {type=3, leftText="Grok", guid="Player-1-GROK"}, {type=2, leftText="|cff808080- Not on quest|r", completed=false}}} end end}
ns.Refresh()
check("the game saying they're not on it: not on it", M("Grok").none == true and not M("Grok").objs)
print("== watching a party member's own quest, learned from a mob's tooltip")
local objT = {}
local fsA, fsB = ns.ui.objFS[1], ns.ui.objFS[2]
local setA, setB = fsA.SetText, fsB.SetText
fsA.SetText = function(_, t) objT[1] = t end; fsB.SetText = function(_, t) objT[2] = t end
local altW = true; local savedAltW = IsAltKeyDown; IsAltKeyDown = function() return altW end
local savedIG = IsInGroup; IsInGroup = function() return true end
local slotG; for _, g in ipairs(ns.partyRow.slots) do if g.member and g.member.name == "Grok" then slotG = g end end
local bgC; slotG.bg.SetColorTexture = function(_, r, g, b, a) bgC = {r, g, b, a} end
ns.Refresh()
check("a member's segment is a dim shade of their class colour", bgC and bgC[1]==0.96 and bgC[2]==0.55 and bgC[3]==0.73 and bgC[4]==0.15)
pcall(slotG._s.OnMouseUp, slotG, "LeftButton")
check("Alt-click on a member with no quest seen says how to learn it", ns.watchMember == nil and sawLine("no other quest of theirs has been seen yet"))
local oldTE = target.exists; target.exists = true
C_TooltipInfo.GetUnit = function(u) if u=="target" then return {lines={
  {type=1, id=777, leftText="[51] Forces of Jaedenar"},
  {type=3, leftText="Grok", guid="Player-1-GROK"},
  {type=2, leftText="2/4 Jaedenar Guardian slain", numFulfilled=2, numRequired=4, completed=false}}} end end
ns.party.frame._s.OnEvent(nil, "PLAYER_TARGET_CHANGED")
check("their quest is learned from the target's tooltip", ns.party.LatestQuest("Grok") == 777)
pcall(slotG._s.OnMouseUp, slotG, "LeftButton")
check("Alt-click then shows their quest and progress", ns.watchMember == "Grok" and objT[1] and objT[1]:find("Grok: Forces of Jaedenar", 1, true)
  and objT[2] and objT[2]:find("2/4 Jaedenar Guardian slain", 1, true))
C_TooltipInfo.GetUnit = function(u) if u=="target" then return {lines={
  {type=1, id=777, leftText="Forces of Jaedenar"},
  {type=3, leftText="Grok", guid="Player-1-GROK"},
  {type=2, leftText="3/4 Jaedenar Guardian slain", numFulfilled=3, numRequired=4, completed=false}}} end end
ns.Refresh()
check("and it keeps up as they go", objT[2] and objT[2]:find("3/4", 1, true))
pcall(slotG._s.OnMouseUp, slotG, "LeftButton")
check("Alt-click again stops", ns.watchMember == nil)
print("== a mob whose tooltip names your quest becomes a source")
local oldTN = target.name; target.name = "Diseased Flayer"
local secretLine = {}; local savedISV = issecretvalue; issecretvalue = function(v) return v == secretLine end
C_TooltipInfo.GetUnit = function(u) if u=="target" then return {lines={
  secretLine, {type=1, id=qid, leftText="[55] "..ns.picked.title},
  {type=2, leftText="6/15 Darrowshire Spirits Freed", numFulfilled=6, numRequired=15, completed=false}}} end end
ns.party.frame._s.OnEvent(nil, "PLAYER_TARGET_CHANGED")
check("not from a mob you can't attack", not ns.picked.members["Diseased Flayer"])
UnitCanAttack = function() return true end
ns.party.frame._s.OnEvent(nil, "PLAYER_TARGET_CHANGED")
local listed = false; for _, n in ipairs(ns.QuestMobNames(ns.picked)) do if n == "Diseased Flayer" then listed = true end end
check("an attackable mob naming the quest is listed", ns.picked.members["Diseased Flayer"] and listed)
check("even with a secret line in the tooltip, and it says so", sawLine("Diseased Flayer added to known mobs for "..ns.picked.title))
ns.picked.members["Diseased Flayer"] = nil; local savedKnown = ns.picked.known; ns.picked.known = {["Diseased Flayer"]=true}
local before = #lines
ns.party.frame._s.OnEvent(nil, "PLAYER_TARGET_CHANGED")
local again = false; for i = before + 1, #lines do if lines[i]:find("added to", 1, true) then again = true end end
check("a mob Questie already lists isn't announced", not again and not ns.picked.members["Diseased Flayer"])
ns.picked.known = savedKnown
ns.picked.members["Diseased Flayer"] = nil; UnitCanAttack = nil; issecretvalue = savedISV; target.name = oldTN
target.exists = oldTE; C_TooltipInfo.GetUnit = nil
fsA.SetText, fsB.SetText = setA, setB; IsAltKeyDown = savedAltW; IsInGroup = savedIG
C_TooltipInfo = nil; Enum = savedEnum; ns.Refresh()
print("== asking the party about the quest")
local sent = {}
C_ChatInfo={SendAddonMessage=function(p,m,c) sent[#sent+1]=p.."|"..m.."|"..c end}
IsInGroup=function() return true end
ns.party.asked = {}; ns.Refresh()
local function asks(id) local n=0; for _,m in ipairs(sent) do if m:find("^QuestMobTrk|A:"..id..":[%d%.%?]+|PARTY$") then n=n+1 end end return n end
check("it asks the party once, with our version", asks(qid)==1)
check("and about the quest before it", asks(555)==1)
ns.Refresh()
check("not again right away", asks(qid)==1)
local onEv = ns.party.frame._s.OnEvent
onEv(nil, "CHAT_MSG_ADDON", "QuestMobTrk", "R:"..qid..":D:9.9.9", "PARTY", "Grok-Realm")
check("a member who turned it in shows, greyed", M("Grok").turnedIn == true)
check("and we know they run Quest Mob Tracker, and which version", M("Grok").qmt == "9.9.9" and ns.party.AddonsText(M("Grok")):find("Quest Mob Tracker 9.9.9", 1, true))
check("Questie shown for a member it shares", M("Mia").questie == true)
onEv(nil, "CHAT_MSG_ADDON", "QuestMobTrk", "A:"..qid..":9.9.9", "PARTY", "Grok-Realm")
check("and it answers when asked", sent[#sent]:find("^QuestMobTrk|R:"..qid..":[LDN]:[%d%.%?]+|PARTY$") ~= nil)
onEv(nil, "CHAT_MSG_ADDON", "QuestMobTrk", "H:0:9.9.9", "PARTY", "Grok-Realm")
check("and it answers a hello with its version", sent[#sent]:find("^QuestMobTrk|V:0:[%d%.%?]+|PARTY$") ~= nil)
ns.party.Report(); flush()
check("/qmt party lists who runs what", sawLine("Grok|r: |cff8fe08fQuest Mob Tracker 9.9.9|r") and sawLine("Mia|r: |cff80858fQuest Mob Tracker|r|cff80858f · |r|cff8fe08fQuestie"))
onEv(nil, "GROUP_ROSTER_UPDATE"); ns.Refresh()
check("a party change asks again", asks(qid)==2)
C_ChatInfo=nil; IsInGroup=nil; ns.party.hist={}
SlashCmdList.QMT("partytest")
SlashCmdList.QMT("party")
local slot = ns.partyRow.slots[1]
local tipLines = {}; local savedAdd = GameTooltip.AddLine
GameTooltip.AddLine = function(_, t) tipLines[#tipLines+1] = t end
local okTip = pcall(slot._s.OnEnter, slot); pcall(slot._s.OnLeave, slot)
GameTooltip.AddLine = savedAdd
check("a segment's tooltip ends with what they run", okTip and tipLines[#tipLines] and tipLines[#tipLines]:find("Quest Mob Tracker", 1, true) and tipLines[#tipLines-1] == " ")
check("/qmt party lists the preview members too", sawLine("Party (preview):") and sawLine("Shadowstep|r: |cff80858fQuest Mob Tracker|r|cff80858f · |r|cff80858fQuestie|r"))
check("the party preview shows four made-up members", #pf.members==4 and pf.members[2].done and pf.members[3].turnedIn and pf.members[1].frac > 0)
local objTexts = {}
local fs1 = ns.ui.objFS[1]; local savedSet = fs1.SetText
fs1.SetText = function(_, t) objTexts[#objTexts+1] = t end
local altDown = false; local savedAlt = IsAltKeyDown; IsAltKeyDown = function() return altDown end
local s1 = ns.partyRow.slots[1]
pcall(s1._s.OnMouseUp, s1, "LeftButton")
check("a plain click on a party member does nothing", ns.watchMember == nil)
altDown = true; pcall(s1._s.OnMouseUp, s1, "LeftButton")
check("Alt-click shows their progress in the window", ns.watchMember == "Frostia" and objTexts[#objTexts]:find("Frostia's progress", 1, true))
local s3 = ns.partyRow.slots[3]
pcall(s3._s.OnMouseUp, s3, "LeftButton")
check("not someone who turned it in", ns.watchMember == "Frostia")
pcall(s1._s.OnMouseUp, s1, "LeftButton")
check("Alt-click again goes back to yours", ns.watchMember == nil and not objTexts[#objTexts]:find("progress|r", 1, true))
pcall(s1._s.OnMouseUp, s1, "LeftButton")
IsAltKeyDown = savedAlt; fs1.SetText = savedSet
SlashCmdList.QMT("partytest")
check("and goes away again", not ns.partyDemo and sawLine("Party preview off."))
QuestieLoader={ImportModule=function() return nil end}; ns.Refresh()
UnitExists=function(u) return u=="target" and target.exists end; ns.Refresh()
check("solo: no party row", #pf.members == 0)
check("and watching a member stops once they leave", ns.watchMember == nil)
UnitExists, QuestieLoader, UnitName = savedUE, savedL2, savedUN
GetNumGroupMembers, GetUnitName, UnitClass, RAID_CLASS_COLORS = nil, nil, nil, nil
print("== the star by the gear pins the shown quest")
ns.Refresh()
local shownQ = ns.picked
if shownQ and shownQ.questId then
  local star = ns.ui.pin
  star._s.OnClick(star)
  check("clicking the star pins the shown quest", ns.Pinned(shownQ.questId) and sawLine("Pinned '" .. shownQ.title .. "'."))
  star._s.OnClick(star)
  check("and again unpins it", not ns.Pinned(shownQ.questId))
else
  check("a quest is shown for the star", false)
end
print("== DungeonJournal: a dungeon quest Questie knows nothing about")
local djOpened
ForeverDungeonJournal_NS={DB={["Hall of Thanes"]={quests={{id=96395,name="An Ancient Grudge",
    objective="Put the spirit of Faldrim Anvilmar to rest.",faction="Both"}},
  bosses={{name="Faldrim Anvilmar",aliases={"Faldrim Anvilmar"}},{name="Plunder"}}}},
  OpenSearchResult=function(r) djOpened=r end}
local djQ, djL = Questie, QuestieLoader; Questie, QuestieLoader = nil, nil   -- Questie has nothing on this quest
table.insert(log2,{title="An Ancient Grudge",questID=96395})
ev(f,"QUEST_LOG_UPDATE"); flush()
local ag=QuestMobTrackerDB.quests["An Ancient Grudge"]
check("the boss its objective names is a known source", ag and ag.known and ag.known["Faldrim Anvilmar"] and not ag.known["Plunder"])
check("its dungeon is named", ns.DJDungeon(96395)=="Hall of Thanes" and ns.DJDungeon(70)==nil)
check("it opens on the quest's page in DungeonJournal", ns.DJOpen(96395) and djOpened and djOpened.kind=="quest"
  and djOpened.dungeonName=="Hall of Thanes" and djOpened.questIndex==1)
djOpened=nil
local djPicked=ns.picked; ns.picked=ag
local djCtrl=IsControlKeyDown; IsControlKeyDown=function() return true end
ns.ui.titleBtn._s.OnClick(ns.ui.titleBtn,"LeftButton")
check("Ctrl-clicking the window's title opens it too", djOpened and djOpened.dungeonName=="Hall of Thanes")
IsControlKeyDown=djCtrl; ns.picked=djPicked
QuestMobTrackerDB.dungeonJournal=false; ev(f,"QUEST_LOG_UPDATE"); flush()
check("with Use DungeonJournal off, none of it", ag and not ag.known and ns.DJDungeon(96395)==nil and not ns.DJOpen(96395))
;(function()   -- a quest item left in the bank shows on its objective
  local bankSlots = {[-1]={"|cffa335ee|Hitem:16733::::|h[Spaulders of Valor]|h|r", nil, "|cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r"},
    [5]={"|cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r"}}
  local counts = {[-1]={1, nil, 12}, [5]={8}}
  local savedC, savedUN = C_Container, UnitName
  UnitName=function(u) if u=="player" then return "Jay Rox" end return savedUN(u) end
  C_Container={GetContainerNumSlots=function(b) return bankSlots[b] and 3 or 0 end,
    GetContainerItemLink=function(b, i) return bankSlots[b] and bankSlots[b][i] end,
    GetContainerItemInfo=function(b, i) local n = counts[b] and counts[b][i]; return n and {stackCount=n} end}
  ns.BankEvent("BAG_UPDATE")
  check("away from the bank, bag changes don't read it", not (QuestMobTrackerDB.banks and QuestMobTrackerDB.banks["Jay Rox"]))
  ns.BankEvent("BANKFRAME_OPENED")
  local bank = QuestMobTrackerDB.banks and QuestMobTrackerDB.banks["Jay Rox"]
  check("opening the bank reads its slots and bags", bank and bank.items["Spaulders of Valor"]==1 and bank.items["Linen Cloth"]==20)
  ns.BankEvent("BANKFRAME_CLOSED"); bankSlots[-1][1] = nil
  check("closing it keeps what was there", ns.BankCount("Spaulders of Valor")==1)
  check("an item objective still short counts the ones in the bank",
    ns.BankNote({type="item", name="Spaulders of Valor", text="Spaulders of Valor: 0/1"})==1)
  check("up to what's missing", ns.BankNote({type="item", name="Linen Cloth", text="Linen Cloth: 25/30"})==5)
  check("not once it's done", ns.BankNote({type="item", name="Spaulders of Valor", text="Spaulders of Valor: 1/1"})==nil)
  check("nor for an item that isn't there, or a kill", ns.BankNote({type="item", name="Boots of Valor", text="Boots of Valor: 0/1"})==nil
    and ns.BankNote({type="monster", name="Linen Cloth", text="Linen Cloth: 0/1"})==nil)
  ns.BankEvent("BANKFRAME_OPENED")
  check("taking it out while the bank is open clears it", ns.BankCount("Spaulders of Valor")==0)
  ns.BankEvent("BANKFRAME_CLOSED")
  local pk = ns.picked; ns.picked = {objectives={{type="item", name="Linen Cloth", text="Linen Cloth: 0/30"}}}
  SlashCmdList.QMT("bank linen")
  local bar = ns.ui.objBar[1]; local bankW, bankShown
  bar.bank.SetWidth = function(_, w) bankW = w end
  bar.bank.Show = function() bankShown = true end; bar.bank.Hide = function() bankShown = false end
  local fillW; local savedFillW = bar.fill.SetWidth; bar.fill.SetWidth = function(_, w) fillW = w end
  local qs; for _, q in pairs(QuestMobTrackerDB.quests) do if q.active then qs = q break end end
  local savedObjs, savedFocus, savedDone = qs and qs.objectives, QuestMobTrackerDB.focus, qs and qs.complete
  if qs then
    qs.objectives = {{type="item", name="Linen Cloth", text="Linen Cloth: 15/30"}}; qs.complete = false
    QuestMobTrackerDB.focus = qs.title; ns.ui:Show(); ns.Refresh()
  end
  check("the objective's bar shows the bank's share in blue, after the bags' (15 in bags, 15 of 20 banked count)",
    qs and bankShown and bankW and fillW and bankW > 0 and math.abs(bankW - fillW) < 0.01)
  bar.fill.SetWidth = savedFillW
  if qs then qs.objectives, qs.complete = savedObjs, savedDone end
  QuestMobTrackerDB.focus = savedFocus; ns.picked = pk; pcall(ns.Refresh)
  check("/qmt bank shows what's recorded, the objectives against it and matching items", sawLine("Bank for Jay Rox: 1 different items")
    and sawLine("containers read (id:slots): -1:3 5:3")
    and sawLine('"Linen Cloth", 20 in bank') and sawLine("in bank: Linen Cloth x20"))
  UnitName=function(u) if u=="player" then return "Alt Char" end return savedUN(u) end
  check("another character's bank isn't counted", ns.BankCount("Linen Cloth")==0)
  -- a client with a reagent bag slot and bank tabs: the ids come from its bag index
  UnitName=function(u) if u=="player" then return "Jay Rox" end return savedUN(u) end
  local savedEnum = Enum; Enum = setmetatable({BagIndex={Backpack=0, Bag_4=4, ReagentBag=5, Bank=-1, Bankbag=-4, Reagentbank=-3,
    CharacterBankTab_1=6, CharacterBankTab_2=7, AccountBankTab_1=12}}, {__index=savedEnum})
  bankSlots = {[-1]={}, [5]={"|cff1eff00|Hitem:1::::|h[My Own Bag Item]|h|r"}, [7]={"|cffa335ee|Hitem:2::::|h[Lightforge Boots]|h|r"},
    [12]={"|cffa335ee|Hitem:3::::|h[Warband Thing]|h|r"}, [-4]={"|cff1eff00|Hitem:4::::|h[Some Bag]|h|r"}}
  counts = {[7]={1}}
  ns.BankEvent("BANKFRAME_OPENED"); ns.BankEvent("BANKFRAME_CLOSED")
  check("bank tabs are read by the client's bag index", ns.BankCount("Lightforge Boots")==1)
  check("not your own reagent bag, the warband bank or the bag slots", ns.BankCount("My Own Bag Item")==0
    and ns.BankCount("Warband Thing")==0 and ns.BankCount("Some Bag")==0)
  Enum = savedEnum
  C_Container, UnitName = savedC, savedUN; QuestMobTrackerDB.banks = nil
end)()
;(function()   -- the hand-in inside a dungeon: Questie names it but has no position
  QuestMobTrackerDB.dungeonJournal=nil
  ForeverDungeonJournal_NS.MAP_QUEST_PINS={["Blackrock Depths"]={{floor=2, x=0.5, y=0.9, spots={
    {name="Monument of Franclorn Forgewright", quests={{id=3802, name="Dark Iron Legacy", dungeon="Blackrock Depths", acts={"end"}}}},
    {name="Dark Coffer", quests={{id=4083, name="The Spectral Chalice", dungeon="Blackrock Depths", acts={"loot"}}}}}}}}
  ForeverDungeonJournal_NS.DB["Blackrock Depths"]={quests={{id=3802,name="Dark Iron Legacy",faction="Both"}}}
  ns.DJReset()
  local d = ns.QuestDestination(3802)
  check("without Questie, DungeonJournal's map names the hand-in and its dungeon",
    d == "Monument of Franclorn Forgewright\ninside Blackrock Depths  ·  on DungeonJournal's map, floor 2" and not ns.HasHandInPoint(3802))
  check("a spot where the quest isn't handed in isn't one", ns.DJHandIn(4083) == nil)
  QuestieLoader={ImportModule=function(_,m)
    if m=="QuestieDB" then return {QueryQuestSingle=function(id,k) return k=="finishedBy" and {nil,{175}} or nil end,
      QueryObjectSingle=function(id,k) if k=="name" then return "Statue of Someone" end return {[1584]={{-1,-1}}} end} end
    if m=="l10n" then return {zoneLookup={[230]={[1584]="Blackrock Depths"}}} end end}
  d = ns.QuestDestination(3803)
  check("with Questie but no position, its zone names the dungeon", d == "Statue of Someone\ninside Blackrock Depths")
  local card = ns.ui.card; djOpened = nil; card.qmtDragged = false   -- false, not nil: a stub frame answers any missing field
  card.qmtDest = {questId=3802, title="Dark Iron Legacy"}
  card._s.OnMouseUp(card, "LeftButton")
  check("clicking a hand-in with no map point opens DungeonJournal", djOpened and djOpened.dungeonName=="Blackrock Depths")
  card.qmtDest = nil
end)()
QuestMobTrackerDB.dungeonJournal=nil; ForeverDungeonJournal_NS=nil; table.remove(log2); Questie, QuestieLoader = djQ, djL
;(function()   -- its own function: the main chunk is near Lua 5.1's 200 locals
print("== sources for the objectives still to do come first")
local srcLoader = QuestieLoader
QuestieLoader={ImportModule=function(_, m)
  if m~="QuestieDB" then return nil end
  return {QueryQuestSingle=function(id,k) if k=="objectives" then return {nil,nil,{{501},{502}}} end end,
    QueryItemSingle=function(id,k)
      if k=="name" then return id==501 and "Gem One" or "Gem Two" end
      if k=="npcDrops" then return id==501 and {1} or {3} end end,
    QueryNPCSingle=function(id) return ({"Trash A","Trash B","The Boss"})[id] end}
end}
local function srcSession(qid, have2)
  return {questId=qid, members={}, known={["Trash A"]=true,["Trash B"]=true,["The Boss"]=true},
    mobs={["Trash A"]={kills=12,drops=0,items=0},["Trash B"]={kills=11,drops=0,items=0}},
    objectives={{type="item",name="Gem One",text="Gem One: 1/1"},{type="item",name="Gem Two",text="Gem Two: "..have2.."/1"}}}
end
local order = ns.QuestMobNames(srcSession(9001, 0))
check("the boss that drops the missing item is listed first, the others kept", order[1]=="The Boss" and #order==3 and order[2]=="Trash A")
order = ns.QuestMobNames(srcSession(9002, 1))
check("with every objective done, most kills first again", order[1]=="Trash A" and order[3]=="The Boss")
print("== a pinned quest in a chain: the bar shows the chain, at any level")
local chainLoader = QuestieLoader
local chainQ = {[1]={next=2,name="Step One"},[2]={pre={1},next=0,name="Emberstrife"},
  [11]={pre={2},name="The Test of Skulls, Scryer"},[12]={pre={2},name="The Test of Skulls, Somnus"},[13]={pre={2},name="The Test of Skulls, Chronalis"},
  [14]={group={11,12,13},next=4,name="The Test of Skulls, Axtroz"},[4]={pre={14},next=0,name="The Last Step"},
  [7]={next=8,name="Short A"},[8]={pre={7},name="Short B"}}
local pointers = {} for id in pairs(chainQ) do pointers[id] = true end
QuestieLoader={ImportModule=function(_, m)
  if m~="QuestieDB" then return nil end
  return {QuestPointers=pointers, QueryQuestSingle=function(id,k) local q=chainQ[id] or {}
    if k=="preQuestSingle" then return q.pre elseif k=="preQuestGroup" then return q.group
    elseif k=="nextQuestInChain" then return q.next elseif k=="name" then return q.name end end}
end}
local steps, at = ns.QuestChain(12)
check("a chain is walked back to its first step and on to its last", steps and #steps==5 and at==3 and steps[1].title=="Step One" and steps[5].title=="The Last Step")
check("quests done side by side make one step, named for what they share", steps[3].title=="The Test of Skulls" and #steps[3].quests==3 and steps[4].title=="The Test of Skulls, Axtroz")
local s2, at2 = ns.QuestChain(13)
check("from a sibling it's the same chain", s2 and #s2==5 and at2==3)
check("two quests aren't a chain", ns.QuestChain(8)==nil)
local realPinned, realChain = ns.Pinned, ns.QuestChain
ns.QuestChain=function() return steps, 3 end
ns.Pinned=function() return false end
ns.Refresh()
check("not pinned: the bar stays on XP", not (ns.ui.xpBar.segs and ns.ui.xpBar.segs[1] and ns.ui.xpBar.segs[1].chain))
ns.Pinned=function() return true end
ns.Refresh()
local segs = ns.ui.xpBar.segs
check("the bar has a part per step, yours split between its quests", segs and #segs==7 and segs[3].step==3 and segs[5].step==3 and segs[6].step==4 and segs[1].chain)
check("the steps behind you count as done", segs[1].step==1 and (segs[1].status ~= nil))
;(function()
  -- right-click a step not in your log: Questie's Journey opens on it
  local xb, opened, tab = ns.ui.xpBar, nil, nil
  local dbLoader = QuestieLoader
  QuestieLoader={ImportModule=function(_, m)
    if m=="QuestieJourney" then return {OpenTab=function(t) tab=t return true end} end
    if m=="JourneyWindow" then return {OpenLink=function(kind, id) opened=kind..":"..id end} end
    return dbLoader:ImportModule(m)
  end}
  local savedCursor, savedLeft, savedScale = GetCursorPosition, rawget(xb,'GetLeft'), rawget(xb,'GetEffectiveScale')
  local cx = 0
  GetCursorPosition=function() return cx,0 end
  xb.GetLeft=function() return 0 end
  xb.GetEffectiveScale=function() return 1 end
  cx=(segs[1].x0+segs[1].x1)/2
  local lines, savedAdd = {}, GameTooltip.AddLine
  GameTooltip.AddLine=function(self,l) lines[#lines+1]=tostring(l) end
  pcall(xb._s.OnEnter, xb)
  local hint=false for _,l in ipairs(lines) do if l:find("Right-click to open Step One in Questie's Journey",1,true) then hint=true end end
  check("a turned-in step's tooltip offers Questie's Journey", hint)
  pcall(xb._s.OnMouseUp, xb, "RightButton")
  check("and right-click opens it there", tab=="quests" and opened=="quest:1")
  QuestieLoader={ImportModule=function(_, m) if m=="QuestieJourney" or m=="JourneyWindow" then return {} end return dbLoader:ImportModule(m) end}
  opened=nil; lines={}
  pcall(xb._s.OnEnter, xb)
  hint=false for _,l in ipairs(lines) do if l:find("Questie's Journey",1,true) then hint=true end end
  pcall(xb._s.OnMouseUp, xb, "RightButton")
  check("without the Journey: no hint, and right-click does nothing", not hint and opened==nil)
  pcall(xb._s.OnLeave, xb)
  GameTooltip.AddLine, GetCursorPosition, QuestieLoader = savedAdd, savedCursor, dbLoader
  xb.GetLeft, xb.GetEffectiveScale = savedLeft, savedScale
end)()
ns.Pinned, ns.QuestChain = realPinned, realChain
ns.Refresh()
check("and goes back to the level bar after", not (ns.ui.xpBar.segs and ns.ui.xpBar.segs[1] and ns.ui.xpBar.segs[1].chain))
QuestieLoader = chainLoader

print("== chains learned from your turn-ins (no Questie)")
;(function()
  local savedT, savedTitle, savedTarget = GetQuestID, GetTitleText, target.guid
  local db = QuestMobTrackerDB
  db.links, db.linkTitles, db.linkLog = nil, nil, true
  local qid, qtitle = nil, nil
  GetQuestID=function() return qid end
  GetTitleText=function() return qtitle end
  local function screen(event, id, title, npc) qid, qtitle, target.guid = id, title, npc; ns.LinkEvent(event) end
  -- reward screen, hand-in, then the next quest offered by the same NPC: linked
  screen("QUEST_COMPLETE", 501, "Into the Hills", "npc-A"); ns.LinkHandIn()
  ns.LinkEvent("QUEST_FINISHED")
  screen("QUEST_DETAIL", 502, "Deeper in the Hills", "npc-A")
  check("a quest offered straight after a hand-in is linked", db.links and db.links[501]==502 and sawLine("Links: Into the Hills leads to Deeper in the Hills: learned"))
  -- a quest list in between: no link
  screen("QUEST_COMPLETE", 502, "Deeper in the Hills", "npc-A"); ns.LinkHandIn()
  screen("QUEST_GREETING", nil, nil, "npc-A")
  screen("QUEST_DETAIL", 600, "Unrelated Errand", "npc-A")
  check("a quest picked from the NPC's list isn't linked", db.links[502]==nil and sawLine("quest list shown after handing in Deeper in the Hills: no link"))
  -- another NPC: no link
  screen("QUEST_COMPLETE", 502, "Deeper in the Hills", "npc-A"); ns.LinkHandIn()
  screen("QUEST_DETAIL", 601, "Someone Else's Quest", "npc-B")
  check("a quest from another NPC isn't linked", db.links[502]==nil and sawLine("offered by another NPC: no link"))
  -- too late: no link
  local realTime = GetTime
  screen("QUEST_COMPLETE", 502, "Deeper in the Hills", "npc-A"); ns.LinkHandIn()
  local later = realTime() + 30; GetTime=function() return later end
  screen("QUEST_DETAIL", 503, "The Hilltop", "npc-A")
  GetTime = realTime
  check("an offer long after the hand-in isn't linked", db.links[502]==nil and sawLine("too late after the hand-in: no link"))
  -- the reward screen closed without handing in: nothing is watched
  screen("QUEST_COMPLETE", 502, "Deeper in the Hills", "npc-A")
  screen("QUEST_DETAIL", 503, "The Hilltop", "npc-A")
  check("no hand-in, no link", db.links[502]==nil)
  screen("QUEST_COMPLETE", 502, "Deeper in the Hills", "npc-A"); ns.LinkHandIn()
  screen("QUEST_DETAIL", 503, "The Hilltop", "npc-A")
  local steps, at = ns.LearnedChain(502)
  check("the links make a chain, marked as learned", steps and #steps==3 and at==2 and steps.learned and steps[1].title=="Into the Hills" and steps[3].title=="The Hilltop")
  check("one quest alone isn't a chain", ns.LearnedChain(999)==nil)
  local savedLoader = QuestieLoader; QuestieLoader = nil
  local s3, at3 = ns.QuestChain(503)
  QuestieLoader = savedLoader
  check("without Questie, QuestChain uses the learned chain", s3 and #s3==3 and at3==3)
  ns.LinksCommand("")
  check("/qmt links lists them", sawLine("Into the Hills -> Deeper in the Hills") and sawLine("2 quest links learned"))
  ns.LinksCommand("clear")
  check("/qmt links clear forgets them", db.links==nil and ns.LearnedChain(502)==nil)
  db.linkLog = nil
  GetQuestID, GetTitleText, target.guid = savedT, savedTitle, savedTarget
end)()
print("== the mob bar: a button per creature, still-needed first")
strsplit = strsplit or function(sep, str) local t = {} for p in (str..sep):gmatch("(.-)"..sep:gsub("%p","%%%0")) do t[#t+1] = p end return unpack(t) end
local realCF, attrs = CreateFrame, {}
CreateFrame=function(...)
  local fr=realCF(...)
  rawset(fr,'_a',{}); rawset(fr,'_shown',true)
  fr.SetAttribute=function(self,k,v) rawget(self,'_a')[k]=v end
  fr.GetAttribute=function(self,k) return rawget(self,'_a')[k] end
  fr.Show=function(self) rawset(self,'_shown',true) end
  fr.Hide=function(self) rawset(self,'_shown',false) end
  fr.IsShown=function(self) return rawget(self,'_shown') end
  fr.SetShown=function(self, on) rawset(self,'_shown',on and true or false) end
  fr.GetFrameLevel=function() return 1 end
  return fr
end
local mb, barS = ns.mobBar, srcSession(9003, 0)
barS.title = "The Gem Hunt"; barS.knownObjs = {["Gem Chest"]=true}; barS.zone = "Lower Blackrock Spire"; barS.known["Gem Chest"]=true
table.insert(barS.objectives, {type="monster", name="Trash B", text="Trash B slain: 2/5"})
local realZoneText = GetRealZoneText; GetRealZoneText=function() return "Lower Blackrock Spire" end
local realPick = ns.PickQuest; ns.PickQuest=function() return barS end
mb.driver._s.OnEvent(mb.driver, "PLAYER_LOGIN")
mb.driver._s.OnUpdate(mb.driver, 1)
local function btn(name) for _, b in ipairs(mb.buttons) do if rawget(b,'mob')==name then return b end end end   -- rawget: a stub frame answers any missing field
local b1, b2, b3 = btn("The Boss"), btn("Trash B"), mb.buttons[3]
check("the mobs still needed get a button: the boss for the missing item, the creature to kill", b1 and b2 and b1:IsShown() and b2:IsShown())
check("a mob no open objective needs, and a world object, get none", not btn("Trash A") and not btn("Gem Chest") and not b3:IsShown())
check("a button targets its mob and puts the slot's marker on it", b1:GetAttribute("macrotext1")=="/cleartarget\n/targetexact The Boss\n/cleartarget [dead]\n/tm [exists] "..(b1==mb.buttons[1] and 8 or 7))
check("the portrait uses Questie's NPC id", b1.npcId==3)
check("the tooltip names the quest and the objective the mob serves", b1.quest==barS.title and b1.objs and b1.objs[1]=="Gem Two: 0/1"
  and b2.objs[1]=="Trash B slain: 2/5")
target.exists, target.name, target.dead, target.guid = true, "The Boss", false, "Creature-0-1-2-3-4242-0000"
mb.driver._s.OnEvent(mb.driver, "NAME_PLATE_UNIT_ADDED", "nameplate1")
mb.driver._s.OnUpdate(mb.driver, 1)
check("a nameplate near you counts", b1.near==1 and b2.near==0)
check("its NPC id is learned by name", QuestMobTrackerDB.npcIds and QuestMobTrackerDB.npcIds["The Boss"]==4242)
check("right-click marks it the same way, then goes back to your target", b1:GetAttribute("type2")=="macro"
  and b1:GetAttribute("macrotext2")==b1:GetAttribute("macrotext1").."\n/targetlasttarget")
check("the ping is Alt-click and its keybind, not middle-click", b1:GetAttribute("type-ping")=="macro"
  and tostring(b1:GetAttribute("macrotext-ping")):find("/ping [@target,exists]",1,true)
  and b1:GetAttribute("alt-macrotext1")==b1:GetAttribute("macrotext-ping") and b1:GetAttribute("type3")==nil and b1:GetAttribute("macrotext3")==nil)
ns.MobBarCommand("mark"); mb.driver._s.OnUpdate(mb.driver, 1)
check("/qmt bar mark turns the markers off: both clicks only target", b1:GetAttribute("macrotext1")=="/cleartarget\n/targetexact The Boss\n/cleartarget [dead]"
  and b1:GetAttribute("macrotext2")==b1:GetAttribute("macrotext1"))
check("the settings checkbox reads it", ns.MobBarOption('marks')==false)
check("and turns it back on", ns.MobBarOption('marks', true)==true and ns.MobBarOption('marks')==true)
ns.MobBarOption('marks', false); InCombatLockdown=function() return true end
check("but not in combat", ns.MobBarOption('marks', true)==false and ns.MobBarOption('marks')==false)
InCombatLockdown=nil
ns.MobBarCommand("mark"); mb.driver._s.OnUpdate(mb.driver, 1)
check("and on again", b1:GetAttribute("macrotext1"):find("/tm [exists] ", 1, true) ~= nil)
ns.MobBarCommand(""); mb.driver._s.OnUpdate(mb.driver, 1)
check("/qmt bar hides it", not b1:IsShown())
ns.MobBarCommand(""); mb.driver._s.OnUpdate(mb.driver, 1)
check("and shows it again", b1:IsShown())
GetRealZoneText=function() return "Orgrimmar" end; mb.driver._s.OnUpdate(mb.driver, 1)
check("outside the quest's zone the bar hides", not b1:IsShown())
GetRealZoneText=function() return "Lower Blackrock Spire" end; mb.driver._s.OnUpdate(mb.driver, 1)
check("and comes back in it", b1:IsShown())
local barLoader, zoneNow = QuestieLoader, 1583
barSpawns = {[3]={[1583]={{1,1}}}, [2]={[1583]={{2,2}}}}
QuestieLoader={ImportModule=function(self, m)
  if m=="QuestiePlayer" then return {GetCurrentZoneId=function() return zoneNow end} end
  local mod = barLoader.ImportModule(self, m)
  if m=="QuestieDB" and mod then
    local q = mod.QueryNPCSingle
    mod.QueryNPCSingle=function(id, k) if k=="spawns" then return barSpawns[id] end return q(id, k) end
  end
  return mod
end}
GetRealZoneText=function() return "Burning Steppes" end; zoneNow = 46; mb.driver._s.OnUpdate(mb.driver, 1)
check("where Questie lists none of its mobs, the bar hides", not b1:IsShown())
zoneNow = 1583; mb.driver._s.OnUpdate(mb.driver, 1)
check("and shows where they spawn, whatever the zone is called", b1:IsShown())
barSpawns[2] = {[46]={{2,2}}}; QuestMobTrackerDB.npcIds["Trash B"] = 2; t0 = t0 + 5; mb.driver._s.OnUpdate(mb.driver, 1)
check("a quest across zones shows only this zone's mobs", btn("The Boss") and btn("The Boss"):IsShown() and not btn("Trash B"))
zoneNow = 46; mb.driver._s.OnUpdate(mb.driver, 1)
check("and the other zone's mobs there", btn("Trash B") and btn("Trash B"):IsShown() and not btn("The Boss"))
barSpawns[2] = {[1583]={{2,2}}}; QuestMobTrackerDB.npcIds["Trash B"] = nil; zoneNow = 1583; t0 = t0 + 5; mb.driver._s.OnUpdate(mb.driver, 1)
b1 = btn("The Boss")
barS.zone = "Burning Steppes"; zoneNow = 46; mb.driver._s.OnUpdate(mb.driver, 1)
check("the quest log's zone doesn't override Questie's spawns", not b1:IsShown())
barS.zone = "Lower Blackrock Spire"; GetRealZoneText=function() return "Lower Blackrock Spire" end
QuestieLoader = barLoader; mb.driver._s.OnUpdate(mb.driver, 1)
check("without spawn data it goes by the quest's zone again", b1:IsShown())
ns.MobBarOption("locked", true); mb.driver._s.OnUpdate(mb.driver, 1)
local grip = mb.Bar().grip
check("locking hides the drag grip", ns.MobBarOption("locked")==true and not grip:IsShown())
ns.MobBarOption("locked", false); mb.driver._s.OnUpdate(mb.driver, 1)
check("unlocking shows it", grip:IsShown())
check("the show option hides the bar", ns.MobBarOption("shown", false) and (function() mb.driver._s.OnUpdate(mb.driver, 1) return not b1:IsShown() end)())
ns.MobBarOption("shown", true); mb.driver._s.OnUpdate(mb.driver, 1)
check("and shows it", b1:IsShown())
InCombatLockdown=function() return true end
barS.objectives[2].text="Gem Two: 1/1"
mb.driver._s.OnUpdate(mb.driver, 1)
check("in combat a mob no longer needed keeps its button, greyed with a tick", btn("The Boss")==b1 and b1.done and b1:IsShown())
InCombatLockdown=nil
mb.driver._s.OnEvent(mb.driver, "PLAYER_REGEN_ENABLED")
check("and leaves the bar once the fight ends", not btn("The Boss") and btn("Trash B") and btn("Trash B"):IsShown())
barS.complete=true
mb.driver._s.OnEvent(mb.driver, "NAME_PLATE_UNIT_REMOVED", "nameplate1")
mb.driver._s.OnEvent(mb.driver, "PLAYER_REGEN_ENABLED")
check("a complete quest hides the bar, once out of combat", not b1:IsShown())
target.exists, target.name, target.dead, target.guid = false, nil, nil, nil
ns.PickQuest = realPick; CreateFrame = realCF; GetRealZoneText = realZoneText
QuestieLoader = srcLoader
end)()
if #failures > 0 then error(#failures .. " check(s) failed") end
realprint("all checks passed")
''')
