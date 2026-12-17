-- Story items. A transmog swaps the item for a copy, and quests find their items by id, so a
-- story item can only go when nothing in the story points at that exact one: no quest script
-- names it or its template, and no story database holds it right now. The copy gets the story
-- flag back, so the game keeps treating it the same (can't sell it, camp chest, crime).
Story = {}
-- items that already passed the database scan this session. The scan is the slow part, quests
-- don't start holding items you already carry, and the cheap checks below still run every time.
Story.ok = {}
Story.held = {}

local function inDatabases(item)
    for _, d in ipairs(STORY_DBS) do
        local name, n = d[1], d[2]
        local ok, rows = pcall(function() return Osi[name]:Get(table.unpack({}, 1, n)) end)
        if ok and type(rows) == "table" then
            for _, row in ipairs(rows) do
                for i = 1, n do
                    local v = row[i]
                    if type(v) == "string" and #v >= 36 and v:sub(-36) == item then return name end
                end
            end
        end
    end
end

-- Copies used to pick up the story flag from their look's template, so only trust it on our
-- copies when we wrote it down, or when the look itself isn't a story template.
function Story.real(item)
    if Osi.IsStoryItem(item) ~= 1 then return false end
    local v = Ext.Entity.Get(item).Vars.TrueTransmog
    if not v then return true end
    if v.story ~= nil then return v.story end
    local ok, flag = pcall(function() return Ext.Template.GetTemplate(Make.tpl(item)).StoryItem end)
    return not (ok and flag == true)
end

-- why this story item can't be swapped, or nil when it can (or isn't one). The second value
-- is true when it's only a story database holding it: those don't always get cleaned up after
-- the quest (Night Walkers on some evil runs), so the player gets to decide.
-- fresh skips the cache, for swaps nobody asked for (restore, Keep my look give-back)
function Story.why(item, c, fresh)
    if not Story.real(item) then return end
    local v = Ext.Entity.Get(item).Vars.TrueTransmog
    if BLACKLIST[Make.tpl(item) or ""] or (v and BLACKLIST[v.orig or ""]) or STORY_NAMED:find(item, 1, true) then
        return LC(c, "that one's part of a quest, it can't be transmogrified")
    end
    if Story.ok[item] and not fresh then return end
    -- the window asks for every worn slot on each refresh, a scan is ~25 ms, so held ones stay held a few seconds
    local now = Ext.Utils.MonotonicTime()
    local last = Story.held[item]
    local db = not fresh and last and last.till > now and last.db
    if not db then
        db = inDatabases(item)
        if db then
            Story.held[item] = { db = db, till = now + 10000 }
            Ext.Utils.Print("[TrueTransmog] story item held by " .. db .. ": " .. item)
        end
    end
    if not db then
        Story.ok[item] = true
    else
        return LC(c, "the story is still keeping track of that one, try again after its quest"), true
    end
end
