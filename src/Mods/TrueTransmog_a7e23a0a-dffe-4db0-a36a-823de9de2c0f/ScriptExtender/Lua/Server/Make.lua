-- Makes the real item wearing another look. The look comes from the template and the
-- stats from the template's Stats field, which TemplateAddTo reads inside the call, so the
-- template points at the real stats for exactly that one call.
-- temp: preview and cosmetic items, they go away the moment they come off
Make = { queue = {}, recent = {}, temp = {} }

-- One change at a time per character. Equipping takes a few frames and two changes at once
-- could both grab the same piece. fn gets a function to call when it's really done, oops
-- gets called if it broke, or the window would wait for an answer that never comes.
local waiting, running = {}, {}

local function nextUp(c)
    if running[c] or not waiting[c] or #waiting[c] == 0 then return end
    local fn, oops = table.unpack(table.remove(waiting[c], 1))
    local me = {}
    running[c] = me
    local function release()
        if running[c] ~= me then return end
        running[c] = nil
        Ext.Timer.WaitFor(50, function() nextUp(c) end)
    end
    -- nothing takes this long, but a lost answer shouldn't lock someone out
    Ext.Timer.WaitFor(30000, release)
    local ok, err = pcall(fn, release)
    if not ok then
        Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(err))
        release()
        if oops then oops(LC(c, "something went wrong, check the SE console")) end
    end
end

function Lock(c, fn, oops)
    waiting[c] = waiting[c] or {}
    table.insert(waiting[c], { fn, oops })
    nextUp(c)
end

-- When something holds the line (slow load, a lost equip event) the window gives up waiting
-- and lets more clicks through. Those used to all play back one after another once it moved,
-- so only the last click on a slot still counts by the time it gets its turn.
local newest = {}
function Newest(c, slot)
    local key = c .. (slot or "")
    local me = {}
    newest[key] = me
    return function() return newest[key] == me end
end

local FADE = "af330e86-7335-b20c-ce70-6df8539d4597"
local current

-- variables outlive the item in the save, so they go first or every change leaves some behind
function Make.delete(item)
    local e = Ext.Entity.Get(item)
    -- the game won't throw a story item away
    if Osi.IsStoryItem(item) == 1 then Osi.SetStoryItem(item, 0) end
    if e then
        for _, k in ipairs({ "TrueTransmog", "TrueTransmog_Put", "TrueTransmog_Gone", "TrueTransmog_Dye" }) do
            if e.Vars[k] ~= nil then e.Vars[k] = nil end
        end
    end
    Osi.RequestDelete(item)
end

-- our own swaps, so keeping a look doesn't treat them as new gear. A time, not a flag: swaps
-- overlap and the first one's timer would clear it for the second.
function Make.mark(item)
    Make.recent[item] = Ext.Utils.MonotonicTime() + 4000
end

function Make.isRecent(item)
    return (Make.recent[item] or 0) > Ext.Utils.MonotonicTime()
end

-- When the main hand empties the game slides the off hand weapon over, and the new one ends up
-- in the off hand. So that one comes off first and goes back on last. go gets back(after).
function Make.aside(c, slot, go)
    local off = OFF[slot or ""] and uid(Osi.GetEquippedItem(c, OFF[slot]))
    local st = off and Ext.Stats.Get(Make.stats(off) or "")
    if not st or st.ModifierList ~= "Weapon" then return go(function(after) after() end) end
    Ext.Entity.Get(off).Vars.TrueTransmog_Put = { char = c, slot = OFF[slot] }
    Make.mark(off)
    Osi.Unequip(c, off)
    Ext.Timer.WaitFor(200, function()
        go(function(after) Preview.putBack(c, off, OFF[slot], after) end)
    end)
end

function Make.tpl(item)
    return uid(Osi.GetTemplate(item))
end

function Make.stats(item)
    local e = Ext.Entity.Get(item)
    return e and e.ServerItem and e.ServerItem.Stats
end

function Make.slot(item)
    local st = Ext.Stats.Get(Make.stats(item) or "")
    return st and (st.ModifierList == "Armor" or st.ModifierList == "Weapon") and st.Slot or nil
end

-- the slot it's really in: a one-handed weapon says main hand but can sit in the off hand
local OTHER = { ["Melee Main Weapon"] = "Melee Offhand Weapon", ["Ranged Main Weapon"] = "Ranged Offhand Weapon" }
function Make.wornSlot(char, item)
    local s = Make.slot(item)
    if s and uid(Osi.GetEquippedItem(char, s)) == item then return s end
    if OTHER[s or ""] and uid(Osi.GetEquippedItem(char, OTHER[s])) == item then return OTHER[s] end
end

-- The story watches some items by template (Gortash's gauntlet sets off "Bane's Chosen has
-- fallen"), so a vanilla look is always built on our own copy of its template, which the
-- story never heard of. Modded looks have no copy and are used as they are.
local VANILLA = { Gustav = true, GustavDev = true, GustavX = true, Shared = true, SharedDev = true, Honour = true }

function Make.vanilla(id)
    local t = Ext.Template.GetTemplate(id or "")
    local folder = t and tostring(t.FileName):match("/Data/Public/([^/]+)/")
    return folder ~= nil and VANILLA[folder] == true
end

-- the template an item with this look gets built on, nil if it isn't safe
function Make.build(look)
    if not look or not Ext.Template.GetTemplate(look) then return nil end
    if CLONES[look] then return CLONES[look] end
    if Make.vanilla(look) then return nil end
    return look
end

-- template that gives an item its look. Transmogrification Lite copies are clones of it.
function Make.look(item)
    local e = Ext.Entity.Get(item)
    local v = e and e.Vars.TrueTransmog
    if v then return v.look end
    local id = Make.tpl(item)
    for _ = 1, 4 do
        local t = Ext.Template.GetTemplate(id or "")
        if not t or not tostring(t.Name):find("_WW_TL") then break end
        id = t.ParentTemplateId
    end
    return id
end

-- the real item's name: a loca handle everyone has, or the text of a story name
function Make.name(item)
    local e = Ext.Entity.Get(item)
    local v = e.Vars.TrueTransmog
    if v then return v.name, v.text end
    local h = e.DisplayName.Name.Handle.Handle
    if h:find("^ResStr_") then return nil, Osi.ResolveTranslatedString(h) end
    return h, nil
end

function Make.dyeOf(item)
    local e = Ext.Entity.Get(item)
    return e and e.ItemDye and Dyes.name(e.ItemDye.Color)
end

function Make.isWare(item)
    local e = Ext.Entity.Get(item)
    return e and e.ServerItem and e.ServerItem.DontAddToHotbar == true
end

-- Spell weapons (Shadow Blade, Flame Blade) get their damage and their look from statuses the
-- spell puts on them, and they go away after a while. A copy keeps neither and never expires,
-- and the model alone is see-through. Pact weapons are summoned for good, those are fine.
local conjured
function Make.conjuredLook(id)
    if not conjured then
        conjured = {}
        local function scan(list)
            for _, f in pairs(list or {}) do
                for _, fn in pairs(f.Functors or {}) do
                    if fn.TypeId == "SummonInInventory" and tostring(fn.Lifetime) ~= "Permanent" and #(fn.StatusesToApply or {}) > 0 then
                        conjured[fn.TemplateId] = true
                    end
                end
            end
        end
        for _, name in ipairs(Ext.Stats.GetStats("SpellData")) do
            local s = Ext.Stats.Get(name)
            pcall(scan, s.SpellProperties)
            pcall(scan, s.SpellSuccess)
        end
        for _, name in ipairs(Ext.Stats.GetStats("StatusData")) do pcall(scan, Ext.Stats.Get(name).OnApplyFunctors) end
    end
    -- the upcast Flame Blades are their own templates made from the first one
    for _ = 1, 4 do
        if conjured[id or ""] then return true end
        local t = Ext.Template.GetTemplate(id or "")
        id = t and t.ParentTemplateId
        if not id or id == "" then return false end
    end
    return false
end

-- Elemental Weapon, Holy Weapon and the like last until the caster's concentration breaks.
-- That's tracked on the caster by the item it's on, so a copy would keep the buff for good.
local function concentrating(who, item)
    local c = who and who.Concentration
    for _, t in ipairs(c and c.Targets or {}) do
        if t.Target and t.Target.Uuid and t.Target.Uuid.EntityUuid == item then return true end
    end
    return false
end

-- a summoned weapon, or a copy of one an older version made
function Make.conjured(item)
    local e = item and Ext.Entity.Get(item)
    if not e or not e.ServerItem then return false end
    local v = e.Vars.TrueTransmog
    return e.IsSummon ~= nil or Make.conjuredLook(v and v.orig or Make.tpl(item))
end

-- The torch button swaps two exact items, the light and the weapon that was in hand. Give it a
-- copy of either and the button stops working with the light stuck in your hand.
function Make.light(item)
    local st = item and Ext.Stats.Get(Make.stats(item) or "")
    if not st or st.ModifierList ~= "Weapon" then return false end
    for _, p in ipairs(st["Weapon Properties"] or {}) do if p == "Torch" then return true end end
    return false
end

function Make.lightOut(c)
    return Make.light(uid(Osi.GetEquippedItem(c, "Melee Main Weapon"))) or Make.light(uid(Osi.GetEquippedItem(c, "Melee Offhand Weapon")))
end

-- Why this item can't be swapped for a copy right now. Besides spell weapons, a spell sitting on
-- it for a while (Magic Weapon, a coating) belongs to that one item, a copy would cut it loose.
-- restoring: it's going back to its own look, lights can always do that
function Make.held(item, c, restoring)
    if not restoring and Make.light(item) then return LC(c, "torches and lanterns have to keep their own look") end
    if Make.conjured(item) then return LC(c, "summoned weapons only last a few turns, they can't change look") end
    local e = Ext.Entity.Get(item)
    for _, s in ipairs(e and e.ServerItem and e.ServerItem.StatusManager.Statuses or {}) do
        if s.Cause and (s.CurrentLifeTime > 0 or concentrating(s.Cause, item)) then
            local st = Ext.Stats.Get(s.StatusId)
            local name = st and Ext.Loca.GetTranslatedString((tostring(st.DisplayName):gsub(";.*", ""))) or ""
            return LC(c, "%s is on it right now, change the look once it wears off", name ~= "" and name or s.StatusId)
        end
    end
end

-- point the story name at the real translation, which every player's game already has
local function pointName(item)
    local e = Ext.Entity.Get(item)
    local v = e and e.Vars.TrueTransmog
    if not v or not v.name then return end
    e.DisplayName.Name.Handle.Handle = v.name
    local names = e.ServerDisplayNameList.Names
    -- read as plain data, asking for that field by name fills the console
    for i, n in ipairs(Ext.Types.Serialize(names)) do
        if n.field_10 == 2 then names[i].NameKey.Handle.Handle = v.name end
    end
    pcall(function() e:Replicate("DisplayName") end)
end

function Make.applyName(item)
    local e = Ext.Entity.Get(item)
    local v = e and e.Vars.TrueTransmog
    if not v then return end
    if v.name then
        -- the story name entry has to exist first. It lands a moment later and puts a
        -- host-only string back over the handle, which other players see as "Not Found".
        Osi.SetStoryDisplayName(item, Ext.Loca.GetTranslatedString(v.name))
        Ext.Timer.WaitFor(500, function() pointName(item) end)
        Ext.Timer.WaitFor(3000, function() pointName(item) end)
    elseif v.text then
        Osi.SetStoryDisplayName(item, v.text)
        Names.push()
    end
end

local function tagsOf(id, out)
    local t = Ext.Template.GetTemplate(id or "")
    if t then for _, g in pairs(t.Tags.Tags) do out[tostring(g)] = true end end
    return out
end

-- tags come with the look's template (Gale offering to eat a plain shirt), keep the real item's
function Make.fixTags(item)
    local v = Ext.Entity.Get(item).Vars.TrueTransmog
    if not v or v.look == v.orig then return end
    local want = tagsOf(v.orig, {})
    local have = tagsOf(v.look, tagsOf(Make.tpl(item), {}))
    for g in pairs(have) do
        if not want[g] then Osi.ClearTag(item, g) end
    end
    for g in pairs(want) do
        if not have[g] then Osi.SetTag(item, g) end
    end
end

-- a hidden look shows the ring it's made from, so it keeps the real item's icon instead
function Make.applyIcon(item)
    local e = Ext.Entity.Get(item)
    local v = e and e.Vars.TrueTransmog
    if not v or not v.icon or not e.Icon then return end
    e.Icon.Icon = v.icon
    e:Replicate("Icon")
end

-- A template hands its StatusList to every item made from it (CommunityLibrary crossbows come
-- with +1d4 lightning, fire, acid...). A look must never give anything, so the item only gets
-- the list its real template has, and anything a look could have given stays behind.
local function listOf(id)
    local out = {}
    local t = Ext.Template.GetTemplate(id or "")
    if t then for i, s in ipairs(t.StatusList) do out[i] = tostring(s) end end
    return out
end

function Make.ownStatuses(item)
    local v = Ext.Entity.Get(item).Vars.TrueTransmog
    if v and (v.preview or v.cosmetic) then return {} end
    local own = {}
    for _, s in ipairs(listOf(v and v.orig or Make.tpl(item))) do own[s] = true end
    return own
end

local lookFx
function Make.lookFx()
    if lookFx then return lookFx end
    lookFx = {}
    for _, ids in pairs(Looks.list()) do
        for _, id in ipairs(ids) do
            for _, s in ipairs(listOf(id)) do lookFx[s] = true end
            for _, s in ipairs(listOf(Make.build(id))) do lookFx[s] = true end
        end
    end
    lookFx[""] = nil
    return lookFx
end

-- drop what a look left behind, and a use action only the look has (Gale eating a plain
-- item that looks magic). Kept statuses and actions are the real template's own.
function Make.clean(item)
    local e = Ext.Entity.Get(item)
    if not e or not e.ServerItem then return end
    local v = e.Vars.TrueTransmog
    if not v then return end
    -- Items made before 1.1.4 could have leftovers from any look they ever wore, so those get
    -- the long list once. After that only what the current look's template gives, anything
    -- else (Light, a bond) was put there by someone.
    local own, drop, bad = Make.ownStatuses(item), {}, {}
    if v.clean then
        for _, s in ipairs(listOf(Make.tpl(item))) do bad[s] = true end
    else
        bad = Make.lookFx()
        v.clean = true
        e.Vars.TrueTransmog = v
    end
    for _, s in ipairs(e.ServerItem.StatusManager.Statuses) do
        local id = s.StatusId
        if bad[id] and not own[id] and Osi.GetStatusCurrentLifetime(item, id) == -1 then drop[#drop + 1] = id end
    end
    -- not while walking the list, removing shifts it
    for _, id in ipairs(drop) do Osi.RemoveStatus(item, id) end
    if v.look == v.orig or not e.UseAction then return end
    local t = Ext.Template.GetTemplate((v.preview or v.cosmetic) and "" or v.orig or "")
    local a = e.UseAction.UseActions
    if #a > 0 and not (t and #t.OnUsePeaceActions > 0) then
        -- server side only, UseAction can't be replicated and the server decides the use anyway
        for i = #a, 1, -1 do a[i] = nil end
    end
end

-- The long list on any item, only when the player asks for it. Items put back to normal before
-- 1.1.4 could keep effects, and nothing on them says they were ever transmogged.
function Make.scrub(item)
    local e = Ext.Entity.Get(item)
    if not e or not e.ServerItem or Make.conjured(item) then return end
    local own, bad, drop = Make.ownStatuses(item), Make.lookFx(), {}
    for _, s in ipairs(e.ServerItem.StatusManager.Statuses) do
        local id = s.StatusId
        if bad[id] and not own[id] and Osi.GetStatusCurrentLifetime(item, id) == -1 then drop[#drop + 1] = id end
    end
    for _, id in ipairs(drop) do Osi.RemoveStatus(item, id) end
end

-- Pact, hexblade and weapon bonds. The game keeps one per caster and takes it off the last
-- weapon when a new one gets bound, but only if the bond knows its caster. Lights work the
-- same way but a lamp can have one without anybody casting it.
local function isBond(id)
    local st = Ext.Stats.Get(id)
    if not st or st.IsUnique ~= 1 then return false end
    local class = false
    for _, g in pairs(st.StatusGroups or {}) do
        if tostring(g) == "SG_Light" then return false end
        if tostring(g) == "SG_RemoveOnRespec" then class = true end
    end
    return class
end

local function casterOf(s)
    local id = uid(s.CauseGUID)
    return id and Ext.Entity.Get(id) and id or nil
end

-- can this character put that bond on a weapon themselves
local function canBind(c, id)
    local knows = {}
    for _, s in ipairs(Ext.Entity.Get(c).SpellBook.Spells) do knows[s.Id.OriginatorPrototype] = true end
    for _, name in ipairs(Ext.Stats.GetStats("SpellData")) do
        local st = Ext.Stats.Get(name)
        if knows[name] or knows[st.SpellContainerID] then
            for _, f in pairs(st.SpellProperties or {}) do
                for _, fn in pairs(f.Functors or {}) do
                    if fn.TypeId == "ApplyEquipmentStatus" and fn.StatusId == id then return true end
                end
            end
        end
    end
    return false
end

-- Copies made before 1.4.16 lost the caster, so binding another weapon never freed them and
-- they can't be dropped or sold. The one in hand goes back to its warlock, the rest let go.
function Make.fixBonds(party)
    local mine, lost, bound = {}, {}, {}
    for _, c in ipairs(party) do mine[c] = true end
    for _, e in ipairs(Ext.Entity.GetAllEntitiesWithComponent("Weapon")) do
        for _, s in ipairs(e.ServerItem and e.ServerItem.StatusManager.Statuses or {}) do
            if isBond(s.StatusId) then
                local caster = uid(s.CauseGUID)
                if caster then
                    bound[caster .. s.StatusId] = true
                elseif s.CurrentLifeTime == -1 then
                    lost[#lost + 1] = { item = e.Uuid.EntityUuid, id = s.StatusId }
                end
            end
        end
    end
    for _, l in ipairs(lost) do
        local item, id = l.item, l.id
        local owner = uid(Osi.GetInventoryOwner(item))
        if (not owner or mine[owner] or Osi.IsCharacter(owner) ~= 1) and not Make.ownStatuses(item)[id] then
            Ext.Utils.Print("[TrueTransmog] clearing a stuck " .. id .. " from " .. item)
            Osi.RemoveStatus(item, id)
            if mine[owner or ""] and Osi.IsEquipped(item) == 1 and not bound[owner .. id] and canBind(owner, id) then
                bound[owner .. id] = true
                Osi.ApplyStatus(item, id, -1, 1, owner)
            end
        end
    end
end

-- statuses sitting on the item itself: coatings, Magic Weapon, effects from the wardrobe
local function statuses(from, to)
    local e = Ext.Entity.Get(from)
    local sm = e and e.ServerItem and e.ServerItem.StatusManager
    local v = e and e.Vars.TrueTransmog
    local own, bad = Make.ownStatuses(to), v and not v.clean and Make.lookFx() or {}
    for _, s in ipairs(sm and sm.Statuses or {}) do
        local id = s.StatusId
        -- whoever put it there stays its source: a pact bond checks its warlock through that
        local by = casterOf(s)
        if Osi.HasActiveStatus(to, id) ~= 1 and (own[id] or not bad[id] and (by or not isBond(id))) then
            local life = Osi.GetStatusCurrentLifetime(from, id) or -1
            if by then Osi.ApplyStatus(to, id, life, 1, by) else Osi.ApplyStatus(to, id, life, 1) end
        end
    end
end

local function dye(e, color)
    if not e.ItemDye then e:CreateComponent("ItemDye") end
    e.ItemDye.Color = Dyes.preset(color)
    e:Replicate("ItemDye")
end

local function nextJob()
    if current or #Make.queue == 0 then return end
    current = table.remove(Make.queue, 1)
    local job = current
    job.tpl = job.tpl or Make.build(job.look)
    local tpl = job.tpl and Ext.Template.GetTemplate(job.tpl)
    local ok, err = false, LC(job.equip or job.dest, "that look can't be used safely")
    if tpl then
        -- copies, the template's own array changes under you
        local old, oldList = tpl.Stats, listOf(job.tpl)
        -- whatever goes wrong in here, the template has to come out the way it was
        ok, err = pcall(function()
            tpl.Stats = job.stats
            tpl.StatusList = (job.preview or job.cosmetic or not job.orig) and {} or listOf(job.orig)
            Osi.TemplateAddTo(job.tpl, job.dest, 1, 0)
        end)
        tpl.Stats = old
        tpl.StatusList = oldList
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
            if job.fail then job.fail(LC(job.equip or job.dest, "the new item never showed up")) end
            nextJob()
        end
    end)
end

-- job: stats, look, orig, name, text, icon, dye, ware, dest, equip, slot, replace = { items }, plain, tpl,
-- preview (the real item it stands in for), cosmetic, out (worn item it pushes off), done, fail
-- look is the template the look comes from, the item gets built on tpl or Make.build(look)
function Make.add(job)
    -- the last word, whatever path a change came from
    if not job.preview and not job.cosmetic then
        for _, g in ipairs(job.replace or {}) do
            local why = Make.held(g, job.equip or job.dest, job.plain)
            if why then
                if job.fail then job.fail(why) end
                return
            end
        end
    end
    Make.queue[#Make.queue + 1] = job
    nextJob()
end

local function finish(item, job)
    local e = Ext.Entity.Get(item)
    if e.ServerItem.Stats ~= job.stats then
        Make.delete(item)
        error("came out with " .. tostring(e.ServerItem.Stats) .. " instead of " .. job.stats)
    end
    -- a copy is a story item when the real one was, never because its look's template is one
    -- (the hag's staff look made plain staves quest items)
    local story = false
    if not job.preview and not job.cosmetic then
        for _, g in ipairs(job.replace or {}) do
            if Ext.Entity.Get(g) and Story.real(g) then
                story = true
                Story.ok[item] = Story.ok[g]
                break
            end
        end
    end
    if (Osi.IsStoryItem(item) == 1) ~= story then Osi.SetStoryItem(item, story and 1 or 0) end
    if job.preview or job.cosmetic then
        e.Vars.TrueTransmog = { orig = job.look, look = job.look, preview = job.preview, cosmetic = job.cosmetic, clean = true }
    -- a restored item is back on its own template and only needs remembering for a story name
    elseif not job.plain or job.text then
        e.Vars.TrueTransmog = { orig = job.orig, look = job.look, name = not job.plain and job.name or nil, text = job.text, story = story,
            icon = job.look == HIDE and job.icon or nil,
            prev = job.look == HIDE and job.prev or nil, clean = true }
        Make.applyName(item)
        Make.applyIcon(item)
        pcall(Make.fixTags, item)
    end
    for _, g in ipairs(job.replace or {}) do pcall(statuses, g, item) end
    -- a new item is the holder's own, which made stolen gear clean
    local from = job.replace and job.replace[1] and Ext.Entity.Get(job.replace[1])
    if from and from.ServerOwneeHistory and e.ServerOwneeHistory then
        e.ServerOwneeHistory.OriginalOwner = from.ServerOwneeHistory.OriginalOwner
        e.ServerOwneeHistory.PreviousOwner = from.ServerOwneeHistory.PreviousOwner
    end
    pcall(Make.clean, item)
    if job.dye then pcall(dye, e, job.dye) end
    if job.ware then e.ServerItem.DontAddToHotbar = true end
    -- Fade only marks items as done when they leave a character, ours never did
    if Ext.Mod.IsModLoaded(FADE) then Osi.DB_FED_ItemAlreadyRandomized(item) end
    -- so keeping a look doesn't treat our own swap as new gear
    Make.mark(item)
    if job.preview or job.cosmetic then Make.temp[item] = true end
    local old = job.out or job.replace and job.replace[1]
    local function finished()
        local ie = Ext.Entity.Get(item)
        if ie then ie.Vars.TrueTransmog_Put = nil end
        if job.done then job.done(item) end
    end
    local function put()
        if not Ext.Entity.Get(item) or Osi.IsEquipped(item) == 1 then return end
        -- a sorting mod can be faster than us
        if uid(Osi.GetDirectInventoryOwner(item)) ~= job.equip then Osi.ToInventory(item, job.equip, 1, 0, 0) end
        Osi.Equip(job.equip, item)
    end
    local function drop()
        for _, g in ipairs(job.replace or {}) do
            if Ext.Entity.Get(g) then Make.delete(g) end
        end
    end
    if not job.preview and not job.cosmetic then
        e.Vars.TrueTransmog_Put = { char = job.equip, slot = job.slot, old = job.replace }
    end
    if not job.equip then
        drop()
        return Ext.Timer.WaitFor(200, finished)
    end
    Make.aside(job.equip, job.slot, function(back)
        local wait = 0
        if HANDS[job.slot or ""] and old and Osi.IsEquipped(old) == 1 then
            Osi.Unequip(job.equip, old)
            wait = 100
        end
        Ext.Timer.WaitFor(wait + 1, put)
        -- after the equip, so the old one is already off
        Ext.Timer.WaitFor(wait + 200, drop)
        -- the game can refuse an equip (mid animation), try again for a while
        local function settle(n)
            if n == 0 or not Ext.Entity.Get(item) or Osi.IsEquipped(item) == 1 then return back(finished) end
            put()
            Ext.Timer.WaitFor(300, function() settle(n - 1) end)
        end
        Ext.Timer.WaitFor(wait + 300, function() settle(10) end)
    end)
end

Ext.Osiris.RegisterListener("TemplateAddedTo", 4, "after", function(tpl, obj, holder, addType)
    local job = current
    if not job or uid(tpl) ~= job.tpl or uid(holder) ~= job.dest then return end
    current = nil
    local ok, err = pcall(finish, uid(obj), job)
    if not ok then
        Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(err))
        if job.fail then job.fail(tostring(err)) end
    end
    nextJob()
end)

-- story names don't reach other players on their own, the host sends the text
Names = {}

function Names.list()
    local out = {}
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog
        if v and v.text and not v.name then
            local h = e.DisplayName.Name.Handle.Handle
            if h:find("^ResStr_") then out[h] = v.text end
        end
    end
    return out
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
