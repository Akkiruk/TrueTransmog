-- Custom colours. A dye is a colour preset the item points at, so the mod has a pool of empty
-- ones and fills them in as needed. Everywhere else a dye is a string, either the id of a
-- normal dye or "tt:<id of the dye it started from>;Cloth_Primary=ff0000;...".
Colors = { POOL = 256 }

-- the ids are in saves, never change this
local PRE = "7d3c1e5a-94b2-4f08-a6d1-5c0e8f2"

function Colors.id(n)
    return string.format("%s%05x", PRE, n)
end

function Colors.slot(id)
    return id and id:sub(1, #PRE) == PRE and tonumber(id:sub(#PRE + 1), 16) or nil
end

-- parts of a material that aren't the item's own colours
local NOT = { "Dirt", "Blood", "Skin", "Vein", "Melanin", "Hemoglobin", "Yellowing", "Tattoo", "Makeup", "Hair", "Beard", "Eye",
    "CustomColor", "BM_Adjust", "Splatter", "Highlight", "HueShift" }

function Colors.dyeable(name)
    for _, p in ipairs({ "^Cloth_", "^Leather_", "^Metal_", "^Accent", "^Custom_%d" }) do
        if name:find(p) then return true end
    end
    if not name:find("[Cc]olou?r") then return false end
    for _, p in ipairs(NOT) do if name:find(p) then return false end end
    return true
end

-- pickers show what you see on screen, the game stores it linear
function Colors.hex(v)
    local out = {}
    for i = 1, 3 do out[i] = string.format("%02x", math.floor(math.max(0, math.min(1, v[i])) ^ (1 / 2.2) * 255 + 0.5)) end
    return table.concat(out)
end

function Colors.linear(hex)
    local out = {}
    for i = 1, 3 do out[i] = (tonumber(hex:sub(i * 2 - 1, i * 2), 16) / 255) ^ 2.2 end
    return out
end

-- what the pickers work with, 0 to 1 and no curve
function Colors.hexOf(c)
    local out = {}
    for i = 1, 3 do out[i] = string.format("%02x", math.floor(math.max(0, math.min(1, c[i])) * 255 + 0.5)) end
    return table.concat(out)
end

function Colors.rgba(hex)
    return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255, 1 }
end

function Colors.make(base, set)
    local names = {}
    for k in pairs(set) do names[#names + 1] = k end
    if #names == 0 then return base end
    table.sort(names)
    local out = { "tt:" .. (base or "") }
    for _, k in ipairs(names) do out[#out + 1] = k .. "=" .. set[k] end
    return table.concat(out, ";")
end

function Colors.parse(s)
    if type(s) ~= "string" or s:sub(1, 3) ~= "tt:" or #s > 2000 then return nil end
    local base, set, n = uid(s:match("^tt:([^;]*)")), {}, 0
    for k, hex in s:gmatch(";([%w_]+)=(%x%x%x%x%x%x)") do
        if #k <= 40 and n < 32 and Colors.dyeable(k) then
            if not set[k] then n = n + 1 end
            set[k] = hex:lower()
        end
    end
    return { base = base, set = set }
end

-- channel -> linear colour, for either kind of dye
function Colors.params(dye)
    local out = {}
    local c = Colors.parse(dye)
    local id = dye
    if c then id = c.base end
    local r = id and Ext.Resource.Get(id, "MaterialPreset")
    for _, p in ipairs(r and r.Presets.Vector3Parameters or {}) do
        out[p.Parameter] = { p.Value[1], p.Value[2], p.Value[3] }
    end
    for k, hex in pairs(c and c.set or {}) do out[k] = Colors.linear(hex) end
    return out
end

-- Colours a look brings itself. All of them go as soon as it has a dye, then it's only the
-- dye's and what the material has.
function Colors.natural(look)
    local t = Ext.Template.GetTemplate(look or "")
    local set = t and t.Equipment and t.Equipment.VisualSet
    local out = {}
    if not set then return out end
    local forced = {}
    for _, p in pairs(set.MaterialOverrides.MaterialPresets) do
        for k, v in pairs(Colors.params(p.MaterialPresetResource)) do
            out[k] = v
            if p.ForcePresetValues then forced[k] = true end
        end
    end
    for _, p in ipairs(set.MaterialOverrides.Vector3Parameters) do
        if p.Enabled and not forced[p.Parameter] then out[p.Parameter] = { p.Value[1], p.Value[2], p.Value[3] } end
    end
    return out
end

local filled = {}

function Colors.fill(n, dye)
    if filled[n] == dye then return end
    local r = Ext.Resource.Get(Colors.id(n), "MaterialPreset")
    if not r then return end
    local list = {}
    for k, v in pairs(dye and Colors.params(dye) or {}) do
        list[#list + 1] = { Parameter = k, Value = v, Enabled = true, Color = true, Custom = false }
    end
    Ext.Types.Unserialize(r.Presets.Vector3Parameters, list)
    filled[n] = dye
end

-- another save may have left its own in there
function Colors.fillAll(list)
    for n in pairs(filled) do
        if not list[n] then Colors.fill(n, nil) end
    end
    for n, dye in pairs(list) do Colors.fill(n, dye) end
end
