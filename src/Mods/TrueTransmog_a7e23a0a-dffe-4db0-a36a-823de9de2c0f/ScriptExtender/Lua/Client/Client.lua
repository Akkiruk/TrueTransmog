-- story names only get their text on the host, the host sends it along
local function setNames(names)
    if type(names) ~= "table" then return end
    for handle, translated in pairs(names) do
        if type(handle) == "string" and handle:find("^ResStr_") and type(translated) == "string" then
            Ext.Loca.UpdateTranslatedString(handle, translated)
        end
    end
end

Net.Names:SetHandler(setNames)

-- statuses whose glow is hidden, our copy of the stat has to match the host's.
-- hidden = what we emptied here, so it can go back when someone unticks it
local hidden = {}
local function hideGlows(glows)
    if type(glows) ~= "table" then return end
    for statusName, oldEffect in pairs(glows) do
        local statEntry = Ext.Stats.Get(statusName)
        if statEntry then
            hidden[statusName] = hidden[statusName] or oldEffect
            statEntry.StatusEffect = ""
        end
    end
    for statusName, oldEffect in pairs(hidden) do
        if glows[statusName] == nil then
            local statEntry = Ext.Stats.Get(statusName)
            if statEntry then statEntry.StatusEffect = oldEffect end
            hidden[statusName] = nil
        end
    end
end

Net.Glow:SetHandler(hideGlows)

Ext.Events.GameStateChanged:Subscribe(function(event)
    if tostring(event.ToState) == "Running" then
        Net.Names:RequestToServer({}, setNames)
        hidden = {}
        Net.Glow:RequestToServer({}, hideGlows)
    end
end)
