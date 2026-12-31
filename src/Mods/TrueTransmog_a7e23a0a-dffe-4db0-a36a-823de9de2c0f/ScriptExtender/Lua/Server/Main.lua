local TL_TAG = "f4a99f6c-34e9-4958-9ce7-3b4d01e61e07"

-- stats for a look shown on an empty slot. No AC, boosts or proficiency, and the item is
-- deleted when it comes off, so it can't be sold.
COSMETIC = { Helmet = "ARM_Hat", Breast = "ARM_Robe_Body", Gloves = "ARM_Gloves_Leather", Boots = "ARM_Boots_Leather",
    Cloak = "ARM_Cloak", VanityBody = "ARM_Vanity_ElegantRobe", VanityBoots = "ARM_Camp_Shoes", Underwear = "ARM_Underwear" }

local function sayTo(charGuid, message)
    Osi.ShowNotification(charGuid, message)
end

function partyList()
    local members = {}
    for _, dbRow in pairs(Osi.DB_PartyMembers:Get(nil) or {}) do
        local charGuid = uid(dbRow[1])
        -- a dismissed summon (mage hand) can leave its row behind after the entity is gone
        if charGuid and Ext.Entity.Get(charGuid) and Osi.IsSummon(charGuid) ~= 1 and Osi.GetDisplayName(charGuid) then members[#members + 1] = charGuid end
    end
    return members
end

local function inParty(charGuid)
    for _, member in ipairs(partyList()) do if member == charGuid then return true end end
    return false
end

-- the MCM ticks for people who open the wardrobe another way, host's settings count
local HIDE_SETTING = { [SPELLS.copy] = "hide_copy_spell", [SPELLS.wardrobe] = "hide_wardrobe_spell" }

-- AddSpell sticks in the save, so this only does anything once per character.
-- Summons and followers (Us on the nautiloid) join the party too and used to get them, take those back off.
local function isGuest(charGuid)
    return Osi.IsSummon(charGuid) == 1 or Osi.IsPartyFollower(charGuid) == 1
end

local function grantSpells(charGuid)
    for _, spellId in ipairs({ SPELLS.copy, SPELLS.wardrobe }) do
        local wanted = not isGuest(charGuid) and not (MCM and MCM.Get(HIDE_SETTING[spellId]) == true)
        local hasSpell = Osi.HasSpell(charGuid, spellId) == 1
        if hasSpell and not wanted then Osi.RemoveSpell(charGuid, spellId, 1)
        elseif wanted and not hasSpell then Osi.AddSpell(charGuid, spellId, 0, 0) end
    end
end

-- MCM can load after us, its events are only there once every mod has booted
Ext.Events.SessionLoaded:Subscribe(function()
    local mcmEvents = Ext.ModEvents.BG3MCM
    if not mcmEvents then return end
    local function onChange(payload)
        if not payload or payload.modUUID ~= ModuleUUID then return end
        if payload.settingId == "hide_copy_spell" or payload.settingId == "hide_wardrobe_spell" then
            for _, charGuid in ipairs(partyList()) do grantSpells(charGuid) end
        end
    end
    mcmEvents.MCM_Setting_Saved:Subscribe(onChange)
    mcmEvents.MCM_Setting_Reset:Subscribe(onChange)
end)

-- 1.0.1 built vanilla looks on the real template, which the story can react to. Move those
-- onto our copies, wherever the item is. Ones wearing a quest item's look go back to normal.
local function migrate()
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        -- the list still has items that were deleted since
        local entity = Ext.Entity.Get(itemGuid)
        local itemVars = entity and entity.Vars.TrueTransmog
        local owner = uid(Osi.GetDirectInventoryOwner(itemGuid))
        local quest = itemVars and BLACKLIST[itemVars.look]
        if itemVars and owner and not itemVars.preview and not itemVars.cosmetic and itemVars.look ~= itemVars.orig and (quest or CLONES[itemVars.look] and Make.tpl(itemGuid) == itemVars.look) then
            Make.add({
                stats = Make.stats(itemGuid),
                look = quest and itemVars.orig or itemVars.look,
                tpl = quest and itemVars.orig or nil,
                plain = quest or nil,
                orig = itemVars.orig,
                name = itemVars.name,
                text = itemVars.text,
                dye = Make.dyeOf(itemGuid),
                ware = Make.isWare(itemGuid),
                dest = owner,
                equip = Osi.IsEquipped(itemGuid) == 1 and owner or nil,
                replace = { itemGuid },
                fail = function(reason) Ext.Utils.PrintWarning("[TrueTransmog] couldn't move " .. tostring(itemGuid) .. ": " .. reason) end,
            })
        end
    end
end

-- Up to 1.1.0 a look could give its template's statuses (free elemental damage on some
-- crossbows) and any weapon look went in any hand. Strip the statuses from transmogged
-- items and put weapons held the wrong way back to normal.
function tidyHands(party)
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do pcall(Make.clean, itemGuid) end
    for _, charGuid in ipairs(party) do
        for _, slotName in ipairs(SLOTS) do
            local itemGuid = uid(Osi.GetEquippedItem(charGuid, slotName))
            local itemVars = itemGuid and HANDS[slotName] and Ext.Entity.Get(itemGuid).Vars.TrueTransmog
            local template = itemVars and itemVars.look ~= itemVars.orig and not itemVars.preview and Ext.Template.GetTemplate(itemVars.look or "")
            if template and not handsFit(slotName, Make.stats(itemGuid), itemVars.orig, itemVars.look) then
                Restore(charGuid, slotName, function() Outfits.remember(charGuid, slotName) end, function() end)
            end
        end
    end
end

-- Before 1.4.15 a spell weapon could end up as a copy that never goes away, and Keep my look
-- could put a spell weapon's see-through look on a real weapon. Clear both up, and torches
-- that got a look before 1.4.19.
function tidyConjured(party)
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        local entity = Ext.Entity.Get(itemGuid)
        local itemVars = entity and entity.Vars.TrueTransmog
        local owner = itemVars and uid(Osi.GetDirectInventoryOwner(itemGuid))
        if itemVars and not entity.IsSummon and Make.conjuredLook(itemVars.orig) then
            Ext.Utils.Print("[TrueTransmog] removing a leftover copy of a spell weapon: " .. itemGuid)
            Make.delete(itemGuid)
        elseif itemVars and owner and not itemVars.preview and not itemVars.cosmetic and itemVars.look ~= itemVars.orig and (Make.conjuredLook(itemVars.look) or Make.light(itemGuid))
            and Ext.Template.GetTemplate(itemVars.orig or "") then
            local slotName = Osi.IsEquipped(itemGuid) == 1 and Make.wornSlot(owner, itemGuid)
            if slotName then
                Restore(owner, slotName, function() end, function() end)
            else
                Make.add({ stats = Make.stats(itemGuid), look = itemVars.orig, orig = itemVars.orig, tpl = itemVars.orig, text = itemVars.text, plain = true,
                    dye = Make.dyeOf(itemGuid), ware = Make.isWare(itemGuid), dest = owner, replace = { itemGuid } })
            end
        end
    end
    Outfits.dropConjured(party)
end

-- warned items, until when picking a look again goes ahead anyway
local warned = {}

Ext.Osiris.RegisterListener("LevelGameplayStarted", 2, "after", function(level, editor)
    Convert.loaded = false
    Looks.bySlot = nil
    Preview.cur, Preview.dyes, Preview.away = {}, {}, {}
    Portrait.shown, Portrait.want, Portrait.paint = {}, {}, {}
    -- an older save of the same run can still have quests holding these
    Story.ok, warned = {}, {}
    if level:find("^SYS_CC") then return end
    local party = partyList()
    for _, charGuid in ipairs(party) do grantSpells(charGuid) end
    Outfits.load(party)
    -- the game keeps the story name but not the handle we point it at
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        pcall(Make.applyName, itemGuid)
        pcall(Make.applyIcon, itemGuid)
        pcall(Make.fixTags, itemGuid)
        -- copies that took the story flag from their look before 1.4.4
        if Ext.Entity.Get(itemGuid) and Osi.IsStoryItem(itemGuid) == 1 and not Story.real(itemGuid) then Osi.SetStoryItem(itemGuid, 0) end
    end
    Names.push()
    pcall(Preview.tidy)
    -- Transmogrification Lite redoes its own setup on load, let it finish
    Ext.Timer.WaitFor(4000, function()
        Convert.loaded = true
        -- summons are back in the party by now
        for _, dbRow in pairs(Osi.DB_PartyMembers:Get(nil) or {}) do
            local charGuid = uid(dbRow[1])
            if charGuid and isGuest(charGuid) then grantSpells(charGuid) end
        end
        pcall(Looks.dump)
        -- before anything gets copied again
        Make.fixBonds(party)
        migrate()
        tidyConjured(party)
        tidyHands(party)
        Convert.run()
        -- saved with a swap still waiting for its look
        for _, charGuid in ipairs(party) do Outfits.catchUp(charGuid) end
        Found.count(party)
        Portrait.all()
    end)
end)

Ext.Osiris.RegisterListener("CharacterJoinedParty", 1, "after", function(charGuid)
    charGuid = uid(charGuid)
    if charGuid then grantSpells(charGuid) end
    Outfits.load(partyList())
    if charGuid then Outfits.catchUp(charGuid) end
end)

-- previews and cosmetic pieces only exist while they're on
Ext.Osiris.RegisterListener("Unequipped", 2, "after", function(itemGuid, charGuid)
    itemGuid = uid(itemGuid)
    if not itemGuid or not Make.temp[itemGuid] then return end
    Make.temp[itemGuid] = nil
    if uid(charGuid) then Preview.off(uid(charGuid), itemGuid) end
    Ext.Timer.WaitFor(200, function()
        if Ext.Entity.Get(itemGuid) then Make.delete(itemGuid) end
    end)
end)

local function busyReason(caster)
    if Osi.IsInCombat(caster) == 1 then return LC(caster, "not in combat") end
end


-- change: really about to change it. Without it, for the window's lock on the slot.
local function wearable(itemGuid, charGuid, change)
    if not itemGuid then return LC(charGuid, "nothing equipped there") end
    local heldReason = Make.held(itemGuid, charGuid)
    if heldReason then return heldReason end
    local itemVars = Ext.Entity.Get(itemGuid).Vars.TrueTransmog
    if itemVars and itemVars.preview then return LC(charGuid, "still trying something on there") end
    local story, retryable = Story.why(itemGuid, charGuid, change)
    if story and retryable then
        local now = Ext.Utils.MonotonicTime()
        if not change then
            story = nil
        elseif (warned[itemGuid] or 0) > now then
            Ext.Utils.Print("[TrueTransmog] changing a story-tracked item anyway: " .. itemGuid)
            Story.ok[itemGuid] = true
            story = nil
        else
            warned[itemGuid] = now + 30000
            return LC(charGuid, "the story might still be keeping track of that one. If its quest is long done, pick the look again to change it anyway.")
        end
    end
    if story then return story end
    if Osi.IsTagged(itemGuid, TL_TAG) == 1 then return LC(charGuid, "that's still a Transmogrification Lite item, it gets converted on the next load") end
end

-- the list a look belongs in, for looks that came from Copy Look and aren't in the wardrobe
local function kindOfLook(lookId)
    if lookId == HIDE then return nil end
    if Looks.ok[lookId] then return Looks.ok[lookId] end
    local template = Ext.Template.GetTemplate(lookId)
    return template and Looks.kindOfStats(Ext.Stats.Get(tostring(template.Stats)))
end

local function changed(charGuid, itemGuid, slotName, lookId, orig)
    Portrait.touch(charGuid)
    pcall(function()
        Ext.ModEvents.TrueTransmog.LookChanged:Throw({ character = charGuid, item = itemGuid, slot = slotName, look = lookId, original = orig })
    end)
end

-- the one way a look gets changed, from the spell, the wardrobe and outfits
function ApplyNow(caster, slotName, lookId, dye, onDone, onFail)
    local wornItem = uid(Osi.GetEquippedItem(caster, slotName))
    local reason = busyReason(caster)
    if not reason and wornItem then reason = wearable(wornItem, caster, true) end
    if not reason and wornItem and MAIN[slotName] and Looks.kindOf(slotName, wornItem) ~= "Shield" and not Osi.GetEquippedItem(caster, MAIN[slotName]) then
        reason = LC(caster, "put something in your main hand first")
    end
    if not reason and not wornItem and not COSMETIC[slotName] then reason = LC(caster, "nothing equipped there") end
    if not reason and (not lookId or not Ext.Template.GetTemplate(lookId)) then reason = LC(caster, "that look doesn't exist") end
    if not reason and wornItem and lookId == Make.look(wornItem) then reason = LC(caster, "it already looks like that") end
    if not reason and (BLACKLIST[lookId] or not Make.build(lookId)) then reason = LC(caster, "that look is tied to a quest") end
    if not reason and Make.conjuredLook(lookId) then reason = LC(caster, "that's a spell's weapon, it's see-through without the spell") end
    local lookKind = Looks.kindOf(slotName, wornItem)
    if not reason and lookId ~= HIDE and kindOfLook(lookId) ~= lookKind and not Looks.allowed(lookKind, lookId) then reason = LC(caster, "that look doesn't go in that slot") end
    local oldVars = wornItem and Ext.Entity.Get(wornItem).Vars.TrueTransmog
    if not reason and wornItem and not handsFit(slotName, Make.stats(wornItem), oldVars and oldVars.orig or Make.tpl(wornItem), lookId) then
        reason = LC(caster, "that weapon is held differently, pick one that's one or two handed like yours")
    end
    if reason then return onFail(reason) end

    local wornVars = wornItem and Ext.Entity.Get(wornItem).Vars.TrueTransmog
    local before = wornItem and not (wornVars and wornVars.cosmetic) and (wornVars and wornVars.orig or Make.tpl(wornItem)) or nil
    local function finished(itemGuid)
        changed(caster, itemGuid, slotName, lookId, before)
        if onDone then onDone(itemGuid) end
    end

    if not wornItem then
        return Make.add({ stats = COSMETIC[slotName], look = lookId, cosmetic = true, dye = dye, dest = caster, equip = caster,
            slot = slotName, done = finished, fail = onFail })
    end

    local itemVars = Ext.Entity.Get(wornItem).Vars.TrueTransmog
    if itemVars and itemVars.cosmetic then
        return Make.add({ stats = Make.stats(wornItem), look = lookId, cosmetic = true, dye = dye or Make.dyeOf(wornItem), dest = caster,
            equip = caster, slot = slotName, replace = { wornItem }, done = finished, fail = onFail })
    end
    local prev = itemVars and itemVars.look ~= itemVars.orig and itemVars.look or nil
    local newName, itemText = Make.name(wornItem)
    local orig = itemVars and itemVars.orig or Make.tpl(wornItem)
    if lookId == orig then return RestoreNow(caster, slotName, onDone, onFail) end
    local template = Ext.Template.GetTemplate(orig)
    Make.add({
        stats = Make.stats(wornItem),
        look = lookId,
        orig = orig,
        name = newName,
        text = itemText,
        icon = itemVars and itemVars.icon or template and template.Icon,
        prev = prev,
        dye = dye or Make.dyeOf(wornItem),
        ware = Make.isWare(wornItem),
        dest = caster,
        equip = caster,
        slot = slotName,
        replace = { wornItem },
        done = finished,
        fail = onFail,
    })
end

function Apply(caster, slotName, lookId, dye, onDone, onFail)
    Lock(caster, function(release)
        ApplyNow(caster, slotName, lookId, dye,
            function(itemGuid)
                release()
                if onDone then onDone(itemGuid) end
            end,
            function(reason)
                release()
                onFail(reason)
            end)
    end)
end

function RestoreNow(caster, slotName, onDone, onFail)
    local wornItem = uid(Osi.GetEquippedItem(caster, slotName))
    local itemVars = wornItem and Ext.Entity.Get(wornItem).Vars.TrueTransmog
    local reason = busyReason(caster)
    if not reason and itemVars and itemVars.preview then reason = LC(caster, "still trying something on there") end
    if not reason and wornItem then reason = Make.held(wornItem, caster, true) end
    -- going back makes a new item too, and a quest may have picked this one up since its look changed
    if not reason and wornItem then
        local retryable
        reason, retryable = Story.why(wornItem, caster, true)
        if retryable and (warned[wornItem] or 0) > Ext.Utils.MonotonicTime() then
            Ext.Utils.Print("[TrueTransmog] restoring a story-tracked item anyway: " .. wornItem)
            reason = nil
        elseif retryable then
            warned[wornItem] = Ext.Utils.MonotonicTime() + 30000
            reason = LC(caster, "the story might still be keeping track of that one. If its quest is long done, pick the look again to change it anyway.")
        end
    end
    -- a cosmetic piece has nothing under it, restoring takes it off
    if not reason and itemVars and itemVars.cosmetic then
        Osi.Unequip(caster, wornItem)
        changed(caster, nil, slotName, nil, nil)
        return Ext.Timer.WaitFor(300, function() if onDone then onDone() end end)
    end
    if not reason and (not itemVars or itemVars.look == itemVars.orig) then reason = LC(caster, "it already has its own look") end
    if not reason and not Ext.Template.GetTemplate(itemVars.orig or "") then reason = LC(caster, "its original look doesn't exist anymore") end
    if reason then return onFail(reason) end
    Make.add({
        stats = Make.stats(wornItem),
        look = itemVars.orig,
        orig = itemVars.orig,
        tpl = itemVars.orig,
        text = itemVars.text,
        plain = true,
        dye = Make.dyeOf(wornItem),
        ware = Make.isWare(wornItem),
        dest = caster,
        equip = caster,
        slot = slotName,
        replace = { wornItem },
        done = function(itemGuid)
            changed(caster, itemGuid, slotName, itemVars.orig, itemVars.orig)
            if onDone then onDone(itemGuid) end
        end,
        fail = onFail,
    })
end

function Restore(caster, slotName, onDone, onFail)
    Lock(caster, function(release)
        RestoreNow(caster, slotName,
            function(itemGuid)
                release()
                if onDone then onDone(itemGuid) end
            end,
            function(reason)
                release()
                onFail(reason)
            end)
    end)
end

local function copyLook(caster, target)
    local function onFail(reason) sayTo(caster, LC(caster, "Can't transmogrify: %s.", reason)) end
    if Osi.IsItem(target) ~= 1 then return onFail(LC(caster, "that isn't an item")) end
    local slotName = Make.slot(target)
    local lookId, dye = Make.look(target), Make.dyeOf(target)
    -- one-handed weapons only ever say main hand, the off hand is the wardrobe's job
    if not SLOT_NAMES[slotName or ""] then return onFail(LC(caster, "that isn't gear the wardrobe handles")) end
    if uid(Osi.GetEquippedItem(caster, slotName)) == target then return onFail(LC(caster, "that's the item you're wearing")) end
    Preview.first(caster, function(release)
        ApplyNow(caster, slotName, lookId, dye,
            function()
                release()
                Outfits.remember(caster, slotName)
            end,
            function(reason)
                release()
                onFail(reason)
            end)
    end)
end

-- what the wardrobe shows for one character
local function readOutfit(charGuid)
    local entity = Ext.Entity.Get(charGuid)
    local body
    pcall(function() body = tostring(entity.ServerCharacter.Template.EquipmentRace) end)
    local result = { char = charGuid, name = Osi.ResolveTranslatedString(Osi.GetDisplayName(charGuid)), slots = {}, body = body, fx = Fx.of(charGuid), locks = Outfits.locks(charGuid),
        statue = Statue.of(charGuid), hidden = {} }
    for _, slotName in ipairs(SLOTS) do
        local itemGuid = uid(Osi.GetEquippedItem(charGuid, slotName))
        local preview = Preview.cur[charGuid]
        result.hidden[slotName] = Preview.hidden(charGuid, slotName)
        if preview and preview.slot == slotName then result.preview = { slot = slotName, look = preview.look } end
        local itemVars = itemGuid and Ext.Entity.Get(itemGuid).Vars.TrueTransmog
        -- a preview on an empty slot stands in for nothing
        if itemVars and itemVars.preview and not uid(itemVars.preview) then itemGuid = nil end
        if itemGuid then
            local realItem = itemVars and itemVars.preview and uid(itemVars.preview)
            local shown = realItem or itemGuid
            local realVars = realItem and Ext.Entity.Get(realItem) and Ext.Entity.Get(realItem).Vars.TrueTransmog or itemVars
            result.slots[slotName] = {
                item = shown,
                name = Osi.ResolveTranslatedString(Osi.GetDisplayName(shown)),
                look = Make.look(shown),
                orig = realVars and realVars.orig or Make.tpl(shown),
                changed = realVars ~= nil and realVars.look ~= realVars.orig,
                cosmetic = realVars ~= nil and realVars.cosmetic == true,
                prev = realVars and realVars.prev or nil,
                dye = Make.dyeOf(shown),
                fx = Fx.of(shown),
                kind = Looks.kindOf(slotName, shown),
                stats = Make.stats(shown),
                locked = wearable(shown, charGuid),
            }
        elseif COSMETIC[slotName] then
            result.slots[slotName] = { empty = true, kind = KIND[slotName] }
        end
    end
    return result
end
Outfit = readOutfit

local function userOf(peerId)
    return peerId - peerId % 65536 + 1
end

function canUse(userId, charGuid)
    if not charGuid or not inParty(charGuid) then return false end
    local hostChar = Osi.GetHostCharacter()
    return Osi.GetReservedUserID(charGuid) == userId or (hostChar and Osi.GetReservedUserID(hostChar) == userId)
end

local function onRequest(channel, handler)
    channel:SetRequestHandler(function(data, peerId)
        local userId = userOf(peerId)
        local ok, result = pcall(handler, type(data) == "table" and data or {}, userId)
        if not ok then
            Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(result))
            return { error = LU(userId, "something went wrong, check the SE console") }
        end
        return result
    end)
end

-- every party member this player may dress, for copying outfits across
local function ownChars(userId)
    local partyChars = {}
    for _, member in ipairs(partyList()) do
        if canUse(userId, member) then partyChars[#partyChars + 1] = { char = member, name = Osi.ResolveTranslatedString(Osi.GetDisplayName(member)) } end
    end
    return partyChars
end

local function readState(charGuid, userId)
    return { outfit = readOutfit(charGuid), outfits = Outfits.view(charGuid), party = Outfits.partyView(), chars = ownChars(userId),
        glows = Fx.glows(charGuid) }
end

onRequest(Net.Current, function(_, userId)
    return { char = uid(Osi.GetCurrentCharacter(userId)) }
end)

onRequest(Net.Wardrobe, function(data, userId)
    local charGuid = uid(data.char)
    if not canUse(userId, charGuid) then return { error = LU(userId, "not your character") } end
    local payload = readState(charGuid, userId)
    -- the lists only come again when the found ones changed, they're big
    local looks, dyes, listSig = Found.lists()
    if data.looks or data.have ~= listSig then
        payload.looks, payload.dyes, payload.listSig = looks, dyes, listSig
    end
    return payload
end)

-- sent once the new item is really on, so the window shows what you're wearing now
function Reply(userId, charGuid, err)
    if not err then Outfits.remember(charGuid) end
    local payload = readState(charGuid, userId)
    payload.error = err
    Net.Wardrobe:SendToClient(payload, userId)
end
local reply = Reply

-- some changes take the piece off for a moment, don't look in the middle of that
function ReplySoon(userId, charGuid)
    Ext.Timer.WaitFor(100, function()
        Lock(charGuid, function(release)
            release()
            Ext.Timer.WaitFor(100, function() Reply(userId, charGuid) end)
        end)
    end)
end

local function slotOk(slotName)
    return SLOT_NAMES[slotName or ""] ~= nil
end

Net.Apply:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId, charGuid, slotName = userOf(peerId), uid(data.char), data.slot
    if not canUse(userId, charGuid) or not slotOk(slotName) then return end
    local still = Newest(charGuid, slotName)
    Preview.first(charGuid, function(release)
        if not still() then return release() end
        local lookId = uid(data.look) or ""
        local wornItem = uid(Osi.GetEquippedItem(charGuid, slotName))
        local itemVars = wornItem and Ext.Entity.Get(wornItem).Vars.TrueTransmog
        -- showing a hidden piece again can be a Copy Look that isn't in the list, Apply still checks it
        if not (itemVars and itemVars.prev == lookId) and not Looks.allowed(Looks.kindOf(slotName, wornItem), lookId) then
            release()
            return reply(userId, charGuid, LU(userId, "that look isn't in the wardrobe"))
        end
        ApplyNow(charGuid, slotName, lookId, nil,
            function()
                release()
                Outfits.remember(charGuid, slotName)
                reply(userId, charGuid)
            end,
            function(reason)
                release()
                reply(userId, charGuid, reason)
            end)
    end)
end)

-- dyeing needs no transmog, any worn piece in the wardrobe slots can take one
Net.Dye:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId, charGuid, slotName = userOf(peerId), uid(data.char), data.slot
    if not canUse(userId, charGuid) or not slotOk(slotName) then return end
    if data.lock then
        Outfits.lock(charGuid, slotName, Colors.parse(data.lock))
        return reply(userId, charGuid)
    end
    local color = data.color and Dyes.check(data.color)
    if data.color and not color then return reply(userId, charGuid, LU(userId, "that dye isn't in the list")) end
    local still = Newest(charGuid, slotName)
    Preview.first(charGuid, function(release)
        release()
        if not data.many and not data.all and not still() then return end
        -- undo: each piece back to what it had, if it's still that piece
        if type(data.many) == "table" then
            for pickedSlot, wanted in pairs(data.many) do
                local itemGuid = slotOk(pickedSlot) and type(wanted) == "table" and uid(Osi.GetEquippedItem(charGuid, pickedSlot))
                local validDye = itemGuid and wanted.dye and Dyes.check(wanted.dye) or nil
                if itemGuid and itemGuid == uid(wanted.item) and Make.dyeOf(itemGuid) ~= validDye then
                    Dyes.apply(itemGuid, validDye)
                    Outfits.relock(charGuid, pickedSlot, validDye)
                end
            end
            return ReplySoon(userId, charGuid)
        end
        if data.all then
            for _, bodySlot in ipairs({ "Helmet", "Breast", "Gloves", "Boots", "Cloak" }) do
                local itemGuid = uid(Osi.GetEquippedItem(charGuid, bodySlot))
                if itemGuid and Make.dyeOf(itemGuid) ~= color then
                    Dyes.apply(itemGuid, color)
                    Outfits.relock(charGuid, bodySlot, color)
                end
            end
            return ReplySoon(userId, charGuid)
        end
        local wornItem = uid(Osi.GetEquippedItem(charGuid, slotName))
        if not wornItem then return reply(userId, charGuid, LU(userId, "nothing worn there")) end
        if Make.conjured(wornItem) then return reply(userId, charGuid, LU(userId, "summoned weapons only last a few turns, they can't change look")) end
        Dyes.apply(wornItem, color)
        Outfits.relock(charGuid, slotName, color)
        ReplySoon(userId, charGuid)
    end)
end)

-- Everything on a character and in their bags back to normal, effects too. Keep my look goes
-- off or it would put the looks straight back. One slot at a time so the hands don't mix.
local function restoreAll(charGuid, onDone)
    Outfits.keep(charGuid, false)
    Fx.set(charGuid, nil)
    local function restoreBagged()
        for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
            local entity = Ext.Entity.Get(itemGuid)
            local itemVars = entity and entity.Vars.TrueTransmog
            local ok, owner = pcall(Osi.GetInventoryOwner, itemGuid)
            if itemVars and ok and uid(owner) == charGuid and Osi.IsEquipped(itemGuid) ~= 1 and not itemVars.preview and not itemVars.cosmetic
                and itemVars.look ~= itemVars.orig and Ext.Template.GetTemplate(itemVars.orig or "") and not Story.why(itemGuid, charGuid, true) then
                Fx.set(itemGuid, nil)
                Make.add({ stats = Make.stats(itemGuid), look = itemVars.orig, orig = itemVars.orig, tpl = itemVars.orig, text = itemVars.text, plain = true,
                    dye = Make.dyeOf(itemGuid), ware = Make.isWare(itemGuid), dest = uid(Osi.GetDirectInventoryOwner(itemGuid)), replace = { itemGuid } })
            end
        end
        Ext.Timer.WaitFor(1000, onDone)
    end
    local function step(i)
        local slotName = SLOTS[i]
        if not slotName then return restoreBagged() end
        local itemGuid = uid(Osi.GetEquippedItem(charGuid, slotName))
        if not itemGuid then return step(i + 1) end
        Fx.set(itemGuid, nil)
        RestoreNow(charGuid, slotName, function() step(i + 1) end, function() step(i + 1) end)
    end
    step(1)
end

Net.Restore:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId, charGuid, slotName = userOf(peerId), uid(data.char), data.slot
    if not canUse(userId, charGuid) or not (data.all or slotOk(slotName)) then return end
    if busyReason(charGuid) then return reply(userId, charGuid, busyReason(charGuid)) end
    Preview.first(charGuid, function(release)
        local function finish(reason)
            release()
            reply(userId, charGuid, reason)
        end
        if data.all then return restoreAll(charGuid, function() finish() end) end
        RestoreNow(charGuid, slotName, function()
            Outfits.remember(charGuid, slotName)
            finish()
        end, finish)
    end)
end)

-- an effect on a worn piece, or on the character when there's no slot
Net.Fx:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId, charGuid = userOf(peerId), uid(data.char)
    if not canUse(userId, charGuid) then return end
    if data.glow then
        Fx.hideGlow(tostring(data.glow), data.hide == true)
        return Ext.Timer.WaitFor(300, function() reply(userId, charGuid) end)
    end
    if data.slot and not slotOk(data.slot) then return end
    if data.fx and not FX_OK[data.fx] then return reply(userId, charGuid, LU(userId, "that effect isn't in the list")) end
    Preview.first(charGuid, function(release)
        release()
        local target = charGuid
        if data.slot then target = uid(Osi.GetEquippedItem(charGuid, data.slot)) end
        if not target then return reply(userId, charGuid, LU(userId, "nothing worn there")) end
        if data.slot and Make.conjured(target) then return reply(userId, charGuid, LU(userId, "summoned weapons only last a few turns, they can't change look")) end
        if data.scrub and data.slot then
            -- the effect picked for the piece isn't stuck, it stays
            local picked = Fx.of(target)
            Make.scrub(target)
            Fx.set(target, picked)
        else
            Fx.set(target, data.fx)
            if data.slot then Outfits.touchUp(charGuid, data.slot, "fx", data.fx or false) end
        end
        Ext.Timer.WaitFor(200, function() reply(userId, charGuid) end)
    end)
end)

local function outfitOp(data, userId, charGuid)
    local err, mustWait
    if data.op == "save" then
        err = Outfits.save(charGuid, data.name)
    elseif data.op == "delete" then
        Outfits.delete(charGuid, data.name)
    elseif data.op == "keep" then
        Outfits.keep(charGuid, data.on == true)
    elseif data.op == "keepWeapons" then
        Outfits.keepWeapons(charGuid, data.on == true)
        -- no look changed, nothing to note down
        return Net.Wardrobe:SendToClient(readState(charGuid, userId), userId)
    elseif data.op == "wear" then
        err = Outfits.wear(charGuid, data.name, data.colors == true)
        mustWait = not err
    elseif data.op == "copy" then
        local target = uid(data.to)
        if canUse(userId, target) then err = Outfits.copy(charGuid, data.name, target) else err = LU(userId, "not your character") end
    elseif data.op == "import" then
        err = Outfits.import(charGuid, data.outfit)
    elseif data.op == "partySave" then
        local members = {}
        for _, member in ipairs(ownChars(userId)) do members[#members + 1] = member.char end
        err = Outfits.partySave(data.name, members, userId)
    elseif data.op == "partyWear" then
        local members = {}
        for _, member in ipairs(ownChars(userId)) do members[#members + 1] = member.char end
        err = Outfits.partyWear(data.name, members, userId)
        mustWait = not err
    elseif data.op == "partyDelete" then
        Outfits.partyDelete(data.name)
    elseif data.op == "statue" then
        err = busyReason(charGuid) or not Statue.of(charGuid) and LU(userId, "you don't have a statue")
        if not err then return Statue.update(charGuid, function() reply(userId, charGuid) end) end
    end
    -- the first turn queues all the pieces, so the second one is after the last of them
    if mustWait then
        return Lock(charGuid, function(release)
            release()
            Lock(charGuid, function(unlock)
                unlock()
                reply(userId, charGuid)
            end)
        end)
    end
    reply(userId, charGuid, err)
end

Net.Outfits:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId, charGuid = userOf(peerId), uid(data.char)
    if not canUse(userId, charGuid) then return end
    Preview.first(charGuid, function(release)
        release()
        outfitOp(data, userId, charGuid)
    end)
end)

-- the full outfit, for writing to a file on the player's side
onRequest(Net.Export, function(data, userId)
    local charGuid = uid(data.char)
    if not canUse(userId, charGuid) then return { error = LU(userId, "not your character") } end
    return { outfit = Outfits.get(charGuid, data.name) }
end)

local targets = {}

Ext.Osiris.RegisterListener("UsingSpellOnTarget", 6, "after", function(caster, target, spellName, spellType, element, action)
    if spellName == SPELLS.copy then targets[uid(caster)] = uid(target) end
end)

Ext.Osiris.RegisterListener("CastedSpell", 5, "after", function(caster, spellName, spellType, element, action)
    caster = uid(caster)
    if not caster then return end
    if spellName == SPELLS.copy then
        local target = targets[caster]
        targets[caster] = nil
        if target then copyLook(caster, target) end
    elseif spellName == SPELLS.wardrobe then
        local userId = Osi.GetReservedUserID(caster)
        if userId then Net.Open:SendToClient({ char = caster }, userId) end
    end
end)
