-- The act 3 circus statue. Updating it redoes the part of PROC_WYR_Circus_CreateStatueCopy that
-- dresses it, with the same camp clothes and nude rules the sculptor uses. The name, the camp spot
-- and being on stage are left alone, the game already set those up when it was bought.
Statue = {}

local DUMMY = "c2ef6bde-3dbe-4ff5-99ca-8120445a8309"
local RULE = "502db098-3adb-4b82-afaa-60b042760de1"
local VANITY = "WYR_Circus_Sculptor_Event_RequestedVanity_0333cb3a-07c2-4fa7-a40c-46d4353b5659"
local NUDE = "WYR_Circus_Sculptor_Event_RequestedNude_9e96d82d-44b6-4135-aac8-b3b29d7e3188"
local NULL = "NULL_00000000-0000-0000-0000-000000000000"

-- the statue is of whoever bought it. pcall since a campaign without the act 3 story has no such database
function Statue.of(charGuid)
    local ok, dbRows = pcall(function() return Osi.DB_WYR_Circus_StatueSentToCamp:Get(nil) end)
    if not ok or not Ext.Entity.Get(DUMMY) then return false end
    for _, dbRow in ipairs(dbRows or {}) do
        if uid(dbRow[1]) == charGuid then return true end
    end
    return false
end

-- the wardrobe's slots plus jewellery, the copy takes those too
local ALL = { "Amulet", "Ring", "Ring2" }
for _, slotName in ipairs(SLOTS) do ALL[#ALL + 1] = slotName end

local function wornItems()
    local items = {}
    for _, slotName in ipairs(ALL) do
        local itemGuid = uid(Osi.GetEquippedItem(DUMMY, slotName))
        if itemGuid then items[itemGuid] = true end
    end
    return items
end

function Statue.update(charGuid, onDone)
    local before = wornItems()
    Osi.Transform(DUMMY, charGuid, RULE)
    if Osi.GetFlag(NUDE, NULL) ~= 1 then
        Osi.CopyCharacterEquipment(DUMMY, charGuid)
    end
    Osi.PROC_SetArmourSet(DUMMY, Osi.GetFlag(VANITY, NULL) == 1 and 1 or 0)
    Osi.ApplyStatus(DUMMY, "WYR_CIRCUS_STATUE_PETRIFIED", -1.0)
    Osi.ApplyStatus(DUMMY, "WYR_CIRCUS_STATUEVISAGE", -1.0)
    -- the copies it wore before are its own, nobody else can get at them
    Ext.Timer.WaitFor(1000, function()
        local after = wornItems()
        for itemGuid in pairs(before) do
            if not after[itemGuid] and Ext.Entity.Get(itemGuid) and uid(Osi.GetInventoryOwner(itemGuid) or "") == DUMMY then
                Osi.RequestDelete(itemGuid)
            end
        end
        onDone()
    end)
end
