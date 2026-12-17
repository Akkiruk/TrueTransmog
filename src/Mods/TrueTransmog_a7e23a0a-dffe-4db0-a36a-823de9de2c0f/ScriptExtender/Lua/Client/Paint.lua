-- Reading and setting the colours of worn gear on this player's screen.
Paint = {}

function Paint.party()
    local members = {}
    for _, entity in pairs(Ext.Entity.GetAllEntitiesWithComponent("PartyMember")) do
        if entity.ClientEquipmentVisuals then members[#members + 1] = entity end
    end
    return members
end

local function materials(visual)
    local mats = {}
    for _, subVisual in ipairs(visual.SubVisuals) do
        local resource = subVisual.Visual and subVisual.Visual.Visual
        for _, objDesc in ipairs(resource and resource.ObjectDescs or {}) do
            local material = objDesc.Renderable and objDesc.Renderable.ActiveMaterial
            if material and material.Material then mats[#mats + 1] = material end
        end
    end
    return mats
end

local function findWorn(entity, itemGuid)
    for _, visual in pairs(entity.ClientEquipmentVisuals.Equipment) do
        local wornItem = visual.Item
        if wornItem and wornItem.Uuid and wornItem.Uuid.EntityUuid == itemGuid then return visual end
    end
end

-- channel -> colour on screen now, and the channels where parts of the piece disagree
function Paint.read(visual)
    local colors, mixed = {}, {}
    for _, material in ipairs(materials(visual)) do
        for _, param in ipairs(material.Material.Parameters.Vector3Parameters) do
            local paramName = param.ParameterName
            local value = Colors.dyeable(paramName) and material:GetVector3(paramName)
            local existing = value and colors[paramName]
            if existing then
                for i = 1, 3 do if math.abs(existing[i] - value[i]) > 0.002 then mixed[paramName] = true end end
            elseif value then
                colors[paramName] = { value[1], value[2], value[3] }
            end
        end
    end
    return colors, mixed
end

-- while the wardrobe blinks parts of a piece: { item = uuid, cols = { channel = real colour } }
Paint.hold = nil

function Paint.get(charGuid, itemGuid)
    local entity = Ext.Entity.Get(charGuid)
    local visual = entity and entity.ClientEquipmentVisuals and findWorn(entity, itemGuid)
    if not visual or #visual.SubVisuals == 0 then return nil end
    local colors, mixed = Paint.read(visual)
    -- the red and white on screen isn't its colour
    local holding = Paint.hold
    if holding and holding.item == itemGuid then
        for paramName, value in pairs(holding.cols) do colors[paramName] = value end
    end
    return colors, mixed
end

function Paint.set(visual, params)
    for _, material in ipairs(materials(visual)) do
        for _, param in ipairs(material.Material.Parameters.Vector3Parameters) do
            local value = params[param.ParameterName]
            if value and Colors.dyeable(param.ParameterName) then material:SetVector3(param.ParameterName, value) end
        end
    end
end

function Paint.item(itemGuid, params)
    for _, entity in ipairs(Paint.party()) do
        local visual = findWorn(entity, itemGuid)
        if visual then Paint.set(visual, params) end
    end
end

-- Colours that don't come from the item or its dye, so something else painted them on.
function Paint.odd(visual)
    local itemEntity, extra = visual.Item, {}
    if not itemEntity or not itemEntity.GameObjectVisual then return extra end
    local wanted = itemEntity.ItemDye and Colors.params(itemEntity.ItemDye.Color) or Colors.natural(itemEntity.GameObjectVisual.RootTemplateId)
    for _, material in ipairs(materials(visual)) do
        for _, param in ipairs(material.Material.Parameters.Vector3Parameters) do
            local paramName = param.ParameterName
            local value = Colors.dyeable(paramName) and not extra[paramName] and material:GetVector3(paramName)
            local target = wanted[paramName] or param.Value
            for i = 1, value and 3 or 0 do
                if math.abs(value[i] - target[i]) > 0.01 then extra[paramName] = { value[1], value[2], value[3] } end
            end
        end
    end
    return extra
end

-- gear that was drawn before the host said what's in our presets
local function catchUp(presets)
    for _, entity in ipairs(Paint.party()) do
        for _, visual in pairs(entity.ClientEquipmentVisuals.Equipment) do
            local itemDye = visual.Item and visual.Item.ItemDye
            local slotNum = itemDye and Colors.slot(itemDye.Color)
            if slotNum and presets[slotNum] then Paint.set(visual, Colors.params(itemDye.Color)) end
        end
    end
end

local function onColors(data)
    if type(data) ~= "table" then return end
    local presets = {}
    for slotNum, dye in pairs(type(data.list) == "table" and data.list or {}) do presets[tonumber(slotNum)] = dye end
    if data.all then
        Colors.fillAll(presets)
        return catchUp(presets)
    end
    for slotNum, dye in pairs(presets) do Colors.fill(slotNum, dye) end
    if next(presets) then catchUp(presets) end
    if data.item and data.dye then
        -- a new dye on the item that's blinking, what the blink remembered is stale now
        if Paint.hold and Paint.hold.item == data.item then Paint.hold = nil end
        Paint.item(data.item, Colors.params(data.dye))
    end
end

Net.Colors:SetHandler(onColors)

Ext.Events.GameStateChanged:Subscribe(function(event)
    if tostring(event.ToState) == "Running" then Net.Colors:RequestToServer({}, onColors) end
end)
