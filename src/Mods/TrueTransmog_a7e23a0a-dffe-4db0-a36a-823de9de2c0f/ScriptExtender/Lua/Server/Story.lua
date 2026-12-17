-- Story items. A transmog swaps the item for a copy, and quests find their items by id, so a
-- story item can only go when nothing in the story points at that exact one: no quest script
-- names it or its template, and no story database holds it right now. The copy gets the story
-- flag back, so the game keeps treating it the same (can't sell it, camp chest, crime).
Story = {}
-- items that already passed the database scan this session. The scan is the slow part, quests
-- don't start holding items you already carry, and the cheap checks below still run every time.
Story.ok = {}
Story.held = {}

local function inDatabases(itemGuid)
    for _, entry in ipairs(STORY_DBS) do
        local dbName, argCount = entry[1], entry[2]
        local ok, dbRows = pcall(function() return Osi[dbName]:Get(table.unpack({}, 1, argCount)) end)
        if ok and type(dbRows) == "table" then
            for _, dbRow in ipairs(dbRows) do
                for i = 1, argCount do
                    local value = dbRow[i]
                    if type(value) == "string" and #value >= 36 and value:sub(-36) == itemGuid then return dbName end
                end
            end
        end
    end
end

-- Copies used to pick up the story flag from their look's template, so only trust it on our
-- copies when we wrote it down, or when the look itself isn't a story template.
function Story.real(itemGuid)
    if Osi.IsStoryItem(itemGuid) ~= 1 then return false end
    local ttVars = Ext.Entity.Get(itemGuid).Vars.TrueTransmog
    if not ttVars then return true end
    if ttVars.story ~= nil then return ttVars.story end
    local ok, flag = pcall(function() return Ext.Template.GetTemplate(Make.tpl(itemGuid)).StoryItem end)
    return not (ok and flag == true)
end

-- why this story item can't be swapped, or nil when it can (or isn't one). The second value
-- is true when it's only a story database holding it: those don't always get cleaned up after
-- the quest (Night Walkers on some evil runs), so the player gets to decide.
-- fresh skips the cache, for swaps nobody asked for (restore, Keep my look give-back)
function Story.why(itemGuid, charGuid, fresh)
    if not Story.real(itemGuid) then return end
    local ttVars = Ext.Entity.Get(itemGuid).Vars.TrueTransmog
    if BLACKLIST[Make.tpl(itemGuid) or ""] or (ttVars and BLACKLIST[ttVars.orig or ""]) or STORY_NAMED:find(itemGuid, 1, true) then
        return LC(charGuid, "that one's part of a quest, it can't be transmogrified")
    end
    if Story.ok[itemGuid] and not fresh then return end
    -- the window asks for every worn slot on each refresh, a scan is ~25 ms, so held ones stay held a few seconds
    local now = Ext.Utils.MonotonicTime()
    local last = Story.held[itemGuid]
    local dbName = not fresh and last and last.till > now and last.db
    if not dbName then
        dbName = inDatabases(itemGuid)
        if dbName then
            Story.held[itemGuid] = { db = dbName, till = now + 10000 }
            Ext.Utils.Print("[TrueTransmog] story item held by " .. dbName .. ": " .. itemGuid)
        end
    end
    if not dbName then
        Story.ok[itemGuid] = true
    else
        return LC(charGuid, "the story is still keeping track of that one, try again after its quest"), true
    end
end
