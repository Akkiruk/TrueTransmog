-- Every look the wardrobe offers, by kind (see KIND in Vars). Found by scanning the item
-- templates, so modded gear shows up too. Transmogrification Lite's hand-checked list gets
-- merged in when it's loaded, it isn't needed.
Looks = { bySlot = nil, ok = {}, also = {} }

-- body pieces get a visual per body type, weapons and the rest have one model
local BODY = { Helmet = true, Breast = true, Gloves = true, Boots = true, Cloak = true,
    VanityBody = true, VanityBoots = true, Underwear = true }

-- dev, cutscene and quest-prop templates that happen to be gear
local JUNK = { "DO_NOT_USE", "^TimelineTemplate", "^CINE_", "^QUEST_", "Placeholder", "Invisible", "_Test", "^DEV_", "_WW_TL", "_TT$" }

-- every playable body has around 16 visuals. NPC-only and prop armour has a handful, and
-- everything Transmogrification Lite checked by hand has at least 10. Mods often only make a
-- few bodies on purpose, the wardrobe's body filter sorts those out.
local MIN_BODIES = 10

local function bodies(t)
    local n = 0
    pcall(function() for _ in pairs(t.Equipment.Visuals) do n = n + 1 end end)
    return n
end

local function hasModel(t)
    local ok, v = pcall(function() return t.VisualTemplate end)
    return ok and v ~= nil and tostring(v) ~= ""
end

local function nameOf(t)
    local h = t.DisplayName and t.DisplayName.Handle and t.DisplayName.Handle.Handle
    local s = h and Ext.Loca.GetTranslatedString(h) or ""
    return s
end

local seen = {}

local function model(t)
    local v = {}
    pcall(function()
        for _, list in pairs(t.Equipment.Visuals) do
            for _, r in pairs(list) do v[#v + 1] = tostring(r) end
        end
    end)
    table.sort(v)
    local ok, vt = pcall(function() return tostring(t.VisualTemplate) end)
    return table.concat(v, ",") .. (ok and vt or "")
end

local function add(kind, id, t)
    if not kind or Looks.ok[id] then return end
    t = t or Ext.Template.GetTemplate(id)
    -- vanilla looks we have no safe copy of stay out
    if not t or BLACKLIST[id] or not Make.build(id) or Make.conjuredLook(id) then return end
    -- same name, icon and model is the same look (TL's and mods' copies), only keep one.
    -- A mod's recolour often keeps the name and icon, so the model has to match too
    local key = kind .. "|" .. nameOf(t) .. "|" .. tostring(t.Icon) .. "|" .. model(t)
    if seen[key] then return end
    seen[key] = true
    Looks.ok[id] = kind
    table.insert(Looks.bySlot[kind], id)
end

-- the list a template's look belongs in, nil if it isn't a look
function Looks.kindOfStats(st)
    -- only gear has a Slot, asking anything else spams the SE console
    if not st or (st.ModifierList ~= "Weapon" and st.ModifierList ~= "Armor") then return nil end
    local slot = st.Slot or ""
    if st.ModifierList == "Weapon" then return KIND[slot] end
    if slot == "Melee Offhand Weapon" then return "Shield" end
    return KIND[slot]
end

local function wanted(t)
    if t.TemplateType ~= "item" then return nil end
    local name = tostring(t.Name)
    for _, p in ipairs(JUNK) do
        if name:find(p) then return nil end
    end
    local st = t.Stats ~= "" and Ext.Stats.Get(t.Stats)
    local kind = Looks.kindOfStats(st)
    if not kind or nameOf(t) == "" then return nil end
    if BODY[st.Slot] then
        if bodies(t) < (Make.vanilla(t.Id) and MIN_BODIES or 1) then return nil end
    elseif not hasModel(t) then
        return nil
    end
    return kind
end

-- which list the piece worn in a slot picks from
function Looks.kindOf(slot, item)
    if slot == "Melee Offhand Weapon" and item then
        local st = Ext.Stats.Get(Make.stats(item) or "")
        if st and st.ModifierList == "Armor" then return "Shield" end
    end
    return KIND[slot]
end

local function scan()
    for id, t in pairs(Ext.Template.GetAllRootTemplates()) do
        local ok, kind = pcall(wanted, t)
        if ok and kind then add(kind, id, t) end
    end
end

-- Mods sometimes give one model a second stats entry for another slot (the Dryad crowns are
-- a cloak and a hat). The template only names one of them, so the look goes in both lists.
local function otherSlots()
    for _, name in ipairs(Ext.Stats.GetStats("Armor")) do
        local st = Ext.Stats.Get(name)
        local id = st and BODY[st.Slot] and uid(st.RootTemplate or "")
        if id and Make.vanilla(id) then id = nil end
        local kind = id and Looks.ok[id] and Looks.kindOfStats(st)
        if kind and kind ~= Looks.ok[id] and not (Looks.also[id] or {})[kind] then
            Looks.also[id] = Looks.also[id] or {}
            Looks.also[id][kind] = true
            table.insert(Looks.bySlot[kind], id)
        end
    end
end

local function fromTL()
    if not Ext.Mod.IsModLoaded("8b3a27a9-d140-2d08-6aae-aea20029bcbf") then return end
    for _, r in ipairs(Osi.DB_WW_TL_ArmorComponents:Get(nil, nil, nil, nil, nil, nil, nil, nil) or {}) do
        add(KIND[r[6] or ""], uid(r[1]))
    end
end

function Looks.build()
    Looks.bySlot, Looks.ok, Looks.also, seen = {}, {}, {}, {}
    for _, k in ipairs(KINDS) do Looks.bySlot[k] = {} end
    scan()
    pcall(otherSlots)
    fromTL()
end

-- Two lists for the build, only written on the dev setup (DevBridge loaded), players never
-- get these. armour_templates.txt: every armour and weapon template and its name, for
-- data/blacklist.py to check the quest scripts against. look_candidates.txt: everything that
-- could be a look, with stats and folder, for data/clones.py to copy the vanilla ones.

function Looks.dump()
    -- slow, so only where the file that asks for it is
    if not Ext.IO.LoadFile("TrueTransmog/dump.txt") then return end
    local all, cand = {}, {}
    for id, t in pairs(Ext.Template.GetAllRootTemplates()) do
        pcall(function()
            if t.TemplateType ~= "item" or t.Stats == "" then return end
            local st = Ext.Stats.Get(t.Stats)
            if not st or (st.ModifierList ~= "Armor" and st.ModifierList ~= "Weapon") then return end
            all[#all + 1] = id .. "\t" .. tostring(t.Name)
            if id == HIDE or wanted(t) then
                local folder = tostring(t.FileName):match("/Data/Public/([^/]+)/") or "?"
                cand[#cand + 1] = table.concat({ id, tostring(t.Name), tostring(t.Stats), folder }, "\t")
            end
        end)
    end
    Ext.IO.SaveFile("TrueTransmog/armour_templates.txt", table.concat(all, "\n"))
    Ext.IO.SaveFile("TrueTransmog/look_candidates.txt", table.concat(cand, "\n"))
end

function Looks.allowed(kind, id)
    if not Looks.bySlot then Looks.build() end
    return id == HIDE or Looks.ok[id] == kind or (Looks.also[id] or {})[kind] == true
end

function Looks.list()
    if not Looks.bySlot then Looks.build() end
    return Looks.bySlot
end
