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
function Statue.of(c)
    local ok, rows = pcall(function() return Osi.DB_WYR_Circus_StatueSentToCamp:Get(nil) end)
    if not ok or not Ext.Entity.Get(DUMMY) then return false end
    for _, r in ipairs(rows or {}) do
        if uid(r[1]) == c then return true end
    end
    return false
end

-- the wardrobe's slots plus jewellery, the copy takes those too
local ALL = { "Amulet", "Ring", "Ring2" }
for _, s in ipairs(SLOTS) do ALL[#ALL + 1] = s end

local function worn()
    local out = {}
    for _, slot in ipairs(ALL) do
        local g = uid(Osi.GetEquippedItem(DUMMY, slot))
        if g then out[g] = true end
    end
    return out
end

function Statue.update(c, done)
    local old = worn()
    Osi.Transform(DUMMY, c, RULE)
    if Osi.GetFlag(NUDE, NULL) ~= 1 then
        Osi.CopyCharacterEquipment(DUMMY, c)
    end
    Osi.PROC_SetArmourSet(DUMMY, Osi.GetFlag(VANITY, NULL) == 1 and 1 or 0)
    Osi.ApplyStatus(DUMMY, "WYR_CIRCUS_STATUE_PETRIFIED", -1.0)
    Osi.ApplyStatus(DUMMY, "WYR_CIRCUS_STATUEVISAGE", -1.0)
    -- the copies it wore before are its own, nobody else can get at them
    Ext.Timer.WaitFor(1000, function()
        local now = worn()
        for g in pairs(old) do
            if not now[g] and Ext.Entity.Get(g) and uid(Osi.GetInventoryOwner(g) or "") == DUMMY then
                Osi.RequestDelete(g)
            end
        end
        done()
    end)
end
