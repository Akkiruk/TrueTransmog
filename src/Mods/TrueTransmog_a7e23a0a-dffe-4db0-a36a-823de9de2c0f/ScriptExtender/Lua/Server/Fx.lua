-- Looks-only effects from the wardrobe. They're statuses (Status_TrueTransmog.txt) that share
-- one stack, so a new one replaces the old, and they sit on the item or the character.
Fx = {}

function Fx.of(g)
    for _, f in ipairs(FX) do
        if Osi.HasActiveStatus(g, f.id) == 1 then return f.id end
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
local function setEffect(name, effect)
    local st = Ext.Stats.Get(name)
    if not st then return end
    st.StatusEffect = effect
    st:Sync(false)
end

-- An effect already showing stays until the status goes on again. Taking it off and putting it
-- back from here would cut it loose from whatever gave it (an amulet's aura would stay forever),
-- so that's left to the player or the next load.

function Fx.hideGlow(name, hide)
    local st = Ext.Stats.Get(name or "")
    if not st or st.ModifierList ~= "StatusData" or FX_OK[name] then return end
    local list = noGlow()
    if hide and not list[name] then
        if st.StatusEffect == "" then return end
        list[name] = st.StatusEffect
        setEffect(name, "")
    elseif not hide and list[name] then
        setEffect(name, list[name])
        list[name] = nil
    else
        return
    end
    Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_NoGlow = list
    Net.Glow:Broadcast(list)
end

-- clients load their own stats, they ask once they're in
Net.Glow:SetRequestHandler(function() return noGlow() end)

-- statuses on this character that glow, or did before someone hid it
function Fx.glows(c)
    local hidden, out, seen = noGlow(), {}, {}
    local e = Ext.Entity.Get(c)
    local list = e and e.StatusContainer and e.StatusContainer.Statuses or {}
    for _, name in pairs(list) do
        name = tostring(name)
        local st = not seen[name] and not FX_OK[name] and Ext.Stats.Get(name)
        seen[name] = true
        if st and (hidden[name] or st.StatusEffect ~= "") then
            out[#out + 1] = { id = name, name = st.DisplayName, hidden = hidden[name] ~= nil }
        end
    end
    -- hidden ones stay listed even when they're not on anyone, or there'd be no way back
    for name in pairs(hidden) do
        local st = not seen[name] and Ext.Stats.Get(name)
        if st then out[#out + 1] = { id = name, name = st.DisplayName, hidden = true } end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

-- stats come fresh from the files on every load
Ext.Events.SessionLoaded:Subscribe(function()
    for name in pairs(noGlow()) do setEffect(name, "") end
end)

function Fx.set(g, id)
    if Make.conjured(g) then return end
    for _, f in ipairs(FX) do
        if f.id ~= id and Osi.HasActiveStatus(g, f.id) == 1 then Osi.RemoveStatus(g, f.id) end
    end
    if id and Osi.HasActiveStatus(g, id) ~= 1 then Osi.ApplyStatus(g, id, -1, 1) end
end
