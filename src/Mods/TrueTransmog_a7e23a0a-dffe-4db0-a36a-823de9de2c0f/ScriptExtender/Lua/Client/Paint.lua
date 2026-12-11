-- Reading and setting the colours of worn gear on this player's screen.
Paint = {}

function Paint.party()
    local out = {}
    for _, e in pairs(Ext.Entity.GetAllEntitiesWithComponent("PartyMember")) do
        if e.ClientEquipmentVisuals then out[#out + 1] = e end
    end
    return out
end

local function materials(x)
    local out = {}
    for _, s in ipairs(x.SubVisuals) do
        local v = s.Visual and s.Visual.Visual
        for _, o in ipairs(v and v.ObjectDescs or {}) do
            local m = o.Renderable and o.Renderable.ActiveMaterial
            if m and m.Material then out[#out + 1] = m end
        end
    end
    return out
end

local function worn(e, item)
    for _, x in pairs(e.ClientEquipmentVisuals.Equipment) do
        local it = x.Item
        if it and it.Uuid and it.Uuid.EntityUuid == item then return x end
    end
end

-- channel -> colour on screen now, and the channels where parts of the piece disagree
function Paint.read(x)
    local out, mixed = {}, {}
    for _, m in ipairs(materials(x)) do
        for _, p in ipairs(m.Material.Parameters.Vector3Parameters) do
            local n = p.ParameterName
            local v = Colors.dyeable(n) and m:GetVector3(n)
            local have = v and out[n]
            if have then
                for i = 1, 3 do if math.abs(have[i] - v[i]) > 0.002 then mixed[n] = true end end
            elseif v then
                out[n] = { v[1], v[2], v[3] }
            end
        end
    end
    return out, mixed
end

-- while the wardrobe blinks parts of a piece: { item = uuid, cols = { channel = real colour } }
Paint.hold = nil

function Paint.get(char, item)
    local e = Ext.Entity.Get(char)
    local x = e and e.ClientEquipmentVisuals and worn(e, item)
    if not x or #x.SubVisuals == 0 then return nil end
    local out, mixed = Paint.read(x)
    -- the red and white on screen isn't its colour
    local h = Paint.hold
    if h and h.item == item then
        for n, v in pairs(h.cols) do out[n] = v end
    end
    return out, mixed
end

function Paint.set(x, params)
    for _, m in ipairs(materials(x)) do
        for _, p in ipairs(m.Material.Parameters.Vector3Parameters) do
            local v = params[p.ParameterName]
            if v and Colors.dyeable(p.ParameterName) then m:SetVector3(p.ParameterName, v) end
        end
    end
end

function Paint.item(item, params)
    for _, e in ipairs(Paint.party()) do
        local x = worn(e, item)
        if x then Paint.set(x, params) end
    end
end

-- Colours that don't come from the item or its dye, so something else painted them on.
function Paint.odd(x)
    local item, out = x.Item, {}
    if not item or not item.GameObjectVisual then return out end
    local want = item.ItemDye and Colors.params(item.ItemDye.Color) or Colors.natural(item.GameObjectVisual.RootTemplateId)
    for _, m in ipairs(materials(x)) do
        for _, p in ipairs(m.Material.Parameters.Vector3Parameters) do
            local n = p.ParameterName
            local v = Colors.dyeable(n) and not out[n] and m:GetVector3(n)
            local w = want[n] or p.Value
            for i = 1, v and 3 or 0 do
                if math.abs(v[i] - w[i]) > 0.01 then out[n] = { v[1], v[2], v[3] } end
            end
        end
    end
    return out
end

-- gear that was drawn before the host said what's in our presets
local function catchUp(list)
    for _, e in ipairs(Paint.party()) do
        for _, x in pairs(e.ClientEquipmentVisuals.Equipment) do
            local d = x.Item and x.Item.ItemDye
            local n = d and Colors.slot(d.Color)
            if n and list[n] then Paint.set(x, Colors.params(d.Color)) end
        end
    end
end

local function got(data)
    if type(data) ~= "table" then return end
    local list = {}
    for n, dye in pairs(type(data.list) == "table" and data.list or {}) do list[tonumber(n)] = dye end
    if data.all then
        Colors.fillAll(list)
        return catchUp(list)
    end
    for n, dye in pairs(list) do Colors.fill(n, dye) end
    if next(list) then catchUp(list) end
    if data.item and data.dye then
        -- a new dye on the item that's blinking, what the blink remembered is stale now
        if Paint.hold and Paint.hold.item == data.item then Paint.hold = nil end
        Paint.item(data.item, Colors.params(data.dye))
    end
end

Net.Colors:SetHandler(got)

Ext.Events.GameStateChanged:Subscribe(function(e)
    if tostring(e.ToState) == "Running" then Net.Colors:RequestToServer({}, got) end
end)
