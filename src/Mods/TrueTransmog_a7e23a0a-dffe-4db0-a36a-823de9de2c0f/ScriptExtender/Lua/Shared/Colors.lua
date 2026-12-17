-- Custom colours. A dye is a colour preset the item points at, so the mod has a pool of empty
-- ones and fills them in as needed. Everywhere else a dye is a string, either the id of a
-- normal dye or "tt:<id of the dye it started from>;Cloth_Primary=ff0000;...".
Colors = { POOL = 256 }

-- the ids are in saves, never change this
local PRE = "7d3c1e5a-94b2-4f08-a6d1-5c0e8f2"

function Colors.id(slotNum)
    return string.format("%s%05x", PRE, slotNum)
end

function Colors.slot(presetId)
    return presetId and presetId:sub(1, #PRE) == PRE and tonumber(presetId:sub(#PRE + 1), 16) or nil
end

-- parts of a material that aren't the item's own colours
local NOT = { "Dirt", "Blood", "Skin", "Vein", "Melanin", "Hemoglobin", "Yellowing", "Tattoo", "Makeup", "Hair", "Beard", "Eye",
    "CustomColor", "BM_Adjust", "Splatter", "Highlight", "HueShift" }

function Colors.dyeable(paramName)
    for _, pattern in ipairs({ "^Cloth_", "^Leather_", "^Metal_", "^Accent", "^Custom_%d" }) do
        if paramName:find(pattern) then return true end
    end
    if not paramName:find("[Cc]olou?r") then return false end
    for _, pattern in ipairs(NOT) do if paramName:find(pattern) then return false end end
    return true
end

-- pickers show what you see on screen, the game stores it linear
function Colors.hex(rgb)
    local digits = {}
    for i = 1, 3 do digits[i] = string.format("%02x", math.floor(math.max(0, math.min(1, rgb[i])) ^ (1 / 2.2) * 255 + 0.5)) end
    return table.concat(digits)
end

function Colors.linear(hexColor)
    local rgb = {}
    for i = 1, 3 do rgb[i] = (tonumber(hexColor:sub(i * 2 - 1, i * 2), 16) / 255) ^ 2.2 end
    return rgb
end

-- what the pickers work with, 0 to 1 and no curve
function Colors.hexOf(color)
    local digits = {}
    for i = 1, 3 do digits[i] = string.format("%02x", math.floor(math.max(0, math.min(1, color[i])) * 255 + 0.5)) end
    return table.concat(digits)
end

function Colors.rgba(hexColor)
    return { tonumber(hexColor:sub(1, 2), 16) / 255, tonumber(hexColor:sub(3, 4), 16) / 255, tonumber(hexColor:sub(5, 6), 16) / 255, 1 }
end

function Colors.make(base, set)
    local names = {}
    for paramName in pairs(set) do names[#names + 1] = paramName end
    if #names == 0 then return base end
    table.sort(names)
    local parts = { "tt:" .. (base or "") }
    for _, paramName in ipairs(names) do parts[#parts + 1] = paramName .. "=" .. set[paramName] end
    return table.concat(parts, ";")
end

function Colors.parse(dyeText)
    if type(dyeText) ~= "string" or dyeText:sub(1, 3) ~= "tt:" or #dyeText > 2000 then return nil end
    local base, set, count = uid(dyeText:match("^tt:([^;]*)")), {}, 0
    for paramName, hexColor in dyeText:gmatch(";([%w_]+)=(%x%x%x%x%x%x)") do
        if #paramName <= 40 and count < 32 and Colors.dyeable(paramName) then
            if not set[paramName] then count = count + 1 end
            set[paramName] = hexColor:lower()
        end
    end
    return { base = base, set = set }
end

-- channel -> linear colour, for either kind of dye
function Colors.params(dye)
    local result = {}
    local parsed = Colors.parse(dye)
    local presetId = dye
    if parsed then presetId = parsed.base end
    local preset = presetId and Ext.Resource.Get(presetId, "MaterialPreset")
    for _, entry in ipairs(preset and preset.Presets.Vector3Parameters or {}) do
        result[entry.Parameter] = { entry.Value[1], entry.Value[2], entry.Value[3] }
    end
    for paramName, hexColor in pairs(parsed and parsed.set or {}) do result[paramName] = Colors.linear(hexColor) end
    return result
end

-- Colours a look brings itself. All of them go as soon as it has a dye, then it's only the
-- dye's and what the material has.
function Colors.natural(lookId)
    local template = Ext.Template.GetTemplate(lookId or "")
    local visualSet = template and template.Equipment and template.Equipment.VisualSet
    local result = {}
    if not visualSet then return result end
    local forced = {}
    for _, preset in pairs(visualSet.MaterialOverrides.MaterialPresets) do
        for paramName, value in pairs(Colors.params(preset.MaterialPresetResource)) do
            result[paramName] = value
            if preset.ForcePresetValues then forced[paramName] = true end
        end
    end
    for _, entry in ipairs(visualSet.MaterialOverrides.Vector3Parameters) do
        if entry.Enabled and not forced[entry.Parameter] then result[entry.Parameter] = { entry.Value[1], entry.Value[2], entry.Value[3] } end
    end
    return result
end

local filled = {}

function Colors.fill(slotNum, dye)
    if filled[slotNum] == dye then return end
    local preset = Ext.Resource.Get(Colors.id(slotNum), "MaterialPreset")
    if not preset then return end
    local presets = {}
    for paramName, value in pairs(dye and Colors.params(dye) or {}) do
        presets[#presets + 1] = { Parameter = paramName, Value = value, Enabled = true, Color = true, Custom = false }
    end
    Ext.Types.Unserialize(preset.Presets.Vector3Parameters, presets)
    filled[slotNum] = dye
end

-- another save may have left its own in there
function Colors.fillAll(presets)
    for slotNum in pairs(filled) do
        if not presets[slotNum] then Colors.fill(slotNum, nil) end
    end
    for slotNum, dye in pairs(presets) do Colors.fill(slotNum, dye) end
end
