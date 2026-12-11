-- Party portraits in the gear you see. A player's own game draws it and the host shows it to
-- everyone, but only for now: the original goes straight back on this side without telling
-- anyone, so ours is never what gets saved.
Portrait = { shown = {}, want = {}, on = {}, tries = {}, paint = {} }

local SLOTS_SEEN = { Helmet = true, Breast = true, Cloak = true, Gloves = true, VanityBody = true }
local pending = {}

local function look(c)
    local eq, sig, changed = {}, {}, false
    local set = Ext.Entity.Get(c).ArmorSetState
    local camp = set and tostring(set.State) == "Vanity" and uid(Osi.GetEquippedItem(c, "VanityBody"))
    -- Hide Helmet in the character sheet, 0 is always hidden
    local pd = Ext.Entity.Get(c).ServerCharacter.PlayerData
    local noHat = pd and pd.HelmetOption == 0
    for _, slot in ipairs(camp and { "Breast" } or { "Helmet", "Breast", "Cloak", "Gloves" }) do
        local g = camp or not (noHat and slot == "Helmet") and uid(Osi.GetEquippedItem(c, slot))
        local e = g and Ext.Entity.Get(g)
        if e then
            local v = e.Vars.TrueTransmog
            local id = Make.look(g)
            if v and v.look ~= v.orig or v and v.cosmetic or Make.dyeOf(g) then changed = true end
            if id ~= HIDE then
                eq[slot] = { tpl = Make.build(id) or id, dye = Make.dyeOf(g), item = g }
                sig[#sig + 1] = slot .. eq[slot].tpl .. tostring(eq[slot].dye)
            end
        end
    end
    sig[#sig + 1] = Portrait.paint[c]
    return eq, table.concat(sig, "|"), changed or (Portrait.paint[c] or ""):sub(1, 1) == "p"
end

-- show: the picture everyone should see, nil for the one the game made
local function show(c, icon)
    local e = Ext.Entity.Get(c)
    if not e or not e.CustomIcon then return end
    local mine = e.CustomIcon.Icon
    if icon then e.CustomIcon.Icon = icon end
    e:Replicate("CustomIcon")
    if not icon then return end
    Ext.Timer.WaitFor(300, function()
        local now = Ext.Entity.Get(c)
        -- unless the magic mirror made a new one just then
        if now and now.CustomIcon and now.CustomIcon.Icon == icon then now.CustomIcon.Icon = mine end
    end)
end

local function refresh(c)
    local e = Ext.Entity.Get(c)
    local user = Osi.GetReservedUserID(c)
    if not e or not e.CustomIcon or not user then return end
    if Preview.cur[c] or Osi.IsInCombat(c) == 1 then return Portrait.touch(c, 4000) end
    local eq, sig, changed = look(c)
    if not changed or Portrait.on[user] == false then
        if Portrait.shown[c] then
            Portrait.shown[c], Portrait.want[c] = nil, nil
            show(c, nil)
        end
        return
    end
    if Portrait.want[c] == sig then return end
    if Portrait.tries[c] and Portrait.tries[c].sig ~= sig then Portrait.tries[c] = nil end
    Portrait.want[c] = sig
    Net.Portrait:SendToClient({ char = c, eq = eq, sig = sig }, user)
end

function Portrait.touch(c, ms)
    if pending[c] then return end
    pending[c] = true
    Ext.Timer.WaitFor(ms or 2000, function()
        pending[c] = nil
        if Ext.Entity.Get(c) then refresh(c) end
    end)
end

-- hiding the helmet and switching to camp clothes don't send an event, so look every so often
local seen, watching = {}, false
local function watch()
    pcall(function()
        for _, c in ipairs(partyList()) do
            local e = Ext.Entity.Get(c)
            local pd = e and e.ServerCharacter and e.ServerCharacter.PlayerData
            local k = tostring(pd and pd.HelmetOption) .. tostring(e and e.ArmorSetState and e.ArmorSetState.State)
            if seen[c] and seen[c] ~= k then Portrait.touch(c, 500) end
            seen[c] = k
        end
    end)
    Ext.Timer.WaitFor(1500, watch)
end

function Portrait.all(again)
    for _, c in ipairs(partyList()) do
        if again then Portrait.want[c] = nil end
        Portrait.touch(c)
    end
    if not watching then
        watching = true
        watch()
    end
end

local CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local PAIRS = {}
for i = 0, 4095 do
    local hi, lo = math.floor(i / 64) + 1, i % 64 + 1
    PAIRS[CHARS:sub(hi, hi) .. CHARS:sub(lo, lo)] = i
end

local function decode(s)
    local pad = #s:match("=*$")
    if pad > 2 or #s % 4 ~= 0 then return nil end
    s = s:gsub("=", "A")
    local out, n, char = {}, 0, string.char
    for i = 1, #s, 4 do
        local a, b = PAIRS[s:sub(i, i + 1)], PAIRS[s:sub(i + 2, i + 3)]
        if not a or not b then return nil end
        n = n + 1
        out[n] = char(a >> 4, (a & 15) * 16 + (b >> 8), b & 255)
    end
    local r = table.concat(out)
    return r:sub(1, #r - pad)
end

Net.Portrait:SetHandler(function(data, peer)
    data = type(data) == "table" and data or {}
    local user = peer - peer % 65536 + 1
    if data.op == "on" then
        Portrait.on[user] = data.on == true
        -- a game that just joined has the saved portraits, show them all again
        return Portrait.all(true)
    end
    local c = uid(data.char)
    if not canUse(user, c) then return end
    if data.op == "paint" then
        if Osi.GetReservedUserID(c) ~= user or type(data.sig) ~= "string" or #data.sig > 20 then return end
        Portrait.paint[c] = data.sig
        return Portrait.touch(c)
    end
    if data.sig ~= Portrait.want[c] then return end
    -- their game was still loading the character, most likely
    if data.op == "failed" then
        local t = Portrait.tries[c] or { sig = data.sig, n = 0 }
        t.n = t.n + 1
        Portrait.tries[c] = t
        if t.n > 4 then return end
        Portrait.want[c] = nil
        return Portrait.touch(c, 5000 * t.n)
    end
    Portrait.tries[c] = nil
    local s = type(data.icon) == "string" and #data.icon < 100000 and decode(data.icon)
    if not s or s:sub(1, 4) ~= "RIFF" or s:sub(9, 12) ~= "WEBP" then return end
    Portrait.shown[c] = true
    show(c, s)
end)

local function worn(item, char)
    local c = uid(char)
    if not c or not SLOTS_SEEN[Make.slot(uid(item) or "") or ""] then return end
    for _, p in ipairs(partyList()) do if p == c then return Portrait.touch(c) end end
end

Ext.Osiris.RegisterListener("Equipped", 2, "after", worn)
Ext.Osiris.RegisterListener("Unequipped", 2, "after", worn)
