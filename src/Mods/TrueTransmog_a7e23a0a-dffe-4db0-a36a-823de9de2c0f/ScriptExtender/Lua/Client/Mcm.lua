-- A button and a hotkey in MCM that open the wardrobe, for people who'd rather not use the spell.
-- MCM only hands out its table after every mod has booted, so we wait for the session.

local function openForSelected()
    -- in multiplayer everybody's selected character has ClientControl here, only the host knows whose is whose
    Net.Current:RequestToServer({}, function(data)
        local selected = data.char and Ext.Entity.Get(data.char)
        if not selected then return end
        -- same rule as the spell, no changing clothes mid fight
        local participant = selected.CombatParticipant
        if participant and participant.CombatHandle ~= nil then return end
        OpenWardrobe(data.char)
    end)
end

Ext.Events.SessionLoaded:Subscribe(function()
    if not MCM then return end
    if MCM.EventButton then MCM.EventButton.RegisterCallback("open_wardrobe", openForSelected) end
    if MCM.Keybinding then MCM.Keybinding.SetCallback("key_open_wardrobe", openForSelected) end
end)
