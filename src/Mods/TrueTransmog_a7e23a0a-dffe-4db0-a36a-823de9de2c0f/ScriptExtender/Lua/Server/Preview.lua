-- Trying a look on before keeping it. The real piece goes to the bag and a stand-in with
-- plain stats (no AC, no boosts) wears the look, so a preview never gives or costs anything.
-- Dye previews just dye the real piece and put the old colour back after.
-- away: real pieces waiting in the bag, Keep my look would swap them for a plain copy
Preview = { cur = {}, dyes = {}, away = {} }

-- stand-in stats for slots that have no cosmetic stats in Main
local STAND_IN = { Melee = "WPN_Dagger", Ranged = "WPN_Shortbow", Shield = "ARM_Shield", Instrument = "ARM_Instrument_Flute" }

-- armour and weapons don't show in camp clothes, camp clothes don't show in armour
local SET = { VanityBody = 1, VanityBoots = 1 }
for _, s in ipairs({ "Helmet", "Breast", "Gloves", "Boots", "Cloak", "Melee Main Weapon", "Melee Offhand Weapon",
    "Ranged Main Weapon", "Ranged Offhand Weapon" }) do SET[s] = 0 end

-- why a look on that slot can't be seen right now
function Preview.hidden(c, slot)
    local set = Osi.GetArmourSet(c)
    if SET[slot] and SET[slot] ~= set then return set == 1 and "camp" or "armour" end
    local pd = Ext.Entity.Get(c).ServerCharacter.PlayerData
    if slot == "Helmet" and pd and pd.HelmetOption == 0 then return "helmet" end
end

local function standIn(slot, kind, real)
    -- a shortbow needs both hands and knocks a pair of hand crossbows out of place
    if kind == "Ranged" and real and handsOf(Make.stats(real)) == "one" then return "WPN_HandCrossbow" end
    return STAND_IN[kind] or COSMETIC[slot]
end

local function isStandIn(g)
    local e = g and Ext.Entity.Get(g)
    local v = e and e.Vars.TrueTransmog
    return v ~= nil and v.preview ~= nil
end

-- The real piece back on, from wherever it ended up. A sorting mod may have put it in a bag
-- meanwhile. Equip can get refused, so it tries a few times. It's left alone if something
-- else went on in that slot or the player gave it away.
function Preview.putBack(c, real, slot, done, tries)
    tries = tries or 0
    local function finish()
        local e = real and Ext.Entity.Get(real)
        if real then Preview.away[real] = nil end
        if e then
            e.Vars.TrueTransmog_Put = nil
            local v = e.Vars.TrueTransmog
            if v and v.cosmetic then
                if Osi.IsEquipped(real) == 1 then Make.temp[real] = true else Make.delete(real) end
            elseif Osi.IsEquipped(real) ~= 1 then
                -- it came off for good after all
                Outfits.giveBack(c, real)
            end
        end
        if done then done() end
    end
    if not real or not Ext.Entity.Get(real) or Osi.IsEquipped(real) == 1 or tries >= 8 then return finish() end
    local there = slot and uid(Osi.GetEquippedItem(c, slot))
    if there and not isStandIn(there) then return finish() end
    local ok, who = pcall(Osi.GetInventoryOwner, real)
    who = ok and uid(who) or nil
    if who and who ~= c then return finish() end
    Ext.Entity.Get(real).Vars.TrueTransmog_Put = { char = c, slot = slot }
    Make.mark(real)
    if uid(Osi.GetDirectInventoryOwner(real)) ~= c then Osi.ToInventory(real, c, 1, 0, 0) end
    Ext.Timer.WaitFor(150, function()
        if Ext.Entity.Get(real) and Osi.IsEquipped(real) ~= 1 then Osi.Equip(c, real) end
        Ext.Timer.WaitFor(350, function() Preview.putBack(c, real, slot, done, tries + 1) end)
    end)
end

local function dyeBack(item, color)
    local e = Ext.Entity.Get(item)
    if not e then return end
    if Make.dyeOf(item) ~= color then Dyes.apply(item, color) end
    e.Vars.TrueTransmog_Dye = nil
end

-- back to how it was: stand-in off and gone, real piece back on, dye back
function Preview.stopNow(c, done)
    local d = Preview.dyes[c]
    if d then
        Preview.dyes[c] = nil
        dyeBack(d.item, d.color)
    end
    local p = Preview.cur[c]
    if not p then return done() end
    Preview.cur[c] = nil
    if p.set then Osi.SetArmourSet(c, p.set) end
    if p.item and Ext.Entity.Get(p.item) then return Preview.drop(c, p.item, p.slot, p.real, done) end
    Preview.putBack(c, p.real, p.slot, done)
end

-- anything that changes gear goes through here, so it never works on a stand-in
function Preview.first(c, fn, oops)
    Lock(c, function(release)
        Preview.stopNow(c, function() fn(release) end)
    end, oops)
end

function Preview.stop(c, after)
    Preview.first(c, function(release)
        release()
        if after then after() end
    end)
end

local function lookNow(c, slot, look, done, fail)
    if Osi.IsInCombat(c) == 1 then return fail(LC(c, "not in combat")) end
    local p = Preview.cur[c]
    if p and (p.slot ~= slot or not Ext.Entity.Get(p.item) or Osi.IsEquipped(p.item) ~= 1) or Preview.dyes[c] then
        return Preview.stopNow(c, function() lookNow(c, slot, look, done, fail) end)
    end
    local worn = uid(Osi.GetEquippedItem(c, slot))
    -- a stand-in nobody remembers
    if not p and isStandIn(worn) then
        return Preview.drop(c, worn, slot, nil, function() fail(LC(c, "your own gear is back on, try again")) end)
    end
    local real = worn
    if p then real = p.real and Ext.Entity.Get(p.real) and p.real or nil end
    local story = real and Story.why(real, c)
    if story then return fail(story) end
    if not real and not COSMETIC[slot] then return fail(LC(c, "nothing equipped there")) end
    local held = real and Make.held(real, c)
    if held then return fail(held) end
    local kind = Looks.kindOf(slot, real)
    if MAIN[slot] and kind ~= "Shield" and not Osi.GetEquippedItem(c, MAIN[slot]) then
        return fail(LC(c, "put something in your main hand first"))
    end
    local stats = standIn(slot, kind, real)
    if not stats then return fail(LC(c, "nothing to preview on there")) end
    if not Looks.allowed(kind, look) then return fail(LC(c, "that look isn't in the wardrobe")) end
    local was = real and Ext.Entity.Get(real).Vars.TrueTransmog
    if not handsFit(slot, real and Make.stats(real) or stats, real and (was and was.orig or Make.tpl(real)), look) then
        return fail(LC(c, "that weapon is held differently, pick one that's one or two handed like yours"))
    end
    local tpl = Make.build(look)
    if not tpl then return fail(LC(c, "that look is tied to a quest")) end
    local set = p and p.set
    if not p and SET[slot] and Osi.GetArmourSet(c) ~= SET[slot] then set = Osi.GetArmourSet(c) end
    -- it goes back on after, so coming off now mustn't delete it
    local own = not p and was and was.cosmetic
    if own then Make.temp[real] = nil end
    if real then Preview.away[real] = true end
    Make.add({
        stats = stats,
        look = look,
        tpl = tpl,
        preview = real or "",
        dye = real and Make.dyeOf(real) or nil,
        dest = c,
        equip = c,
        slot = slot,
        out = not p and real or nil,
        replace = p and { p.item } or nil,
        done = function(item)
            Preview.cur[c] = { slot = slot, look = look, item = item, real = real, set = set }
            if set then
                Osi.SetArmourSet(c, SET[slot])
                local e = Ext.Entity.Get(item)
                local v = e.Vars.TrueTransmog
                v.set = set
                e.Vars.TrueTransmog = v
            end
            -- a fight may have started while it was being made, or it never went on
            if Osi.IsInCombat(c) == 1 or Osi.IsEquipped(item) ~= 1 then
                return Preview.stopNow(c, function() fail(LC(c, "couldn't put that on right now")) end)
            end
            done(item)
        end,
        fail = function(why)
            if own and Osi.IsEquipped(real) == 1 then Make.temp[real] = true end
            if real and not p then Preview.away[real] = nil end
            fail(why)
        end,
    })
end

function Preview.look(c, slot, look, done, fail, still)
    Lock(c, function(release)
        if still and not still() then return release() end
        lookNow(c, slot, look,
            function(item)
                release()
                done(item)
            end,
            function(why)
                release()
                fail(why)
            end)
    end, fail)
end

-- a stand-in that shouldn't be there: gone, and what it stood in for back on
function Preview.drop(c, item, slot, real, done)
    local e = Ext.Entity.Get(item)
    local v = e and e.Vars.TrueTransmog
    real = real or v and uid(v.preview)
    Make.temp[item] = nil
    -- the stand-in is about to be gone, from here on only this says what belongs there
    local re = real and Ext.Entity.Get(real)
    if re then re.Vars.TrueTransmog_Put = { char = c, slot = slot } end
    local function over() if done then done() end end
    Make.aside(c, slot, function(back)
        if Ext.Entity.Get(item) then
            if Osi.IsEquipped(item) == 1 then Osi.Unequip(c, item) end
            Ext.Timer.WaitFor(150, function()
                if Ext.Entity.Get(item) then Make.delete(item) end
            end)
        end
        Ext.Timer.WaitFor(300, function()
            Preview.putBack(c, real, slot, function() back(over) end)
        end)
    end)
end

-- the stand-in came off by hand, or something else went on over it
function Preview.off(c, item)
    Lock(c, function(release)
        local p = Preview.cur[c]
        if not p or p.item ~= item then return release() end
        Preview.stopNow(c, release)
    end)
end

local function dyeNow(c, slot, color, done, fail)
    local d = Preview.dyes[c]
    local worn = uid(Osi.GetEquippedItem(c, slot))
    if Preview.cur[c] or d and d.item ~= worn then
        return Preview.stopNow(c, function() dyeNow(c, slot, color, done, fail) end)
    end
    if not worn then return fail(LC(c, "nothing worn there")) end
    if isStandIn(worn) then return fail(LC(c, "still trying something on there")) end
    if not d then
        d = { item = worn, slot = slot, color = Make.dyeOf(worn) }
        Preview.dyes[c] = d
        -- in the save too, or saving now would make the dye stick
        Ext.Entity.Get(worn).Vars.TrueTransmog_Dye = { color = d.color or false }
    end
    Dyes.apply(worn, color)
    done()
end

function Preview.dye(c, slot, color, done, fail)
    Lock(c, function(release)
        dyeNow(c, slot, color,
            function()
                release()
                done()
            end,
            function(why)
                release()
                fail(why)
            end)
    end, fail)
end

-- keep what's being previewed: for a dye that's just forgetting the old colour
function Preview.keep(c, done, fail)
    Lock(c, function(release)
        local function no(why)
            release()
            fail(why)
        end
        local function yes()
            release()
            done()
        end
        local d = Preview.dyes[c]
        if d then
            Preview.dyes[c] = nil
            local e = Ext.Entity.Get(d.item)
            if e then e.Vars.TrueTransmog_Dye = nil end
            return yes()
        end
        local p = Preview.cur[c]
        if not p then return no(LC(c, "nothing to keep")) end
        Preview.stopNow(c, function()
            if p.real and uid(Osi.GetEquippedItem(c, p.slot)) ~= p.real then
                return no(LC(c, "your own piece isn't back on, try again"))
            end
            ApplyNow(c, p.slot, p.look, nil, yes, no)
        end)
    end, fail)
end

-- a preview left on when the game saved: put the real piece back. Cosmetic pieces lying in
-- a bag shouldn't exist, those go too.
function Preview.tidy()
    Make.temp = {}
    local kept = {}
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog_Put") or {}) do
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog_Put
        -- saved halfway through a swap: the new one is there, so the old one goes
        for _, o in ipairs(v and v.old or {}) do
            if Ext.Entity.Get(o) then Make.delete(o) end
        end
        if v and not v.char then e.Vars.TrueTransmog_Put = nil end
        if v and v.char then
            kept[g] = true
            Lock(v.char, function(release) Ext.Timer.WaitFor(400, function() Preview.putBack(v.char, g, v.slot, release) end) end)
        end
    end
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog_Dye") or {}) do
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog_Dye
        if v then pcall(dyeBack, g, v.color or nil) end
    end
    local all = Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}
    for _, g in ipairs(all) do
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog
        if v and uid(v.preview) then kept[uid(v.preview)] = true end
    end
    for _, g in ipairs(all) do
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog
        if v and v.preview then
            local owner = uid(Osi.GetDirectInventoryOwner(g))
            local real = uid(v.preview)
            if v.set and owner and Osi.IsCharacter(owner) == 1 then Osi.SetArmourSet(owner, v.set) end
            local slot = owner and Osi.IsCharacter(owner) == 1 and Make.wornSlot(owner, g)
            if not slot then Make.delete(g) end
            if owner and real and Osi.IsCharacter(owner) == 1 then
                local re = Ext.Entity.Get(real)
                if re then re.Vars.TrueTransmog_Put = { char = owner, slot = slot or nil } end
                Lock(owner, function(release)
                    if slot then return Preview.drop(owner, g, slot, real, release) end
                    Ext.Timer.WaitFor(150, function() Preview.putBack(owner, real, nil, release) end)
                end)
            elseif slot then
                Lock(owner, function(release) Preview.drop(owner, g, slot, nil, release) end)
            end
        elseif v and v.cosmetic then
            if Osi.IsEquipped(g) == 1 then Make.temp[g] = true elseif not kept[g] then Make.delete(g) end
        end
    end
end

-- a stand-in is still a real dagger or shield, it can't be in a fight
Ext.Osiris.RegisterListener("EnteredCombat", 2, "after", function(obj)
    local c = uid(obj)
    for _, p in ipairs(partyList()) do if p == c then return Preview.stop(c) end end
end)

Ext.Osiris.RegisterListener("CharacterLeftParty", 1, "after", function(c)
    c = uid(c)
    if c then Preview.stop(c) end
end)

-- their window is gone and can't say stop anymore
Ext.Osiris.RegisterListener("UserDisconnected", 3, "after", function()
    for _, c in ipairs(partyList()) do
        Preview.stop(c)
    end
end)

Net.Preview:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user = peer - peer % 65536 + 1
    local c, slot = uid(data.char), data.slot
    if not canUse(user, c) then return end
    local function ok() ReplySoon(user, c) end
    local function fail(why) Reply(user, c, why) end
    if data.op == "stop" then
        return Preview.stop(c, ok)
    elseif data.op == "keep" then
        return Preview.keep(c, ok, fail)
    end
    if not SLOT_NAMES[slot or ""] then return end
    if data.op == "dye" then
        local color = data.color and Dyes.check(data.color)
        if data.color and not color then return fail(LU(user, "that dye isn't in the list")) end
        return Preview.dye(c, slot, color, ok, fail)
    end
    Preview.look(c, slot, uid(data.look) or "", ok, fail, Newest(c, slot))
end)
