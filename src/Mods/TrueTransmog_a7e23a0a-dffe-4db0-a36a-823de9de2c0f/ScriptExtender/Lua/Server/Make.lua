-- Makes the real item wearing another look. The look comes from the template and the
-- stats from the template's Stats field, which TemplateAddTo reads inside the call, so the
-- template points at the real stats for exactly that one call.
-- temp: preview and cosmetic items, they go away the moment they come off
Make = { queue = {}, recent = {}, temp = {} }

-- One change at a time per character. Equipping takes a few frames and two changes at once
-- could both grab the same piece. task gets a function to call when it's really done, onFail
-- gets called if it broke, or the window would wait for an answer that never comes.
local waiting, running = {}, {}

local function nextUp(charGuid)
    if running[charGuid] or not waiting[charGuid] or #waiting[charGuid] == 0 then return end
    local task, onFail = table.unpack(table.remove(waiting[charGuid], 1))
    local ticket = {}
    running[charGuid] = ticket
    local function release()
        if running[charGuid] ~= ticket then return end
        running[charGuid] = nil
        Ext.Timer.WaitFor(50, function() nextUp(charGuid) end)
    end
    -- nothing takes this long, but a lost answer shouldn't lock someone out
    Ext.Timer.WaitFor(30000, release)
    local ok, err = pcall(task, release)
    if not ok then
        Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(err))
        release()
        if onFail then onFail(LC(charGuid, "something went wrong, check the SE console")) end
    end
end

function Lock(charGuid, task, onFail)
    waiting[charGuid] = waiting[charGuid] or {}
    table.insert(waiting[charGuid], { task, onFail })
    nextUp(charGuid)
end

-- When something holds the line (slow load, a lost equip event) the window gives up waiting
-- and lets more clicks through. Those used to all play back one after another once it moved,
-- so only the last click on a slot still counts by the time it gets its turn.
local newest = {}
function Newest(charGuid, slotName)
    local lockKey = charGuid .. (slotName or "")
    local ticket = {}
    newest[lockKey] = ticket
    return function() return newest[lockKey] == ticket end
end

-- rows of another mod's story database, none if it isn't there. Being loaded says nothing about
-- that, FED dropped one in an update. SE 32 and older throw on a missing one instead of giving nil
function ModRows(dbName, ...)
    local ok, dbRows = pcall(function(...) return Osi[dbName]:Get(...) end, ...)
    return ok and dbRows or {}
end

local current

-- variables outlive the item in the save, so they go first or every change leaves some behind
function Make.delete(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    -- the game won't throw a story item away
    if Osi.IsStoryItem(itemGuid) == 1 then Osi.SetStoryItem(itemGuid, 0) end
    if entity then
        for _, varName in ipairs({ "TrueTransmog", "TrueTransmog_Put", "TrueTransmog_Gone", "TrueTransmog_Dye" }) do
            if entity.Vars[varName] ~= nil then entity.Vars[varName] = nil end
        end
    end
    Osi.RequestDelete(itemGuid)
end

-- our own swaps, so keeping a look doesn't treat them as new gear. A time, not a flag: swaps
-- overlap and the first one's timer would clear it for the second.
function Make.mark(itemGuid)
    Make.recent[itemGuid] = Ext.Utils.MonotonicTime() + 4000
end

function Make.isRecent(itemGuid)
    return (Make.recent[itemGuid] or 0) > Ext.Utils.MonotonicTime()
end

-- When the main hand empties the game slides the off hand weapon over, and the new one ends up
-- in the off hand. So that one comes off first and goes back on last. go gets back(after).
function Make.aside(charGuid, slotName, proceed)
    local offhand = OFF[slotName or ""] and uid(Osi.GetEquippedItem(charGuid, OFF[slotName]))
    local statEntry = offhand and Ext.Stats.Get(Make.stats(offhand) or "")
    if not statEntry or statEntry.ModifierList ~= "Weapon" then return proceed(function(after) after() end) end
    Ext.Entity.Get(offhand).Vars.TrueTransmog_Put = { char = charGuid, slot = OFF[slotName] }
    Make.mark(offhand)
    Osi.Unequip(charGuid, offhand)
    Ext.Timer.WaitFor(200, function()
        proceed(function(after) Preview.putBack(charGuid, offhand, OFF[slotName], after) end)
    end)
end

function Make.tpl(itemGuid)
    return uid(Osi.GetTemplate(itemGuid))
end

function Make.stats(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    return entity and entity.ServerItem and entity.ServerItem.Stats
end

function Make.slot(itemGuid)
    local statEntry = Ext.Stats.Get(Make.stats(itemGuid) or "")
    return statEntry and (statEntry.ModifierList == "Armor" or statEntry.ModifierList == "Weapon") and statEntry.Slot or nil
end

-- the slot it's really in: a one-handed weapon says main hand but can sit in the off hand
local OTHER = { ["Melee Main Weapon"] = "Melee Offhand Weapon", ["Ranged Main Weapon"] = "Ranged Offhand Weapon" }
function Make.wornSlot(charGuid, itemGuid)
    local slotName = Make.slot(itemGuid)
    if slotName and uid(Osi.GetEquippedItem(charGuid, slotName)) == itemGuid then return slotName end
    if OTHER[slotName or ""] and uid(Osi.GetEquippedItem(charGuid, OTHER[slotName])) == itemGuid then return OTHER[slotName] end
end

-- The story watches some items by template (Gortash's gauntlet sets off "Bane's Chosen has
-- fallen"), so a vanilla look is always built on our own copy of its template, which the
-- story never heard of. Modded looks have no copy and are used as they are.
local VANILLA = { Gustav = true, GustavDev = true, GustavX = true, Shared = true, SharedDev = true, Honour = true }

function Make.vanilla(templateId)
    local template = Ext.Template.GetTemplate(templateId or "")
    local folder = template and tostring(template.FileName):match("/Data/Public/([^/]+)/")
    return folder ~= nil and VANILLA[folder] == true
end

-- the template an item with this look gets built on, nil if it isn't safe
function Make.build(lookId)
    if not lookId or not Ext.Template.GetTemplate(lookId) then return nil end
    if CLONES[lookId] then return CLONES[lookId] end
    if Make.vanilla(lookId) then return nil end
    return lookId
end

-- template that gives an item its look. Transmogrification Lite copies are clones of it.
function Make.look(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    local itemVars = entity and entity.Vars.TrueTransmog
    if itemVars then return itemVars.look end
    local templateId = Make.tpl(itemGuid)
    for _ = 1, 4 do
        local template = Ext.Template.GetTemplate(templateId or "")
        if not template or not tostring(template.Name):find("_WW_TL") then break end
        templateId = template.ParentTemplateId
    end
    return templateId
end

-- the real item's name: a loca handle everyone has, or the text of a story name
function Make.name(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    local itemVars = entity.Vars.TrueTransmog
    if itemVars then return itemVars.name, itemVars.text end
    local handle = entity.DisplayName.Name.Handle.Handle
    if handle:find("^ResStr_") then return nil, Osi.ResolveTranslatedString(handle) end
    return handle, nil
end

function Make.dyeOf(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    return entity and entity.ItemDye and Dyes.name(entity.ItemDye.Color)
end

function Make.isWare(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    return entity and entity.ServerItem and entity.ServerItem.DontAddToHotbar == true
end

-- Spell weapons (Shadow Blade, Flame Blade) get their damage and their look from statuses the
-- spell puts on them, and they go away after a while. A copy keeps neither and never expires,
-- and the model alone is see-through. Pact weapons are summoned for good, those are fine.
local conjured
function Make.conjuredLook(lookId)
    if not conjured then
        conjured = {}
        local function scanFunctors(props)
            for _, property in pairs(props or {}) do
                for _, functor in pairs(property.Functors or {}) do
                    if functor.TypeId == "SummonInInventory" and tostring(functor.Lifetime) ~= "Permanent" and #(functor.StatusesToApply or {}) > 0 then
                        conjured[functor.TemplateId] = true
                    end
                end
            end
        end
        for _, statName in ipairs(Ext.Stats.GetStats("SpellData")) do
            local spellStat = Ext.Stats.Get(statName)
            pcall(scanFunctors, spellStat.SpellProperties)
            pcall(scanFunctors, spellStat.SpellSuccess)
        end
        for _, statName in ipairs(Ext.Stats.GetStats("StatusData")) do pcall(scanFunctors, Ext.Stats.Get(statName).OnApplyFunctors) end
    end
    -- the upcast Flame Blades are their own templates made from the first one
    for _ = 1, 4 do
        if conjured[lookId or ""] then return true end
        local template = Ext.Template.GetTemplate(lookId or "")
        lookId = template and template.ParentTemplateId
        if not lookId or lookId == "" then return false end
    end
    return false
end

-- Elemental Weapon, Holy Weapon and the like last until the caster's concentration breaks.
-- That's tracked on the caster by the item it's on, so a copy would keep the buff for good.
local function isConcentrating(charEntity, itemGuid)
    local concentration = charEntity and charEntity.Concentration
    for _, target in ipairs(concentration and concentration.Targets or {}) do
        if target.Target and target.Target.Uuid and target.Target.Uuid.EntityUuid == itemGuid then return true end
    end
    return false
end

-- a summoned weapon, or a copy of one an older version made
function Make.conjured(itemGuid)
    local entity = itemGuid and Ext.Entity.Get(itemGuid)
    if not entity or not entity.ServerItem then return false end
    local itemVars = entity.Vars.TrueTransmog
    return entity.IsSummon ~= nil or Make.conjuredLook(itemVars and itemVars.orig or Make.tpl(itemGuid))
end

-- The torch button swaps two exact items, the light and the weapon that was in hand. Give it a
-- copy of either and the button stops working with the light stuck in your hand.
function Make.light(itemGuid)
    local statEntry = itemGuid and Ext.Stats.Get(Make.stats(itemGuid) or "")
    if not statEntry or statEntry.ModifierList ~= "Weapon" then return false end
    for _, property in ipairs(statEntry["Weapon Properties"] or {}) do if property == "Torch" then return true end end
    return false
end

function Make.lightOut(charGuid)
    return Make.light(uid(Osi.GetEquippedItem(charGuid, "Melee Main Weapon"))) or Make.light(uid(Osi.GetEquippedItem(charGuid, "Melee Offhand Weapon")))
end

-- Why this item can't be swapped for a copy right now. Besides spell weapons, a spell sitting on
-- it for a while (Magic Weapon, a coating) belongs to that one item, a copy would cut it loose.
-- restoring: it's going back to its own look, lights can always do that
function Make.held(itemGuid, charGuid, restoring)
    if not restoring and Make.light(itemGuid) then return LC(charGuid, "torches and lanterns have to keep their own look") end
    if Make.conjured(itemGuid) then return LC(charGuid, "summoned weapons only last a few turns, they can't change look") end
    local entity = Ext.Entity.Get(itemGuid)
    for _, status in ipairs(entity and entity.ServerItem and entity.ServerItem.StatusManager.Statuses or {}) do
        if status.Cause and (status.CurrentLifeTime > 0 or isConcentrating(status.Cause, itemGuid)) then
            local statEntry = Ext.Stats.Get(status.StatusId)
            local statusName = statEntry and Ext.Loca.GetTranslatedString((tostring(statEntry.DisplayName):gsub(";.*", ""))) or ""
            return LC(charGuid, "%s is on it right now, change the look once it wears off", statusName ~= "" and statusName or status.StatusId)
        end
    end
end

-- point the story name at the real translation, which every player's game already has
local function pointName(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    local itemVars = entity and entity.Vars.TrueTransmog
    if not itemVars or not itemVars.name then return end
    entity.DisplayName.Name.Handle.Handle = itemVars.name
    local names = entity.ServerDisplayNameList.Names
    -- read as plain data, asking for that field by name fills the console
    for i, entry in ipairs(Ext.Types.Serialize(names)) do
        if entry.field_10 == 2 then names[i].NameKey.Handle.Handle = itemVars.name end
    end
    pcall(function() entity:Replicate("DisplayName") end)
end

function Make.applyName(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    local itemVars = entity and entity.Vars.TrueTransmog
    if not itemVars then return end
    if itemVars.name then
        -- the story name entry has to exist first. It lands a moment later and puts a
        -- host-only string back over the handle, which other players see as "Not Found".
        Osi.SetStoryDisplayName(itemGuid, Ext.Loca.GetTranslatedString(itemVars.name))
        Ext.Timer.WaitFor(500, function() pointName(itemGuid) end)
        Ext.Timer.WaitFor(3000, function() pointName(itemGuid) end)
    elseif itemVars.text then
        Osi.SetStoryDisplayName(itemGuid, itemVars.text)
        Names.push()
    end
end

local function tagsOf(templateId, tags)
    local template = Ext.Template.GetTemplate(templateId or "")
    if template then for _, tagId in pairs(template.Tags.Tags) do tags[tostring(tagId)] = true end end
    return tags
end

-- tags come with the look's template (Gale offering to eat a plain shirt), keep the real item's.
-- keepFrom: the template whose tags it should have instead, "" for none
function Make.fixTags(itemGuid, keepFrom)
    local entity = Ext.Entity.Get(itemGuid)
    local itemVars = entity.Vars.TrueTransmog
    if not itemVars or (not keepFrom and itemVars.look == itemVars.orig) then return end
    local wanted = tagsOf(keepFrom or itemVars.orig, {})
    local haveTags = tagsOf(itemVars.look, tagsOf(Make.tpl(itemGuid), {}))
    -- ClearTag leaves template tags alone, a staff with a scimitar look stayed METAL and
    -- WPN_SCIMITAR for anything that checks
    if entity.ServerTemplateTag then
        local list = {}
        for tagId in pairs(wanted) do list[#list + 1] = tagId end
        entity.ServerTemplateTag.Tags = list
    end
    if entity.Tag then
        local keep = {}
        for _, tagId in ipairs(entity.Tag.Tags) do
            if wanted[tostring(tagId)] or not haveTags[tostring(tagId)] then keep[#keep + 1] = tagId end
        end
        entity.Tag.Tags = keep
        entity:Replicate("Tag")
    end
    for tagId in pairs(wanted) do
        if not haveTags[tagId] then Osi.SetTag(itemGuid, tagId) end
    end
end

-- a hidden look shows the ring it's made from, so it keeps the real item's icon instead
function Make.applyIcon(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    local itemVars = entity and entity.Vars.TrueTransmog
    if not itemVars or not itemVars.icon or not entity.Icon then return end
    entity.Icon.Icon = itemVars.icon
    entity:Replicate("Icon")
end

-- A template hands its StatusList to every item made from it (CommunityLibrary crossbows come
-- with +1d4 lightning, fire, acid...). A look must never give anything, so the item only gets
-- the list its real template has, and anything a look could have given stays behind.
local function listOf(templateId)
    local result = {}
    local template = Ext.Template.GetTemplate(templateId or "")
    if template then for i, statusId in ipairs(template.StatusList) do result[i] = tostring(statusId) end end
    return result
end

function Make.ownStatuses(itemGuid)
    local itemVars = Ext.Entity.Get(itemGuid).Vars.TrueTransmog
    if itemVars and (itemVars.preview or itemVars.cosmetic) then return {} end
    local owned = {}
    for _, statusId in ipairs(listOf(itemVars and itemVars.orig or Make.tpl(itemGuid))) do owned[statusId] = true end
    return owned
end

local lookFx
function Make.lookFx()
    if lookFx then return lookFx end
    lookFx = {}
    for _, looks in pairs(Looks.list()) do
        for _, lookId in ipairs(looks) do
            for _, statusId in ipairs(listOf(lookId)) do lookFx[statusId] = true end
            for _, statusId in ipairs(listOf(Make.build(lookId))) do lookFx[statusId] = true end
        end
    end
    lookFx[""] = nil
    return lookFx
end

-- drop what a look left behind, and a use action only the look has (Gale eating a plain
-- item that looks magic). Kept statuses and actions are the real template's own.
function Make.clean(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    if not entity or not entity.ServerItem then return end
    local itemVars = entity.Vars.TrueTransmog
    if not itemVars then return end
    -- Items made before 1.1.4 could have leftovers from any look they ever wore, so those get
    -- the long list once. After that only what the current look's template gives, anything
    -- else (Light, a bond) was put there by someone.
    local owned, drop, banned = Make.ownStatuses(itemGuid), {}, {}
    if itemVars.clean then
        for _, statusId in ipairs(listOf(Make.tpl(itemGuid))) do banned[statusId] = true end
    else
        banned = Make.lookFx()
        itemVars.clean = true
        entity.Vars.TrueTransmog = itemVars
    end
    for _, status in ipairs(entity.ServerItem.StatusManager.Statuses) do
        local statusId = status.StatusId
        if banned[statusId] and not owned[statusId] and Osi.GetStatusCurrentLifetime(itemGuid, statusId) == -1 then drop[#drop + 1] = statusId end
    end
    -- not while walking the list, removing shifts it
    for _, statusId in ipairs(drop) do Osi.RemoveStatus(itemGuid, statusId) end
    if itemVars.look == itemVars.orig or not entity.UseAction then return end
    local template = Ext.Template.GetTemplate((itemVars.preview or itemVars.cosmetic) and "" or itemVars.orig or "")
    local actions = entity.UseAction.UseActions
    if #actions > 0 and not (template and #template.OnUsePeaceActions > 0) then
        -- server side only, UseAction can't be replicated and the server decides the use anyway
        for i = #actions, 1, -1 do actions[i] = nil end
    end
end

-- The long list on any item, only when the player asks for it. Items put back to normal before
-- 1.1.4 could keep effects, and nothing on them says they were ever transmogged.
function Make.scrub(itemGuid)
    local entity = Ext.Entity.Get(itemGuid)
    if not entity or not entity.ServerItem or Make.conjured(itemGuid) then return end
    local owned, banned, drop = Make.ownStatuses(itemGuid), Make.lookFx(), {}
    for _, status in ipairs(entity.ServerItem.StatusManager.Statuses) do
        local statusId = status.StatusId
        if banned[statusId] and not owned[statusId] and Osi.GetStatusCurrentLifetime(itemGuid, statusId) == -1 then drop[#drop + 1] = statusId end
    end
    for _, statusId in ipairs(drop) do Osi.RemoveStatus(itemGuid, statusId) end
end

-- Pact, hexblade and weapon bonds. The game keeps one per caster and takes it off the last
-- weapon when a new one gets bound, but only if the bond knows its caster. Lights work the
-- same way but a lamp can have one without anybody casting it.
local function isBond(statusId)
    local statEntry = Ext.Stats.Get(statusId)
    if not statEntry or statEntry.IsUnique ~= 1 then return false end
    local class = false
    for _, group in pairs(statEntry.StatusGroups or {}) do
        if tostring(group) == "SG_Light" then return false end
        if tostring(group) == "SG_RemoveOnRespec" then class = true end
    end
    return class
end

local function casterOf(status)
    local casterId = uid(status.CauseGUID)
    return casterId and Ext.Entity.Get(casterId) and casterId or nil
end

-- can this character put that bond on a weapon themselves
local function canBind(charGuid, bondId)
    local knows = {}
    for _, spell in ipairs(Ext.Entity.Get(charGuid).SpellBook.Spells) do knows[spell.Id.OriginatorPrototype] = true end
    for _, statName in ipairs(Ext.Stats.GetStats("SpellData")) do
        local statEntry = Ext.Stats.Get(statName)
        if knows[statName] or knows[statEntry.SpellContainerID] then
            for _, property in pairs(statEntry.SpellProperties or {}) do
                for _, functor in pairs(property.Functors or {}) do
                    if functor.TypeId == "ApplyEquipmentStatus" and functor.StatusId == bondId then return true end
                end
            end
        end
    end
    return false
end

-- Copies made before 1.4.16 lost the caster, so binding another weapon never freed them and
-- they can't be dropped or sold. The one in hand goes back to its warlock, the rest let go.
function Make.fixBonds(party)
    local ours, lost, bound = {}, {}, {}
    for _, charGuid in ipairs(party) do ours[charGuid] = true end
    for _, itemEntity in ipairs(Ext.Entity.GetAllEntitiesWithComponent("Weapon")) do
        for _, status in ipairs(itemEntity.ServerItem and itemEntity.ServerItem.StatusManager.Statuses or {}) do
            if isBond(status.StatusId) then
                local caster = uid(status.CauseGUID)
                if caster then
                    bound[caster .. status.StatusId] = true
                elseif status.CurrentLifeTime == -1 then
                    lost[#lost + 1] = { item = itemEntity.Uuid.EntityUuid, id = status.StatusId }
                end
            end
        end
    end
    for _, entry in ipairs(lost) do
        local itemGuid, statusId = entry.item, entry.id
        local owner = uid(Osi.GetInventoryOwner(itemGuid))
        if (not owner or ours[owner] or Osi.IsCharacter(owner) ~= 1) and not Make.ownStatuses(itemGuid)[statusId] then
            Ext.Utils.Print("[TrueTransmog] clearing a stuck " .. statusId .. " from " .. itemGuid)
            Osi.RemoveStatus(itemGuid, statusId)
            if ours[owner or ""] and Osi.IsEquipped(itemGuid) == 1 and not bound[owner .. statusId] and canBind(owner, statusId) then
                bound[owner .. statusId] = true
                Osi.ApplyStatus(itemGuid, statusId, -1, 1, owner)
            end
        end
    end
end

-- statuses sitting on the item itself: coatings, Magic Weapon, effects from the wardrobe
local function copyStatuses(source, target)
    local entity = Ext.Entity.Get(source)
    local statusManager = entity and entity.ServerItem and entity.ServerItem.StatusManager
    local itemVars = entity and entity.Vars.TrueTransmog
    local owned, banned = Make.ownStatuses(target), itemVars and not itemVars.clean and Make.lookFx() or {}
    for _, status in ipairs(statusManager and statusManager.Statuses or {}) do
        local statusId = status.StatusId
        -- whoever put it there stays its source: a pact bond checks its warlock through that
        local caster = casterOf(status)
        if Osi.HasActiveStatus(target, statusId) ~= 1 and (owned[statusId] or not banned[statusId] and (caster or not isBond(statusId))) then
            local lifetime = Osi.GetStatusCurrentLifetime(source, statusId) or -1
            if caster then Osi.ApplyStatus(target, statusId, lifetime, 1, caster) else Osi.ApplyStatus(target, statusId, lifetime, 1) end
        end
    end
end

local function setDye(entity, color)
    if not entity.ItemDye then entity:CreateComponent("ItemDye") end
    entity.ItemDye.Color = Dyes.preset(color)
    entity:Replicate("ItemDye")
end

-- jobs that gave up waiting, their item can still turn up late
local timedOut = {}

local function nextJob()
    if current or #Make.queue == 0 then return end
    current = table.remove(Make.queue, 1)
    local job = current
    job.tpl = job.tpl or Make.build(job.look)
    local template = job.tpl and Ext.Template.GetTemplate(job.tpl)
    local ok, err = false, LC(job.equip or job.dest, "that look can't be used safely")
    if template then
        -- moving an item also fires TemplateAddedTo, and the piece just taken off usually has
        -- the same look. Taking that one for the new item deleted the wrong thing and left the
        -- real copy behind as a duplicate.
        job.before = {}
        for _, itemEntity in ipairs(Ext.Entity.GetAllEntitiesWithComponent("ServerItem")) do
            if itemEntity.ServerItem.Template and itemEntity.ServerItem.Template.Id == job.tpl then job.before[itemEntity.Uuid.EntityUuid] = true end
        end
        -- copies, the template's own array changes under you
        local oldStats, oldList = template.Stats, listOf(job.tpl)
        -- whatever goes wrong in here, the template has to come out the way it was
        ok, err = pcall(function()
            template.Stats = job.stats
            template.StatusList = (job.preview or job.cosmetic or not job.orig) and {} or listOf(job.orig)
            Osi.TemplateAddTo(job.tpl, job.dest, 1, 0)
        end)
        template.Stats = oldStats
        template.StatusList = oldList
    end
    if not ok then
        current = nil
        if job.fail then job.fail(tostring(err)) end
        return nextJob()
    end
    -- in case TemplateAddedTo never comes
    Ext.Timer.WaitFor(3000, function()
        if current == job then
            current = nil
            job.lateUntil = Ext.Utils.MonotonicTime() + 30000
            timedOut[#timedOut + 1] = job
            if job.fail then job.fail(LC(job.equip or job.dest, "the new item never showed up")) end
            nextJob()
        end
    end)
end

-- an item of this template turning up now is one we're making
function Make.making(templateId)
    return current ~= nil and current.tpl == templateId
end

-- job: stats, look, orig, name, text, icon, dye, ware, dest, equip, slot, replace = { items }, plain, tpl,
-- preview (the real item it stands in for), cosmetic, out (worn item it pushes off), done, fail
-- look is the template the look comes from, the item gets built on tpl or Make.build(look)
function Make.add(job)
    -- the last word, whatever path a change came from
    if not job.preview and not job.cosmetic then
        for _, itemGuid in ipairs(job.replace or {}) do
            local reason = Make.held(itemGuid, job.equip or job.dest, job.plain)
            if reason then
                if job.fail then job.fail(reason) end
                return
            end
        end
    end
    Make.queue[#Make.queue + 1] = job
    nextJob()
end

local function finish(itemGuid, job)
    local itemEntity = Ext.Entity.Get(itemGuid)
    if itemEntity.ServerItem.Stats ~= job.stats then
        Make.delete(itemGuid)
        error("came out with " .. tostring(itemEntity.ServerItem.Stats) .. " instead of " .. job.stats)
    end
    -- a copy is a story item when the real one was, never because its look's template is one
    -- (the hag's staff look made plain staves quest items)
    local story = false
    if not job.preview and not job.cosmetic then
        for _, oldGuid in ipairs(job.replace or {}) do
            if Ext.Entity.Get(oldGuid) and Story.real(oldGuid) then
                story = true
                break
            end
        end
    end
    if (Osi.IsStoryItem(itemGuid) == 1) ~= story then Osi.SetStoryItem(itemGuid, story and 1 or 0) end
    if job.preview or job.cosmetic then
        itemEntity.Vars.TrueTransmog = { orig = job.look, look = job.look, preview = job.preview, cosmetic = job.cosmetic, clean = true }
        -- a try-on gets the real item's tags, a looks-only piece none at all
        local realEntity = uid(job.preview) and Ext.Entity.Get(job.preview)
        local realVars = realEntity and realEntity.Vars.TrueTransmog
        pcall(Make.fixTags, itemGuid, realEntity and (realVars and realVars.orig or Make.tpl(job.preview)) or "")
    -- a restored item is back on its own template and only needs remembering for a story name
    elseif not job.plain or job.text then
        itemEntity.Vars.TrueTransmog = { orig = job.orig, look = job.look, name = not job.plain and job.name or nil, text = job.text, story = story,
            icon = job.look == HIDE and job.icon or nil,
            prev = job.look == HIDE and job.prev or nil, clean = true }
        Make.applyName(itemGuid)
        Make.applyIcon(itemGuid)
        pcall(Make.fixTags, itemGuid)
    end
    for _, oldGuid in ipairs(job.replace or {}) do pcall(copyStatuses, oldGuid, itemGuid) end
    -- a new item is the holder's own, which made stolen gear clean
    local sourceEntity = job.replace and job.replace[1] and Ext.Entity.Get(job.replace[1])
    if sourceEntity and sourceEntity.ServerOwneeHistory and itemEntity.ServerOwneeHistory then
        itemEntity.ServerOwneeHistory.OriginalOwner = sourceEntity.ServerOwneeHistory.OriginalOwner
        itemEntity.ServerOwneeHistory.PreviousOwner = sourceEntity.ServerOwneeHistory.PreviousOwner
    end
    -- a new item starts out Common and not Known, Corellon's Grace came back from a restore that way
    local oldServer = sourceEntity and sourceEntity.ServerItem
    if oldServer then
        local newItem = itemEntity.ServerItem
        newItem.ItemType = oldServer.ItemType
        newItem.PreviousLevel = oldServer.PreviousLevel
        local flags = newItem.Flags.__Labels
        for _, flag in ipairs({ "Known", "CanUse", "ClientSync1" }) do
            if oldServer.Flags[flag] and not newItem.Flags[flag] then flags[#flags + 1] = flag end
        end
        newItem.Flags = flags
    end
    pcall(Make.clean, itemGuid)
    if job.dye then pcall(setDye, itemEntity, job.dye) end
    if job.ware then itemEntity.ServerItem.DontAddToHotbar = true end
    -- FED up to 1.0.0.24 rerolls items it hasn't marked as done, and ours never left a character
    -- to get marked. 1.0.0.26 picks its loot before the item exists and has no such database
    pcall(function() Osi.DB_FED_ItemAlreadyRandomized(itemGuid) end)
    -- so keeping a look doesn't treat our own swap as new gear
    Make.mark(itemGuid)
    if job.preview or job.cosmetic then Make.temp[itemGuid] = true end
    local oldItem = job.out or job.replace and job.replace[1]
    local function finished()
        local newEntity = Ext.Entity.Get(itemGuid)
        if newEntity then newEntity.Vars.TrueTransmog_Put = nil end
        if job.done then job.done(itemGuid) end
    end
    local function putOn()
        if not Ext.Entity.Get(itemGuid) or Osi.IsEquipped(itemGuid) == 1 then return end
        -- a sorting mod can be faster than us
        if uid(Osi.GetDirectInventoryOwner(itemGuid)) ~= job.equip then Osi.ToInventory(itemGuid, job.equip, 1, 0, 0) end
        Osi.Equip(job.equip, itemGuid)
    end
    local function dropOld()
        for _, oldGuid in ipairs(job.replace or {}) do
            if Ext.Entity.Get(oldGuid) then Make.delete(oldGuid) end
        end
    end
    if not job.preview and not job.cosmetic then
        itemEntity.Vars.TrueTransmog_Put = { char = job.equip, slot = job.slot, old = job.replace }
    end
    if not job.equip then
        dropOld()
        return Ext.Timer.WaitFor(200, finished)
    end
    Make.aside(job.equip, job.slot, function(restore)
        local waited = 0
        if HANDS[job.slot or ""] and oldItem and Osi.IsEquipped(oldItem) == 1 then
            Osi.Unequip(job.equip, oldItem)
            waited = 100
        end
        Ext.Timer.WaitFor(waited + 1, putOn)
        -- after the equip, so the old one is already off
        Ext.Timer.WaitFor(waited + 200, dropOld)
        -- the game can refuse an equip (mid animation), try again for a while
        local function settle(attempts)
            if attempts == 0 or not Ext.Entity.Get(itemGuid) or Osi.IsEquipped(itemGuid) == 1 then return restore(finished) end
            putOn()
            Ext.Timer.WaitFor(300, function() settle(attempts - 1) end)
        end
        Ext.Timer.WaitFor(waited + 300, function() settle(10) end)
    end)
end

Ext.Osiris.RegisterListener("TemplateAddedTo", 4, "after", function(templateId, object, holder, addType)
    local job, itemGuid = current, uid(object)
    if not job or uid(templateId) ~= job.tpl or uid(holder) ~= job.dest or job.before[itemGuid] then
        -- the job already failed and the old piece is still there, so this one is extra.
        -- anything we made has a recent entry, those are only moving around
        for i = #timedOut, 1, -1 do
            local lateJob = timedOut[i]
            if lateJob.lateUntil < Ext.Utils.MonotonicTime() then
                table.remove(timedOut, i)
            elseif uid(templateId) == lateJob.tpl and not lateJob.before[itemGuid] and not Make.recent[itemGuid] then
                table.remove(timedOut, i)
                Ext.Utils.PrintWarning("[TrueTransmog] removing a copy that came too late: " .. itemGuid)
                return Make.delete(itemGuid)
            end
        end
        return
    end
    current = nil
    local ok, err = pcall(finish, uid(object), job)
    if not ok then
        Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(err))
        -- half made, the old piece is still on
        if Ext.Entity.Get(itemGuid) then Make.delete(itemGuid) end
        if job.fail then job.fail(tostring(err)) end
    end
    nextJob()
end)

-- story names don't reach other players on their own, the host sends the text
Names = {}

function Names.list()
    local result = {}
    for _, itemGuid in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        local entity = Ext.Entity.Get(itemGuid)
        local itemVars = entity and entity.Vars.TrueTransmog
        if itemVars and itemVars.text and not itemVars.name then
            local handle = entity.DisplayName.Name.Handle.Handle
            if handle:find("^ResStr_") then result[handle] = itemVars.text end
        end
    end
    return result
end

local pushing = false
function Names.push()
    if pushing then return end
    pushing = true
    Ext.Timer.WaitFor(300, function()
        pushing = false
        Net.Names:Broadcast(Names.list())
    end)
end

Net.Names:SetRequestHandler(function()
    return Names.list()
end)
