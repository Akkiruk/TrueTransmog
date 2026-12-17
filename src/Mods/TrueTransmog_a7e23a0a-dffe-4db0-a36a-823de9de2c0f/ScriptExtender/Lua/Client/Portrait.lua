-- Draws a portrait in the gear you can see, with the game's own portrait renderer. The host
-- says what to draw and shows the result, see Server/Portrait.lua.
local ZERO = "00000000-0000-0000-0000-000000000000"
local FILE = "TrueTransmog/portraits.json"
local queue, job = {}, nil
local painted = {}

local function load()
    local ok, t = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(FILE) or "") end)
    return ok and type(t) == "table" and t or {}
end

-- busy is still set when the game went down in the middle of one. Quitting during a render
-- does that too, so only give up after two in a row. Older versions gave up after one, those
-- files (crashed but no count) get another go.
local opts = load()
if opts.crashed and not opts.crashes then
    opts = { crashes = 1 }
    Ext.IO.SaveFile(FILE, Ext.Json.Stringify(opts))
elseif opts.busy then
    local crashes = (opts.crashes or 0) + 1
    opts = crashes >= 2 and { off = true, crashed = true, crashes = crashes } or { crashes = crashes }
    Ext.IO.SaveFile(FILE, Ext.Json.Stringify(opts))
end

local function save()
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
    opts = { off = not on or nil }
    save()
    Net.Portrait:SendToServer({ op = "on", on = on })
end

local function preset(kind, id)
    local r = id and id ~= ZERO and Ext.StaticData.Get(id, kind)
    return r and r.MaterialPresetUUID
end

local function linear(id)
    local c = id ~= ZERO and Ext.StaticData.Get(id, "ColorDefinition")
    local t = c and Ext.Types.Serialize(c)
    local k = t and (t.Color or t.UIColor)
    return k and { k[1] ^ 2.2, k[2] ^ 2.2, k[3] ^ 2.2 }
end

local function set(list, name, value)
    for _, o in ipairs(list) do
        if o.Parameter == name then
            o.Value = value
            return
        end
    end
    list[#list + 1] = { Parameter = name, Value = value, Override = true, Preset = true, field_9 = 0 }
end

-- tattoos, makeup, scars and hair colour details, as material parameters
local function face(a, f, v3, v4)
    for _, x in ipairs(a.Elements) do
        local m = x.Material ~= ZERO and Ext.StaticData.Get(x.Material, "CharacterCreationAppearanceMaterial")
        local r = m and m.MaterialPresetUUID ~= ZERO and Ext.Resource.Get(m.MaterialPresetUUID, "MaterialPreset")
        if r then
            local kind, power, color = m.MaterialType, x.ColorIntensity, linear(x.Color)
            for _, s in ipairs(r.Presets.ScalarParameters) do set(f, s.Parameter, s.Value) end
            for _, s in ipairs(r.Presets.Vector3Parameters) do set(v3, s.Parameter, { s.Value[1], s.Value[2], s.Value[3] }) end
            for _, s in ipairs(r.Presets.VectorParameters) do
                local v = {}
                for i = 1, 4 do v[i] = (kind == "Tattoo" and s.Value[i] ~= 0) and power or s.Value[i] end
                set(v4, s.Parameter, v)
            end
            if kind == "Tattoo" and color then
                for _, n in ipairs({ "TattooColor", "TattooColorG", "TattooColorB", "TattooColorA" }) do set(v3, n, color) end
                set(f, "TattooMetalness", x.MetallicTint)
            elseif kind == "Makeup" and color then
                set(v3, "MakeupColor", color)
                set(f, "MakeupIntensity", power)
                set(f, "EyesMakeupMetalness", x.MetallicTint)
            elseif kind == "LipsMakeup" and color then
                set(v3, "Lips_Makeup_Color", color)
                set(f, "LipsMakeupIntensity", power)
            elseif kind == "HairHighlight" and color then
                set(v3, "Highlight_Color", color)
                set(f, "Highlight_Intensity", power)
            elseif kind == "HairGraying" and color then
                set(v3, "Graying_Color", color)
                set(f, "Graying_Intensity", power)
            end
        end
    end
end

-- the same things as they are on the model, that's what has to match
local FACE = { "Tattoo", "Make[uU]p", "Scar", "Freckles", "Vitiligo", "^Age_", "^Custom", "^BM_Adjust" }
-- hair colour whichever way it got there, dyes from other mods and story changes included
local HAIR = { "^Hair_", "^Beard_", "Highlight", "Graying" }

-- copies what the model has from the first piece that has the key parameter
local function copyLive(vis, key, names, f, v3, v4)
    local function get(list, fn, out)
        for _, p in ipairs(list) do
            for _, k in ipairs(names) do
                if p.ParameterName:find(k) then
                    local v = fn(p.ParameterName)
                    if type(v) == "table" then v = { table.unpack(v) } end
                    if v ~= nil then set(out, p.ParameterName, v) end
                    break
                end
            end
        end
    end
    for _, o in ipairs(vis.ObjectDescs) do
        local m = o.Renderable and o.Renderable.ActiveMaterial
        local p = m and m.Material and m.Material.Parameters
        for _, s in ipairs(p and p.ScalarParameters or {}) do
            if s.ParameterName == key then
                get(p.ScalarParameters, function(n) return m:GetScalar(n) end, f)
                get(p.Vector3Parameters, function(n) return m:GetVector3(n) end, v3)
                get(p.VectorParameters, function(n) return m:GetVector4(n) end, v4)
                return true
            end
        end
    end
end

-- Hats hide the hair and bring their own cut of it, one per hair type and body. The renderer
-- only does the hiding. The order is the game's.
local CUTS = { "LongHair", "ShortHair", "WavyLongHair", "WavyShortHair", "CurlyLongHair", "CurlyShortHair", "DreadLongHair",
    "DreadShortHair", "AfroLongHair", "AfroShortHair" }

local function hatHair(tpl, hairType, race)
    local t = Ext.Template.GetTemplate(tpl)
    local list = t and t.Equipment and CUTS[hairType] and t.Equipment[CUTS[hairType]]
    for _ = 1, list and 5 or 0 do
        if list[race] then return Ext.Resource.Get(list[race], "Visual") end
        race = t.Equipment.ParentRace[race]
        if not race then return end
    end
end

-- The renderer knows nothing about dyes and plenty of looks have nowhere to put colours, so
-- it draws these, with the look copied in and the colours on.
local STAND_IN = {
    Helmet = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70001",
    Breast = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70002",
    Cloak = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70003",
    Gloves = "3f6b0c52-8d1e-4a77-b2c9-61e0d4a70004",
}
local COPY = { "Visuals", "ParentRace", "SyncWithParent", "Slot" }
local blank

local function dress(slot, tpl, colors)
    local from, to = Ext.Template.GetTemplate(tpl), Ext.Template.GetTemplate(STAND_IN[slot])
    if not from or not from.Equipment or not to then return false end
    for _, k in ipairs(COPY) do Ext.Types.Unserialize(to.Equipment[k], Ext.Types.Serialize(from.Equipment[k])) end
    for _, k in ipairs(slot == "Helmet" and CUTS or {}) do
        Ext.Types.Unserialize(to.Equipment[k], Ext.Types.Serialize(from.Equipment[k]))
    end
    local set = to.Equipment.VisualSet
    if not blank then
        blank = Ext.Types.Serialize(set)
        for _, t in ipairs({ blank, blank.MaterialOverrides, blank.RealMaterialOverrides }) do
            for k, v in pairs(t) do
                if type(v) == "table" and k ~= "MaterialOverrides" and k ~= "RealMaterialOverrides" then t[k] = {} end
            end
        end
    end
    Ext.Types.Unserialize(set, from.Equipment.VisualSet and Ext.Types.Serialize(from.Equipment.VisualSet) or blank)
    if colors then
        local list = {}
        for n, v in pairs(colors) do
            list[#list + 1] = { Parameter = n, Value = v, Enabled = true, Custom = true, Color = true }
        end
        Ext.Types.Unserialize(set.MaterialOverrides.Vector3Parameters, list)
        -- the look's own colours would win over the dye
        Ext.Types.Unserialize(set.MaterialOverrides.MaterialPresets, {})
    end
    return true
end

local function dressSlot(j, slot)
    local p = j.eq[slot]
    local odd = painted[p.item] or {}
    local colors = p.dye and Colors.params(p.dye) or next(odd) and Colors.natural(p.tpl) or nil
    for n, v in pairs(odd) do colors[n] = v end
    if not dress(slot, p.tpl, colors) then return end
    table.insert(j.dressed, slot)
    -- Some modded hats are body pieces underneath (the Dryad crowns) and leave the hair on in
    -- game. The renderer takes it off for anything in the hat slot without a cut, so the cut
    -- is the hair itself.
    local s = slot == "Helmet" and Ext.Types.Serialize(Ext.Template.GetTemplate(p.tpl).Equipment.Slot) or {}
    for _, x in ipairs(s) do if x == "Headwear" or x == "Hair" then return end end
    local e = #s > 0 and Ext.Entity.Get(j.char)
    local hair
    for _, t in ipairs(e and e.Visual and e.Visual.Visual.Attachments or {}) do
        local v = t.Visual and t.Visual.VisualResource
        if v and v.Slot == "Hair" then hair = v.Guid end
    end
    if not hair then return end
    local races = {}
    local ot = e.ClientCharacter and e.ClientCharacter.OriginalTemplate
    local now = e.GameObjectVisual and Ext.Template.GetTemplate(e.GameObjectVisual.RootTemplateId)
    for _, t in ipairs({ ot, now }) do
        if t and t.TemplateType == "character" then races[t.EquipmentRace] = hair end
    end
    local to = Ext.Template.GetTemplate(STAND_IN.Helmet)
    for _, k in ipairs(CUTS) do Ext.Types.Unserialize(to.Equipment[k], races) end
end

local function request(j)
    local e = Ext.Entity.Get(j.char)
    local a = e and e.CharacterCreationAppearance
    local ot = e and e.ClientCharacter and e.ClientCharacter.OriginalTemplate
    -- Appearance Edit Enhanced changes race by turning you into a copy of the new character.
    -- The body has to come from the one you look like, or the new head sits on the old body.
    local now = e and e.GameObjectVisual and Ext.Template.GetTemplate(e.GameObjectVisual.RootTemplateId)
    if now and now.TemplateType == "character" and (now.GeneratePortrait or "") ~= "" and (now.CharacterVisualResourceID or "") ~= "" then
        ot = now
    end
    local vis = e and e.Visual and e.Visual.Visual
    local cv = ot and Ext.Resource.Get(ot.CharacterVisualResourceID, "CharacterVisual")
    if not a or not vis or not cv or (ot.GeneratePortrait or "") == "" then return false end

    local presets, slots, f, v3, v4 = {}, {}, {}, {}, {}
    local function put(key, id)
        if id and id ~= ZERO then presets[key] = { CCPreset = id, GroupName = key, field_8 = 0 } end
    end
    for k, p in pairs(cv.VisualSet.MaterialOverrides.MaterialPresets) do
        -- some bodies come with makeup on
        if not k:lower():find("makeup") then put(k, p.MaterialPresetResource) end
    end
    put("02Skin Properties", preset("CharacterCreationSkinColor", a.SkinColor))
    put("03Hair", preset("CharacterCreationHairColor", a.HairColor))
    put("06Eyes", preset("CharacterCreationEyeColor", a.EyeColor))
    face(a, f, v3, v4)
    local head, have, cut, live, hairs, hat = nil, {}, nil, {}, {}, {}
    for _, t in ipairs(vis.Attachments) do
        local v = t.Visual and t.Visual.VisualResource
        if v and v.Slot == "HelmetHair" then cut = v; hairs[#hairs + 1] = t.Visual end
        if v and (v.Slot == "Hair" or v.Slot == "Beard" or v.Slot == "Horns") then
            live[v.Slot] = v
            hairs[#hairs + 1] = t.Visual
        end
        if v and tostring(t.Flags):find("Armor") then hat[v.Guid] = true end
        if v and tostring(t.Flags):find("VisualSet") and v.Slot ~= "NakedBody" then
            slots[#slots + 1] = { Slot = v.Slot, Visual = v.Guid, field_8 = v.AttachBone }
            have[v.Slot] = v.HairType
            if v.Slot == "Head" then head = head or t.Visual end
        end
    end
    -- still loading, or turned into something without a face
    if not head then return false end
    copyLive(head, "MakeupIntensity", FACE, f, v3, v4)
    -- story colour changes like Shadowheart's white hair sit on top of the appearance
    for _, id in ipairs(e.MaterialParameterOverride and e.MaterialParameterOverride.field_0 or {}) do
        local o = Ext.StaticData.Get(id, "ScriptMaterialPresetOverride")
        for _, p in ipairs(o and o.ParameterUuids or {}) do
            local x = Ext.StaticData.Get(p, "ScriptMaterialParameterOverride")
            local v = x and x.ParameterValue
            if x and x.ParameterType == "Float3" then
                set(v3, x.ParameterName, { v[1], v[2], v[3] })
            elseif x and x.ParameterType == "Float4" then
                set(v4, x.ParameterName, { v[1], v[2], v[3], v[4] })
            elseif x and x.ParameterType == "Float" then
                set(f, x.ParameterName, type(v) == "table" and v[1] or v)
            end
        end
    end
    for _, h in ipairs(hairs) do copyLive(h, "Graying_Intensity", HAIR, f, v3, v4) end
    -- Headwear takes these off the model or swaps in its own cut. The renderer does that too,
    -- but it has to know what there was.
    for _, id in ipairs(a.Visuals) do
        local x = Ext.StaticData.Get(id, "CharacterCreationAppearanceVisual") or Ext.StaticData.Get(id, "CharacterCreationSharedVisual")
        local slot = x and tostring(x.SlotName)
        local r = (slot == "Hair" or slot == "Beard" or slot == "Horns") and not have[slot] and Ext.Resource.Get(x.VisualResource, "Visual")
        if r then
            have[slot] = r.HairType
            slots[#slots + 1] = { Slot = slot, Visual = r.Guid, field_8 = r.AttachBone }
        end
    end
    -- hair some mods or the story put on another way, it's on the model so it goes in
    for slot, r in pairs(live) do
        if not have[slot] then
            have[slot] = r.HairType
            slots[#slots + 1] = { Slot = slot, Visual = r.Guid, field_8 = r.AttachBone }
        end
    end
    -- The model already has the right cut on if it's wearing this hat, mods and all. Only
    -- work it out when it isn't (still changing, or a look it doesn't have on).
    local t = j.eq.Helmet and Ext.Template.GetTemplate(j.eq.Helmet.tpl)
    local worn = false
    for _, list in pairs(t and t.Equipment and Ext.Types.Serialize(t.Equipment.Visuals) or {}) do
        for _, id in ipairs(list) do worn = worn or hat[id] == true end
    end
    if not worn then cut = j.eq.Helmet and have.Hair and hatHair(j.eq.Helmet.tpl, have.Hair, ot.EquipmentRace) end
    if cut then slots[#slots + 1] = { Slot = cut.Slot, Visual = cut.Guid, field_8 = cut.AttachBone } end

    local eq = {}
    for _, slot in ipairs(j.dressed) do eq[#eq + 1] = "TT_PORTRAIT_" .. slot end
    -- With nothing on at all nobody poses and the head ends up at the bottom. Boots are never
    -- in the picture.
    if #eq == 0 then eq[1] = "ARM_Boots_Leather" end

    local sys = Ext.System.ClientCharacterIconRender
    sys.SessionCount = sys.SessionCount + 1
    local q = Ext.Entity.Create():CreateComponent("ClientCharacterIconRequest")
    q.Template = ot.Id
    q.Visual = cv.BaseVisual
    q.Trigger = ot.GeneratePortrait
    q.ArmorSetState = "Normal"
    q.Equipment = eq
    q.VisualSet = {
        BodySetVisual = cv.VisualSet.BodySetVisual, LocatorAttachments = {}, MaterialOverrides = {}, MaterialRemaps = {},
        Materials = {}, ShowEquipmentVisuals = true, VisualSet = "", VisualSlots = slots,
        MaterialParameters = { FloatOverrides = f, Vec3Overrides = v3, Vec4Overrides = v4, Vec2Overrides = {},
            TextureOverrides = {}, VirtualTextureOverrides = {}, Presets = presets, field_60 = "" },
    }
    return true
end

local nextOne

local function over()
    if job and job.asked then
        local sys = Ext.System.ClientCharacterIconRender
        sys.SessionCount = math.max(sys.SessionCount - 1, 0)
    end
    job = nil
    opts.busy, opts.crashes = nil, nil
    save()
    Ext.Timer.WaitFor(300, nextOne)
end

function nextOne()
    if job or #queue == 0 then return end
    -- the mirror and character creation draw with the same thing, stay out of the way
    if Ext.System.ClientCharacterIconRender.SessionCount > 0 then return Ext.Timer.WaitFor(3000, nextOne) end
    local j = table.remove(queue, 1)
    job = j
    opts.busy = true
    save()
    local function failed()
        Net.Portrait:SendToServer({ op = "failed", char = j.char, sig = j.sig })
        over()
    end
    local function ask()
        local ok, asked = pcall(request, j)
        if not ok then Ext.Utils.PrintWarning("[TrueTransmog] portrait: " .. tostring(asked)) end
        if not ok or not asked then return failed() end
        j.asked = true
        Ext.Timer.WaitFor(8000, function() if job == j then failed() end end)
    end
    -- one piece at a time, all in one go was a small hitch
    j.dressed = {}
    local todo = {}
    for slot in pairs(j.eq) do if STAND_IN[slot] then todo[#todo + 1] = slot end end
    local function nextPiece(i)
        if not todo[i] then return ask() end
        local ok, e = pcall(dressSlot, j, todo[i])
        if not ok then Ext.Utils.PrintWarning("[TrueTransmog] portrait: " .. tostring(e)) end
        Ext.Timer.WaitFor(30, function() nextPiece(i + 1) end)
    end
    nextPiece(1)
end

local CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
-- every 12 bits as their two letters, so it's quick
local PAIRS = {}
for i = 0, 4095 do
    local hi, lo = math.floor(i / 64) + 1, i % 64 + 1
    PAIRS[i] = CHARS:sub(hi, hi) .. CHARS:sub(lo, lo)
end

local function encode(s)
    local out, n, pad = {}, 0, (3 - #s % 3) % 3
    s = s .. ("\0"):rep(pad)
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        n = n + 1
        out[n] = PAIRS[a * 16 + (b >> 4)] .. PAIRS[(b & 15) * 256 + c]
    end
    local r = table.concat(out)
    return pad == 0 and r or r:sub(1, #r - pad) .. ("="):rep(pad)
end

Ext.Entity.OnCreateDeferred("ClientCharacterIconResult", function(x)
    local j = job
    if not j or j.asked ~= true then return end
    local icon = x.ClientCharacterIconResult.Icon
    -- the buffer is padded, the picture says how long it is
    local a, b, c, d = icon:byte(5, 8)
    if icon:sub(1, 4) == "RIFF" and d then
        local n = a + b * 256 + c * 65536 + d * 16777216 + 8
        Ext.Timer.WaitFor(30, function()
            Net.Portrait:SendToServer({ op = "icon", char = j.char, sig = j.sig, icon = encode(icon:sub(1, n)) })
        end)
    end
    j.asked = "done"
    Ext.Timer.WaitFor(60, function() if job == j then over() end end)
end)

Net.Portrait:SetHandler(function(data)
    if type(data) ~= "table" or not data.char or type(data.eq) ~= "table" or opts.off then return end
    for i, j in ipairs(queue) do
        if j.char == data.char then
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
        for _, e in ipairs(Paint.party()) do
            local c = e.Uuid and e.Uuid.EntityUuid
            if c and e.ArmorSetState then
                local state = tostring(e.ArmorSetState.State)
                local parts = { state }
                for _, slot in ipairs(state == "Vanity" and { "VanityBody" } or { "Helmet", "Breast", "Cloak", "Gloves" }) do
                    local x = e.ClientEquipmentVisuals.Equipment[slot]
                    local item = x and x.Item and x.Item.Uuid and x.Item.Uuid.EntityUuid
                    if item and #x.SubVisuals > 0 then
                        painted[item] = Paint.odd(x)
                        parts[#parts + 1] = x.Item.ItemDye and x.Item.ItemDye.Color or ""
                        local odd = {}
                        for n, v in pairs(painted[item]) do odd[#odd + 1] = n .. Colors.hex(v) end
                        table.sort(odd)
                        if #odd > 0 then parts[#parts + 1] = slot .. table.concat(odd) end
                    end
                end
                local n, any = 7, false
                for _, p in ipairs(parts) do
                    if #p > 36 then any = true end
                    for i = 1, #p do n = (n * 31 + p:byte(i)) % 2147483647 end
                end
                local sig = (any and "p" or "d") .. n
                -- twice in a row, or it was only being redrawn
                if told[c] ~= sig and last[c] == sig then
                    -- nothing to say about someone seen for the first time with nothing painted
                    if told[c] or any then Net.Portrait:SendToServer({ op = "paint", char = c, sig = sig }) end
                    told[c] = sig
                end
                last[c] = sig
            end
        end
    end
    Ext.Timer.WaitFor(2500, watch)
end

Ext.Events.GameStateChanged:Subscribe(function(e)
    if tostring(e.ToState) ~= "Running" then return end
    told, last, painted = {}, {}, {}
    if not watching then
        watching = true
        Ext.Timer.WaitFor(8000, watch)
    end
    Ext.Timer.WaitFor(1000, function() Net.Portrait:SendToServer({ op = "on", on = not opts.off }) end)
end)
