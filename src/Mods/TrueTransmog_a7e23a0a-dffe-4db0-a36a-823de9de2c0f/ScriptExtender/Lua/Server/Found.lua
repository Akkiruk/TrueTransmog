-- Looks and dyes the party has had, for the "only show what you've found" option. Noted all the
-- time and kept in the save, so ticking the option later still knows what came in before that.
-- The game has no record of what you used to own, so loading a save counts what's there now.
Found = {}

local found, saving, shownFor, shownFrom, shown
local NONE = "00000000-0000-0000-0000-000000000000"

-- templates of gear the party has had, matched to the listed looks only when the wardrobe asks.
-- The look list takes a moment to build, a pickup shouldn't wait for it
local function data()
    if not found then
        local saved = Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_Found or {}
        found = { tpls = saved.tpls or {}, dyes = saved.dyes or {}, count = 0 }
        for _ in pairs(found.tpls) do found.count = found.count + 1 end
        for _ in pairs(found.dyes) do found.count = found.count + 1 end
    end
    return found
end

local function save()
    if saving then return end
    saving = true
    Ext.Timer.WaitFor(1000, function()
        saving = false
        if found then Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_Found = { tpls = found.tpls, dyes = found.dyes } end
    end)
end

function Found.on()
    return MCM ~= nil and MCM.Get("found_only") == true
end

local function note(listName, key)
    local list = data()
    if key and key ~= "" and key ~= NONE and not list[listName][key] then
        list[listName][key] = true
        list.count = list.count + 1
        save()
    end
end

local function modifierList(template)
    local statEntry = template and template.Stats ~= "" and Ext.Stats.Get(template.Stats)
    return statEntry and statEntry.ModifierList
end

local function noteGear(templateId)
    local kind = modifierList(Ext.Template.GetTemplate(templateId or ""))
    if kind == "Armor" or kind == "Weapon" then note("tpls", templateId) end
end

function Found.item(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    if not entity or not entity.ServerItem then return end
    local itemVars = entity.Vars.TrueTransmog
    -- try-ons and looks-only pieces are the wardrobe's own, not something you found
    if itemVars and (itemVars.preview or itemVars.cosmetic) then return end
    if itemVars then
        noteGear(itemVars.orig)
        noteGear(itemVars.look)
    else
        noteGear(Make.look(itemGuid))
    end
    local template = Ext.Template.GetTemplate(Make.tpl(itemGuid) or "")
    if modifierList(template) == "Object" then note("dyes", tostring(template.ColorPreset)) end
    if entity.ItemDye then
        local dye = Make.dyeOf(itemGuid)
        local parsed = Colors.parse(dye)
        note("dyes", parsed and parsed.base or dye)
    end
end

local function walk(entity, depth)
    if depth > 5 or not entity.InventoryOwner then return end
    for _, inventory in ipairs(entity.InventoryOwner.Inventories) do
        for _, slot in pairs(inventory.InventoryContainer.Items) do
            Found.item(slot.Item.Uuid.EntityUuid)
            walk(slot.Item, depth + 1)
        end
    end
end

-- on every load, catches what came in some way AddedTo didn't see
function Found.count(party)
    found = nil
    for _, charGuid in ipairs(party) do walk(Ext.Entity.Get(charGuid), 0) end
    for _, chest in ipairs(Ext.Entity.GetAllEntitiesWithComponent("CampChest")) do walk(chest, 0) end
end

local function ours(holder)
    if not holder then return false end
    if Osi.IsCharacter(holder) == 1 then return Osi.IsPartyMember(holder, 1) == 1 end
    local entity = Ext.Entity.Get(holder)
    return entity ~= nil and entity.CampChest ~= nil
end

-- bags report the character carrying them, camp chests themselves
Ext.Osiris.RegisterListener("AddedTo", 3, "after", function(itemGuid, holder, addType)
    itemGuid = uid(itemGuid)
    if not itemGuid then return end
    -- one of ours: Copy Look's counts once its vars say what it is, a try-on doesn't
    if Make.making(Make.tpl(itemGuid)) then
        return Ext.Timer.WaitFor(2000, function() Found.item(itemGuid) end)
    end
    local ok, owner = pcall(Osi.GetInventoryOwner, itemGuid)
    if ok and ours(uid(owner)) then Found.item(itemGuid) end
end)

-- what the wardrobe lists, and a tag that changes whenever that does
function Found.lists()
    if not Found.on() then return Looks.list(), Dyes.all(), "all" end
    local list, allLooks = data(), Looks.list()
    -- a rebuilt look list can keep a different copy of a look, so match again after one
    if shownFor ~= list.count or shownFrom ~= allLooks then
        shown, shownFor, shownFrom = {}, list.count, allLooks
        for templateId in pairs(list.tpls) do
            local lookId = Looks.lookOf(templateId)
            if lookId then shown[lookId] = true end
        end
    end
    local looks, dyes = {}, {}
    for lookKind, lookIds in pairs(allLooks) do
        local kept = {}
        for _, lookId in ipairs(lookIds) do
            if shown[lookId] then kept[#kept + 1] = lookId end
        end
        looks[lookKind] = kept
    end
    for _, preset in ipairs(Dyes.all()) do
        if list.dyes[preset.color] then dyes[#dyes + 1] = preset end
    end
    return looks, dyes, "found" .. list.count
end
