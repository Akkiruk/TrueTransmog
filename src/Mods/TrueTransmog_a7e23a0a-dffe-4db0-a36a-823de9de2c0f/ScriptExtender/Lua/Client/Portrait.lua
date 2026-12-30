-- Draws a portrait in the gear you can see, with the game's own portrait renderer. The host
-- says what to draw and shows the result, see Server/Portrait.lua.
local ZERO = "00000000-0000-0000-0000-000000000000"
local FILE = "TrueTransmog/portraits.json"
local queue, job = {}, nil
local painted = {}

local function loadOpts()
    local ok, parsed = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(FILE) or "") end)
    return ok and type(parsed) == "table" and parsed or {}
end

-- busy is still set when the game went down in the middle of one. Quitting during a render
-- does that too, so only give up after two in a row. Older versions gave up after one, those
-- files (crashed but no count) get another go.
local opts = loadOpts()
if opts.crashed and not opts.crashes then
    opts = { crashes = 1 }
    Ext.IO.SaveFile(FILE, Ext.Json.Stringify(opts))
elseif opts.busy then
    local crashes = (opts.crashes or 0) + 1
    opts = crashes >= 2 and { off = true, crashed = true, crashes = crashes, noHats = opts.noHats } or { crashes = crashes, noHats = opts.noHats }
    Ext.IO.SaveFile(FILE, Ext.Json.Stringify(opts))
end

local function saveOpts()
    Ext.IO.SaveFile(FILE, Ext.Json.Stringify(opts))
end

Portraits = {}

function Portraits.on()
    return not opts.off
end

function Portraits.crashed()
    return opts.crashed == true
end

function Portraits.set(on)
    opts = { off = not on or nil, noHats = opts.noHats }
    saveOpts()
    Net.Portrait:SendToServer({ op = "on", on = on })
end

function Portraits.hats()
    return not opts.noHats
end

function Portraits.setHats(on)
    opts.noHats = not on or nil
    saveOpts()
    -- draws everyone again
    Net.Portrait:SendToServer({ op = "on", on = not opts.off })
end

local function preset(matType, presetId)
    local entry = presetId and presetId ~= ZERO and Ext.StaticData.Get(presetId, matType)
    return entry and entry.MaterialPresetUUID
end

local function toLinear(colorId)
    local colorDef = colorId ~= ZERO and Ext.StaticData.Get(colorId, "ColorDefinition")
    local fields = colorDef and Ext.Types.Serialize(colorDef)
    local rgb = fields and (fields.Color or fields.UIColor)
    return rgb and { rgb[1] ^ 2.2, rgb[2] ^ 2.2, rgb[3] ^ 2.2 }
end

local function setParam(params, paramName, value)
    for _, entry in ipairs(params) do
        if entry.Parameter == paramName then
            entry.Value = value
            return
        end
    end
    params[#params + 1] = { Parameter = paramName, Value = value, Override = true, Preset = true, field_9 = 0 }
end

-- tattoos, makeup, scars and hair colour details, as material parameters
local function applyFace(appearance, scalars, vec3s, vec4s)
    for _, element in ipairs(appearance.Elements) do
        local material = element.Material ~= ZERO and Ext.StaticData.Get(element.Material, "CharacterCreationAppearanceMaterial")
        local matPreset = material and material.MaterialPresetUUID ~= ZERO and Ext.Resource.Get(material.MaterialPresetUUID, "MaterialPreset")
        if matPreset then
            local matType, power, color = material.MaterialType, element.ColorIntensity, toLinear(element.Color)
            for _, param in ipairs(matPreset.Presets.ScalarParameters) do setParam(scalars, param.Parameter, param.Value) end
            for _, param in ipairs(matPreset.Presets.Vector3Parameters) do setParam(vec3s, param.Parameter, { param.Value[1], param.Value[2], param.Value[3] }) end
            for _, param in ipairs(matPreset.Presets.VectorParameters) do
                local values = {}
                for i = 1, 4 do values[i] = (matType == "Tattoo" and param.Value[i] ~= 0) and power or param.Value[i] end
                setParam(vec4s, param.Parameter, values)
            end
            if matType == "Tattoo" and color then
                for _, paramName in ipairs({ "TattooColor", "TattooColorG", "TattooColorB", "TattooColorA" }) do setParam(vec3s, paramName, color) end
                setParam(scalars, "TattooMetalness", element.MetallicTint)
            elseif matType == "Makeup" and color then
                setParam(vec3s, "MakeupColor", color)
                setParam(scalars, "MakeupIntensity", power)
                setParam(scalars, "EyesMakeupMetalness", element.MetallicTint)
            elseif matType == "LipsMakeup" and color then
                setParam(vec3s, "Lips_Makeup_Color", color)
                setParam(scalars, "LipsMakeupIntensity", power)
            elseif matType == "HairHighlight" and color then
                setParam(vec3s, "Highlight_Color", color)
                setParam(scalars, "Highlight_Intensity", power)
            elseif matType == "HairGraying" and color then
                setParam(vec3s, "Graying_Color", color)
                setParam(scalars, "Graying_Intensity", power)
            end
        end
    end
end

-- the same things as they are on the model, that's what has to match
local FACE = { "Tattoo", "Make[uU]p", "Scar", "Freckles", "Vitiligo", "^Age_", "^Custom", "^BM_Adjust" }
-- hair colour whichever way it got there, dyes from other mods and story changes included
local HAIR = { "^Hair_", "^Beard_", "Highlight", "Graying" }

-- copies what the model has from the first piece that has the key parameter
local function copyLive(visual, keyParam, names, scalars, vec3s, vec4s)
    local function copyParams(params, read, target)
        for _, param in ipairs(params) do
            for _, pattern in ipairs(names) do
                if param.ParameterName:find(pattern) then
                    local value = read(param.ParameterName)
                    if type(value) == "table" then value = { table.unpack(value) } end
                    if value ~= nil then setParam(target, param.ParameterName, value) end
                    break
                end
            end
        end
    end
    for _, objDesc in ipairs(visual.ObjectDescs) do
        local material = objDesc.Renderable and objDesc.Renderable.ActiveMaterial
        local params = material and material.Material and material.Material.Parameters
        for _, param in ipairs(params and params.ScalarParameters or {}) do
            if param.ParameterName == keyParam then
                copyParams(params.ScalarParameters, function(paramName) return material:GetScalar(paramName) end, scalars)
                copyParams(params.Vector3Parameters, function(paramName) return material:GetVector3(paramName) end, vec3s)
                copyParams(params.VectorParameters, function(paramName) return material:GetVector4(paramName) end, vec4s)
                return true
            end
        end
    end
end

-- The renderer takes the hair off for anything in the hat slot and puts on the hat's cut for
-- that hair type, if it has one.
local CUTS = { "LongHair", "ShortHair", "WavyLongHair", "WavyShortHair", "CurlyLongHair", "CurlyShortHair", "DreadLongHair",
    "DreadShortHair", "AfroLongHair", "AfroShortHair" }

-- The renderer knows nothing about dyes and plenty of looks have nowhere to put colours, so
-- it draws these, with the look copied in and the colours on.
local STAND_IN = {
    Helmet = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70001",
    Breast = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70002",
    Cloak = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70003",
    Gloves = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70004",
    Boots = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70005",
    Underwear = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70006",
}
local COPY = { "Visuals", "ParentRace", "SyncWithParent", "Slot" }
local blank

local function dressStandIn(slotName, templateId, colors)
    local source, standIn = Ext.Template.GetTemplate(templateId), Ext.Template.GetTemplate(STAND_IN[slotName])
    if not source or not source.Equipment or not standIn then return false end
    for _, field in ipairs(COPY) do Ext.Types.Unserialize(standIn.Equipment[field], Ext.Types.Serialize(source.Equipment[field])) end
    local visualSet = standIn.Equipment.VisualSet
    if not blank then
        blank = Ext.Types.Serialize(visualSet)
        for _, part in ipairs({ blank, blank.MaterialOverrides, blank.RealMaterialOverrides }) do
            for field, value in pairs(part) do
                if type(value) == "table" and field ~= "MaterialOverrides" and field ~= "RealMaterialOverrides" then part[field] = {} end
            end
        end
    end
    Ext.Types.Unserialize(visualSet, source.Equipment.VisualSet and Ext.Types.Serialize(source.Equipment.VisualSet) or blank)
    if colors then
        local overrides = {}
        for paramName, value in pairs(colors) do
            -- pure black dyes turned the whole picture black for someone
            local color = {}
            for i = 1, 3 do color[i] = math.max(value[i], 0.003) end
            overrides[#overrides + 1] = { Parameter = paramName, Value = color, Enabled = true, Custom = true, Color = true }
        end
        Ext.Types.Unserialize(visualSet.MaterialOverrides.Vector3Parameters, overrides)
        -- the look's own colours would win over the dye
        Ext.Types.Unserialize(visualSet.MaterialOverrides.MaterialPresets, {})
    end
    return true
end

local function hasCuts(templateId)
    local template = Ext.Template.GetTemplate(templateId)
    local equipment = template and template.Equipment
    if not equipment then return false end
    for _, cut in ipairs(CUTS) do
        if next(Ext.Types.Serialize(equipment[cut])) then return true end
    end
    return false
end

-- In game any piece with cuts hides the hair, whatever slot it's worn in (a hat look on the
-- boots too). The renderer only does that for the hat slot.
local function hairHidden(task)
    for _, slotName in ipairs(task.dressed) do
        if hasCuts(task.eq[slotName].tpl) then return true end
    end
    return false
end

local function dressSlot(task, slotName)
    local piece = task.eq[slotName]
    local extra = task.plain and {} or painted[piece.item] or {}
    local colors = piece.dye and Colors.params(piece.dye) or next(extra) and Colors.natural(piece.tpl) or nil
    for paramName, value in pairs(extra) do colors[paramName] = value end
    if not dressStandIn(slotName, piece.tpl, colors) then return end
    table.insert(task.dressed, slotName)
    if slotName ~= "Helmet" and not hasCuts(piece.tpl) then return end
    -- In game a hat with no cuts at all leaves the hair alone (circlets, the Dryad crowns), one
    -- with cuts hides the hair and puts on the cut the model wears, or nothing if there's none
    -- for that hair. The renderer hides it either way, so the portrait gets what the model has.
    local entity = Ext.Entity.Get(task.char)
    local worn = entity.ClientEquipmentVisuals and entity.ClientEquipmentVisuals.Equipment[piece.slot or slotName]
    local wornItem = worn and worn.Item and worn.Item.Uuid and worn.Item.Uuid.EntityUuid
    -- the old piece is still on the model, or this one's still loading. An empty entry is a
    -- piece with no model for this body, nothing to wait for
    if wornItem and (wornItem ~= piece.item or not worn.Loaded) then
        task.notReady = true
        return
    end
    if slotName ~= "Helmet" then return end
    local hairId, cutId
    for _, attachment in ipairs(entity.Visual.Visual.Attachments) do
        local resource = attachment.Visual and attachment.Visual.VisualResource
        if resource and resource.Slot == "HelmetHair" then cutId = resource.Guid end
        if resource and resource.Slot == "Hair" then hairId = resource.Guid end
    end
    local hat = Ext.Template.GetTemplate(piece.tpl).Equipment
    -- the hat itself, or one worn on another slot
    for otherSlot, otherPiece in pairs(task.eq) do
        if STAND_IN[otherSlot] and hasCuts(otherPiece.tpl) then hairId = nil end
    end
    -- the renderer looks the cut up under whichever body the hat says it fits, which isn't always
    -- yours (Dark Dancer's circlet only knows the human one). It's one character, so every body
    -- the hat names gets the same cut.
    local races = {}
    local hairCut = cutId or hairId
    local origTemplate = entity.ClientCharacter and entity.ClientCharacter.OriginalTemplate
    local current = entity.GameObjectVisual and Ext.Template.GetTemplate(entity.GameObjectVisual.RootTemplateId)
    for _, template in ipairs({ origTemplate, current }) do
        if template and template.TemplateType == "character" then races[template.EquipmentRace] = hairCut end
    end
    for raceId in pairs(Ext.Types.Serialize(hat.Visuals)) do races[raceId] = hairCut end
    for raceId, parentId in pairs(Ext.Types.Serialize(hat.ParentRace)) do
        races[raceId] = hairCut
        if parentId ~= ZERO then races[parentId] = hairCut end
    end
    local standIn = Ext.Template.GetTemplate(STAND_IN.Helmet)
    for _, cut in ipairs(CUTS) do Ext.Types.Unserialize(standIn.Equipment[cut], races) end
end

local function request(task)
    local entity = Ext.Entity.Get(task.char)
    local appearance = entity and entity.CharacterCreationAppearance
    local origTemplate = entity and entity.ClientCharacter and entity.ClientCharacter.OriginalTemplate
    -- Appearance Edit Enhanced changes race by turning you into a copy of the new character.
    -- The body has to come from the one you look like, or the new head sits on the old body.
    local current = entity and entity.GameObjectVisual and Ext.Template.GetTemplate(entity.GameObjectVisual.RootTemplateId)
    if current and current.TemplateType == "character" and (current.GeneratePortrait or "") ~= "" and (current.CharacterVisualResourceID or "") ~= "" then
        origTemplate = current
    end
    local visual = entity and entity.Visual and entity.Visual.Visual
    local charVisual = origTemplate and Ext.Resource.Get(origTemplate.CharacterVisualResourceID, "CharacterVisual")
    if not appearance or not visual or not charVisual or (origTemplate.GeneratePortrait or "") == "" then return false end

    local presets, slots, scalars, vec3s, vec4s = {}, {}, {}, {}, {}
    local function addPreset(group, presetId)
        if presetId and presetId ~= ZERO then presets[group] = { CCPreset = presetId, GroupName = group, field_8 = 0 } end
    end
    for group, entry in pairs(charVisual.VisualSet.MaterialOverrides.MaterialPresets) do
        -- some bodies come with makeup on
        if not group:lower():find("makeup") then addPreset(group, entry.MaterialPresetResource) end
    end
    addPreset("02Skin Properties", preset("CharacterCreationSkinColor", appearance.SkinColor))
    addPreset("03Hair", preset("CharacterCreationHairColor", appearance.HairColor))
    addPreset("06Eyes", preset("CharacterCreationEyeColor", appearance.EyeColor))
    applyFace(appearance, scalars, vec3s, vec4s)
    local head, hairTypes, cut, liveHair, hairs = nil, {}, nil, {}, {}
    for _, attachment in ipairs(visual.Attachments) do
        local resource = attachment.Visual and attachment.Visual.VisualResource
        if resource and resource.Slot == "HelmetHair" then cut = resource; hairs[#hairs + 1] = attachment.Visual end
        if resource and (resource.Slot == "Hair" or resource.Slot == "Beard" or resource.Slot == "Horns") then
            liveHair[resource.Slot] = resource
            hairs[#hairs + 1] = attachment.Visual
        end
        if resource and tostring(attachment.Flags):find("VisualSet") and resource.Slot ~= "NakedBody" then
            slots[#slots + 1] = { Slot = resource.Slot, Visual = resource.Guid, field_8 = resource.AttachBone }
            hairTypes[resource.Slot] = resource.HairType
            if resource.Slot == "Head" then head = head or attachment.Visual end
        end
    end
    if head then
        copyLive(head, "MakeupIntensity", FACE, scalars, vec3s, vec4s)
    else
        -- head mods (Elven Head Pack) leave the slot unnamed, the face is the piece with makeup
        for _, attachment in ipairs(visual.Attachments) do
            if tostring(attachment.Flags):find("VisualSet") and attachment.Visual
                and copyLive(attachment.Visual, "MakeupIntensity", FACE, scalars, vec3s, vec4s) then
                head = attachment.Visual
                break
            end
        end
    end
    -- still loading, or turned into something without a face
    if not head then return false end
    -- story colour changes like Shadowheart's white hair sit on top of the appearance
    for _, overrideId in ipairs(entity.MaterialParameterOverride and entity.MaterialParameterOverride.field_0 or {}) do
        local override = Ext.StaticData.Get(overrideId, "ScriptMaterialPresetOverride")
        for _, paramId in ipairs(override and override.ParameterUuids or {}) do
            local param = Ext.StaticData.Get(paramId, "ScriptMaterialParameterOverride")
            local value = param and param.ParameterValue
            if param and param.ParameterType == "Float3" then
                setParam(vec3s, param.ParameterName, { value[1], value[2], value[3] })
            elseif param and param.ParameterType == "Float4" then
                setParam(vec4s, param.ParameterName, { value[1], value[2], value[3], value[4] })
            elseif param and param.ParameterType == "Float" then
                setParam(scalars, param.ParameterName, type(value) == "table" and value[1] or value)
            end
        end
    end
    for _, hairVisual in ipairs(hairs) do copyLive(hairVisual, "Graying_Intensity", HAIR, scalars, vec3s, vec4s) end
    -- Headwear takes these off the model or swaps in its own cut. The renderer does that too,
    -- but it has to know what there was.
    for _, visualId in ipairs(appearance.Visuals) do
        local ccVisual = Ext.StaticData.Get(visualId, "CharacterCreationAppearanceVisual") or Ext.StaticData.Get(visualId, "CharacterCreationSharedVisual")
        local slotName = ccVisual and tostring(ccVisual.SlotName)
        local resource = (slotName == "Hair" or slotName == "Beard" or slotName == "Horns") and not hairTypes[slotName] and Ext.Resource.Get(ccVisual.VisualResource, "Visual")
        if resource then
            hairTypes[slotName] = resource.HairType
            slots[#slots + 1] = { Slot = slotName, Visual = resource.Guid, field_8 = resource.AttachBone }
        end
    end
    -- hair some mods or the story put on another way, it's on the model so it goes in
    for slotName, resource in pairs(liveHair) do
        if not hairTypes[slotName] then
            hairTypes[slotName] = resource.HairType
            slots[#slots + 1] = { Slot = slotName, Visual = resource.Guid, field_8 = resource.AttachBone }
        end
    end
    if task.notReady then return false end
    local hatCuts = false
    for _, slotName in ipairs(task.dressed) do
        if slotName == "Helmet" then hatCuts = hasCuts(task.eq.Helmet.tpl) end
    end
    -- the hair went because of a piece on another slot. The renderer only swaps hair for cuts
    -- off the hat slot's own piece, so leave it out (the model's cut, if any, goes in below)
    if not hatCuts and hairHidden(task) then
        for i = #slots, 1, -1 do
            if slots[i].Slot == "Hair" then table.remove(slots, i) end
        end
    end
    if cut and not opts.noHats then slots[#slots + 1] = { Slot = cut.Slot, Visual = cut.Guid, field_8 = cut.AttachBone } end

    local equipment = {}
    for _, slotName in ipairs(task.dressed) do equipment[#equipment + 1] = "TT_PORTRAIT_" .. slotName end
    -- With nothing on at all nobody poses and the head ends up at the bottom. Boots are never
    -- in the picture.
    if #equipment == 0 then equipment[1] = "ARM_Boots_Leather" end

    local renderer = Ext.System.ClientCharacterIconRender
    renderer.SessionCount = renderer.SessionCount + 1
    local iconRequest = Ext.Entity.Create():CreateComponent("ClientCharacterIconRequest")
    iconRequest.Template = origTemplate.Id
    iconRequest.Visual = charVisual.BaseVisual
    iconRequest.Trigger = origTemplate.GeneratePortrait
    iconRequest.ArmorSetState = "Normal"
    iconRequest.Equipment = equipment
    iconRequest.VisualSet = {
        BodySetVisual = charVisual.VisualSet.BodySetVisual, LocatorAttachments = {}, MaterialOverrides = {}, MaterialRemaps = {},
        Materials = {}, ShowEquipmentVisuals = true, VisualSet = "", VisualSlots = slots,
        MaterialParameters = { FloatOverrides = scalars, Vec3Overrides = vec3s, Vec4Overrides = vec4s, Vec2Overrides = {},
            TextureOverrides = {}, VirtualTextureOverrides = {}, Presets = presets, field_60 = "" },
    }
    return true
end

local nextOne

local function finishJob()
    if job and job.asked then
        local renderer = Ext.System.ClientCharacterIconRender
        renderer.SessionCount = math.max(renderer.SessionCount - 1, 0)
    end
    job = nil
    opts.busy, opts.crashes = nil, nil
    saveOpts()
    Ext.Timer.WaitFor(300, nextOne)
end

function nextOne()
    if job or #queue == 0 then return end
    -- the mirror and character creation draw with the same thing, stay out of the way
    if Ext.System.ClientCharacterIconRender.SessionCount > 0 then return Ext.Timer.WaitFor(3000, nextOne) end
    local task = table.remove(queue, 1)
    job = task
    opts.busy = true
    saveOpts()
    local function failed()
        Net.Portrait:SendToServer({ op = "failed", char = task.char, sig = task.sig })
        finishJob()
    end
    local function askRender()
        local ok, asked = pcall(request, task)
        if not ok then Ext.Utils.PrintWarning("[TrueTransmog] portrait: " .. tostring(asked)) end
        if not ok or not asked then return failed() end
        task.asked = true
        Ext.Timer.WaitFor(8000, function() if job == task then failed() end end)
    end
    -- one piece at a time, all in one go was a small hitch
    task.dressed = {}
    local todo = {}
    for slotName in pairs(task.eq) do if STAND_IN[slotName] then todo[#todo + 1] = slotName end end
    local function nextPiece(i)
        if not todo[i] then return askRender() end
        local ok, err = pcall(dressSlot, task, todo[i])
        if not ok then Ext.Utils.PrintWarning("[TrueTransmog] portrait: " .. tostring(err)) end
        Ext.Timer.WaitFor(30, function() nextPiece(i + 1) end)
    end
    nextPiece(1)
end

local CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
-- every 12 bits as their two letters, so it's quick
local PAIRS = {}
for i = 0, 4095 do
    local high, low = math.floor(i / 64) + 1, i % 64 + 1
    PAIRS[i] = CHARS:sub(high, high) .. CHARS:sub(low, low)
end

local function encode(bytes)
    local chunks, count, padding = {}, 0, (3 - #bytes % 3) % 3
    bytes = bytes .. ("\0"):rep(padding)
    for i = 1, #bytes, 3 do
        local first, second, third = bytes:byte(i, i + 2)
        count = count + 1
        chunks[count] = PAIRS[first * 16 + (second >> 4)] .. PAIRS[(second & 15) * 256 + third]
    end
    local encoded = table.concat(chunks)
    return padding == 0 and encoded or encoded:sub(1, #encoded - padding) .. ("="):rep(padding)
end

-- For some people a dyed chest piece turns the whole picture black, and hiding the chest brings it
-- back. So first without colours, then without the chest.
local function simpler(task)
    if task.plain and not task.eq.Breast then return end
    local again = { char = task.char, sig = task.sig, plain = true, eq = {} }
    for slotName, piece in pairs(task.eq) do
        if not task.plain or slotName ~= "Breast" then
            again.eq[slotName] = { tpl = piece.tpl, item = piece.item, slot = piece.slot }
        end
    end
    return again
end

Ext.Entity.OnCreateDeferred("ClientCharacterIconResult", function(entity)
    local task = job
    if not task or task.asked ~= true then return end
    local icon = entity.ClientCharacterIconResult.Icon
    -- the buffer is padded, the picture says how long it is
    local byte1, byte2, byte3, byte4 = icon:byte(5, 8)
    if icon:sub(1, 4) == "RIFF" and byte4 then
        local size = byte1 + byte2 * 256 + byte3 * 65536 + byte4 * 16777216 + 8
        -- all black is a few hundred bytes, the darkest real one so far was 4000
        local black = size < 3000
        local again = black and simpler(task)
        if again then
            table.insert(queue, 1, again)
        end
        Ext.Timer.WaitFor(30, function()
            if again then return end
            if black then return Net.Portrait:SendToServer({ op = "black", char = task.char, sig = task.sig }) end
            Net.Portrait:SendToServer({ op = "icon", char = task.char, sig = task.sig, icon = encode(icon:sub(1, size)) })
        end)
    end
    task.asked = "done"
    Ext.Timer.WaitFor(60, function() if job == task then finishJob() end end)
end)

Net.Portrait:SetHandler(function(data)
    if type(data) ~= "table" or not data.char or type(data.eq) ~= "table" or opts.off then return end
    if opts.noHats then data.eq.Helmet = nil end
    for i, queued in ipairs(queue) do
        if queued.char == data.char then
            queue[i] = data
            return
        end
    end
    queue[#queue + 1] = data
    nextOne()
end)

-- Other mods can paint gear without a dye, only this side can see that. Game dyes don't tell
-- anyone either.
local told, last, watching = {}, {}, false

local function watch()
    if not opts.off and not Paint.busy and not Paint.hold then
        for _, charEntity in ipairs(Paint.party()) do
            local charGuid = charEntity.Uuid and charEntity.Uuid.EntityUuid
            if charGuid and charEntity.ArmorSetState then
                local state = tostring(charEntity.ArmorSetState.State)
                local parts = { state }
                for _, slotName in ipairs(state == "Vanity" and { "VanityBody" } or { "Helmet", "Breast", "Cloak", "Gloves" }) do
                    local visual = charEntity.ClientEquipmentVisuals.Equipment[slotName]
                    local itemGuid = visual and visual.Item and visual.Item.Uuid and visual.Item.Uuid.EntityUuid
                    if itemGuid and #visual.SubVisuals > 0 then
                        painted[itemGuid] = Paint.odd(visual)
                        parts[#parts + 1] = visual.Item.ItemDye and visual.Item.ItemDye.Color or ""
                        local odd = {}
                        for paramName, value in pairs(painted[itemGuid]) do odd[#odd + 1] = paramName .. Colors.hex(value) end
                        table.sort(odd)
                        if #odd > 0 then parts[#parts + 1] = slotName .. table.concat(odd) end
                    end
                end
                local hash, anyPaint = 7, false
                for _, part in ipairs(parts) do
                    if #part > 36 then anyPaint = true end
                    for i = 1, #part do hash = (hash * 31 + part:byte(i)) % 2147483647 end
                end
                -- without paint the host already knows everything, a new hash would only redraw it again
                local sig = anyPaint and "p" .. hash or "d"
                -- twice in a row, or it was only being redrawn
                if told[charGuid] ~= sig and last[charGuid] == sig then
                    -- nothing to say about someone seen for the first time with nothing painted
                    if told[charGuid] or anyPaint then Net.Portrait:SendToServer({ op = "paint", char = charGuid, sig = sig }) end
                    told[charGuid] = sig
                end
                last[charGuid] = sig
            end
        end
    end
    Ext.Timer.WaitFor(2500, watch)
end

Ext.Events.GameStateChanged:Subscribe(function(event)
    if tostring(event.ToState) ~= "Running" then return end
    told, last, painted = {}, {}, {}
    if not watching then
        watching = true
        Ext.Timer.WaitFor(8000, watch)
    end
    Ext.Timer.WaitFor(1000, function() Net.Portrait:SendToServer({ op = "on", on = not opts.off }) end)
end)
