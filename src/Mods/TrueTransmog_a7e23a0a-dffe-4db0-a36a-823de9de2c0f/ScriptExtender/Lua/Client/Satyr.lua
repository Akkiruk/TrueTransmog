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

local function fillLegs()
    if not Ext.Mod.IsModLoaded(SATYR) then return end
    local legs = {}
    local function isLegs(visualId)
        if legs[visualId] == nil then
            local resource = Ext.Resource.Get(visualId, "Visual")
            local file = resource and resource.SourceFile:match("[^/]*$"):lower() or ""
            legs[visualId] = false
            for _, pattern in ipairs(LEGS) do
                if file:find(pattern) then legs[visualId] = true break end
            end
        end
        return legs[visualId]
    end

    local count = 0
    for _, template in pairs(Ext.Template.GetAllRootTemplates()) do
        local equipment = template.TemplateType == "item" and template.Equipment
        if equipment then
            for human, satyr in pairs(RACES) do
                local visualIds = equipment.Visuals[human]
                if visualIds and not equipment.Visuals[satyr] then
                    local keep = {}
                    for _, visualId in pairs(visualIds) do
                        if not isLegs(tostring(visualId)) then keep[#keep + 1] = tostring(visualId) end
                    end
                    equipment.Visuals[satyr] = keep
                    count = count + 1
                end
                -- the game skips a race's visuals unless ParentRace lists it too
                if equipment.Visuals[satyr] and not equipment.ParentRace[satyr] then
                    equipment.ParentRace[satyr] = "00000000-0000-0000-0000-000000000000"
                end
            end
        end
    end
    Ext.Utils.Print(("[TrueTransmog] satyr legs on %d armour looks"):format(count))
end

Ext.Events.SessionLoaded:Subscribe(fillLegs)
