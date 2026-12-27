-- Party portraits in the gear you see. A player's own game draws it and the host shows it to
-- everyone, but only for now: the original goes straight back on this side without telling
-- anyone, so ours is never what gets saved.
Portrait = { shown = {}, want = {}, on = {}, tries = {}, paint = {} }

local SLOTS_SEEN = { Helmet = true, Breast = true, Cloak = true, Gloves = true, Boots = true, Underwear = true, VanityBody = true, VanityBoots = true }
-- in camp the camp clothes and shoes get drawn as chest and boots
local CAMP = { Breast = "VanityBody", Boots = "VanityBoots" }
local pending = {}

local function readLook(charGuid)
    local gear, signature, changed = {}, {}, false
    local armorSet = Ext.Entity.Get(charGuid).ArmorSetState
    -- camp hides the armour even with no camp clothes on
    local camp = armorSet and tostring(armorSet.State) == "Vanity"
    -- Hide Helmet in the character sheet, 0 is always hidden
    local playerData = Ext.Entity.Get(charGuid).ServerCharacter.PlayerData
    local noHat = playerData and playerData.HelmetOption == 0
    for _, slotName in ipairs(camp and { "Breast", "Boots" } or { "Helmet", "Breast", "Cloak", "Gloves", "Boots", "Underwear" }) do
        local realSlot = camp and CAMP[slotName] or slotName
        local itemGuid = not (noHat and slotName == "Helmet") and uid(Osi.GetEquippedItem(charGuid, realSlot))
        local itemEntity = itemGuid and Ext.Entity.Get(itemGuid)
        local lookId = itemEntity and Make.look(itemGuid)
        -- boots and underwear are out of the picture, unless they wear a hat or a shirt
        if lookId and (slotName == "Boots" or slotName == "Underwear") then
            local template = Ext.Template.GetTemplate(lookId)
            local lookKind = Looks.ok[lookId] or template and Looks.kindOfStats(Ext.Stats.Get(tostring(template.Stats)))
            if lookKind == KIND[slotName] or lookId == HIDE then itemEntity = nil end
        end
        if itemEntity then
            local itemVars = itemEntity.Vars.TrueTransmog
            if itemVars and itemVars.look ~= itemVars.orig or itemVars and itemVars.cosmetic or Make.dyeOf(itemGuid) then changed = true end
            if lookId ~= HIDE then
                gear[slotName] = { tpl = Make.build(lookId) or lookId, dye = Make.dyeOf(itemGuid), item = itemGuid, slot = realSlot }
                signature[#signature + 1] = slotName .. gear[slotName].tpl .. tostring(gear[slotName].dye)
            end
        end
    end
    signature[#signature + 1] = Portrait.paint[charGuid]
    return gear, table.concat(signature, "|"), changed or (Portrait.paint[charGuid] or ""):sub(1, 1) == "p"
end

-- icon: the picture everyone should see, nil for the one the game made
local function showIcon(charGuid, icon)
    local entity = Ext.Entity.Get(charGuid)
    if not entity or not entity.CustomIcon then return end
    local original = entity.CustomIcon.Icon
    if icon then entity.CustomIcon.Icon = icon end
    entity:Replicate("CustomIcon")
    if not icon then return end
    Ext.Timer.WaitFor(300, function()
        local current = Ext.Entity.Get(charGuid)
        -- unless the magic mirror made a new one just then
        if current and current.CustomIcon and current.CustomIcon.Icon == icon then current.CustomIcon.Icon = original end
    end)
end

local function refresh(charGuid)
    local entity = Ext.Entity.Get(charGuid)
    local userId = Osi.GetReservedUserID(charGuid)
    if not entity or not entity.CustomIcon or not userId then return end
    if Preview.cur[charGuid] or Osi.IsInCombat(charGuid) == 1 then return Portrait.touch(charGuid, 4000) end
    local gear, signature, changed = readLook(charGuid)
    if not changed or Portrait.on[userId] == false then
        if Portrait.shown[charGuid] then
            Portrait.shown[charGuid], Portrait.want[charGuid] = nil, nil
            showIcon(charGuid, nil)
        end
        return
    end
    if Portrait.want[charGuid] == signature then return end
    if Portrait.tries[charGuid] and Portrait.tries[charGuid].sig ~= signature then Portrait.tries[charGuid] = nil end
    Portrait.want[charGuid] = signature
    Net.Portrait:SendToClient({ char = charGuid, eq = gear, sig = signature }, userId)
end

function Portrait.touch(charGuid, delay)
    if pending[charGuid] then return end
    pending[charGuid] = true
    Ext.Timer.WaitFor(delay or 2000, function()
        pending[charGuid] = nil
        if Ext.Entity.Get(charGuid) then refresh(charGuid) end
    end)
end

-- hiding the helmet and switching to camp clothes don't send an event, so look every so often
local lastSeen, watching = {}, false
local function watch()
    pcall(function()
        for _, charGuid in ipairs(partyList()) do
            local entity = Ext.Entity.Get(charGuid)
            local playerData = entity and entity.ServerCharacter and entity.ServerCharacter.PlayerData
            local state = tostring(playerData and playerData.HelmetOption) .. tostring(entity and entity.ArmorSetState and entity.ArmorSetState.State)
            if lastSeen[charGuid] and lastSeen[charGuid] ~= state then Portrait.touch(charGuid, 500) end
            lastSeen[charGuid] = state
        end
    end)
    Ext.Timer.WaitFor(1500, watch)
end

function Portrait.all(again)
    for _, charGuid in ipairs(partyList()) do
        if again then Portrait.want[charGuid] = nil end
        Portrait.touch(charGuid)
    end
    if not watching then
        watching = true
        watch()
    end
end

local CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local PAIRS = {}
for i = 0, 4095 do
    local high, low = math.floor(i / 64) + 1, i % 64 + 1
    PAIRS[CHARS:sub(high, high) .. CHARS:sub(low, low)] = i
end

local function decode(encoded)
    local padding = #encoded:match("=*$")
    if padding > 2 or #encoded % 4 ~= 0 then return nil end
    encoded = encoded:gsub("=", "A")
    local bytes, count, toChar = {}, 0, string.char
    for i = 1, #encoded, 4 do
        local first, second = PAIRS[encoded:sub(i, i + 1)], PAIRS[encoded:sub(i + 2, i + 3)]
        if not first or not second then return nil end
        count = count + 1
        bytes[count] = toChar(first >> 4, (first & 15) * 16 + (second >> 8), second & 255)
    end
    local decoded = table.concat(bytes)
    return decoded:sub(1, #decoded - padding)
end

Net.Portrait:SetHandler(function(data, peerId)
    data = type(data) == "table" and data or {}
    local userId = peerId - peerId % 65536 + 1
    if data.op == "on" then
        Portrait.on[userId] = data.on == true
        -- a game that just joined has the saved portraits, show them all again
        return Portrait.all(true)
    end
    local charGuid = uid(data.char)
    if not canUse(userId, charGuid) then return end
    if data.op == "paint" then
        if Osi.GetReservedUserID(charGuid) ~= userId or type(data.sig) ~= "string" or #data.sig > 20 then return end
        Portrait.paint[charGuid] = data.sig
        return Portrait.touch(charGuid)
    end
    if data.sig ~= Portrait.want[charGuid] then return end
    -- their game was still loading the character, most likely
    if data.op == "failed" then
        local attempt = Portrait.tries[charGuid] or { sig = data.sig, n = 0 }
        attempt.n = attempt.n + 1
        Portrait.tries[charGuid] = attempt
        if attempt.n > 4 then return end
        Portrait.want[charGuid] = nil
        return Portrait.touch(charGuid, 5000 * attempt.n)
    end
    Portrait.tries[charGuid] = nil
    if data.op == "black" then
        -- some dyes and materials do that to the renderer, a second try comes out the same
        if Portrait.shown[charGuid] then showIcon(charGuid, nil) end
        Portrait.shown[charGuid] = nil
        return
    end
    local image = type(data.icon) == "string" and #data.icon < 100000 and decode(data.icon)
    if not image or image:sub(1, 4) ~= "RIFF" or image:sub(9, 12) ~= "WEBP" then return end
    Portrait.shown[charGuid] = true
    showIcon(charGuid, image)
end)

local function onGearChange(itemGuid, rawChar)
    local charGuid = uid(rawChar)
    if not charGuid or not SLOTS_SEEN[Make.slot(uid(itemGuid) or "") or ""] then return end
    for _, member in ipairs(partyList()) do if member == charGuid then return Portrait.touch(charGuid) end end
end

Ext.Osiris.RegisterListener("Equipped", 2, "after", onGearChange)
Ext.Osiris.RegisterListener("Unequipped", 2, "after", onGearChange)
