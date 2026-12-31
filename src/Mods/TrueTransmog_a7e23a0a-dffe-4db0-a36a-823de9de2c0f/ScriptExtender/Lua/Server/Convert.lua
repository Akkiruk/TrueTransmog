-- Turns Transmogrification Lite items into real ones. See PLAN.md for every case.
Convert = { busy = false, waiting = false, report = {} }

local TL_TAG = "f4a99f6c-34e9-4958-9ce7-3b4d01e61e07"

local function tlLoaded()
    return Ext.Mod.IsModLoaded("8b3a27a9-d140-2d08-6aae-aea20029bcbf")
end

local function isTLItem(itemGuid)
    return Osi.IsTagged(itemGuid, TL_TAG) == 1
end

local function getParty()
    local members = {}
    for _, dbRow in pairs(Osi.DB_PartyMembers:Get(nil) or {}) do
        local charGuid = uid(dbRow[1])
        if charGuid and Osi.IsSummon(charGuid) ~= 1 then members[charGuid] = true end
    end
    return members
end

local function campChests()
    local chests = {}
    for _, dbRow in pairs(Osi.DB_Camp_UserCampChest:Get(nil, nil) or {}) do
        local chestGuid = uid(dbRow[2])
        if chestGuid then chests[chestGuid] = true end
    end
    return chests
end

-- party member or camp chest holding it, through bags. nil = somewhere we don't touch
local function findKeeper(itemGuid, partyChars, chests)
    local current = itemGuid
    for _ = 1, 6 do
        local owner = uid(Osi.GetDirectInventoryOwner(current))
        if not owner then return nil end
        if partyChars[owner] or chests[owner] then return owner end
        current = owner
    end
end

local function itemName(itemGuid)
    return itemGuid and Osi.ResolveTranslatedString(Osi.GetDisplayName(itemGuid)) or "?"
end

local function anyoneFighting(partyChars)
    for charGuid in pairs(partyChars) do
        if Osi.IsInCombat(charGuid) == 1 then return true end
    end
    return false
end

-- Transmogrification Lite statuses left on someone who isn't wearing any of its items now
local function cleanStatuses(partyChars)
    for charGuid in pairs(partyChars) do
        local wearing = false
        for _, slotName in ipairs(SLOTS) do
            local itemGuid = Osi.GetEquippedItem(charGuid, slotName)
            if itemGuid and isTLItem(itemGuid) then wearing = true end
        end
        if not wearing then
            local entity = Ext.Entity.Get(charGuid)
            local statusManager = entity and entity.ServerCharacter and entity.ServerCharacter.StatusManager
            for _, status in ipairs(statusManager and statusManager.Statuses or {}) do
                if status.StatusId:find("^WW_TL_") then Osi.RemoveStatus(charGuid, status.StatusId) end
            end
        end
    end
end

local function dropRows(itemGuid)
    for _, dbRow in ipairs(ModRows("DB_WW_TL_TransmogrificationStatsSources", nil, nil)) do
        if uid(dbRow[2]) == itemGuid then Osi.DB_WW_TL_TransmogrificationStatsSources:Delete(dbRow[1], dbRow[2]) end
    end
end

local function hostChar()
    return uid(Osi.GetHostCharacter()) or next(getParty())
end

local function tellPlayer(converted, skipped, quiet)
    if #converted == 0 and #skipped == 0 then return end
    local hostGuid = hostChar()
    if quiet then
        local message = #converted > 0 and LC(hostGuid, "Transmogrified: %s", table.concat(converted, ", ")) or LC(hostGuid, "Couldn't transmogrify %s", skipped[1])
        if hostGuid then Osi.ShowNotification(hostGuid, message) end
        Ext.Utils.Print("[TrueTransmog] " .. message)
        return
    end
    local lines = {}
    if #converted > 0 then
        lines[#lines + 1] = #converted == 1 and LC(hostGuid, "True Transmog converted 1 Transmogrification Lite item:")
            or LC(hostGuid, "True Transmog converted %d Transmogrification Lite items:", #converted)
        for _, line in ipairs(converted) do lines[#lines + 1] = "  " .. line end
    end
    if #skipped > 0 then
        lines[#lines + 1] = LC(hostGuid, "Left as they were:")
        for _, line in ipairs(skipped) do lines[#lines + 1] = "  " .. line end
    end
    local message = table.concat(lines, "\n")
    Ext.Utils.Print("[TrueTransmog]\n" .. message)
    -- the full list goes in a file, a message box with it crashed the game on OK
    Ext.IO.SaveFile("TrueTransmog/last conversion.txt", message)
    if hostGuid then
        local short = (#converted == 1 and LC(hostGuid, "Converted 1 Transmogrification Lite item")
            or #converted > 1 and LC(hostGuid, "Converted %d Transmogrification Lite items", #converted) or "")
            .. (#skipped > 0 and ((#converted > 0 and ", " or "") .. LC(hostGuid, "%d left as they were", #skipped)) or "")
        Osi.ShowNotification(hostGuid, LC(hostGuid, "%s. Details in Script Extender\\TrueTransmog.", short))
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
    local partyChars, chests = getParty(), campChests()
    if anyoneFighting(partyChars) then
        Convert.waiting = true
        return
    end
    Convert.waiting = false
    local hostGuid = hostChar()

    -- transmog -> its source, following chains of copies of copies
    local dbRows = ModRows("DB_WW_TL_TransmogrificationStatsSources", nil, nil)
    local srcOf = {}
    for _, dbRow in ipairs(dbRows) do
        local source, transmog = uid(dbRow[1]), uid(dbRow[2])
        if source and transmog then srcOf[transmog] = source end
    end
    local function realSource(transmog)
        local source, visited = srcOf[transmog], { [transmog] = true }
        while source and isTLItem(source) do
            if visited[source] then return nil end
            visited[source] = true
            source = srcOf[source]
        end
        return source
    end

    local jobs, skipped, claimed = {}, {}, {}
    local transmogs = {}
    for transmog in pairs(srcOf) do
        if Ext.Entity.Get(transmog) and findKeeper(transmog, partyChars, chests) then transmogs[#transmogs + 1] = transmog end
    end
    -- worn ones first, they win a shared source
    table.sort(transmogs, function(itemA, itemB) return Osi.IsEquipped(itemA) > Osi.IsEquipped(itemB) end)

    for _, transmog in ipairs(transmogs) do
        local source = realSource(transmog)
        local lookId = Make.look(transmog)
        local tName = itemName(transmog)
        local reason
        if not source or not Ext.Entity.Get(source) then
            reason = LC(hostGuid, "the item its stats came from is gone")
        elseif not findKeeper(source, partyChars, chests) then
            reason = LC(hostGuid, "%s isn't with the party or in the camp chest anymore", itemName(source))
        elseif claimed[source] then
            reason = LC(hostGuid, "it shares %s with another transmog that got it", itemName(source))
        elseif Osi.IsEquipped(source) == 1 and (not fresh[transmog] or Osi.IsEquipped(transmog) == 1) then
            reason = LC(hostGuid, "someone is wearing the real %s", itemName(source))
        elseif Osi.IsStoryItem(source) == 1 then
            reason = LC(hostGuid, "%s is a story item", itemName(source))
        elseif not Ext.Stats.Get(Make.stats(source) or "") then
            reason = LC(hostGuid, "the stats of %s don't exist anymore", itemName(source))
        elseif not lookId or not Ext.Template.GetTemplate(lookId) then
            reason = LC(hostGuid, "its look doesn't exist anymore")
        elseif Make.slot(source) ~= Make.slot(transmog) then
            reason = LC(hostGuid, "%s goes in a different slot", itemName(source))
        end
        if reason then
            skipped[#skipped + 1] = tName .. ": " .. reason
        else
            claimed[source] = true
            jobs[#jobs + 1] = { t = transmog, s = source, look = lookId }
        end
    end

    if #jobs == 0 then
        tellPlayer({}, skipped, quiet)
        cleanStatuses(partyChars)
        return
    end

    -- a restore point from right before the first conversion in this save
    local modVars = Ext.Vars.GetModVariables(ModuleUUID)
    if not (modVars.TrueTransmog and modVars.TrueTransmog.saved) then
        -- party outfits live in here too
        local ttVars = modVars.TrueTransmog or {}
        ttVars.saved = true
        modVars.TrueTransmog = ttVars
        Osi.AutoSave()
        Convert.busy = true
        Ext.Timer.WaitFor(5000, function()
            Convert.busy = false
            Convert.run(fresh)
        end)
        return
    end

    Convert.busy = true
    local converted, remaining = {}, #jobs
    local function step()
        remaining = remaining - 1
        if remaining == 0 then
            Convert.busy = false
            -- give Transmogrification Lite's unequip handling a moment first
            Ext.Timer.WaitFor(1500, function() cleanStatuses(partyChars) end)
            tellPlayer(converted, skipped, quiet)
        end
    end

    for _, job in ipairs(jobs) do
        local transmog, source = job.t, job.s
        local wearer = Osi.IsEquipped(transmog) == 1 and uid(Osi.GetFirstInventoryOwnerCharacter(transmog))
            or (Osi.IsEquipped(source) == 1 and uid(Osi.GetFirstInventoryOwnerCharacter(source)))
            or nil
        local lookTemplate = Ext.Template.GetTemplate(job.look)
        local lookName = lookTemplate and Ext.Loca.GetTranslatedString(lookTemplate.DisplayName.Handle.Handle) or "?"
        local label = LC(hostGuid, "%s (looking like %s)", itemName(source), lookName)
        -- the source can be one of ours, then its template is only the old look
        local sourceVars = Ext.Entity.Get(source).Vars.TrueTransmog
        local original = sourceVars and sourceVars.orig or Make.tpl(source)
        -- one of ours still wears the old look, so it can't just go back on as it is
        if job.look == original and not (sourceVars and sourceVars.look ~= original) or BLACKLIST[job.look] then
            -- transmogged to its own look, or to a quest item's look: the real one goes back on
            if wearer then
                Osi.ToInventory(source, wearer, 1, 0, 0)
                Ext.Timer.WaitFor(300, function() Osi.Equip(wearer, source) end)
            end
            Make.delete(transmog)
            dropRows(transmog)
            converted[#converted + 1] = itemName(source)
            step()
        else
            local newName, itemText = Make.name(source)
            Make.add({
                stats = Make.stats(source),
                look = job.look,
                orig = original,
                name = newName,
                text = itemText,
                dye = Make.dyeOf(transmog),
                ware = Make.isWare(transmog) or Make.isWare(source),
                dest = wearer or uid(Osi.GetDirectInventoryOwner(transmog)),
                equip = wearer,
                replace = { transmog, source },
                done = function()
                    dropRows(transmog)
                    converted[#converted + 1] = label
                    step()
                end,
                fail = function(err)
                    skipped[#skipped + 1] = LC(hostGuid, "%s: couldn't convert (%s)", itemName(transmog), err)
                    step()
                end,
            })
        end
    end
end

-- Transmogrification Lite made a new one mid-game, let it finish its own setup first
local fresh = {}
local function onNewTransmog(source, transmog)
    transmog = uid(transmog)
    if not transmog or not Convert.loaded then return end
    fresh[transmog] = true
    Ext.Timer.WaitFor(2000, function()
        if not next(fresh) then return end
        local batch = fresh
        fresh = {}
        Convert.run(batch)
    end)
end

-- without the mod the database is missing and the console prints an error on every load
if tlLoaded() then
    Ext.Osiris.RegisterListener("DB_WW_TL_TransmogrificationStatsSources", 2, "after", onNewTransmog)
end

Ext.Osiris.RegisterListener("CombatEnded", 1, "after", function()
    if Convert.waiting then Ext.Timer.WaitFor(1000, function() Convert.run() end) end
end)
