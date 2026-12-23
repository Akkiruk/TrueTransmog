-- Outfits: a look, dye and effect per slot, kept on the character.
-- "Keep my look" remembers what you look like right now and puts it on new gear the moment
-- you equip it. Saved outfits are named ones you can switch to any time. Party outfits are
-- the same for everyone at once and live in the save, not on one character.
Outfits = { keepers = {} }

local MAX = 30

local function readOutfits(charGuid)
    local entity = Ext.Entity.Get(charGuid)
    return entity and entity.Vars.TrueTransmog_Outfits or { list = {} }
end

-- vars only save when the whole table is set again
local function writeOutfits(charGuid, outfits)
    Ext.Entity.Get(charGuid).Vars.TrueTransmog_Outfits = outfits
    Outfits.keepers[charGuid] = outfits.keep == true or outfits.locks ~= nil or nil
end

local function readShared()
    local data = Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog
    return type(data) == "table" and data or {}
end

local function putShared(data)
    Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog = data
end

-- who has keep on, so other equips (every NPC's too) skip reading the vars
function Outfits.load(partyChars)
    Outfits.keepers = {}
    for _, charGuid in ipairs(partyChars) do
        local outfits = readOutfits(charGuid)
        if outfits.keep or outfits.locks then Outfits.keepers[charGuid] = true end
    end
end

-- looks can't change mid fight. The slot is marked until its gear has the kept look, in the save too
local function setWaiting(charGuid, slotName, on)
    local outfits = readOutfits(charGuid)
    if not outfits.keep or ((outfits.waiting or {})[slotName] == true) == on then return end
    outfits.waiting = outfits.waiting or {}
    outfits.waiting[slotName] = on or nil
    writeOutfits(charGuid, outfits)
end

-- old: what was kept before. An empty slot keeps that, and so does one with a spell weapon or a torch
-- in hand. A cosmetic piece that came off is gone for good, so that one doesn't.
local function snapshot(charGuid, old, waiting)
    local kept = {}
    local torchLit = Make.lightOut(charGuid)
    for _, slotName in ipairs(SLOTS) do
        local itemGuid = uid(Osi.GetEquippedItem(charGuid, slotName))
        local itemEntity = itemGuid and Ext.Entity.Get(itemGuid)
        local itemVars = itemEntity and itemEntity.Vars.TrueTransmog
        -- something only being tried on doesn't count, the piece under it does
        if itemVars and itemVars.preview then
            itemGuid = uid(itemVars.preview)
            itemEntity = itemGuid and Ext.Entity.Get(itemGuid)
            itemVars = itemEntity and itemEntity.Vars.TrueTransmog
        end
        if waiting and waiting[slotName] and old and old[slotName] then
            kept[slotName] = old[slotName]
        elseif not itemEntity or torchLit and slotName:find("^Melee") or Make.conjured(itemGuid) then
            local before = old and old[slotName]
            kept[slotName] = before and not before.cosmetic and before or nil
        else
            kept[slotName] = { look = Make.look(itemGuid), dye = Make.dyeOf(itemGuid), fx = Fx.of(itemGuid) or false, cosmetic = itemVars and itemVars.cosmetic or nil }
        end
    end
    return kept
end

local function trimName(rawName)
    -- cut first, or a long name can end on a space
    local name = tostring(rawName or ""):gsub("^%s+", ""):sub(1, 40):gsub("%s+$", "")
    return name
end

-- one slot to the look, dye and effect it should have. Things that can't change get skipped.
local function fitSlot(charGuid, slotName, wanted)
    local wornItem = uid(Osi.GetEquippedItem(charGuid, slotName))
    local function applyExtras(itemGuid)
        setWaiting(charGuid, slotName, false)
        if not itemGuid or not Ext.Entity.Get(itemGuid) then return end
        if Make.dyeOf(itemGuid) ~= wanted.dye then Dyes.apply(itemGuid, wanted.dye) end
        if wanted.fx ~= nil and Fx.of(itemGuid) ~= (wanted.fx or nil) then Fx.set(itemGuid, wanted.fx or nil) end
    end
    local function failed()
        local fighting = Osi.IsInCombat(charGuid) == 1
        if not fighting then applyExtras(wornItem) end
        -- a coating or Magic Weapon blocks it as well, try again after the next fight
        if fighting or wornItem and Ext.Entity.Get(wornItem) and Make.held(wornItem, charGuid) then setWaiting(charGuid, slotName, true) end
    end
    if not wornItem then
        if wanted.cosmetic and COSMETIC[slotName] then Apply(charGuid, slotName, wanted.look, wanted.dye, applyExtras, failed) end
        return
    end
    if Make.light(wornItem) then return end
    if Make.look(wornItem) == wanted.look then return applyExtras(wornItem) end
    -- a story item that has to stay itself still takes the colour
    if Story.why(wornItem, charGuid, true) then return applyExtras(wornItem) end
    Apply(charGuid, slotName, wanted.look, wanted.dye, applyExtras, failed)
end

local function fitAll(charGuid, slots, charFx)
    Preview.first(charGuid, function(release)
        for _, slotName in ipairs(SLOTS) do
            if slots[slotName] then fitSlot(charGuid, slotName, slots[slotName]) end
        end
        if charFx ~= nil and Fx.of(charGuid) ~= (charFx or nil) then Fx.set(charGuid, charFx or nil) end
        release()
    end)
end

local function countSlots(slots)
    local total = 0
    for _ in pairs(slots or {}) do total = total + 1 end
    return total
end

function Outfits.view(charGuid)
    local outfits = readOutfits(charGuid)
    local outfitList = {}
    for _, outfit in ipairs(outfits.list or {}) do outfitList[#outfitList + 1] = { name = outfit.name, n = countSlots(outfit.slots) } end
    return { keep = outfits.keep == true, noWeapons = outfits.noWeapons == true, list = outfitList }
end

function Outfits.partyView()
    local outfitList = {}
    for _, outfit in ipairs(readShared().party or {}) do outfitList[#outfitList + 1] = { name = outfit.name, n = countSlots(outfit.members) } end
    return outfitList
end

local function dropWeapons(outfits)
    if not outfits.noWeapons then return end
    for slotName in pairs(outfits.cur or {}) do
        if weaponSlot(slotName) then outfits.cur[slotName] = nil end
    end
    for slotName in pairs(outfits.waiting or {}) do
        if weaponSlot(slotName) then outfits.waiting[slotName] = nil end
    end
end

-- after a change from the wardrobe or the spell, so keep follows what you picked.
-- changedSlot: the one that got a new look. Its old one is out even if the piece didn't go back on.
function Outfits.remember(charGuid, changedSlot)
    local outfits = readOutfits(charGuid)
    if not outfits.keep then return end
    if changedSlot and outfits.waiting then outfits.waiting[changedSlot] = nil end
    if changedSlot and outfits.cur and not Osi.GetEquippedItem(charGuid, changedSlot) then outfits.cur[changedSlot] = nil end
    outfits.cur = snapshot(charGuid, outfits.cur, outfits.waiting)
    dropWeapons(outfits)
    writeOutfits(charGuid, outfits)
end

-- dyes and effects do work mid fight, so the look that's waiting takes those along
function Outfits.touchUp(charGuid, slotName, part, value)
    local outfits = readOutfits(charGuid)
    local wanted = outfits.waiting and outfits.waiting[slotName] and outfits.cur and outfits.cur[slotName]
    if not wanted or Make.light(uid(Osi.GetEquippedItem(charGuid, slotName))) then return end
    wanted[part] = value
    writeOutfits(charGuid, outfits)
end

function Outfits.keep(charGuid, on)
    local outfits = readOutfits(charGuid)
    outfits.keep = on or nil
    outfits.cur = on and snapshot(charGuid, outfits.cur, outfits.waiting) or nil
    if not on then outfits.waiting = nil end
    writeOutfits(charGuid, outfits)
    -- still ticked from last time, so note what's in hand now
    if on and outfits.noWeapons then Outfits.keepWeapons(charGuid, false) end
end

-- colours that stay when other gear goes on in that slot: { Breast = { Cloth_Primary = hex } }
function Outfits.locks(charGuid)
    return readOutfits(charGuid).locks
end

function Outfits.lock(charGuid, slotName, colors)
    local outfits = readOutfits(charGuid)
    outfits.locks = outfits.locks or {}
    outfits.locks[slotName] = colors and next(colors.set) and colors.set or nil
    if not next(outfits.locks) then outfits.locks = nil end
    writeOutfits(charGuid, outfits)
end

-- a kept colour got changed by hand, keep the new one
function Outfits.relock(charGuid, slotName, dye)
    Outfits.touchUp(charGuid, slotName, "dye", dye)
    local outfits = readOutfits(charGuid)
    local locked = outfits.locks and outfits.locks[slotName]
    if not locked or not dye then return end
    local params = Colors.params(dye)
    for paramName in pairs(locked) do if params[paramName] then locked[paramName] = Colors.hex(params[paramName]) end end
    writeOutfits(charGuid, outfits)
end

local function lockOn(itemGuid, locked)
    local oldDye = Make.dyeOf(itemGuid)
    local parsed = Colors.parse(oldDye) or { base = oldDye, set = {} }
    if not oldDye then
        for paramName, natural in pairs(Colors.natural(Make.look(itemGuid))) do if Colors.dyeable(paramName) then parsed.set[paramName] = Colors.hex(natural) end end
    end
    for paramName, hexColor in pairs(locked) do parsed.set[paramName] = hexColor end
    local dye = Colors.make(parsed.base, parsed.set)
    if dye ~= oldDye then Dyes.apply(itemGuid, dye) end
end

local function storeOutfit(charGuid, outfit, who)
    local outfits = readOutfits(charGuid)
    outfits.list = outfits.list or {}
    for i, existing in ipairs(outfits.list) do
        if existing.name == outfit.name then
            outfits.list[i] = outfit
            writeOutfits(charGuid, outfits)
            return
        end
    end
    if #outfits.list >= MAX then return LC(who or charGuid, "that's %d outfits already, delete one first", MAX) end
    table.insert(outfits.list, outfit)
    writeOutfits(charGuid, outfits)
end

function Outfits.save(charGuid, outfitName)
    outfitName = trimName(outfitName)
    if outfitName == "" then return LC(charGuid, "give it a name first") end
    return storeOutfit(charGuid, { name = outfitName, slots = snapshot(charGuid), fx = Fx.of(charGuid) or false })
end

function Outfits.get(charGuid, outfitName)
    for _, outfit in ipairs(readOutfits(charGuid).list or {}) do
        if outfit.name == outfitName then return outfit end
    end
end

function Outfits.copy(charGuid, outfitName, target)
    local outfit = Outfits.get(charGuid, outfitName)
    if not outfit then return LC(charGuid, "that outfit is gone") end
    return storeOutfit(target, outfit, charGuid)
end

-- an outfit from a file or a mod. Anything that isn't a real, safe look or dye is dropped.
function Outfits.import(charGuid, outfit)
    if type(outfit) ~= "table" or type(outfit.slots) ~= "table" then return LC(charGuid, "that file isn't an outfit") end
    local outfitName = trimName(outfit.name)
    if outfitName == "" then return LC(charGuid, "the outfit has no name") end
    local slots = {}
    for slotName, saved in pairs(outfit.slots) do
        if SLOT_NAMES[slotName] and type(saved) == "table" then
            local lookId = uid(saved.look)
            if lookId and (lookId == HIDE or (Ext.Template.GetTemplate(lookId) and not BLACKLIST[lookId] and Make.build(lookId))) then
                slots[slotName] = {
                    look = lookId,
                    dye = Dyes.check(saved.dye),
                    fx = FX_OK[saved.fx or ""] and saved.fx or false,
                    cosmetic = saved.cosmetic == true and COSMETIC[slotName] and true or nil,
                }
            end
        end
    end
    if not next(slots) then return LC(charGuid, "none of those looks are in this game") end
    return storeOutfit(charGuid, { name = outfitName, slots = slots, fx = FX_OK[outfit.fx or ""] and outfit.fx or false })
end

function Outfits.delete(charGuid, outfitName)
    local outfits = readOutfits(charGuid)
    for i, outfit in ipairs(outfits.list or {}) do
        if outfit.name == outfitName then table.remove(outfits.list, i) break end
    end
    writeOutfits(charGuid, outfits)
end

local function wearSlots(charGuid, slots, charFx)
    local outfits = readOutfits(charGuid)
    if outfits.keep then
        outfits.cur = outfits.cur or {}
        for slotName, wanted in pairs(slots) do
            outfits.cur[slotName] = wanted
            if outfits.waiting then outfits.waiting[slotName] = nil end
        end
        dropWeapons(outfits)
        writeOutfits(charGuid, outfits)
    end
    fitAll(charGuid, slots, charFx)
end

function Outfits.wear(charGuid, outfitName, colors)
    if Osi.IsInCombat(charGuid) == 1 then return LC(charGuid, "not in combat") end
    local outfit = Outfits.get(charGuid, outfitName)
    if not outfit then return LC(charGuid, "that outfit is gone") end
    if not colors then return wearSlots(charGuid, outfit.slots, outfit.fx) end
    for slotName, wanted in pairs(outfit.slots) do
        local itemGuid = uid(Osi.GetEquippedItem(charGuid, slotName))
        if itemGuid and Make.dyeOf(itemGuid) ~= wanted.dye then Dyes.apply(itemGuid, wanted.dye) end
    end
end

function Outfits.partySave(outfitName, partyChars, user)
    outfitName = trimName(outfitName)
    if outfitName == "" then return LU(user, "give it a name first") end
    local outfit = { name = outfitName, members = {} }
    for _, charGuid in ipairs(partyChars) do outfit.members[charGuid] = { slots = snapshot(charGuid), fx = Fx.of(charGuid) or false } end
    local sharedVars = readShared()
    sharedVars.party = sharedVars.party or {}
    for i, existing in ipairs(sharedVars.party) do
        if existing.name == outfitName then
            sharedVars.party[i] = outfit
            return putShared(sharedVars)
        end
    end
    if #sharedVars.party >= MAX then return LU(user, "that's %d party outfits already, delete one first", MAX) end
    table.insert(sharedVars.party, outfit)
    putShared(sharedVars)
end

function Outfits.partyWear(outfitName, partyChars, user)
    for _, outfit in ipairs(readShared().party or {}) do
        if outfit.name == outfitName then
            local changed = false
            for _, charGuid in ipairs(partyChars) do
                local member = outfit.members[charGuid]
                if member and Osi.IsInCombat(charGuid) ~= 1 then
                    wearSlots(charGuid, member.slots, member.fx)
                    changed = true
                end
            end
            if not changed then return LU(user, "nobody here is in that party outfit") end
            return
        end
    end
    return LU(user, "that party outfit is gone")
end

-- outfits saved while a spell weapon was out, before 1.4.15 skipped those
function Outfits.dropConjured(partyChars)
    local function strip(slots)
        local found = false
        for slotName, wanted in pairs(slots or {}) do
            if type(wanted) == "table" and Make.conjuredLook(wanted.look) then
                slots[slotName] = nil
                found = true
            end
        end
        return found
    end
    for _, charGuid in ipairs(partyChars) do
        local outfits = readOutfits(charGuid)
        local changed = strip(outfits.cur)
        for _, outfit in ipairs(outfits.list or {}) do changed = strip(outfit.slots) or changed end
        if changed then writeOutfits(charGuid, outfits) end
    end
    local sharedVars, changed = readShared(), false
    for _, outfit in ipairs(sharedVars.party or {}) do
        for _, member in pairs(outfit.members or {}) do changed = strip(member.slots) or changed end
    end
    if changed then putShared(sharedVars) end
end

function Outfits.partyDelete(outfitName)
    local sharedVars = readShared()
    for i, outfit in ipairs(sharedVars.party or {}) do
        if outfit.name == outfitName then table.remove(sharedVars.party, i) break end
    end
    putShared(sharedVars)
end

-- new gear goes on: give it the remembered look
Ext.Osiris.RegisterListener("Equipped", 2, "after", function(itemGuid, charGuid)
    charGuid = uid(charGuid)
    if not charGuid or not Outfits.keepers[charGuid] then return end
    itemGuid = uid(itemGuid)
    if not itemGuid or Make.isRecent(itemGuid) or Make.conjured(itemGuid) or Make.light(itemGuid) then return end
    if not SLOT_NAMES[Make.slot(itemGuid) or ""] then return end
    -- swaps come in as an unequip and an equip, let both land
    Ext.Timer.WaitFor(300, function()
        local outfits = readOutfits(charGuid)
        local slotName = Make.wornSlot(charGuid, itemGuid)
        if not slotName then return end
        if not outfits.keep or outfits.noWeapons and weaponSlot(slotName) then
            if outfits.locks and outfits.locks[slotName] then lockOn(itemGuid, outfits.locks[slotName]) end
            return
        end
        local wanted = outfits.cur and outfits.cur[slotName]
        if not wanted or wanted.cosmetic then
            -- nothing was worn there before, so this piece's look is the one to keep
            outfits.cur = outfits.cur or {}
            outfits.cur[slotName] = { look = Make.look(itemGuid), dye = Make.dyeOf(itemGuid), fx = Fx.of(itemGuid) or false }
            if outfits.waiting then outfits.waiting[slotName] = nil end
            writeOutfits(charGuid, outfits)
        elseif Osi.IsInCombat(charGuid) == 1 then
            setWaiting(charGuid, slotName, true)
        else
            fitSlot(charGuid, slotName, wanted)
            -- new gear vanishing on its own looks like a bug unless you know why
            if wanted.look == HIDE then
                Osi.ShowNotification(charGuid, LC(charGuid, "%s is hidden because Keep my look is on. Show it again in the wardrobe.", LC(charGuid, SLOT_NAMES[slotName] or slotName)))
            end
        end
    end)
end)

-- Keep my look belongs to the character, so gear that comes off gets its own look back.
-- Only the kept look though, a piece someone styled differently by hand stays that way.
local offhand = { ["Melee Main Weapon"] = "Melee Offhand Weapon", ["Ranged Main Weapon"] = "Ranged Offhand Weapon" }
local leftover = {}
-- weapons the torch button put away, it wants that same one back
local putAway = {}

local function keptOn(charGuid, itemGuid)
    local itemEntity = Ext.Entity.Get(itemGuid)
    local itemVars = itemEntity and itemEntity.Vars.TrueTransmog
    if not itemVars or itemVars.preview or itemVars.cosmetic or itemVars.look == itemVars.orig or itemEntity.Vars.TrueTransmog_Put or Preview.away[itemGuid] then return end
    local outfits = readOutfits(charGuid)
    if not outfits.keep or not outfits.cur then return end
    local old = outfits.oldWeapons and outfits.oldWeapons[itemGuid]
    if old and old.look == itemVars.look then return itemVars, old end
    local itemSlot = Make.slot(itemGuid)
    for _, slotName in ipairs({ itemSlot, offhand[itemSlot or ""] }) do
        local wanted = outfits.cur[slotName]
        if wanted and not wanted.cosmetic and wanted.look == itemVars.look then return itemVars, wanted end
    end
end

-- Weapons with the kept look hang on to it until they come off, like always. There's no telling if
-- it came from keep or got picked for that very weapon, so they don't change on the spot.
function Outfits.keepWeapons(charGuid, on)
    local outfits = readOutfits(charGuid)
    if on then
        -- oldWeapons stays, one of those can still be on its way back
        outfits.noWeapons = nil
        if outfits.keep then
            local worn = snapshot(charGuid, outfits.cur, outfits.waiting)
            for _, slotName in ipairs(SLOTS) do
                if weaponSlot(slotName) then outfits.cur[slotName] = worn[slotName] end
            end
        end
        return writeOutfits(charGuid, outfits)
    end
    local old = {}
    local function check(itemGuid)
        if not weaponSlot(Make.slot(itemGuid)) then return end
        local itemVars, wanted = keptOn(charGuid, itemGuid)
        if itemVars then old[itemGuid] = wanted end
    end
    -- everything carried, not just what's in hand. putAway forgets on a load, and the weapon behind the torch is one too
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        local ok, owner = pcall(Osi.GetInventoryOwner, itemGuid)
        if ok and uid(owner) == charGuid then check(itemGuid) end
    end
    -- these still get handled if someone else has them by now
    for _, waiting in ipairs({ leftover[charGuid] or {}, putAway[charGuid] or {} }) do
        for itemGuid in pairs(waiting) do check(itemGuid) end
    end
    outfits.noWeapons, outfits.oldWeapons = true, old
    dropWeapons(outfits)
    writeOutfits(charGuid, outfits)
end

function Outfits.giveBack(charGuid, itemGuid)
    Lock(charGuid, function(release)
        local itemVars, wanted = keptOn(charGuid, itemGuid)
        local ok, owner = pcall(Osi.GetInventoryOwner, itemGuid)
        owner = ok and uid(owner)
        if not itemVars or not owner or Osi.IsEquipped(itemGuid) == 1 or Make.isRecent(itemGuid) or not Ext.Template.GetTemplate(itemVars.orig or "") then
            return release()
        end
        -- sold, given away or taken by the story: a new id there breaks buyback and quests
        if not (Osi.IsPartyMember(owner, 1) == 1 or Osi.DB_Camp_UserCampChest:Get(nil, owner)[1]) or Story.why(itemGuid, charGuid, true) then
            return release()
        end
        if Make.lightOut(charGuid) then
            putAway[charGuid] = putAway[charGuid] or {}
            putAway[charGuid][itemGuid] = true
            return release()
        end
        if wanted.fx and Fx.of(itemGuid) == wanted.fx then Fx.set(itemGuid, nil) end
        Make.add({ stats = Make.stats(itemGuid), look = itemVars.orig, orig = itemVars.orig, tpl = itemVars.orig, text = itemVars.text, plain = true,
            dye = Make.dyeOf(itemGuid), ware = Make.isWare(itemGuid), dest = uid(Osi.GetDirectInventoryOwner(itemGuid)), replace = { itemGuid },
            done = function() release() end, fail = function() release() end })
    end)
end

Ext.Osiris.RegisterListener("Unequipped", 2, "after", function(itemGuid, charGuid)
    charGuid = uid(charGuid)
    itemGuid = uid(itemGuid)
    if not charGuid or not itemGuid or not Outfits.keepers[charGuid] or Make.isRecent(itemGuid) then return end
    if putAway[charGuid] and Make.light(itemGuid) then
        -- whatever didn't go back in hand came off for good
        local items = putAway[charGuid]
        putAway[charGuid] = nil
        Ext.Timer.WaitFor(1000, function()
            for awayGuid in pairs(items) do
                if Ext.Entity.Get(awayGuid) and Osi.IsEquipped(awayGuid) ~= 1 and keptOn(charGuid, awayGuid) then Outfits.giveBack(charGuid, awayGuid) end
            end
        end)
        return
    end
    -- our own swaps delete the old piece right after, wait them out
    Ext.Timer.WaitFor(500, function()
        if not Ext.Entity.Get(itemGuid) or Osi.IsEquipped(itemGuid) == 1 or not keptOn(charGuid, itemGuid) then return end
        if Osi.IsInCombat(charGuid) == 1 then
            leftover[charGuid] = leftover[charGuid] or {}
            leftover[charGuid][itemGuid] = true
            return
        end
        Outfits.giveBack(charGuid, itemGuid)
    end)
end)

-- give gear from the fight its kept look. A body can't put things on, that waits for Resurrected
function Outfits.catchUp(charGuid)
    local outfits = readOutfits(charGuid)
    if not outfits.keep or not next(outfits.waiting or {}) or Osi.IsInCombat(charGuid) == 1 or Osi.IsDead(charGuid) == 1 then return end
    local slots = {}
    for slotName in pairs(outfits.waiting) do slots[slotName] = outfits.cur and outfits.cur[slotName] end
    fitAll(charGuid, slots)
end

Ext.Osiris.RegisterListener("Resurrected", 1, "after", function(charGuid)
    charGuid = uid(charGuid)
    if charGuid and Outfits.keepers[charGuid] then Ext.Timer.WaitFor(1000, function() Outfits.catchUp(charGuid) end) end
end)

Ext.Osiris.RegisterListener("LeftCombat", 2, "after", function(charGuid)
    charGuid = uid(charGuid)
    if not charGuid then return end
    local leftItems = leftover[charGuid]
    leftover[charGuid] = nil
    if not Outfits.keepers[charGuid] and not leftItems then return end
    Ext.Timer.WaitFor(1000, function()
        Outfits.catchUp(charGuid)
        for itemGuid in pairs(leftItems or {}) do
            if Ext.Entity.Get(itemGuid) then Outfits.giveBack(charGuid, itemGuid) end
        end
    end)
end)
