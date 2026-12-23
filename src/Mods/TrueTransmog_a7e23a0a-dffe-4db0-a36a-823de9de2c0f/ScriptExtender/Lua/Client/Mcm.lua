-- A button and a hotkey in MCM that open the wardrobe, for people who'd rather not use the spell.
-- MCM only hands out its table after every mod has booted, so we wait for the session.

local function openForSelected()
    local selected = Ext.Entity.GetAllEntitiesWithComponent("ClientControl")[1]
    if not selected or not selected.Uuid then return end
    -- same rule as the spell, no changing clothes mid fight
    local participant = selected.CombatParticipant
    if participant and participant.CombatHandle ~= nil then return end
    OpenWardrobe(selected.Uuid.EntityUuid)
end

Ext.Events.SessionLoaded:Subscribe(function()
    if not MCM then return end
    if MCM.EventButton then MCM.EventButton.RegisterCallback("open_wardrobe", openForSelected) end
    if MCM.Keybinding then MCM.Keybinding.SetCallback("key_open_wardrobe", openForSelected) end
end)
