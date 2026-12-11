-- SatyrRace only gives satyrs their own visuals on ~190 vanilla armours, everything else falls
-- back to the human ones and puts human pants and boots over the goat legs. Fill the gaps the
-- way the satyr author did by hand: the human pieces minus anything for the legs and feet.
-- Host client and server share the templates, every other player runs this on their own client.
local SATYR = "68315895-8bd4-4d53-aefc-1b853ffc1461"
local RACES = {
    ["7d73f501-f65e-46af-a13b-2cacf3985d05"] = "72f3baeb-7e50-cc43-d99a-ff26fd7f58dd",
    ["71180b76-5752-4a97-b71f-911a69197f58"] = "454d4562-f43e-ed4d-72be-d55eb936b69d",
}
local LEGS = { "pants", "footwear", "boot", "shoe", "_legs?[_.]", "knee" }

local function fill()
    if not Ext.Mod.IsModLoaded(SATYR) then return end
    local legs = {}
    local function isLegs(id)
        if legs[id] == nil then
            local res = Ext.Resource.Get(id, "Visual")
            local file = res and res.SourceFile:match("[^/]*$"):lower() or ""
            legs[id] = false
            for _, p in ipairs(LEGS) do
                if file:find(p) then legs[id] = true break end
            end
        end
        return legs[id]
    end

    local n = 0
    for _, t in pairs(Ext.Template.GetAllRootTemplates()) do
        local eq = t.TemplateType == "item" and t.Equipment
        if eq then
            for human, satyr in pairs(RACES) do
                local list = eq.Visuals[human]
                if list and not eq.Visuals[satyr] then
                    local keep = {}
                    for _, v in pairs(list) do
                        if not isLegs(tostring(v)) then keep[#keep + 1] = tostring(v) end
                    end
                    eq.Visuals[satyr] = keep
                    n = n + 1
                end
                -- the game skips a race's visuals unless ParentRace lists it too
                if eq.Visuals[satyr] and not eq.ParentRace[satyr] then
                    eq.ParentRace[satyr] = "00000000-0000-0000-0000-000000000000"
                end
            end
        end
    end
    Ext.Utils.Print(("[TrueTransmog] satyr legs on %d armour looks"):format(n))
end

Ext.Events.SessionLoaded:Subscribe(fill)
