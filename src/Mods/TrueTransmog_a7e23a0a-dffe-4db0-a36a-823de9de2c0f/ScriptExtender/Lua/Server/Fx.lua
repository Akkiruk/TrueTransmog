-- Looks-only effects from the wardrobe. They're statuses (Status_TrueTransmog.txt) that share
-- one stack, so a new one replaces the old, and they sit on the item or the character.
Fx = {}

function Fx.of(itemGuid)
    for _, effect in ipairs(FX) do
        if Osi.HasActiveStatus(itemGuid, effect.id) == 1 then return effect.id end
    end
end

-- Glow from other things' statuses, like an aura on some amulet. Emptying the status's
-- StatusEffect only changes how it looks, its boosts and aura keep working. It's the stat
-- itself, so it counts for everyone in the game.
local function noGlow()
    return Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_NoGlow or {}
end
Fx.noGlow = noGlow

-- not kept in the save, it goes back on every load. Without TT the glow just comes back
local function setEffect(statusName, effect)
    local statEntry = Ext.Stats.Get(statusName)
    if not statEntry then return end
    statEntry.StatusEffect = effect
    statEntry:Sync(false)
end

-- An effect already showing stays until the status goes on again. Taking it off and putting it
-- back from here would cut it loose from whatever gave it (an amulet's aura would stay forever),
-- so that's left to the player or the next load.

function Fx.hideGlow(statusName, hide)
    local statEntry = Ext.Stats.Get(statusName or "")
    if not statEntry or statEntry.ModifierList ~= "StatusData" or FX_OK[statusName] then return end
    local hidden = noGlow()
    if hide and not hidden[statusName] then
        if statEntry.StatusEffect == "" then return end
        hidden[statusName] = statEntry.StatusEffect
        setEffect(statusName, "")
    elseif not hide and hidden[statusName] then
        setEffect(statusName, hidden[statusName])
        hidden[statusName] = nil
    else
        return
    end
    Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_NoGlow = hidden
    Net.Glow:Broadcast(hidden)
end

-- clients load their own stats, they ask once they're in
Net.Glow:SetRequestHandler(function() return noGlow() end)

-- statuses on this character that glow, or did before someone hid it
function Fx.glows(charGuid)
    local hidden, out, seenIds = noGlow(), {}, {}
    local entity = Ext.Entity.Get(charGuid)
    local statuses = entity and entity.StatusContainer and entity.StatusContainer.Statuses or {}
    for _, statusName in pairs(statuses) do
        statusName = tostring(statusName)
        local statEntry = not seenIds[statusName] and not FX_OK[statusName] and Ext.Stats.Get(statusName)
        seenIds[statusName] = true
        if statEntry and (hidden[statusName] or statEntry.StatusEffect ~= "") then
            out[#out + 1] = { id = statusName, name = statEntry.DisplayName, hidden = hidden[statusName] ~= nil }
        end
    end
    -- hidden ones stay listed even when they're not on anyone, or there'd be no way back
    for statusName in pairs(hidden) do
        local statEntry = not seenIds[statusName] and Ext.Stats.Get(statusName)
        if statEntry then out[#out + 1] = { id = statusName, name = statEntry.DisplayName, hidden = true } end
    end
    table.sort(out, function(glowA, glowB) return glowA.id < glowB.id end)
    return out
end

-- stats come fresh from the files on every load
Ext.Events.SessionLoaded:Subscribe(function()
    for statusName in pairs(noGlow()) do setEffect(statusName, "") end
end)

function Fx.set(itemGuid, fxId)
    if Make.conjured(itemGuid) then return end
    for _, effect in ipairs(FX) do
        if effect.id ~= fxId and Osi.HasActiveStatus(itemGuid, effect.id) == 1 then Osi.RemoveStatus(itemGuid, effect.id) end
    end
    if fxId and Osi.HasActiveStatus(itemGuid, fxId) ~= 1 then Osi.ApplyStatus(itemGuid, fxId, -1, 1) end
end
