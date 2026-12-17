-- Outfits: a look, dye and effect per slot, kept on the character.
-- "Keep my look" remembers what you look like right now and puts it on new gear the moment
-- you equip it. Saved outfits are named ones you can switch to any time. Party outfits are
-- the same for everyone at once and live in the save, not on one character.
Outfits = { pending = {}, keepers = {} }

local MAX = 30

local function get(c)
    local e = Ext.Entity.Get(c)
    return e and e.Vars.TrueTransmog_Outfits or { list = {} }
end

-- vars only save when the whole table is set again
local function put(c, v)
    Ext.Entity.Get(c).Vars.TrueTransmog_Outfits = v
    Outfits.keepers[c] = v.keep == true or v.locks ~= nil or nil
end

local function shared()
    local v = Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog
    return type(v) == "table" and v or {}
end

local function putShared(v)
    Ext.Vars.GetModVariables(ModuleUUID).TrueTransmog = v
end

-- who has keep on, so other equips (every NPC's too) skip reading the vars
function Outfits.load(chars)
    Outfits.keepers = {}
    for _, c in ipairs(chars) do
        local v = get(c)
        if v.keep or v.locks then Outfits.keepers[c] = true end
    end
end

-- old: what was kept before. A spell weapon or a torch in hand keeps that instead of its own look
local function snapshot(c, old)
    local out = {}
    local lit = Make.lightOut(c)
    for _, slot in ipairs(SLOTS) do
        local g = uid(Osi.GetEquippedItem(c, slot))
        local e = g and Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog
        -- something only being tried on doesn't count, the piece under it does
        if v and v.preview then
            g = uid(v.preview)
            e = g and Ext.Entity.Get(g)
            v = e and e.Vars.TrueTransmog
        end
        if lit and slot:find("^Melee") or e and Make.conjured(g) then
            out[slot] = old and old[slot]
        elseif e then
            out[slot] = { look = Make.look(g), dye = Make.dyeOf(g), fx = Fx.of(g) or false, cosmetic = v and v.cosmetic or nil }
        end
    end
    return out
end

local function trim(name)
    return tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 40)
end

-- one slot to the look, dye and effect it should have. Things that can't change get skipped.
local function fit(c, slot, want)
    local worn = uid(Osi.GetEquippedItem(c, slot))
    local function rest(item)
        if not item or not Ext.Entity.Get(item) then return end
        if Make.dyeOf(item) ~= want.dye then Dyes.apply(item, want.dye) end
        if want.fx ~= nil and Fx.of(item) ~= (want.fx or nil) then Fx.set(item, want.fx or nil) end
    end
    local function failed()
        if Osi.IsInCombat(c) == 1 then Outfits.pending[c] = true else rest(worn) end
    end
    if not worn then
        if want.cosmetic and COSMETIC[slot] then Apply(c, slot, want.look, want.dye, rest, failed) end
        return
    end
    if Make.light(worn) then return end
    if Make.look(worn) == want.look then return rest(worn) end
    -- a story item that has to stay itself still takes the colour
    if Story.why(worn, c) then return rest(worn) end
    Apply(c, slot, want.look, want.dye, rest, failed)
end

local function fitAll(c, slots, charFx)
    Preview.first(c, function(release)
        for _, slot in ipairs(SLOTS) do
            if slots[slot] then fit(c, slot, slots[slot]) end
        end
        if charFx ~= nil and Fx.of(c) ~= (charFx or nil) then Fx.set(c, charFx or nil) end
        release()
    end)
end

local function count(slots)
    local n = 0
    for _ in pairs(slots or {}) do n = n + 1 end
    return n
end

function Outfits.view(c)
    local v = get(c)
    local list = {}
    for _, o in ipairs(v.list or {}) do list[#list + 1] = { name = o.name, n = count(o.slots) } end
    return { keep = v.keep == true, list = list }
end

function Outfits.partyView()
    local list = {}
    for _, o in ipairs(shared().party or {}) do list[#list + 1] = { name = o.name, n = count(o.members) } end
    return list
end

-- after a change from the wardrobe or the spell, so keep follows what you picked
function Outfits.remember(c)
    local v = get(c)
    if not v.keep then return end
    v.cur = snapshot(c, v.cur)
    put(c, v)
end

function Outfits.keep(c, on)
    local v = get(c)
    v.keep = on or nil
    v.cur = on and snapshot(c) or nil
    put(c, v)
end

-- colours that stay when other gear goes on in that slot: { Breast = { Cloth_Primary = hex } }
function Outfits.locks(c)
    return get(c).locks
end

function Outfits.lock(c, slot, colors)
    local v = get(c)
    v.locks = v.locks or {}
    v.locks[slot] = colors and next(colors.set) and colors.set or nil
    if not next(v.locks) then v.locks = nil end
    put(c, v)
end

-- a kept colour got changed by hand, keep the new one
function Outfits.relock(c, slot, dye)
    local v = get(c)
    local set = v.locks and v.locks[slot]
    if not set or not dye then return end
    local now = Colors.params(dye)
    for k in pairs(set) do if now[k] then set[k] = Colors.hex(now[k]) end end
    put(c, v)
end

local function lockOn(item, set)
    local old = Make.dyeOf(item)
    local p = Colors.parse(old) or { base = old, set = {} }
    if not old then
        for k, x in pairs(Colors.natural(Make.look(item))) do if Colors.dyeable(k) then p.set[k] = Colors.hex(x) end end
    end
    for k, hex in pairs(set) do p.set[k] = hex end
    local dye = Colors.make(p.base, p.set)
    if dye ~= old then Dyes.apply(item, dye) end
end

local function store(c, o, who)
    local v = get(c)
    v.list = v.list or {}
    for i, old in ipairs(v.list) do
        if old.name == o.name then
            v.list[i] = o
            put(c, v)
            return
        end
    end
    if #v.list >= MAX then return LC(who or c, "that's %d outfits already, delete one first", MAX) end
    table.insert(v.list, o)
    put(c, v)
end

function Outfits.save(c, name)
    name = trim(name)
    if name == "" then return LC(c, "give it a name first") end
    return store(c, { name = name, slots = snapshot(c), fx = Fx.of(c) or false })
end

function Outfits.get(c, name)
    for _, o in ipairs(get(c).list or {}) do
        if o.name == name then return o end
    end
end

function Outfits.copy(c, name, to)
    local o = Outfits.get(c, name)
    if not o then return LC(c, "that outfit is gone") end
    return store(to, o, c)
end

-- an outfit from a file or a mod. Anything that isn't a real, safe look or dye is dropped.
function Outfits.import(c, o)
    if type(o) ~= "table" or type(o.slots) ~= "table" then return LC(c, "that file isn't an outfit") end
    local name = trim(o.name)
    if name == "" then return LC(c, "the outfit has no name") end
    local slots = {}
    for slot, w in pairs(o.slots) do
        if SLOT_NAMES[slot] and type(w) == "table" then
            local look = uid(w.look)
            if look and (look == HIDE or (Ext.Template.GetTemplate(look) and not BLACKLIST[look] and Make.build(look))) then
                slots[slot] = {
                    look = look,
                    dye = Dyes.check(w.dye),
                    fx = FX_OK[w.fx or ""] and w.fx or false,
                    cosmetic = w.cosmetic == true and COSMETIC[slot] and true or nil,
                }
            end
        end
    end
    if not next(slots) then return LC(c, "none of those looks are in this game") end
    return store(c, { name = name, slots = slots, fx = FX_OK[o.fx or ""] and o.fx or false })
end

function Outfits.delete(c, name)
    local v = get(c)
    for i, o in ipairs(v.list or {}) do
        if o.name == name then table.remove(v.list, i) break end
    end
    put(c, v)
end

local function wearSlots(c, slots, charFx)
    local v = get(c)
    if v.keep then
        v.cur = v.cur or {}
        for slot, want in pairs(slots) do v.cur[slot] = want end
        put(c, v)
    end
    fitAll(c, slots, charFx)
end

function Outfits.wear(c, name, colors)
    if Osi.IsInCombat(c) == 1 then return LC(c, "not in combat") end
    local o = Outfits.get(c, name)
    if not o then return LC(c, "that outfit is gone") end
    if not colors then return wearSlots(c, o.slots, o.fx) end
    for slot, want in pairs(o.slots) do
        local g = uid(Osi.GetEquippedItem(c, slot))
        if g and Make.dyeOf(g) ~= want.dye then Dyes.apply(g, want.dye) end
    end
end

function Outfits.partySave(name, chars, user)
    name = trim(name)
    if name == "" then return LU(user, "give it a name first") end
    local o = { name = name, members = {} }
    for _, c in ipairs(chars) do o.members[c] = { slots = snapshot(c), fx = Fx.of(c) or false } end
    local v = shared()
    v.party = v.party or {}
    for i, old in ipairs(v.party) do
        if old.name == name then
            v.party[i] = o
            return putShared(v)
        end
    end
    if #v.party >= MAX then return LU(user, "that's %d party outfits already, delete one first", MAX) end
    table.insert(v.party, o)
    putShared(v)
end

function Outfits.partyWear(name, chars, user)
    for _, o in ipairs(shared().party or {}) do
        if o.name == name then
            local any = false
            for _, c in ipairs(chars) do
                local m = o.members[c]
                if m and Osi.IsInCombat(c) ~= 1 then
                    wearSlots(c, m.slots, m.fx)
                    any = true
                end
            end
            if not any then return LU(user, "nobody here is in that party outfit") end
            return
        end
    end
    return LU(user, "that party outfit is gone")
end

-- outfits saved while a spell weapon was out, before 1.4.15 skipped those
function Outfits.dropConjured(chars)
    local function strip(slots)
        local hit = false
        for slot, want in pairs(slots or {}) do
            if type(want) == "table" and Make.conjuredLook(want.look) then
                slots[slot] = nil
                hit = true
            end
        end
        return hit
    end
    for _, c in ipairs(chars) do
        local v = get(c)
        local hit = strip(v.cur)
        for _, o in ipairs(v.list or {}) do hit = strip(o.slots) or hit end
        if hit then put(c, v) end
    end
    local v, hit = shared(), false
    for _, o in ipairs(v.party or {}) do
        for _, m in pairs(o.members or {}) do hit = strip(m.slots) or hit end
    end
    if hit then putShared(v) end
end

function Outfits.partyDelete(name)
    local v = shared()
    for i, o in ipairs(v.party or {}) do
        if o.name == name then table.remove(v.party, i) break end
    end
    putShared(v)
end

-- new gear goes on: give it the remembered look
Ext.Osiris.RegisterListener("Equipped", 2, "after", function(item, char)
    char = uid(char)
    if not char or not Outfits.keepers[char] then return end
    item = uid(item)
    if not item or Make.isRecent(item) or Make.conjured(item) or Make.light(item) then return end
    if not SLOT_NAMES[Make.slot(item) or ""] then return end
    -- swaps come in as an unequip and an equip, let both land
    Ext.Timer.WaitFor(300, function()
        local v = get(char)
        local slot = Make.wornSlot(char, item)
        if not slot then return end
        if not v.keep then
            if v.locks and v.locks[slot] then lockOn(item, v.locks[slot]) end
            return
        end
        local want = v.cur and v.cur[slot]
        if not want or want.cosmetic then
            -- nothing was worn there before, so this piece's look is the one to keep
            v.cur = v.cur or {}
            v.cur[slot] = { look = Make.look(item), dye = Make.dyeOf(item), fx = Fx.of(item) or false }
            put(char, v)
        elseif Osi.IsInCombat(char) == 1 then
            Outfits.pending[char] = true
        else
            fit(char, slot, want)
            -- new gear vanishing on its own looks like a bug unless you know why
            if want.look == HIDE then
                Osi.ShowNotification(char, LC(char, "%s is hidden because Keep my look is on. Show it again in the wardrobe.", LC(char, SLOT_NAMES[slot] or slot)))
            end
        end
    end)
end)

-- Keep my look belongs to the character, so gear that comes off gets its own look back.
-- Only the kept look though, a piece someone styled differently by hand stays that way.
local offhand = { ["Melee Main Weapon"] = "Melee Offhand Weapon", ["Ranged Main Weapon"] = "Ranged Offhand Weapon" }
local leftover = {}
-- weapons the torch button put away, it wants that same one back
local putAway = {}

local function keptOn(char, item)
    local e = Ext.Entity.Get(item)
    local iv = e and e.Vars.TrueTransmog
    if not iv or iv.preview or iv.cosmetic or iv.look == iv.orig or e.Vars.TrueTransmog_Put or Preview.away[item] then return end
    local v = get(char)
    if not v.keep or not v.cur then return end
    local s = Make.slot(item)
    for _, slot in ipairs({ s, offhand[s or ""] }) do
        local want = v.cur[slot]
        if want and not want.cosmetic and want.look == iv.look then return iv, want end
    end
end

function Outfits.giveBack(char, item)
    Lock(char, function(release)
        local iv, want = keptOn(char, item)
        local ok, who = pcall(Osi.GetInventoryOwner, item)
        who = ok and uid(who)
        if not iv or not who or Osi.IsEquipped(item) == 1 or Make.isRecent(item) or not Ext.Template.GetTemplate(iv.orig or "") then
            return release()
        end
        -- sold, given away or taken by the story: a new id there breaks buyback and quests
        if not (Osi.IsPartyMember(who, 1) == 1 or Osi.DB_Camp_UserCampChest:Get(nil, who)[1]) or Story.why(item, char, true) then
            return release()
        end
        if Make.lightOut(char) then
            putAway[char] = putAway[char] or {}
            putAway[char][item] = true
            return release()
        end
        if want.fx and Fx.of(item) == want.fx then Fx.set(item, nil) end
        Make.add({ stats = Make.stats(item), look = iv.orig, orig = iv.orig, tpl = iv.orig, text = iv.text, plain = true,
            dye = Make.dyeOf(item), ware = Make.isWare(item), dest = uid(Osi.GetDirectInventoryOwner(item)), replace = { item },
            done = function() release() end, fail = function() release() end })
    end)
end

Ext.Osiris.RegisterListener("Unequipped", 2, "after", function(item, char)
    char = uid(char)
    item = uid(item)
    if not char or not item or not Outfits.keepers[char] or Make.isRecent(item) then return end
    if putAway[char] and Make.light(item) then
        -- whatever didn't go back in hand came off for good
        local list = putAway[char]
        putAway[char] = nil
        Ext.Timer.WaitFor(1000, function()
            for g in pairs(list) do
                if Ext.Entity.Get(g) and Osi.IsEquipped(g) ~= 1 and keptOn(char, g) then Outfits.giveBack(char, g) end
            end
        end)
        return
    end
    -- our own swaps delete the old piece right after, wait them out
    Ext.Timer.WaitFor(500, function()
        if not Ext.Entity.Get(item) or Osi.IsEquipped(item) == 1 or not keptOn(char, item) then return end
        if Osi.IsInCombat(char) == 1 then
            leftover[char] = leftover[char] or {}
            leftover[char][item] = true
            return
        end
        Outfits.giveBack(char, item)
    end)
end)

-- looks can't change mid fight, catch up after
Ext.Osiris.RegisterListener("LeftCombat", 2, "after", function(char)
    char = uid(char)
    if not char then return end
    local left = leftover[char]
    leftover[char] = nil
    if not Outfits.pending[char] and not left then return end
    Outfits.pending[char] = nil
    Ext.Timer.WaitFor(1000, function()
        local v = get(char)
        if v.keep and v.cur then fitAll(char, v.cur) end
        for item in pairs(left or {}) do
            if Ext.Entity.Get(item) then Outfits.giveBack(char, item) end
        end
    end)
end)
