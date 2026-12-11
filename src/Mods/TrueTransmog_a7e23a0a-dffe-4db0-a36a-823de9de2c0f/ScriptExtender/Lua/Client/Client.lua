-- story names only get their text on the host, the host sends it along
local function names(list)
    if type(list) ~= "table" then return end
    for h, text in pairs(list) do
        if type(h) == "string" and h:find("^ResStr_") and type(text) == "string" then
            Ext.Loca.UpdateTranslatedString(h, text)
        end
    end
end

Net.Names:SetHandler(names)

-- statuses whose glow is hidden, our copy of the stat has to match the host's.
-- hidden = what we emptied here, so it can go back when someone unticks it
local hidden = {}
local function glow(list)
    if type(list) ~= "table" then return end
    for name, old in pairs(list) do
        local st = Ext.Stats.Get(name)
        if st then
            hidden[name] = hidden[name] or old
            st.StatusEffect = ""
        end
    end
    for name, old in pairs(hidden) do
        if list[name] == nil then
            local st = Ext.Stats.Get(name)
            if st then st.StatusEffect = old end
            hidden[name] = nil
        end
    end
end

Net.Glow:SetHandler(glow)

Ext.Events.GameStateChanged:Subscribe(function(e)
    if tostring(e.ToState) == "Running" then
        Net.Names:RequestToServer({}, names)
        hidden = {}
        Net.Glow:RequestToServer({}, glow)
    end
end)
