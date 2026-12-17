-- Every dye colour in the game, from the dye items' templates, modded dyes included.
-- A dyed item just carries the dye's ColorPreset in its ItemDye component.
-- Vanilla dyes use OBJ_Dye stats, mods like Faerun Colors use plain bottles, so any
-- object with a colour preset counts. Armour has them too (coloured underwear), that's not a dye.
Dyes = { list = nil, ok = {} }

local NONE = "00000000-0000-0000-0000-000000000000"

function Dyes.build()
    Dyes.list, Dyes.ok = {}, {}
    for id, t in pairs(Ext.Template.GetAllRootTemplates()) do
        pcall(function()
            if t.TemplateType ~= "item" then return end
            local st = Ext.Stats.Get(tostring(t.Stats))
            if not st or st.ModifierList ~= "Object" then return end
            local c = tostring(t.ColorPreset)
            if c == NONE or c == "" or Dyes.ok[c] then return end
            Dyes.ok[c] = true
            table.insert(Dyes.list, { color = c, tpl = id })
        end)
    end
end

function Dyes.all()
    if not Dyes.list then Dyes.build() end
    return Dyes.list
end

function Dyes.allowed(c)
    if not Dyes.list then Dyes.build() end
    return Dyes.ok[c] == true
end

-- a dye that came from a player or a file
function Dyes.check(dye)
    local c = Colors.parse(dye)
    if c then return Colors.make(c.base and Dyes.allowed(c.base) and c.base or nil, c.set) end
    dye = uid(dye)
    return dye and Dyes.allowed(dye) and dye or nil
end

-- which of our presets holds which colours
local pool

local function keep()
    local list = {}
    for n, dye in pairs(pool.list) do list[tostring(n)] = dye end
    Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_Colors = { list = list, free = pool.free, n = pool.n }
end

local function load()
    local v = Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog_Colors or {}
    pool = { list = {}, free = {}, n = v.n or 0, by = {} }
    for n, dye in pairs(v.list or {}) do
        n = tonumber(n)
        pool.list[n] = dye
        pool.by[dye] = n
    end
    for _, n in ipairs(v.free or {}) do table.insert(pool.free, n) end
    Colors.fillAll(pool.list)
end

Ext.Events.SessionLoaded:Subscribe(load)

local function inUse()
    local out = {}
    for _, e in ipairs(Ext.Entity.GetAllEntitiesWithComponent("ItemDye")) do
        local n = Colors.slot(e.ItemDye.Color)
        if n then out[n] = true end
    end
    return out
end

-- the dye an item's preset stands for
function Dyes.name(id)
    local n = Colors.slot(id)
    if not n then return id end
    return pool.list[n]
end

-- inUse can't see items in other regions or unloaded camp chests, so a freed slot
-- might still be on something. New slots first, reuse only once all of them are taken.
local function unused()
    if pool.n < Colors.POOL then
        pool.n = pool.n + 1
        return pool.n
    end
    local used = inUse()
    for i, n in ipairs(pool.free) do
        if not used[n] then return table.remove(pool.free, i) end
    end
    -- the rest are on items that got deleted
    for n = 1, Colors.POOL do
        if not used[n] then return n end
    end
end

-- the preset an item should point at for a dye
function Dyes.preset(dye)
    local c = Colors.parse(dye)
    if not c then return dye end
    local n = pool.by[dye] or unused()
    if not n then return c.base or NONE end
    if pool.list[n] ~= dye then
        if pool.list[n] then pool.by[pool.list[n]] = nil end
        pool.list[n], pool.by[dye] = dye, n
        Colors.fill(n, dye)
        keep()
        Net.Colors:Broadcast({ list = { [tostring(n)] = dye } })
    end
    return Colors.id(n)
end

-- colours nothing has on anymore can be used for something else, oldest first
local function letGo(id)
    local n = Colors.slot(id)
    if not n or inUse()[n] then return end
    for _, x in ipairs(pool.free) do if x == n then return end end
    table.insert(pool.free, n)
    keep()
end

Net.Colors:SetRequestHandler(function()
    local list = {}
    for n, dye in pairs(pool.list) do list[tostring(n)] = dye end
    return { all = true, list = list }
end)

-- Other players' games get the new colour but don't redraw armour that's already on, only
-- the host does. They can paint colours on but not take any off, for that it comes off and goes
-- straight back on. Quest items are left alone, putting those on again can set off their story
-- events, and so can story items the quests keep track of.
-- Gear can't come off mid fight, those wait in redrawLater until the fight is over.
local redrawLater = {}
local function redraw(item)
    if Osi.IsEquipped(item) ~= 1 or BLACKLIST[uid(Osi.GetTemplate(item)) or ""] then return end
    if Osi.IsStoryItem(item) == 1 and Story.why(item) then return end
    local c = uid(Osi.GetDirectInventoryOwner(item))
    if not c or Osi.IsCharacter(c) ~= 1 then return end
    if Osi.IsInCombat(c) == 1 then
        redrawLater[item] = c
        return
    end
    Lock(c, function(release)
        local slot = Ext.Entity.Get(item) and Make.wornSlot(c, item)
        if not slot then return release() end
        Make.mark(item)
        -- looks-only pieces delete themselves when they come off, not this time
        local temp = Make.temp[item]
        Make.temp[item] = nil
        local function over()
            if temp and Ext.Entity.Get(item) then
                if Osi.IsEquipped(item) == 1 then Make.temp[item] = true else Make.delete(item) end
            end
            release()
        end
        Make.aside(c, slot, function(back)
            Osi.Unequip(c, item)
            Ext.Timer.WaitFor(150, function()
                Preview.putBack(c, item, slot, function() back(over) end)
            end)
        end)
    end)
end

Ext.Osiris.RegisterListener("LeftCombat", 2, "after", function(char)
    char = uid(char)
    for item, c in pairs(redrawLater) do
        if c == char then
            redrawLater[item] = nil
            Ext.Timer.WaitFor(1000, function()
                if Ext.Entity.Get(item) then redraw(item) end
            end)
        end
    end
end)

-- color nil takes the dye off
function Dyes.apply(item, color)
    local e = Ext.Entity.Get(item)
    if not e or Make.conjured(item) then return end
    local old = e.ItemDye and e.ItemDye.Color
    local gone = old and not color
    if color then
        local new = Colors.params(color)
        for k in pairs(old and Colors.params(old) or {}) do if not new[k] then gone = true end end
        local dye = e.ItemDye or e:CreateComponent("ItemDye")
        dye.Color = Dyes.preset(color)
        e:Replicate("ItemDye")
        Net.Colors:Broadcast({ item = item, dye = color })
    elseif e.ItemDye then
        -- the removal lands a tick later, clearing the colour first keeps clients in step
        e.ItemDye.Color = NONE
        e:Replicate("ItemDye")
        pcall(function() e:RemoveComponent("ItemDye") end)
    end
    if gone then redraw(item) end
    if old then Ext.Timer.WaitFor(500, function() letGo(old) end) end
    local c = uid(Osi.GetDirectInventoryOwner(item))
    if c and Osi.IsEquipped(item) == 1 then Portrait.touch(c, 3000) end
end
