-- Turns Transmogrification Lite items into real ones. See PLAN.md for every case.
Convert = { busy = false, waiting = false, report = {} }

local TL_TAG = "f4a99f6c-34e9-4958-9ce7-3b4d01e61e07"

-- asking Osi for a db that isn't there throws on SE 32 and older, so go by the mod list
local function tlLoaded()
    return Ext.Mod.IsModLoaded("8b3a27a9-d140-2d08-6aae-aea20029bcbf")
end

local function isTL(item)
    return Osi.IsTagged(item, TL_TAG) == 1
end

local function party()
    local out = {}
    for _, row in pairs(Osi.DB_PartyMembers:Get(nil) or {}) do
        local c = uid(row[1])
        if c and Osi.IsSummon(c) ~= 1 then out[c] = true end
    end
    return out
end

local function campChests()
    local out = {}
    for _, row in pairs(Osi.DB_Camp_UserCampChest:Get(nil, nil) or {}) do
        local g = uid(row[2])
        if g then out[g] = true end
    end
    return out
end

-- party member or camp chest holding it, through bags. nil = somewhere we don't touch
local function keeper(item, chars, chests)
    local cur = item
    for _ = 1, 6 do
        local up = uid(Osi.GetDirectInventoryOwner(cur))
        if not up then return nil end
        if chars[up] or chests[up] then return up end
        cur = up
    end
end

local function name(item)
    return item and Osi.ResolveTranslatedString(Osi.GetDisplayName(item)) or "?"
end

local function anyoneFighting(chars)
    for c in pairs(chars) do
        if Osi.IsInCombat(c) == 1 then return true end
    end
    return false
end

-- Transmogrification Lite statuses left on someone who isn't wearing any of its items now
local function cleanStatuses(chars)
    for c in pairs(chars) do
        local wearing = false
        for _, slot in ipairs(SLOTS) do
            local g = Osi.GetEquippedItem(c, slot)
            if g and isTL(g) then wearing = true end
        end
        if not wearing then
            local e = Ext.Entity.Get(c)
            local sm = e and e.ServerCharacter and e.ServerCharacter.StatusManager
            for _, s in ipairs(sm and sm.Statuses or {}) do
                if s.StatusId:find("^WW_TL_") then Osi.RemoveStatus(c, s.StatusId) end
            end
        end
    end
end

local function dropRows(t)
    for _, r in ipairs(Osi.DB_WW_TL_TransmogrificationStatsSources:Get(nil, nil) or {}) do
        if uid(r[2]) == t then Osi.DB_WW_TL_TransmogrificationStatsSources:Delete(r[1], r[2]) end
    end
end

local function host()
    return uid(Osi.GetHostCharacter()) or next(party())
end

local function tell(done, skipped, quiet)
    if #done == 0 and #skipped == 0 then return end
    local h = host()
    if quiet then
        local text = #done > 0 and LC(h, "Transmogrified: %s", table.concat(done, ", ")) or LC(h, "Couldn't transmogrify %s", skipped[1])
        if h then Osi.ShowNotification(h, text) end
        Ext.Utils.Print("[TrueTransmog] " .. text)
        return
    end
    local lines = {}
    if #done > 0 then
        lines[#lines + 1] = #done == 1 and LC(h, "True Transmog converted 1 Transmogrification Lite item:")
            or LC(h, "True Transmog converted %d Transmogrification Lite items:", #done)
        for _, l in ipairs(done) do lines[#lines + 1] = "  " .. l end
    end
    if #skipped > 0 then
        lines[#lines + 1] = LC(h, "Left as they were:")
        for _, l in ipairs(skipped) do lines[#lines + 1] = "  " .. l end
    end
    local text = table.concat(lines, "\n")
    Ext.Utils.Print("[TrueTransmog]\n" .. text)
    -- the full list goes in a file, a message box with it crashed the game on OK
    Ext.IO.SaveFile("TrueTransmog/last conversion.txt", text)
    if h then
        local short = (#done == 1 and LC(h, "Converted 1 Transmogrification Lite item")
            or #done > 1 and LC(h, "Converted %d Transmogrification Lite items", #done) or "")
            .. (#skipped > 0 and ((#done > 0 and ", " or "") .. LC(h, "%d left as they were", #skipped)) or "")
        Osi.ShowNotification(h, LC(h, "%s. Details in Script Extender\\TrueTransmog.", short))
    end
end

-- fresh: transmogs Transmogrification Lite just made. Those may take the real item off whoever
-- is wearing it, that's what the player cast the spell for.
function Convert.run(fresh)
    fresh = fresh or {}
    if Convert.busy or not tlLoaded() then
        if next(fresh) then Ext.Timer.WaitFor(2000, function() Convert.run(fresh) end) end
        return
    end
    local quiet = next(fresh) ~= nil
    local chars, chests = party(), campChests()
    if anyoneFighting(chars) then
        Convert.waiting = true
        return
    end
    Convert.waiting = false
    local h = host()

    -- transmog -> its source, following chains of copies of copies
    local rows = Osi.DB_WW_TL_TransmogrificationStatsSources:Get(nil, nil) or {}
    local srcOf = {}
    for _, r in ipairs(rows) do
        local s, t = uid(r[1]), uid(r[2])
        if s and t then srcOf[t] = s end
    end
    local function realSource(t)
        local s, seen = srcOf[t], { [t] = true }
        while s and isTL(s) do
            if seen[s] then return nil end
            seen[s] = true
            s = srcOf[s]
        end
        return s
    end

    local jobs, skipped, claimed = {}, {}, {}
    local list = {}
    for t in pairs(srcOf) do
        if Ext.Entity.Get(t) and keeper(t, chars, chests) then list[#list + 1] = t end
    end
    -- worn ones first, they win a shared source
    table.sort(list, function(a, b) return Osi.IsEquipped(a) > Osi.IsEquipped(b) end)

    for _, t in ipairs(list) do
        local s = realSource(t)
        local look = Make.look(t)
        local tName = name(t)
        local why
        if not s or not Ext.Entity.Get(s) then
            why = LC(h, "the item its stats came from is gone")
        elseif not keeper(s, chars, chests) then
            why = LC(h, "%s isn't with the party or in the camp chest anymore", name(s))
        elseif claimed[s] then
            why = LC(h, "it shares %s with another transmog that got it", name(s))
        elseif Osi.IsEquipped(s) == 1 and (not fresh[t] or Osi.IsEquipped(t) == 1) then
            why = LC(h, "someone is wearing the real %s", name(s))
        elseif Osi.IsStoryItem(s) == 1 then
            why = LC(h, "%s is a story item", name(s))
        elseif not Ext.Stats.Get(Make.stats(s) or "") then
            why = LC(h, "the stats of %s don't exist anymore", name(s))
        elseif not look or not Ext.Template.GetTemplate(look) then
            why = LC(h, "its look doesn't exist anymore")
        elseif Make.slot(s) ~= Make.slot(t) then
            why = LC(h, "%s goes in a different slot", name(s))
        end
        if why then
            skipped[#skipped + 1] = tName .. ": " .. why
        else
            claimed[s] = true
            jobs[#jobs + 1] = { t = t, s = s, look = look }
        end
    end

    if #jobs == 0 then
        tell({}, skipped, quiet)
        cleanStatuses(chars)
        return
    end

    -- a restore point from right before the first conversion in this save
    local mv = Ext.Vars.GetModVariables(ModuleUUID)
    if not (mv.TrueTransmog and mv.TrueTransmog.saved) then
        -- party outfits live in here too
        local v = mv.TrueTransmog or {}
        v.saved = true
        mv.TrueTransmog = v
        Osi.AutoSave()
        Convert.busy = true
        Ext.Timer.WaitFor(5000, function()
            Convert.busy = false
            Convert.run(fresh)
        end)
        return
    end

    Convert.busy = true
    local done, left = {}, #jobs
    local function step()
        left = left - 1
        if left == 0 then
            Convert.busy = false
            -- give Transmogrification Lite's unequip handling a moment first
            Ext.Timer.WaitFor(1500, function() cleanStatuses(chars) end)
            tell(done, skipped, quiet)
        end
    end

    for _, j in ipairs(jobs) do
        local t, s = j.t, j.s
        local wearer = Osi.IsEquipped(t) == 1 and uid(Osi.GetFirstInventoryOwnerCharacter(t))
            or (Osi.IsEquipped(s) == 1 and uid(Osi.GetFirstInventoryOwnerCharacter(s)))
            or nil
        local lt = Ext.Template.GetTemplate(j.look)
        local lookName = lt and Ext.Loca.GetTranslatedString(lt.DisplayName.Handle.Handle) or "?"
        local label = LC(h, "%s (looking like %s)", name(s), lookName)
        -- the source can be one of ours, then its template is only the old look
        local sv = Ext.Entity.Get(s).Vars.TrueTransmog
        local orig = sv and sv.orig or Make.tpl(s)
        -- one of ours still wears the old look, so it can't just go back on as it is
        if j.look == orig and not (sv and sv.look ~= orig) or BLACKLIST[j.look] then
            -- transmogged to its own look, or to a quest item's look: the real one goes back on
            if wearer then
                Osi.ToInventory(s, wearer, 1, 0, 0)
                Ext.Timer.WaitFor(300, function() Osi.Equip(wearer, s) end)
            end
            Make.delete(t)
            dropRows(t)
            done[#done + 1] = name(s)
            step()
        else
            local n, text = Make.name(s)
            Make.add({
                stats = Make.stats(s),
                look = j.look,
                orig = orig,
                name = n,
                text = text,
                dye = Make.dyeOf(t),
                ware = Make.isWare(t) or Make.isWare(s),
                dest = wearer or uid(Osi.GetDirectInventoryOwner(t)),
                equip = wearer,
                replace = { t, s },
                done = function()
                    dropRows(t)
                    done[#done + 1] = label
                    step()
                end,
                fail = function(err)
                    skipped[#skipped + 1] = LC(h, "%s: couldn't convert (%s)", name(t), err)
                    step()
                end,
            })
        end
    end
end

-- Transmogrification Lite made a new one mid-game, let it finish its own setup first
local fresh = {}
pcall(Ext.Osiris.RegisterListener, "DB_WW_TL_TransmogrificationStatsSources", 2, "after", function(s, t)
    t = uid(t)
    if not t or not Convert.loaded then return end
    fresh[t] = true
    Ext.Timer.WaitFor(2000, function()
        if not next(fresh) then return end
        local f = fresh
        fresh = {}
        Convert.run(f)
    end)
end)

Ext.Osiris.RegisterListener("CombatEnded", 1, "after", function()
    if Convert.waiting then Ext.Timer.WaitFor(1000, function() Convert.run() end) end
end)
