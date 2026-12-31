-- Quest Mob Tracker: Bank: what's in your bank, so a quest item left there shows on its objective
-- The quest log only counts the bags. The bank's contents are read while it's open and kept per character
-- (db.banks[name]), so "1 in bank" shows anywhere afterwards.

local _, ns = ...

local function Container()
    local C = _G.C_Container
    local function Slots(bag)
        if C and C.GetContainerNumSlots then return C.GetContainerNumSlots(bag) or 0 end
        return GetContainerNumSlots and GetContainerNumSlots(bag) or 0
    end
    local function Link(bag, slot)
        if C and C.GetContainerItemLink then return C.GetContainerItemLink(bag, slot) end
        return GetContainerItemLink and GetContainerItemLink(bag, slot)
    end
    local function Count(bag, slot)
        if C and C.GetContainerItemInfo then
            local info = C.GetContainerItemInfo(bag, slot)
            return type(info) == "table" and info.stackCount or 1
        end
        local _, n = GetContainerItemInfo(bag, slot)
        return n or 1
    end
    return Slots, Link, Count
end

local function Me()
    local name = UnitName and UnitName("player")   -- Forever has one realm: the name alone is the character
    return name and name ~= "" and name or nil
end

local bankOpen = false

-- the bank's containers: its main slots, then its bags (or tabs). The ids differ by client (a reagent bag slot moves
-- the bank bags up one; newer clients have bank tabs), so they come from the client's Enum.BagIndex when it has one.
-- The warband (account) bank is left out: this is per character.
local function BankBags()
    local ids, seen = {}, {}
    local function add(id) if type(id) == "number" and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
    add(_G.BANK_CONTAINER or -1)
    local E = _G.Enum and _G.Enum.BagIndex
    local found = false
    if type(E) == "table" then
        for k, v in pairs(E) do
            -- Bank, BankBag_1.., CharacterBankTab_1..; not Bankbag (the slots holding the bags themselves)
            if type(k) == "string" and k:find("Bank") and k ~= "Bankbag" and not k:find("Account") then
                add(v); if k ~= "Bank" then found = true end
            end
        end
        add(E.Reagentbank)
    end
    if not found then   -- no index: the bags after yours (and your reagent bag, if the client has one)
        local first = (_G.NUM_BAG_SLOTS or 4) + (_G.NUM_REAGENTBAG_SLOTS or 0) + 1
        for b = first, first + (_G.NUM_BANKBAGSLOTS or 7) - 1 do add(b) end
    end
    table.sort(ids)
    return ids
end

-- reads the bank (its main slots and its bags) into db.banks[me]. Only while it's open: closed, the slots read empty.
local function ScanBank()
    local me = Me()
    if not (bankOpen and me and ns.db) then return false end
    local Slots, Link, Count = Container()
    local items, read = {}, {}
    for _, bag in ipairs(BankBags()) do
        local n = Slots(bag)
        if n > 0 then read[#read + 1] = bag .. ":" .. n end
        for slot = 1, n do
            local link = Link(bag, slot)
            local name = type(link) == "string" and link:match("%[(.-)%]")
            if name then items[name] = (items[name] or 0) + (Count(bag, slot) or 1) end
        end
    end
    ns.db.banks = ns.db.banks or {}
    ns.db.banks[me] = { items = items, at = time and time() or 0, read = table.concat(read, " ") }
    return true
end

-- how many of an item (by name) this character has in the bank, as last seen. 0 when none or never seen.
local function BankCount(itemName)
    local me = Me()
    local bank = me and ns.db and ns.db.banks and ns.db.banks[me]
    return bank and bank.items and itemName and bank.items[itemName] or 0
end

-- how many of an item objective still short are in the bank, up to what's missing (the window's bar shows them in
-- blue after the bags' share), or nil
local function BankNote(o)
    if not (o and o.type == "item" and o.name) then return nil end
    local have, need = (o.text or ""):match("(%d+)/(%d+)")
    have, need = tonumber(have), tonumber(need)
    if not have or have >= need then return nil end
    local n = math.min(BankCount(o.name), need - have)
    return n > 0 and n or nil
end

-- /qmt bank [word]: what's recorded for this character, the shown quest's item objectives against it, and the
-- bank's items whose name has the word
local function BankCommand(word)
    local print_ = ns.print_ or print
    local me = Me()
    local bank = me and ns.db and ns.db.banks and ns.db.banks[me]
    if not bank then
        print_("No bank recorded for " .. tostring(me) .. " yet: open your bank once.")
    else
        local n = 0
        for _ in pairs(bank.items or {}) do n = n + 1 end
        local ago = time and bank.at and bank.at > 0 and math.floor((time() - bank.at) / 60) or nil
        print_(string.format("Bank for %s: %d different items, read %s.", me, n, ago and (ago .. " min ago") or "at some point"))
        print_("  containers read (id:slots): " .. (bank.read or "?"))
    end
    local s = ns.picked
    if s and s.objectives then
        for _, o in ipairs(s.objectives) do
            if o.type == "item" then
                print_(string.format("  %s: \"%s\", %d in bank", o.text or "?", tostring(o.name), BankCount(o.name)))
            end
        end
    end
    word = word and word:lower():match("^%s*(.-)%s*$")
    if bank and word and word ~= "" then
        for name, c in pairs(bank.items or {}) do
            if name:lower():find(word, 1, true) then print_(string.format("  in bank: %s x%d", name, c)) end
        end
    end
end

local f = CreateFrame("Frame")
local function OnEvent(_, event)
    if event == "BANKFRAME_CLOSED" then bankOpen = false; return end   -- not read now: its slots can already read empty
    if event == "BANKFRAME_OPENED" then bankOpen = true end
    if not bankOpen then return end   -- bag changes away from the bank don't touch it
    if select(2, pcall(ScanBank)) and ns.Refresh then pcall(ns.Refresh) end
end
f:SetScript("OnEvent", OnEvent)
for _, e in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BAG_UPDATE" }) do
    pcall(f.RegisterEvent, f, e)
end

ns.BankCount, ns.BankNote, ns.BankCommand = BankCount, BankNote, BankCommand
ns.BankEvent = function(event) OnEvent(nil, event) end   -- for tests
