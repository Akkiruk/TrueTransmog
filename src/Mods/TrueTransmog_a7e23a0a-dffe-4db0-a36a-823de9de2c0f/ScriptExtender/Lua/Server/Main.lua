local TL_TAG = "f4a99f6c-34e9-4958-9ce7-3b4d01e61e07"

-- stats for a look shown on an empty slot. No AC, boosts or proficiency, and the item is
-- deleted when it comes off, so it can't be sold.
COSMETIC = { Helmet = "ARM_Hat", Breast = "ARM_Robe_Body", Gloves = "ARM_Gloves_Leather", Boots = "ARM_Boots_Leather",
    Cloak = "ARM_Cloak", VanityBody = "ARM_Vanity_ElegantRobe", VanityBoots = "ARM_Camp_Shoes", Underwear = "ARM_Underwear" }

local function say(char, text)
    Osi.ShowNotification(char, text)
end

function partyList()
    local out = {}
    for _, row in pairs(Osi.DB_PartyMembers:Get(nil) or {}) do
        local c = uid(row[1])
        -- a dismissed summon (mage hand) can leave its row behind after the entity is gone
        if c and Ext.Entity.Get(c) and Osi.IsSummon(c) ~= 1 and Osi.GetDisplayName(c) then out[#out + 1] = c end
    end
    return out
end

local function inParty(c)
    for _, p in ipairs(partyList()) do if p == c then return true end end
    return false
end

-- AddSpell sticks in the save, so this only does anything once per character.
-- Summons join the party too and used to get them, take those back off.
local function grant(c)
    local summon = Osi.IsSummon(c) == 1
    for _, s in ipairs({ SPELLS.copy, SPELLS.wardrobe }) do
        local has = Osi.HasSpell(c, s) == 1
        if summon and has then Osi.RemoveSpell(c, s, 1)
        elseif not summon and not has then Osi.AddSpell(c, s, 0, 0) end
    end
end

-- 1.0.1 built vanilla looks on the real template, which the story can react to. Move those
-- onto our copies, wherever the item is. Ones wearing a quest item's look go back to normal.
local function migrate()
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        -- the list still has items that were deleted since
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog
        local owner = uid(Osi.GetDirectInventoryOwner(g))
        local quest = v and BLACKLIST[v.look]
        if v and owner and not v.preview and not v.cosmetic and v.look ~= v.orig and (quest or CLONES[v.look] and Make.tpl(g) == v.look) then
            Make.add({
                stats = Make.stats(g),
                look = quest and v.orig or v.look,
                tpl = quest and v.orig or nil,
                plain = quest or nil,
                orig = v.orig,
                name = v.name,
                text = v.text,
                dye = Make.dyeOf(g),
                ware = Make.isWare(g),
                dest = owner,
                equip = Osi.IsEquipped(g) == 1 and owner or nil,
                replace = { g },
                fail = function(why) Ext.Utils.PrintWarning("[TrueTransmog] couldn't move " .. tostring(g) .. ": " .. why) end,
            })
        end
    end
end

-- Up to 1.1.0 a look could give its template's statuses (free elemental damage on some
-- crossbows) and any weapon look went in any hand. Strip the statuses from transmogged
-- items and put weapons held the wrong way back to normal.
function tidyHands(party)
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do pcall(Make.clean, g) end
    for _, c in ipairs(party) do
        for _, slot in ipairs(SLOTS) do
            local g = uid(Osi.GetEquippedItem(c, slot))
            local v = g and HANDS[slot] and Ext.Entity.Get(g).Vars.TrueTransmog
            local t = v and v.look ~= v.orig and not v.preview and Ext.Template.GetTemplate(v.look or "")
            if t and not handsFit(slot, Make.stats(g), v.orig, v.look) then
                Restore(c, slot, function() Outfits.remember(c) end, function() end)
            end
        end
    end
end

-- Before 1.4.15 a spell weapon could end up as a copy that never goes away, and Keep my look
-- could put a spell weapon's see-through look on a real weapon. Clear both up, and torches
-- that got a look before 1.4.19.
function tidyConjured(party)
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        local e = Ext.Entity.Get(g)
        local v = e and e.Vars.TrueTransmog
        local owner = v and uid(Osi.GetDirectInventoryOwner(g))
        if v and not e.IsSummon and Make.conjuredLook(v.orig) then
            Ext.Utils.Print("[TrueTransmog] removing a leftover copy of a spell weapon: " .. g)
            Make.delete(g)
        elseif v and owner and not v.preview and not v.cosmetic and v.look ~= v.orig and (Make.conjuredLook(v.look) or Make.light(g))
            and Ext.Template.GetTemplate(v.orig or "") then
            local slot = Osi.IsEquipped(g) == 1 and Make.wornSlot(owner, g)
            if slot then
                Restore(owner, slot, function() end, function() end)
            else
                Make.add({ stats = Make.stats(g), look = v.orig, orig = v.orig, tpl = v.orig, text = v.text, plain = true,
                    dye = Make.dyeOf(g), ware = Make.isWare(g), dest = owner, replace = { g } })
            end
        end
    end
    Outfits.dropConjured(party)
end

-- warned items, until when picking a look again goes ahead anyway
local warned = {}

Ext.Osiris.RegisterListener("LevelGameplayStarted", 2, "after", function(level, editor)
    Convert.loaded = false
    Looks.bySlot = nil
    Preview.cur, Preview.dyes, Preview.away = {}, {}, {}
    Portrait.shown, Portrait.want, Portrait.paint = {}, {}, {}
    -- an older save of the same run can still have quests holding these
    Story.ok, warned = {}, {}
    if level:find("^SYS_CC") then return end
    local party = partyList()
    for _, c in ipairs(party) do grant(c) end
    Outfits.load(party)
    -- the game keeps the story name but not the handle we point it at
    for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
        pcall(Make.applyName, g)
        pcall(Make.applyIcon, g)
        pcall(Make.fixTags, g)
        -- copies that took the story flag from their look before 1.4.4
        if Ext.Entity.Get(g) and Osi.IsStoryItem(g) == 1 and not Story.real(g) then Osi.SetStoryItem(g, 0) end
    end
    Names.push()
    pcall(Preview.tidy)
    -- Transmogrification Lite redoes its own setup on load, let it finish
    Ext.Timer.WaitFor(4000, function()
        Convert.loaded = true
        -- summons are back in the party by now
        for _, row in pairs(Osi.DB_PartyMembers:Get(nil) or {}) do
            local c = uid(row[1])
            if c and Osi.IsSummon(c) == 1 then grant(c) end
        end
        pcall(Looks.dump)
        -- before anything gets copied again
        Make.fixBonds(party)
        migrate()
        tidyConjured(party)
        tidyHands(party)
        Convert.run()
        Portrait.all()
    end)
end)

Ext.Osiris.RegisterListener("CharacterJoinedParty", 1, "after", function(c)
    c = uid(c)
    if c then grant(c) end
    Outfits.load(partyList())
end)

-- previews and cosmetic pieces only exist while they're on
Ext.Osiris.RegisterListener("Unequipped", 2, "after", function(item, char)
    item = uid(item)
    if not item or not Make.temp[item] then return end
    Make.temp[item] = nil
    if uid(char) then Preview.off(uid(char), item) end
    Ext.Timer.WaitFor(200, function()
        if Ext.Entity.Get(item) then Make.delete(item) end
    end)
end)

local function busy(caster)
    if Osi.IsInCombat(caster) == 1 then return LC(caster, "not in combat") end
end


-- change: really about to change it. Without it, for the window's lock on the slot.
local function wearable(item, c, change)
    if not item then return LC(c, "nothing equipped there") end
    local held = Make.held(item, c)
    if held then return held end
    local v = Ext.Entity.Get(item).Vars.TrueTransmog
    if v and v.preview then return LC(c, "still trying something on there") end
    local story, soft = Story.why(item, c)
    if story and soft then
        local now = Ext.Utils.MonotonicTime()
        if not change then
            story = nil
        elseif (warned[item] or 0) > now then
            Ext.Utils.Print("[TrueTransmog] changing a story-tracked item anyway: " .. item)
            Story.ok[item] = true
            story = nil
        else
            warned[item] = now + 30000
            return LC(c, "the story might still be keeping track of that one. If its quest is long done, pick the look again to change it anyway.")
        end
    end
    if story then return story end
    if Osi.IsTagged(item, TL_TAG) == 1 then return LC(c, "that's still a Transmogrification Lite item, it gets converted on the next load") end
end

-- the list a look belongs in, for looks that came from Copy Look and aren't in the wardrobe
local function kindOfLook(look)
    if look == HIDE then return nil end
    if Looks.ok[look] then return Looks.ok[look] end
    local t = Ext.Template.GetTemplate(look)
    return t and Looks.kindOfStats(Ext.Stats.Get(tostring(t.Stats)))
end

local function changed(c, item, slot, look, orig)
    Portrait.touch(c)
    pcall(function()
        Ext.ModEvents.TrueTransmog.LookChanged:Throw({ character = c, item = item, slot = slot, look = look, original = orig })
    end)
end

-- the one way a look gets changed, from the spell, the wardrobe and outfits
function ApplyNow(caster, slot, look, dye, done, fail)
    local worn = uid(Osi.GetEquippedItem(caster, slot))
    local why = busy(caster)
    if not why and worn then why = wearable(worn, caster, true) end
    if not why and worn and MAIN[slot] and Looks.kindOf(slot, worn) ~= "Shield" and not Osi.GetEquippedItem(caster, MAIN[slot]) then
        why = LC(caster, "put something in your main hand first")
    end
    if not why and not worn and not COSMETIC[slot] then why = LC(caster, "nothing equipped there") end
    if not why and (not look or not Ext.Template.GetTemplate(look)) then why = LC(caster, "that look doesn't exist") end
    if not why and worn and look == Make.look(worn) then why = LC(caster, "it already looks like that") end
    if not why and (BLACKLIST[look] or not Make.build(look)) then why = LC(caster, "that look is tied to a quest") end
    if not why and Make.conjuredLook(look) then why = LC(caster, "that's a spell's weapon, it's see-through without the spell") end
    local kind = Looks.kindOf(slot, worn)
    if not why and look ~= HIDE and kindOfLook(look) ~= kind and not Looks.allowed(kind, look) then why = LC(caster, "that look doesn't go in that slot") end
    local was = worn and Ext.Entity.Get(worn).Vars.TrueTransmog
    if not why and worn and not handsFit(slot, Make.stats(worn), was and was.orig or Make.tpl(worn), look) then
        why = LC(caster, "that weapon is held differently, pick one that's one or two handed like yours")
    end
    if why then return fail(why) end

    local wv = worn and Ext.Entity.Get(worn).Vars.TrueTransmog
    local before = worn and not (wv and wv.cosmetic) and (wv and wv.orig or Make.tpl(worn)) or nil
    local function finished(item)
        changed(caster, item, slot, look, before)
        if done then done(item) end
    end

    if not worn then
        return Make.add({ stats = COSMETIC[slot], look = look, cosmetic = true, dye = dye, dest = caster, equip = caster,
            slot = slot, done = finished, fail = fail })
    end

    local v = Ext.Entity.Get(worn).Vars.TrueTransmog
    if v and v.cosmetic then
        return Make.add({ stats = Make.stats(worn), look = look, cosmetic = true, dye = dye or Make.dyeOf(worn), dest = caster,
            equip = caster, slot = slot, replace = { worn }, done = finished, fail = fail })
    end
    local prev = v and v.look ~= v.orig and v.look or nil
    local n, text = Make.name(worn)
    local orig = v and v.orig or Make.tpl(worn)
    if look == orig then return RestoreNow(caster, slot, done, fail) end
    local t = Ext.Template.GetTemplate(orig)
    Make.add({
        stats = Make.stats(worn),
        look = look,
        orig = orig,
        name = n,
        text = text,
        icon = v and v.icon or t and t.Icon,
        prev = prev,
        dye = dye or Make.dyeOf(worn),
        ware = Make.isWare(worn),
        dest = caster,
        equip = caster,
        slot = slot,
        replace = { worn },
        done = finished,
        fail = fail,
    })
end

function Apply(caster, slot, look, dye, done, fail)
    Lock(caster, function(release)
        ApplyNow(caster, slot, look, dye,
            function(item)
                release()
                if done then done(item) end
            end,
            function(why)
                release()
                fail(why)
            end)
    end)
end

function RestoreNow(caster, slot, done, fail)
    local worn = uid(Osi.GetEquippedItem(caster, slot))
    local v = worn and Ext.Entity.Get(worn).Vars.TrueTransmog
    local why = busy(caster)
    if not why and v and v.preview then why = LC(caster, "still trying something on there") end
    if not why and worn then why = Make.held(worn, caster, true) end
    -- going back makes a new item too, and a quest may have picked this one up since its look changed
    if not why and worn then
        local soft
        why, soft = Story.why(worn, caster, true)
        if soft and (warned[worn] or 0) > Ext.Utils.MonotonicTime() then
            Ext.Utils.Print("[TrueTransmog] restoring a story-tracked item anyway: " .. worn)
            why = nil
        elseif soft then
            warned[worn] = Ext.Utils.MonotonicTime() + 30000
            why = LC(caster, "the story might still be keeping track of that one. If its quest is long done, pick the look again to change it anyway.")
        end
    end
    -- a cosmetic piece has nothing under it, restoring takes it off
    if not why and v and v.cosmetic then
        Osi.Unequip(caster, worn)
        changed(caster, nil, slot, nil, nil)
        return Ext.Timer.WaitFor(300, function() if done then done() end end)
    end
    if not why and (not v or v.look == v.orig) then why = LC(caster, "it already has its own look") end
    if not why and not Ext.Template.GetTemplate(v.orig or "") then why = LC(caster, "its original look doesn't exist anymore") end
    if why then return fail(why) end
    Make.add({
        stats = Make.stats(worn),
        look = v.orig,
        orig = v.orig,
        tpl = v.orig,
        text = v.text,
        plain = true,
        dye = Make.dyeOf(worn),
        ware = Make.isWare(worn),
        dest = caster,
        equip = caster,
        slot = slot,
        replace = { worn },
        done = function(item)
            changed(caster, item, slot, v.orig, v.orig)
            if done then done(item) end
        end,
        fail = fail,
    })
end

function Restore(caster, slot, done, fail)
    Lock(caster, function(release)
        RestoreNow(caster, slot,
            function(item)
                release()
                if done then done(item) end
            end,
            function(why)
                release()
                fail(why)
            end)
    end)
end

local function copyLook(caster, target)
    local function fail(why) say(caster, LC(caster, "Can't transmogrify: %s.", why)) end
    if Osi.IsItem(target) ~= 1 then return fail(LC(caster, "that isn't an item")) end
    local slot = Make.slot(target)
    local look, dye = Make.look(target), Make.dyeOf(target)
    -- one-handed weapons only ever say main hand, the off hand is the wardrobe's job
    if not SLOT_NAMES[slot or ""] then return fail(LC(caster, "that isn't gear the wardrobe handles")) end
    if uid(Osi.GetEquippedItem(caster, slot)) == target then return fail(LC(caster, "that's the item you're wearing")) end
    Preview.first(caster, function(release)
        ApplyNow(caster, slot, look, dye,
            function()
                release()
                Outfits.remember(caster)
            end,
            function(why)
                release()
                fail(why)
            end)
    end)
end

-- what the wardrobe shows for one character
local function outfit(c)
    local e = Ext.Entity.Get(c)
    local body
    pcall(function() body = tostring(e.ServerCharacter.Template.EquipmentRace) end)
    local out = { char = c, name = Osi.ResolveTranslatedString(Osi.GetDisplayName(c)), slots = {}, body = body, fx = Fx.of(c), locks = Outfits.locks(c),
        statue = Statue.of(c), hidden = {} }
    for _, slot in ipairs(SLOTS) do
        local g = uid(Osi.GetEquippedItem(c, slot))
        local p = Preview.cur[c]
        out.hidden[slot] = Preview.hidden(c, slot)
        if p and p.slot == slot then out.preview = { slot = slot, look = p.look } end
        local v = g and Ext.Entity.Get(g).Vars.TrueTransmog
        -- a preview on an empty slot stands in for nothing
        if v and v.preview and not uid(v.preview) then g = nil end
        if g then
            local real = v and v.preview and uid(v.preview)
            local shown = real or g
            local rv = real and Ext.Entity.Get(real) and Ext.Entity.Get(real).Vars.TrueTransmog or v
            out.slots[slot] = {
                item = shown,
                name = Osi.ResolveTranslatedString(Osi.GetDisplayName(shown)),
                look = Make.look(shown),
                orig = rv and rv.orig or Make.tpl(shown),
                changed = rv ~= nil and rv.look ~= rv.orig,
                cosmetic = rv ~= nil and rv.cosmetic == true,
                prev = rv and rv.prev or nil,
                dye = Make.dyeOf(shown),
                fx = Fx.of(shown),
                kind = Looks.kindOf(slot, shown),
                stats = Make.stats(shown),
                locked = wearable(shown, c),
            }
        elseif COSMETIC[slot] then
            out.slots[slot] = { empty = true, kind = KIND[slot] }
        end
    end
    return out
end
Outfit = outfit

local function userOf(peer)
    return peer - peer % 65536 + 1
end

function canUse(user, c)
    if not c or not inParty(c) then return false end
    local host = Osi.GetHostCharacter()
    return Osi.GetReservedUserID(c) == user or (host and Osi.GetReservedUserID(host) == user)
end

local function handle(ch, fn)
    ch:SetRequestHandler(function(data, peer)
        local user = userOf(peer)
        local ok, res = pcall(fn, type(data) == "table" and data or {}, user)
        if not ok then
            Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(res))
            return { error = LU(user, "something went wrong, check the SE console") }
        end
        return res
    end)
end

-- every party member this player may dress, for copying outfits across
local function mine(user)
    local out = {}
    for _, p in ipairs(partyList()) do
        if canUse(user, p) then out[#out + 1] = { char = p, name = Osi.ResolveTranslatedString(Osi.GetDisplayName(p)) } end
    end
    return out
end

local function state(c, user)
    return { outfit = outfit(c), outfits = Outfits.view(c), party = Outfits.partyView(), chars = mine(user),
        glows = Fx.glows(c) }
end

handle(Net.Wardrobe, function(data, user)
    local c = uid(data.char)
    if not canUse(user, c) then return { error = LU(user, "not your character") } end
    local r = state(c, user)
    if data.looks then r.looks, r.dyes = Looks.list(), Dyes.all() end
    return r
end)

-- sent once the new item is really on, so the window shows what you're wearing now
function Reply(user, c, err)
    if not err then Outfits.remember(c) end
    local r = state(c, user)
    r.error = err
    Net.Wardrobe:SendToClient(r, user)
end
local reply = Reply

-- some changes take the piece off for a moment, don't look in the middle of that
function ReplySoon(user, c)
    Ext.Timer.WaitFor(100, function()
        Lock(c, function(release)
            release()
            Ext.Timer.WaitFor(100, function() Reply(user, c) end)
        end)
    end)
end

local function slotOk(slot)
    return SLOT_NAMES[slot or ""] ~= nil
end

Net.Apply:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user, c, slot = userOf(peer), uid(data.char), data.slot
    if not canUse(user, c) or not slotOk(slot) then return end
    local still = Newest(c, slot)
    Preview.first(c, function(release)
        if not still() then return release() end
        local look = uid(data.look) or ""
        local worn = uid(Osi.GetEquippedItem(c, slot))
        local v = worn and Ext.Entity.Get(worn).Vars.TrueTransmog
        -- showing a hidden piece again can be a Copy Look that isn't in the list, Apply still checks it
        if not (v and v.prev == look) and not Looks.allowed(Looks.kindOf(slot, worn), look) then
            release()
            return reply(user, c, LU(user, "that look isn't in the wardrobe"))
        end
        ApplyNow(c, slot, look, nil,
            function()
                release()
                reply(user, c)
            end,
            function(why)
                release()
                reply(user, c, why)
            end)
    end)
end)

-- dyeing needs no transmog, any worn piece in the wardrobe slots can take one
Net.Dye:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user, c, slot = userOf(peer), uid(data.char), data.slot
    if not canUse(user, c) or not slotOk(slot) then return end
    if data.lock then
        Outfits.lock(c, slot, Colors.parse(data.lock))
        return reply(user, c)
    end
    local color = data.color and Dyes.check(data.color)
    if data.color and not color then return reply(user, c, LU(user, "that dye isn't in the list")) end
    local still = Newest(c, slot)
    Preview.first(c, function(release)
        release()
        if not data.many and not data.all and not still() then return end
        -- undo: each piece back to what it had, if it's still that piece
        if type(data.many) == "table" then
            for s, w in pairs(data.many) do
                local g = slotOk(s) and type(w) == "table" and uid(Osi.GetEquippedItem(c, s))
                local d = g and w.dye and Dyes.check(w.dye) or nil
                if g and g == uid(w.item) and Make.dyeOf(g) ~= d then
                    Dyes.apply(g, d)
                    Outfits.relock(c, s, d)
                end
            end
            return ReplySoon(user, c)
        end
        if data.all then
            for _, s in ipairs({ "Helmet", "Breast", "Gloves", "Boots", "Cloak" }) do
                local g = uid(Osi.GetEquippedItem(c, s))
                if g and Make.dyeOf(g) ~= color then
                    Dyes.apply(g, color)
                    Outfits.relock(c, s, color)
                end
            end
            return ReplySoon(user, c)
        end
        local worn = uid(Osi.GetEquippedItem(c, slot))
        if not worn then return reply(user, c, LU(user, "nothing worn there")) end
        if Make.conjured(worn) then return reply(user, c, LU(user, "summoned weapons only last a few turns, they can't change look")) end
        Dyes.apply(worn, color)
        Outfits.relock(c, slot, color)
        ReplySoon(user, c)
    end)
end)

-- Everything on a character and in their bags back to normal, effects too. Keep my look goes
-- off or it would put the looks straight back. One slot at a time so the hands don't mix.
local function restoreAll(c, done)
    Outfits.keep(c, false)
    Fx.set(c, nil)
    local function bags()
        for _, g in ipairs(Ext.Vars.GetEntitiesWithVariable("TrueTransmog") or {}) do
            local e = Ext.Entity.Get(g)
            local v = e and e.Vars.TrueTransmog
            local ok, who = pcall(Osi.GetInventoryOwner, g)
            if v and ok and uid(who) == c and Osi.IsEquipped(g) ~= 1 and not v.preview and not v.cosmetic
                and v.look ~= v.orig and Ext.Template.GetTemplate(v.orig or "") and not Story.why(g, c, true) then
                Fx.set(g, nil)
                Make.add({ stats = Make.stats(g), look = v.orig, orig = v.orig, tpl = v.orig, text = v.text, plain = true,
                    dye = Make.dyeOf(g), ware = Make.isWare(g), dest = uid(Osi.GetDirectInventoryOwner(g)), replace = { g } })
            end
        end
        Ext.Timer.WaitFor(1000, done)
    end
    local function step(i)
        local slot = SLOTS[i]
        if not slot then return bags() end
        local g = uid(Osi.GetEquippedItem(c, slot))
        if not g then return step(i + 1) end
        Fx.set(g, nil)
        RestoreNow(c, slot, function() step(i + 1) end, function() step(i + 1) end)
    end
    step(1)
end

Net.Restore:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user, c, slot = userOf(peer), uid(data.char), data.slot
    if not canUse(user, c) or not (data.all or slotOk(slot)) then return end
    if busy(c) then return reply(user, c, busy(c)) end
    Preview.first(c, function(release)
        local function over(why)
            release()
            reply(user, c, why)
        end
        if data.all then return restoreAll(c, function() over() end) end
        RestoreNow(c, slot, function() over() end, over)
    end)
end)

-- an effect on a worn piece, or on the character when there's no slot
Net.Fx:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user, c = userOf(peer), uid(data.char)
    if not canUse(user, c) then return end
    if data.glow then
        Fx.hideGlow(tostring(data.glow), data.hide == true)
        return Ext.Timer.WaitFor(300, function() reply(user, c) end)
    end
    if data.slot and not slotOk(data.slot) then return end
    if data.fx and not FX_OK[data.fx] then return reply(user, c, LU(user, "that effect isn't in the list")) end
    Preview.first(c, function(release)
        release()
        local target = c
        if data.slot then target = uid(Osi.GetEquippedItem(c, data.slot)) end
        if not target then return reply(user, c, LU(user, "nothing worn there")) end
        if data.slot and Make.conjured(target) then return reply(user, c, LU(user, "summoned weapons only last a few turns, they can't change look")) end
        Fx.set(target, data.fx)
        if data.scrub and data.slot then Make.scrub(target) end
        Ext.Timer.WaitFor(200, function() reply(user, c) end)
    end)
end)

local function outfitOp(data, user, c)
    local err, wait
    if data.op == "save" then
        err = Outfits.save(c, data.name)
    elseif data.op == "delete" then
        Outfits.delete(c, data.name)
    elseif data.op == "keep" then
        Outfits.keep(c, data.on == true)
    elseif data.op == "wear" then
        err = Outfits.wear(c, data.name, data.colors == true)
        wait = not err
    elseif data.op == "copy" then
        local to = uid(data.to)
        if canUse(user, to) then err = Outfits.copy(c, data.name, to) else err = LU(user, "not your character") end
    elseif data.op == "import" then
        err = Outfits.import(c, data.outfit)
    elseif data.op == "partySave" then
        local list = {}
        for _, m in ipairs(mine(user)) do list[#list + 1] = m.char end
        err = Outfits.partySave(data.name, list, user)
    elseif data.op == "partyWear" then
        local list = {}
        for _, m in ipairs(mine(user)) do list[#list + 1] = m.char end
        err = Outfits.partyWear(data.name, list, user)
        wait = not err
    elseif data.op == "partyDelete" then
        Outfits.partyDelete(data.name)
    elseif data.op == "statue" then
        err = busy(c) or not Statue.of(c) and LU(user, "you don't have a statue")
        if not err then return Statue.update(c, function() reply(user, c) end) end
    end
    -- the first turn queues all the pieces, so the second one is after the last of them
    if wait then
        return Lock(c, function(release)
            release()
            Lock(c, function(free)
                free()
                reply(user, c)
            end)
        end)
    end
    reply(user, c, err)
end

Net.Outfits:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user, c = userOf(peer), uid(data.char)
    if not canUse(user, c) then return end
    Preview.first(c, function(release)
        release()
        outfitOp(data, user, c)
    end)
end)

-- the full outfit, for writing to a file on the player's side
handle(Net.Export, function(data, user)
    local c = uid(data.char)
    if not canUse(user, c) then return { error = LU(user, "not your character") } end
    return { outfit = Outfits.get(c, data.name) }
end)

local targets = {}

Ext.Osiris.RegisterListener("UsingSpellOnTarget", 6, "after", function(caster, target, spell, spellType, element, action)
    if spell == SPELLS.copy then targets[uid(caster)] = uid(target) end
end)

Ext.Osiris.RegisterListener("CastedSpell", 5, "after", function(caster, spell, spellType, element, action)
    caster = uid(caster)
    if not caster then return end
    if spell == SPELLS.copy then
        local t = targets[caster]
        targets[caster] = nil
        if t then copyLook(caster, t) end
    elseif spell == SPELLS.wardrobe then
        local user = Osi.GetReservedUserID(caster)
        if user then Net.Open:SendToClient({ char = caster }, user) end
    end
end)
