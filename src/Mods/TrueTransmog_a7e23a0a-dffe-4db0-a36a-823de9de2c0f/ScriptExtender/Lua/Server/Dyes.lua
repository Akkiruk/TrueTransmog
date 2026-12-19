-- Every dye colour in the game, from the dye items' templates, modded dyes included.
-- A dyed item just carries the dye's ColorPreset in its ItemDye component.
-- Vanilla dyes use OBJ_Dye stats, mods like Faerun Colors use plain bottles, so any
-- object with a colour preset counts. Armour has them too (coloured underwear), that's not a dye.
Dyes = { list = nil, ok = {} }

local NONE = "00000000-0000-0000-0000-000000000000"

function Dyes.build()
    Dyes.list, Dyes.ok = {}, {}
    for templateId, template in pairs(Ext.Template.GetAllRootTemplates()) do
        pcall(function()
            if template.TemplateType ~= "item" then return end
            local statEntry = Ext.Stats.Get(tostring(template.Stats))
            if not statEntry or statEntry.ModifierList ~= "Object" then return end
            local preset = tostring(template.ColorPreset)
            if preset == NONE or preset == "" or Dyes.ok[preset] then return end
            Dyes.ok[preset] = true
            table.insert(Dyes.list, { color = preset, tpl = templateId })
        end)
    end
end

function Dyes.all()
    if not Dyes.list then Dyes.build() end
    return Dyes.list
end

function Dyes.allowed(preset)
    if not Dyes.list then Dyes.build() end
    return Dyes.ok[preset] == true
end

-- a dye that came from a player or a file
function Dyes.check(dye)
    local parsed = Colors.parse(dye)
    if parsed then return Colors.make(parsed.base and Dyes.allowed(parsed.base) and parsed.base or nil, parsed.set) end
    dye = uid(dye)
    return dye and Dyes.allowed(dye) and dye or nil
end

-- which of our presets holds which colours
local pool

local function savePool()
    local saved = {}
    for slotNum, dye in pairs(pool.list) do saved[tostring(slotNum)] = dye end
    Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_Colors = { list = saved, free = pool.free, n = pool.n }
end

local function loadPool()
    local saved = Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_Colors or {}
    pool = { list = {}, free = {}, n = saved.n or 0, by = {} }
    for slotNum, dye in pairs(saved.list or {}) do
        slotNum = tonumber(slotNum)
        pool.list[slotNum] = dye
        pool.by[dye] = slotNum
    end
    for _, slotNum in ipairs(saved.free or {}) do table.insert(pool.free, slotNum) end
    Colors.fillAll(pool.list)
end

Ext.Events.SessionLoaded:Subscribe(loadPool)

local function inUse()
    local taken = {}
    for _, entity in ipairs(Ext.Entity.GetAllEntitiesWithComponent("ItemDye")) do
        local slotNum = Colors.slot(entity.ItemDye.Color)
        if slotNum then taken[slotNum] = true end
    end
    return taken
end

-- the dye an item's preset stands for
function Dyes.name(preset)
    local slotNum = Colors.slot(preset)
    if not slotNum then return preset end
    return pool.list[slotNum]
end

-- inUse can't see items in other regions or unloaded camp chests, so a freed slot
-- might still be on something. New slots first, reuse only once all of them are taken.
local function unused()
    if pool.n < Colors.POOL then
        pool.n = pool.n + 1
        return pool.n
    end
    local used = inUse()
    for i, slotNum in ipairs(pool.free) do
        if not used[slotNum] then return table.remove(pool.free, i) end
    end
    -- the rest are on items that got deleted
    for slotNum = 1, Colors.POOL do
        if not used[slotNum] then return slotNum end
    end
end

-- the preset an item should point at for a dye
function Dyes.preset(dye)
    local parsed = Colors.parse(dye)
    if not parsed then return dye end
    local slotNum = pool.by[dye] or unused()
    if not slotNum then return parsed.base or NONE end
    if pool.list[slotNum] ~= dye then
        if pool.list[slotNum] then pool.by[pool.list[slotNum]] = nil end
        pool.list[slotNum], pool.by[dye] = dye, slotNum
        Colors.fill(slotNum, dye)
        savePool()
        Net.Colors:Broadcast({ list = { [tostring(slotNum)] = dye } })
    end
    return Colors.id(slotNum)
end

-- colours nothing has on anymore can be used for something else, oldest first
local function letGo(preset)
    local slotNum = Colors.slot(preset)
    if not slotNum or inUse()[slotNum] then return end
    for _, freeSlot in ipairs(pool.free) do if freeSlot == slotNum then return end end
    table.insert(pool.free, slotNum)
    savePool()
end

Net.Colors:SetRequestHandler(function()
    local saved = {}
    for slotNum, dye in pairs(pool.list) do saved[tostring(slotNum)] = dye end
    return { all = true, list = saved }
end)

-- Other players' games get the new colour but don't redraw armour that's already on, only
-- the host does. They can paint colours on but not take any off, for that it comes off and goes
-- straight back on. Quest items are left alone, putting those on again can set off their story
-- events, and so can story items the quests keep track of.
-- Gear can't come off mid fight, those wait in redrawLater until the fight is over.
local redrawLater = {}
local function redraw(itemGuid)
    if Osi.IsEquipped(itemGuid) ~= 1 or BLACKLIST[uid(Osi.GetTemplate(itemGuid)) or ""] then return end
    if Osi.IsStoryItem(itemGuid) == 1 and Story.why(itemGuid, nil, true) then return end
    local charGuid = uid(Osi.GetDirectInventoryOwner(itemGuid))
    if not charGuid or Osi.IsCharacter(charGuid) ~= 1 then return end
    if Osi.IsInCombat(charGuid) == 1 then
        redrawLater[itemGuid] = charGuid
        return
    end
    Lock(charGuid, function(release)
        local slotName = Ext.Entity.Get(itemGuid) and Make.wornSlot(charGuid, itemGuid)
        if not slotName then return release() end
        Make.mark(itemGuid)
        -- looks-only pieces delete themselves when they come off, not this time
        local temp = Make.temp[itemGuid]
        Make.temp[itemGuid] = nil
        local function finish()
            if temp and Ext.Entity.Get(itemGuid) then
                if Osi.IsEquipped(itemGuid) == 1 then Make.temp[itemGuid] = true else Make.delete(itemGuid) end
            end
            release()
        end
        Make.aside(charGuid, slotName, function(restore)
            Osi.Unequip(charGuid, itemGuid)
            Ext.Timer.WaitFor(150, function()
                Preview.putBack(charGuid, itemGuid, slotName, function() restore(finish) end)
            end)
        end)
    end)
end

Ext.Osiris.RegisterListener("LeftCombat", 2, "after", function(charGuid)
    charGuid = uid(charGuid)
    for itemGuid, owner in pairs(redrawLater) do
        if owner == charGuid then
            redrawLater[itemGuid] = nil
            Ext.Timer.WaitFor(1000, function()
                if Ext.Entity.Get(itemGuid) then redraw(itemGuid) end
            end)
        end
    end
end)

-- color nil takes the dye off
function Dyes.apply(itemGuid, color)
    local entity = Ext.Entity.Get(itemGuid)
    if not entity or Make.conjured(itemGuid) then return end
    local oldDye = entity.ItemDye and entity.ItemDye.Color
    local gone = oldDye and not color
    if color then
        local newParams = Colors.params(color)
        for paramName in pairs(oldDye and Colors.params(oldDye) or {}) do if not newParams[paramName] then gone = true end end
        local dye = entity.ItemDye or entity:CreateComponent("ItemDye")
        dye.Color = Dyes.preset(color)
        entity:Replicate("ItemDye")
        Net.Colors:Broadcast({ item = itemGuid, dye = color })
    elseif entity.ItemDye then
        -- the removal lands a tick later, clearing the colour first keeps clients in step
        entity.ItemDye.Color = NONE
        entity:Replicate("ItemDye")
        pcall(function() entity:RemoveComponent("ItemDye") end)
    end
    if gone then redraw(itemGuid) end
    if oldDye then Ext.Timer.WaitFor(500, function() letGo(oldDye) end) end
    local charGuid = uid(Osi.GetDirectInventoryOwner(itemGuid))
    if charGuid and Osi.IsEquipped(itemGuid) == 1 then Portrait.touch(charGuid, 3000) end
end
