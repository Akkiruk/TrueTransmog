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

local function countBodies(template)
    local count = 0
    pcall(function() for _ in pairs(template.Equipment.Visuals) do count = count + 1 end end)
    return count
end

local function hasModel(template)
    local ok, visual = pcall(function() return template.VisualTemplate end)
    return ok and visual ~= nil and tostring(visual) ~= ""
end

local function nameOf(template)
    local handle = template.DisplayName and template.DisplayName.Handle and template.DisplayName.Handle.Handle
    local displayName = handle and Ext.Loca.GetTranslatedString(handle) or ""
    return displayName
end

local seenKeys = {}

local function modelKey(template)
    local visuals = {}
    pcall(function()
        for _, visualList in pairs(template.Equipment.Visuals) do
            for _, resource in pairs(visualList) do visuals[#visuals + 1] = tostring(resource) end
        end
    end)
    table.sort(visuals)
    local ok, visualTpl = pcall(function() return tostring(template.VisualTemplate) end)
    return table.concat(visuals, ",") .. (ok and visualTpl or "")
end

local function addLook(lookKind, templateId, template)
    if not lookKind or Looks.ok[templateId] then return end
    template = template or Ext.Template.GetTemplate(templateId)
    -- vanilla looks we have no safe copy of stay out
    if not template or BLACKLIST[templateId] or not Make.build(templateId) or Make.conjuredLook(templateId) then return end
    -- same name, icon and model is the same look (TL's and mods' copies), only keep one.
    -- A mod's recolour often keeps the name and icon, so the model has to match too
    local dedupeKey = lookKind .. "|" .. nameOf(template) .. "|" .. tostring(template.Icon) .. "|" .. modelKey(template)
    if seenKeys[dedupeKey] then return end
    seenKeys[dedupeKey] = templateId
    Looks.ok[templateId] = lookKind
    table.insert(Looks.bySlot[lookKind], templateId)
end

-- the list a template's look belongs in, nil if it isn't a look
function Looks.kindOfStats(statEntry)
    -- only gear has a Slot, asking anything else spams the SE console
    if not statEntry or (statEntry.ModifierList ~= "Weapon" and statEntry.ModifierList ~= "Armor") then return nil end
    local slotName = statEntry.Slot or ""
    if statEntry.ModifierList == "Weapon" then return KIND[slotName] end
    if slotName == "Melee Offhand Weapon" then return "Shield" end
    return KIND[slotName]
end

local function wantedKind(template)
    if template.TemplateType ~= "item" then return nil end
    local templateName = tostring(template.Name)
    for _, pattern in ipairs(JUNK) do
        if templateName:find(pattern) then return nil end
    end
    local statEntry = template.Stats ~= "" and Ext.Stats.Get(template.Stats)
    local lookKind = Looks.kindOfStats(statEntry)
    if not lookKind or nameOf(template) == "" then return nil end
    if BODY[statEntry.Slot] then
        if countBodies(template) < (Make.vanilla(template.Id) and MIN_BODIES or 1) then return nil end
    elseif not hasModel(template) then
        return nil
    end
    return lookKind
end

-- which list the piece worn in a slot picks from
function Looks.kindOf(slotName, itemGuid)
    if slotName == "Melee Offhand Weapon" and itemGuid then
        local statEntry = Ext.Stats.Get(Make.stats(itemGuid) or "")
        if statEntry and statEntry.ModifierList == "Armor" then return "Shield" end
    end
    return KIND[slotName]
end

local function scanTemplates()
    for templateId, template in pairs(Ext.Template.GetAllRootTemplates()) do
        local ok, lookKind = pcall(wantedKind, template)
        if ok and lookKind then addLook(lookKind, templateId, template) end
    end
end

-- Mods sometimes give one model a second stats entry for another slot (the Dryad crowns are
-- a cloak and a hat). The template only names one of them, so the look goes in both lists.
local function otherSlots()
    for _, statName in ipairs(Ext.Stats.GetStats("Armor")) do
        local statEntry = Ext.Stats.Get(statName)
        local templateId = statEntry and BODY[statEntry.Slot] and uid(statEntry.RootTemplate or "")
        if templateId and Make.vanilla(templateId) then templateId = nil end
        local lookKind = templateId and Looks.ok[templateId] and Looks.kindOfStats(statEntry)
        if lookKind and lookKind ~= Looks.ok[templateId] and not (Looks.also[templateId] or {})[lookKind] then
            Looks.also[templateId] = Looks.also[templateId] or {}
            Looks.also[templateId][lookKind] = true
            table.insert(Looks.bySlot[lookKind], templateId)
        end
    end
end

local function fromTL()
    if not Ext.Mod.IsModLoaded("8b3a27a9-d140-2d08-6aae-aea20029bcbf") then return end
    for _, dbRow in ipairs(Osi.DB_WW_TL_ArmorComponents:Get(nil, nil, nil, nil, nil, nil, nil, nil) or {}) do
        addLook(KIND[dbRow[6] or ""], uid(dbRow[1]))
    end
end

function Looks.build()
    Looks.bySlot, Looks.ok, Looks.also, seenKeys = {}, {}, {}, {}
    for _, lookKind in ipairs(KINDS) do Looks.bySlot[lookKind] = {} end
    scanTemplates()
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
    local allLooks, candidates = {}, {}
    for templateId, template in pairs(Ext.Template.GetAllRootTemplates()) do
        pcall(function()
            if template.TemplateType ~= "item" or template.Stats == "" then return end
            local statEntry = Ext.Stats.Get(template.Stats)
            if not statEntry or (statEntry.ModifierList ~= "Armor" and statEntry.ModifierList ~= "Weapon") then return end
            allLooks[#allLooks + 1] = templateId .. "\t" .. tostring(template.Name)
            if templateId == HIDE or wantedKind(template) then
                local folder = tostring(template.FileName):match("/Data/Public/([^/]+)/") or "?"
                candidates[#candidates + 1] = table.concat({ templateId, tostring(template.Name), tostring(template.Stats), folder }, "\t")
            end
        end)
    end
    Ext.IO.SaveFile("TrueTransmog/armour_templates.txt", table.concat(allLooks, "\n"))
    Ext.IO.SaveFile("TrueTransmog/look_candidates.txt", table.concat(candidates, "\n"))
end

local ARMOUR_KINDS = { Helmet = true, Breast = true, Gloves = true, Boots = true, Cloak = true, Underwear = true }

function Looks.allowed(lookKind, lookId)
    if not Looks.bySlot then Looks.build() end
    if lookId == HIDE or Looks.ok[lookId] == lookKind or (Looks.also[lookId] or {})[lookKind] == true then return true end
    -- any armour look goes on any armour slot. The model sits where it was made to, so a hat
    -- look on the boots is still on the head
    if not ARMOUR_KINDS[lookKind] then return false end
    if ARMOUR_KINDS[Looks.ok[lookId] or ""] then return true end
    for otherKind in pairs(Looks.also[lookId] or {}) do
        if ARMOUR_KINDS[otherKind] then return true end
    end
    return false
end

-- the listed look a template counts as. A mod's copy of a look is listed once under one of them
function Looks.lookOf(templateId)
    if not Looks.bySlot then Looks.build() end
    if Looks.ok[templateId] then return templateId end
    local template = Ext.Template.GetTemplate(templateId or "")
    local ok, lookKind = pcall(wantedKind, template)
    if not ok or not lookKind then return nil end
    return seenKeys[lookKind .. "|" .. nameOf(template) .. "|" .. tostring(template.Icon) .. "|" .. modelKey(template)]
end

function Looks.list()
    if not Looks.bySlot then Looks.build() end
    return Looks.bySlot
end
