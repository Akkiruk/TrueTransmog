-- Trying a look on before keeping it. The real piece goes to the bag and a stand-in with
-- plain stats (no AC, no boosts) wears the look, so a preview never gives or costs anything.
-- Dye previews just dye the real piece and put the old colour back after.
-- away: real pieces waiting in the bag, Keep my look would swap them for a plain copy
Preview = { cur = {}, dyes = {}, away = {} }

-- stand-in stats for slots that have no cosmetic stats in Main
local STAND_IN = { Melee = "WPN_Dagger", Ranged = "WPN_Shortbow", Shield = "ARM_Shield", Instrument = "ARM_Instrument_Flute" }

-- armour and weapons don't show in camp clothes, camp clothes don't show in armour
local SET = { VanityBody = 1, VanityBoots = 1 }
for _, slotName in ipairs({ "Helmet", "Breast", "Gloves", "Boots", "Cloak", "Melee Main Weapon", "Melee Offhand Weapon",
    "Ranged Main Weapon", "Ranged Offhand Weapon" }) do SET[slotName] = 0 end

-- why a look on that slot can't be seen right now
function Preview.hidden(charGuid, slotName)
    local armorSet = Osi.GetArmourSet(charGuid)
    if SET[slotName] and SET[slotName] ~= armorSet then return armorSet == 1 and "camp" or "armour" end
    local playerData = Ext.Entity.Get(charGuid).ServerCharacter.PlayerData
    if slotName == "Helmet" and playerData and playerData.HelmetOption == 0 then return "helmet" end
end

local function standIn(slotName, lookKind, realItem)
    -- a shortbow needs both hands and knocks a pair of hand crossbows out of place
    if lookKind == "Ranged" and realItem and handsOf(Make.stats(realItem)) == "one" then return "WPN_HandCrossbow" end
    return STAND_IN[lookKind] or COSMETIC[slotName]
end

local function isStandIn(itemGuid)
    local entity = itemGuid and Ext.Entity.Get(itemGuid)
    local itemVars = entity and entity.Vars.TrueTransmog
    return itemVars ~= nil and itemVars.preview ~= nil
end

-- The real piece back on, from wherever it ended up. A sorting mod may have put it in a bag
-- meanwhile. Equip can get refused, so it tries a few times. It's left alone if something
-- else went on in that slot or the player gave it away.
function Preview.putBack(charGuid, realItem, slotName, onDone, tries)
    tries = tries or 0
    local function finish()
        local entity = realItem and Ext.Entity.Get(realItem)
        if realItem then Preview.away[realItem] = nil end
        if entity then
            entity.Vars.TrueTransmog_Put = nil
            local itemVars = entity.Vars.TrueTransmog
            if itemVars and itemVars.cosmetic then
                if Osi.IsEquipped(realItem) == 1 then Make.temp[realItem] = true else Make.delete(realItem) end
            elseif Osi.IsEquipped(realItem) ~= 1 then
                -- it came off for good after all
                Outfits.giveBack(charGuid, realItem)
            end
        end
        if onDone then onDone() end
    end
    if not realItem or not Ext.Entity.Get(realItem) or Osi.IsEquipped(realItem) == 1 or tries >= 8 then return finish() end
    local there = slotName and uid(Osi.GetEquippedItem(charGuid, slotName))
    if there and not isStandIn(there) then return finish() end
    local ok, owner = pcall(Osi.GetInventoryOwner, realItem)
    owner = ok and uid(owner) or nil
    if owner and owner ~= charGuid then return finish() end
    Ext.Entity.Get(realItem).Vars.TrueTransmog_Put = { char = charGuid, slot = slotName }
    Make.mark(realItem)
    if uid(Osi.GetDirectInventoryOwner(realItem)) ~= charGuid then Osi.ToInventory(realItem, charGuid, 1, 0, 0) end
    Ext.Timer.WaitFor(150, function()
        if Ext.Entity.Get(realItem) and Osi.IsEquipped(realItem) ~= 1 then Osi.Equip(charGuid, realItem) end
        Ext.Timer.WaitFor(350, function() Preview.putBack(charGuid, realItem, slotName, onDone, tries + 1) end)
    end)
end

local function dyeBack(itemGuid, color)
    local entity = Ext.Entity.Get(itemGuid)
    if not entity then return end
    if Make.dyeOf(itemGuid) ~= color then Dyes.apply(itemGuid, color) end
    entity.Vars.TrueTransmog_Dye = nil
end

-- back to how it was: stand-in off and gone, real piece back on, dye back
function Preview.stopNow(charGuid, onDone)
    local dyePreview = Preview.dyes[charGuid]
    if dyePreview then
        Preview.dyes[charGuid] = nil
        dyeBack(dyePreview.item, dyePreview.color)
    end
    local preview = Preview.cur[charGuid]
    if not preview then return onDone() end
    Preview.cur[charGuid] = nil
    if preview.set then Osi.SetArmourSet(charGuid, preview.set) end
    if preview.item and Ext.Entity.Get(preview.item) then return Preview.drop(charGuid, preview.item, preview.slot, preview.real, onDone) end
    Preview.putBack(charGuid, preview.real, preview.slot, onDone)
end

-- anything that changes gear goes through here, so it never works on a stand-in
function Preview.first(charGuid, action, oops)
    Lock(charGuid, function(release)
        Preview.stopNow(charGuid, function() action(release) end)
    end, oops)
end

function Preview.stop(charGuid, after)
    Preview.first(charGuid, function(release)
        release()
        if after then after() end
    end)
end

local function lookNow(charGuid, slotName, lookId, onDone, onFail)
    if Osi.IsInCombat(charGuid) == 1 then return onFail(LC(charGuid, "not in combat")) end
    local preview = Preview.cur[charGuid]
    if preview and (preview.slot ~= slotName or not Ext.Entity.Get(preview.item) or Osi.IsEquipped(preview.item) ~= 1) or Preview.dyes[charGuid] then
        return Preview.stopNow(charGuid, function() lookNow(charGuid, slotName, lookId, onDone, onFail) end)
    end
    local wornItem = uid(Osi.GetEquippedItem(charGuid, slotName))
    -- a stand-in nobody remembers
    if not preview and isStandIn(wornItem) then
        return Preview.drop(charGuid, wornItem, slotName, nil, function() onFail(LC(charGuid, "your own gear is back on, try again")) end)
    end
    local realItem = wornItem
    if preview then realItem = preview.real and Ext.Entity.Get(preview.real) and preview.real or nil end
    local story = realItem and Story.why(realItem, charGuid, true)
    if story then return onFail(story) end
    if not realItem and not COSMETIC[slotName] then return onFail(LC(charGuid, "nothing equipped there")) end
    local heldReason = realItem and Make.held(realItem, charGuid)
    if heldReason then return onFail(heldReason) end
    local lookKind = Looks.kindOf(slotName, realItem)
    if MAIN[slotName] and lookKind ~= "Shield" and not Osi.GetEquippedItem(charGuid, MAIN[slotName]) then
        return onFail(LC(charGuid, "put something in your main hand first"))
    end
    local statsName = standIn(slotName, lookKind, realItem)
    if not statsName then return onFail(LC(charGuid, "nothing to preview on there")) end
    if not Looks.allowed(lookKind, lookId) then return onFail(LC(charGuid, "that look isn't in the wardrobe")) end
    local realVars = realItem and Ext.Entity.Get(realItem).Vars.TrueTransmog
    if not handsFit(slotName, realItem and Make.stats(realItem) or statsName, realItem and (realVars and realVars.orig or Make.tpl(realItem)), lookId) then
        return onFail(LC(charGuid, "that weapon is held differently, pick one that's one or two handed like yours"))
    end
    local template = Make.build(lookId)
    if not template then return onFail(LC(charGuid, "that look is tied to a quest")) end
    local armorSet = preview and preview.set
    if not preview and SET[slotName] and Osi.GetArmourSet(charGuid) ~= SET[slotName] then armorSet = Osi.GetArmourSet(charGuid) end
    -- it goes back on after, so coming off now mustn't delete it
    local ownCosmetic = not preview and realVars and realVars.cosmetic
    if ownCosmetic then Make.temp[realItem] = nil end
    if realItem then Preview.away[realItem] = true end
    Make.add({
        stats = statsName,
        look = lookId,
        tpl = template,
        preview = realItem or "",
        dye = realItem and Make.dyeOf(realItem) or nil,
        dest = charGuid,
        equip = charGuid,
        slot = slotName,
        out = not preview and realItem or nil,
        replace = preview and { preview.item } or nil,
        done = function(itemGuid)
            Preview.cur[charGuid] = { slot = slotName, look = lookId, item = itemGuid, real = realItem, set = armorSet }
            if armorSet then
                Osi.SetArmourSet(charGuid, SET[slotName])
                local entity = Ext.Entity.Get(itemGuid)
                local itemVars = entity.Vars.TrueTransmog
                itemVars.set = armorSet
                entity.Vars.TrueTransmog = itemVars
            end
            -- a fight may have started while it was being made, or it never went on
            if Osi.IsInCombat(charGuid) == 1 or Osi.IsEquipped(itemGuid) ~= 1 then
                return Preview.stopNow(charGuid, function() onFail(LC(charGuid, "couldn't put that on right now")) end)
            end
            onDone(itemGuid)
        end,
        fail = function(reason)
            if ownCosmetic and Osi.IsEquipped(realItem) == 1 then Make.temp[realItem] = true end
            if realItem and not preview then Preview.away[realItem] = nil end
            onFail(reason)
        end,
    })
end

function Preview.look(charGuid, slotName, lookId, onDone, onFail, still)
    Lock(charGuid, function(release)
        if still and not still() then return release() end
        lookNow(charGuid, slotName, lookId,
            function(itemGuid)
                release()
                onDone(itemGuid)
            end,
            function(reason)
                release()
                onFail(reason)
            end)
    end, onFail)
end

-- a stand-in that shouldn't be there: gone, and what it stood in for back on
function Preview.drop(charGuid, itemGuid, slotName, realItem, onDone)
    local itemEntity = Ext.Entity.Get(itemGuid)
    local itemVars = itemEntity and itemEntity.Vars.TrueTransmog
    realItem = realItem or itemVars and uid(itemVars.preview)
    Make.temp[itemGuid] = nil
    -- the stand-in is about to be gone, from here on only this says what belongs there
    local realEntity = realItem and Ext.Entity.Get(realItem)
    if realEntity then realEntity.Vars.TrueTransmog_Put = { char = charGuid, slot = slotName } end
    local function finish() if onDone then onDone() end end
    Make.aside(charGuid, slotName, function(restore)
        if Ext.Entity.Get(itemGuid) then
            if Osi.IsEquipped(itemGuid) == 1 then Osi.Unequip(charGuid, itemGuid) end
            Ext.Timer.WaitFor(150, function()
                if Ext.Entity.Get(itemGuid) then Make.delete(itemGuid) end
            end)
        end
        Ext.Timer.WaitFor(300, function()
            Preview.putBack(charGuid, realItem, slotName, function() restore(finish) end)
        end)
    end)
end

-- the stand-in came off by hand, or something else went on over it
function Preview.off(charGuid, itemGuid)
    Lock(charGuid, function(release)
        local preview = Preview.cur[charGuid]
        if not preview or preview.item ~= itemGuid then return release() end
        Preview.stopNow(charGuid, release)
    end)
end

local function dyeNow(charGuid, slotName, color, onDone, onFail)
    local dyePreview = Preview.dyes[charGuid]
    local wornItem = uid(Osi.GetEquippedItem(charGuid, slotName))
    if Preview.cur[charGuid] or dyePreview and dyePreview.item ~= wornItem then
        return Preview.stopNow(charGuid, function() dyeNow(charGuid, slotName, color, onDone, onFail) end)
    end
    if not wornItem then return onFail(LC(charGuid, "nothing worn there")) end
    if isStandIn(wornItem) then return onFail(LC(charGuid, "still trying something on there")) end
    if not dyePreview then
        dyePreview = { item = wornItem, slot = slotName, color = Make.dyeOf(wornItem) }
        Preview.dyes[charGuid] = dyePreview
        -- in the save too, or saving now would make the dye stick
        Ext.Entity.Get(wornItem).Vars.TrueTransmog_Dye = { color = dyePreview.color or false }
    end
    Dyes.apply(wornItem, color)
    onDone()
end

function Preview.dye(charGuid, slotName, color, onDone, onFail)
    Lock(charGuid, function(release)
        dyeNow(charGuid, slotName, color,
            function()
                release()
                onDone()
            end,
            function(reason)
                release()
                onFail(reason)
            end)
    end, onFail)
end

-- keep what's being previewed: for a dye that's just forgetting the old colour
function Preview.keep(charGuid, onDone, onFail)
    Lock(charGuid, function(release)
        local function refuse(reason)
            release()
            onFail(reason)
        end
        local function accept()
            release()
            onDone()
        end
        local dyePreview = Preview.dyes[charGuid]
        if dyePreview then
            Preview.dyes[charGuid] = nil
            local entity = Ext.Entity.Get(dyePreview.item)
            if entity then
                entity.Vars.TrueTransmog_Dye = nil
                Outfits.touchUp(charGuid, dyePreview.slot, "dye", Make.dyeOf(dyePreview.item))
            end
            return accept()
        end
        local preview = Preview.cur[charGuid]
        if not preview then return refuse(LC(charGuid, "nothing to keep")) end
        Preview.stopNow(charGuid, function()
            if preview.real and uid(Osi.GetEquippedItem(charGuid, preview.slot)) ~= preview.real then
                return refuse(LC(charGuid, "your own piece isn't back on, try again"))
            end
            ApplyNow(charGuid, preview.slot, preview.look, nil, function()
                Outfits.remember(charGuid, preview.slot)
                accept()
            end, refuse)
        end)
    end, onFail)
end

-- a preview left on when the game saved: put the real piece back. Cosmetic pieces lying in
-- a bag shouldn't exist, those go too.
function Preview.tidy()
    Make.temp = {}
    local kept = {}
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog_Put") or {}) do
        local itemEntity = Ext.Entity.Get(itemGuid)
        local itemVars = itemEntity and itemEntity.Vars.TrueTransmog_Put
        -- saved halfway through a swap: the new one is there, so the old one goes
        for _, oldItem in ipairs(itemVars and itemVars.old or {}) do
            if Ext.Entity.Get(oldItem) then Make.delete(oldItem) end
        end
        if itemVars and not itemVars.char then itemEntity.Vars.TrueTransmog_Put = nil end
        if itemVars and itemVars.char then
            kept[itemGuid] = true
            Lock(itemVars.char, function(release) Ext.Timer.WaitFor(400, function() Preview.putBack(itemVars.char, itemGuid, itemVars.slot, release) end) end)
        end
    end
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog_Dye") or {}) do
        local itemEntity = Ext.Entity.Get(itemGuid)
        local itemVars = itemEntity and itemEntity.Vars.TrueTransmog_Dye
        if itemVars then pcall(dyeBack, itemGuid, itemVars.color or nil) end
    end
    local tagged = Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}
    for _, itemGuid in ipairs(tagged) do
        local itemEntity = Ext.Entity.Get(itemGuid)
        local itemVars = itemEntity and itemEntity.Vars.TrueTransmog
        if itemVars and uid(itemVars.preview) then kept[uid(itemVars.preview)] = true end
    end
    for _, itemGuid in ipairs(tagged) do
        local itemEntity = Ext.Entity.Get(itemGuid)
        local itemVars = itemEntity and itemEntity.Vars.TrueTransmog
        if itemVars and itemVars.preview then
            local owner = uid(Osi.GetDirectInventoryOwner(itemGuid))
            local realItem = uid(itemVars.preview)
            if itemVars.set and owner and Osi.IsCharacter(owner) == 1 then Osi.SetArmourSet(owner, itemVars.set) end
            local slotName = owner and Osi.IsCharacter(owner) == 1 and Make.wornSlot(owner, itemGuid)
            if not slotName then Make.delete(itemGuid) end
            if owner and realItem and Osi.IsCharacter(owner) == 1 then
                local realEntity = Ext.Entity.Get(realItem)
                if realEntity then realEntity.Vars.TrueTransmog_Put = { char = owner, slot = slotName or nil } end
                Lock(owner, function(release)
                    if slotName then return Preview.drop(owner, itemGuid, slotName, realItem, release) end
                    Ext.Timer.WaitFor(150, function() Preview.putBack(owner, realItem, nil, release) end)
                end)
            elseif slotName then
                Lock(owner, function(release) Preview.drop(owner, itemGuid, slotName, nil, release) end)
            end
        elseif itemVars and itemVars.cosmetic then
            if Osi.IsEquipped(itemGuid) == 1 then Make.temp[itemGuid] = true elseif not kept[itemGuid] then Make.delete(itemGuid) end
        end
    end
end

-- a stand-in is still a real dagger or shield, it can't be in a fight
Ext.Osiris.RegisterListener("EnteredCombat", 2, "after", function(object)
    local charGuid = uid(object)
    for _, preview in ipairs(partyList()) do if preview == charGuid then return Preview.stop(charGuid) end end
end)

Ext.Osiris.RegisterListener("CharacterLeftParty", 1, "after", function(charGuid)
    charGuid = uid(charGuid)
    if charGuid then Preview.stop(charGuid) end
end)

-- their window is gone and can't say stop anymore
Ext.Osiris.RegisterListener("UserDisconnected", 3, "after", function()
    for _, charGuid in ipairs(partyList()) do
        Preview.stop(charGuid)
    end
end)

Net.Preview:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId = peerId - peerId % 65536 + 1
    local charGuid, slotName = uid(data.char), data.slot
    if not canUse(userId, charGuid) then return end
    local function replyOk() ReplySoon(userId, charGuid) end
    local function onFail(reason) Reply(userId, charGuid, reason) end
    if data.op == "stop" then
        return Preview.stop(charGuid, replyOk)
    elseif data.op == "keep" then
        return Preview.keep(charGuid, replyOk, onFail)
    end
    if not SLOT_NAMES[slotName or ""] then return end
    if data.op == "dye" then
        local color = data.color and Dyes.check(data.color)
        if data.color and not color then return onFail(LU(userId, "that dye isn't in the list")) end
        return Preview.dye(charGuid, slotName, color, replyOk, onFail)
    end
    Preview.look(charGuid, slotName, uid(data.look) or "", replyOk, onFail, Newest(charGuid, slotName))
end)
