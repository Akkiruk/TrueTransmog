-- The wardrobe: pick a slot, click a look, you're wearing it.
local W = {
    win = nil,
    char = nil,
    outfit = nil,
    looks = nil,     -- kind -> { template ids }, from the host once per session
    dyes = nil,      -- { color, tpl } for every dye in the game
    mine = nil,      -- { name, dye } the player saved
    edit = nil,      -- colours picked but not on yet
    copied = nil,
    ticks = {},      -- parts that change together
    last = nil,      -- the colour picked last
    undo = {},
    redo = {},
    dyeName = "",
    outfits = nil,   -- { keep, list = { name, n } }
    party = nil,     -- { { name, n } }
    chars = nil,     -- party members this player can dress
    outfitName = "",
    partyName = "",
    importName = "",
    mode = "looks",  -- or "dyes", "fx", "outfits"
    slot = "Breast",
    search = "",
    fits = true,     -- only looks made for this body
    type = nil,      -- armour or weapon type filter, nil for any
    src = nil,       -- where the look is from: GAME, MODS or a mod's name, nil for any
    favOnly = false,
    tryOn = false,
    dyeTry = false,
    sure = false,    -- Restore everything was clicked once
    trying = false,  -- asked for a try-on, the answer may still be on its way
    waiting = false,
    icons = true,    -- off for good if the first image fails
    built = nil,     -- which list the rows below belong to, so it's only built once
}
local names = {}
local meta = {}
local ui = { rows = {} }

local ARMOUR = { "Helmet", "Breast", "Gloves", "Boots", "Cloak", "Underwear", "VanityBody", "VanityBoots" }
local WEAPONS = { "Melee Main Weapon", "Melee Offhand Weapon", "Ranged Main Weapon", "Ranged Offhand Weapon", "MusicalInstrument" }
local BODY_KINDS = { Helmet = true, Breast = true, Gloves = true, Boots = true, Cloak = true, Underwear = true }

-- which body a race borrows visuals from when a piece has none for it. Read from the game's
-- own list, races from mods bring theirs.
local parents

local function parentOf(body)
    if not parents then
        parents = {}
        local function read(dir)
            local s = Ext.IO.LoadFile("Mods/" .. dir .. "/EquipmentSettings/EquipmentRaces.lsx", "data") or ""
            for node in s:gmatch('<node id="EquipmentRace">(.-)</node>') do
                local id = node:match('id="Guid"[^>]-value="([^"]+)"')
                local from = node:match('id="DefaultParent"[^>]-value="([^"]+)"')
                if id then parents[id] = uid(from) end
            end
        end
        read("Shared")
        read("SharedDev")
        for _, id in ipairs(Ext.Mod.GetLoadOrder()) do
            local m = Ext.Mod.GetMod(id)
            if m and not m.Info.Directory:find("^Shared") then read(m.Info.Directory) end
        end
    end
    return parents[body]
end

local function nameOf(id)
    local n = names[id]
    if n then return n end
    local t = Ext.Template.GetTemplate(id)
    local h = t and t.DisplayName and t.DisplayName.Handle and t.DisplayName.Handle.Handle
    n = h and Ext.Loca.GetTranslatedString(h) or ""
    if n == "" then n = t and tostring(t.Name):gsub("_", " ") or id end
    names[id] = n
    return n
end

local function iconOf(id)
    local t = Ext.Template.GetTemplate(id)
    return t and t.Icon ~= "" and t.Icon or nil
end

local GAME, MODS = N("Base game"), N("All mods")
local ANY_SRC = N("Base game and mods")
local VANILLA = { Gustav = true, GustavDev = true, GustavX = true, Shared = true, SharedDev = true, Honour = true }
local modNames

-- the folder the template was loaded from. A vanilla item a mod re-skins counts as the mod's.
local function srcOf(t)
    local dir = tostring(t.FileName):match("/Data/Public/([^/]+)/")
    if not dir then return N("Other") end
    if VANILLA[dir] then return GAME end
    if not modNames then
        modNames = {}
        for _, id in ipairs(Ext.Mod.GetLoadOrder()) do
            local m = Ext.Mod.GetMod(id)
            if m then modNames[m.Info.Directory] = m.Info.Name end
        end
    end
    return modNames[dir] or dir
end

-- armour type or weapon type, and which bodies have a visual, read once per look
local function metaOf(id)
    local m = meta[id]
    if m then return m end
    m = { bodies = {}, from = {} }
    local t = Ext.Template.GetTemplate(id)
    pcall(function() m.src = srcOf(t) end)
    pcall(function()
        m.stats = tostring(t.Stats)
        local st = Ext.Stats.Get(m.stats)
        if st.ModifierList == "Weapon" then
            -- the list mixes the weapon type with Simple/Martial in any order
            for _, p in ipairs(st["Proficiency Group"]) do
                p = tostring(p)
                if p ~= "SimpleWeapons" and p ~= "MartialWeapons" then m.type = p break end
            end
        else
            m.type = tostring(st.ArmorType or "")
        end
    end)
    pcall(function() for k in pairs(t.Equipment.Visuals) do m.bodies[tostring(k)] = true end end)
    pcall(function() for k, v in pairs(t.Equipment.ParentRace) do m.from[tostring(k)] = tostring(v) end end)
    if m.type == "" or m.type == "None" then m.type = nil end
    -- what it's held as, the stats of modded ones are often something else
    local st = Ext.Stats.Get(m.stats or "")
    local grip = st and st.ModifierList == "Weapon" and gripOf(id)
    if grip then m.type = grip:gsub("(%l)(%u)", "%1 %2") end
    meta[id] = m
    return m
end

-- what the type filter can show, the game gives these in English
local _ = { N"Cloth", N"Padded", N"Leather", N"StuddedLeather", N"Hide", N"ChainShirt", N"ScaleMail", N"BreastPlate", N"HalfPlate", N"RingMail", N"ChainMail", N"Splint", N"Plate", N"Battleaxe", N"Club", N"Dagger", N"Flail", N"Glaive", N"Greataxe", N"Greatclub", N"Greatsword", N"Halberd", N"Hand Crossbow", N"Handaxe", N"Heavy Crossbow", N"Javelin", N"Light Crossbow", N"Light Hammer", N"Longbow", N"Longsword", N"Mace", N"Maul", N"Morningstar", N"Pike", N"Quarterstaff", N"Rapier", N"Scimitar", N"Shortbow", N"Shortsword", N"Sickle", N"Sling", N"Spear", N"Trident", N"War Pick", N"Warhammer", N"Dart", N"Moon Lantern" }

-- "Hide" is also the armour type, the button gets its own key
Lang.add("English", { ["Hide piece"] = "Hide" })

local function fitsBody(id)
    local b = W.outfit and W.outfit.body
    if not b then return true end
    local m = metaOf(id)
    -- Karlach goes through the strong tiefling to the strong human
    for _ = 1, 4 do
        if m.bodies[b] then return true end
        b = uid(m.from[b]) or parentOf(b)
        if not b then break end
    end
    return false
end

local MINE = "TrueTransmog/dyes.json"

local function myDyes()
    if not W.mine then
        W.mine = {}
        local ok, t = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(MINE) or "") end)
        for _, d in ipairs(ok and type(t) == "table" and t or {}) do
            if type(d) == "table" and type(d.name) == "string" and Colors.parse(d.dye) then table.insert(W.mine, { name = d.name, dye = d.dye }) end
        end
    end
    return W.mine
end

local function saveMine()
    Ext.IO.SaveFile(MINE, Ext.Json.Stringify(W.mine))
    W.built = nil
end

local function dyeName(color)
    for _, d in ipairs(myDyes()) do
        if d.dye == color then return d.name end
    end
    if Colors.parse(color) then return L("your own colours") end
    for _, d in ipairs(W.dyes or {}) do
        if d.color == color then return nameOf(d.tpl) end
    end
    return L("a dye")
end

local function fxName(id)
    for _, f in ipairs(FX) do if f.id == id then return L(f.name) end end
    return L("none")
end

-- BG3's gold for headings, and a faded white for the small print
local GOLD = { 0.9, 0.78, 0.55, 1 }
local DIM = { 1, 1, 1, 0.55 }

local function status(s)
    if not ui.status then return end
    -- always there, or everything below jumps up and down
    ui.status.Label = (s or "") ~= "" and s or " "
end

local function text(g, s, color)
    local t = g:AddText(s)
    -- wraps at the window's edge, other languages run longer than English
    t.TextWrapPos = 0
    if color then t:SetColor("Text", color) end
    return t
end

local function clear(g)
    for _, c in ipairs(g.Children or {}) do c:Destroy() end
end

local fillList, refresh

local function send(ch, data)
    if W.waiting then return end
    W.waiting = true
    status(L("Changing..."))
    Net[ch]:SendToServer(data)
    -- in case the reply gets lost
    Ext.Timer.WaitFor(6000, function()
        if W.waiting then
            W.waiting = false
            W.next = nil
            if W.edit and W.edit.sent then W.edit, Paint.busy = nil, nil end
            status("")
        end
    end)
end

local function current()
    if W.mode == "fx" and W.slot == "me" then return nil end
    return W.outfit and W.outfit.slots[W.slot]
end

-- weapon looks held the other way never show, the server refuses them anyway
local function fitsHands(id)
    local cur = current()
    if not HANDS[W.slot or ""] or not cur or not cur.stats then return true end
    return handsFit(W.slot, cur.stats, cur.orig, id)
end

local function kind()
    local cur = current()
    return cur and cur.kind or KIND[W.slot]
end

local function wear(id)
    local cur = current()
    if not cur then return status(L("Nothing worn there to change.")) end
    if cur.locked then return status(cur.locked) end
    -- still busy with the last one, this one goes right after it
    if W.waiting then
        W.next = { char = W.char, slot = W.slot, look = id }
        return
    end
    W.wore = W.slot
    if W.tryOn then
        W.trying = true
        return send("Preview", { op = "look", char = W.char, slot = W.slot, look = id })
    end
    if cur.look == id then return end
    send("Apply", { char = W.char, slot = W.slot, look = id })
end

-- what the pieces have now, so it can be undone
local function remember(slots)
    local o = { char = W.char, slots = {} }
    for _, s in ipairs(slots) do
        local x = W.outfit.slots[s]
        if x and x.item then o.slots[s] = { item = x.item, dye = x.dye or false } end
    end
    return o
end

local function sendDye(data, slots)
    table.insert(W.undo, remember(slots))
    if #W.undo > 50 then table.remove(W.undo, 1) end
    W.redo = {}
    send("Dye", data)
end

local function step(from, to)
    if W.waiting or W.edit then return end
    while #from > 0 do
        local o = table.remove(from)
        if o.char == W.char then
            local slots, any = {}, false
            for s, x in pairs(o.slots) do
                local now = W.outfit.slots[s]
                if now and now.item == x.item and (now.dye or false) ~= x.dye then
                    slots[#slots + 1] = s
                    any = true
                end
            end
            if any then
                table.insert(to, remember(slots))
                return send("Dye", { char = W.char, slot = slots[1], many = o.slots })
            end
        end
    end
    status(L("Nothing left to go back to."))
end

local function dye(color)
    local cur = current()
    if not cur or cur.empty then return status(L("Nothing worn there to dye.")) end
    if W.tryOn then
        W.dyeTry = true
        return send("Preview", { op = "dye", char = W.char, slot = W.slot, color = color })
    end
    if cur.dye == color then return end
    sendDye({ char = W.char, slot = W.slot, color = color }, { W.slot })
end

local CHANNELS = { "Cloth_Primary", "Cloth_Secondary", "Cloth_Tertiary", "Leather_Primary", "Leather_Secondary", "Leather_Tertiary",
    "Metal_Primary", "Metal_Secondary", "Metal_Tertiary", "Accent_Color", "Custom_1", "Custom_2" }
local CH_NAMES = { Accent_Color = N("Accent"), Custom_1 = N("Extra 1"), Custom_2 = N("Extra 2"),
    Cloth_Primary = N("Cloth 1"), Cloth_Secondary = N("Cloth 2"), Cloth_Tertiary = N("Cloth 3"),
    Leather_Primary = N("Leather 1"), Leather_Secondary = N("Leather 2"), Leather_Tertiary = N("Leather 3"),
    Metal_Primary = N("Metal 1"), Metal_Secondary = N("Metal 2"), Metal_Tertiary = N("Metal 3") }

local function chName(n)
    return (n:gsub("_", " "):gsub("(%l)(%u)", "%1 %2"):gsub("Color", "colour"))
end

-- The colour shows on you right away, the host only hears about it once you stop moving the picker.
local function flush()
    local e = W.edit
    if not e or e.sent then return end
    if W.waiting then return Ext.Timer.WaitFor(150, function() if W.edit == e then flush() end end) end
    e.sent = true
    -- nothing left that isn't its own colour
    local plain = not e.base
    for k, hex in pairs(e.set) do if not e.own[k] or Colors.hex(e.own[k]) ~= hex then plain = false end end
    local color = not plain and Colors.make(e.base, e.set) or nil
    if W.tryOn then
        W.dyeTry = true
        send("Preview", { op = "dye", char = e.char, slot = e.slot, color = color })
    else
        sendDye({ char = e.char, slot = e.slot, color = color }, { e.slot })
    end
end

local function editOne(name, hex)
    local cur = current()
    if not cur or cur.empty or cur.locked then return end
    local e = W.edit
    if e and e.item ~= cur.item then
        if not e.sent then return end
        e = nil
    end
    if not e then
        local c = Colors.parse(cur.dye) or { base = cur.dye, set = {} }
        local own = Colors.natural(cur.look)
        if not cur.dye then
            for k, v in pairs(own) do if Colors.dyeable(k) then c.set[k] = Colors.hex(v) end end
        end
        e = { item = cur.item, char = W.char, slot = W.slot, base = c.base, set = c.set, own = own, before = Paint.get(W.char, cur.item), n = 0 }
        W.edit = e
    end
    Paint.busy = true
    e.sent = false
    e.n = e.n + 1
    e.set[name] = hex or not e.base and e.own[name] and Colors.hex(e.own[name]) or nil
    if hex then Paint.item(e.item, { [name] = Colors.linear(hex) }) end
    -- a blinking part goes back to this when it stops
    local h = Paint.hold
    if h and h.item == e.item and h.cols[name] then
        h.cols[name] = hex and Colors.linear(hex) or e.own[name] or h.cols[name]
    end
    local n = e.n
    Ext.Timer.WaitFor(hex and 600 or 1, function()
        if W.edit == e and e.n == n then flush() end
    end)
end

-- a ticked part takes the other ticked ones along
local function edit(name, hex)
    if hex then W.last = hex end
    if not W.ticks[name] then return editOne(name, hex) end
    for n in pairs(ui.pick) do
        if W.ticks[n] then
            editOne(n, hex)
            if hex then ui.pick[n].p.Color = Colors.rgba(hex) end
        end
    end
end

-- ticked parts blink bright red and white on the character so you can find them
local RED, WHITE = { 1, 0, 0 }, { 1, 1, 1 }
local blinking, lit = false, false

local function unblink(keep)
    local h = Paint.hold
    if not h then return end
    local back = {}
    for n, v in pairs(h.cols) do
        if not (keep and keep[n]) then
            back[n] = v
            h.cols[n] = nil
        end
    end
    Paint.item(h.item, back)
    if not next(h.cols) then Paint.hold = nil end
end

local function blinkStep()
    local cur = current()
    local on = {}
    if W.win and W.win.Open and W.mode == "dyes" and cur and not cur.empty and not cur.locked then
        for n in pairs(ui.pick or {}) do
            if W.ticks[n] then on[n] = true end
        end
    end
    if Paint.hold and (not cur or Paint.hold.item ~= cur.item) then unblink() end
    unblink(on)
    if not next(on) then return false end
    -- remember the real colour of a part before its first flash
    Paint.hold = Paint.hold or { item = cur.item, cols = {} }
    local h = Paint.hold
    local live
    for n in pairs(on) do
        if not h.cols[n] then
            live = live or Paint.get(W.char, cur.item) or {}
            h.cols[n] = live[n]
        end
    end
    lit = not lit
    local set = {}
    for n in pairs(on) do
        if h.cols[n] then set[n] = lit and RED or WHITE end
    end
    Paint.item(h.item, set)
    return true
end

local function blink()
    local ok, more = pcall(blinkStep)
    if ok and more then return Ext.Timer.WaitFor(350, blink) end
    blinking = false
    if not ok then
        Paint.hold = nil
        Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(more))
    end
end

local function startBlink()
    if blinking then return end
    blinking = true
    blink()
end

local PALETTE = "TrueTransmog/palette.json"
local BASIC = { "ffffff", "c0c0c0", "808080", "404040", "000000", "7a1010", "d01818", "e0701a", "f0c020", "c9a24a", "5a3a1e", "3c7a28",
    "10a060", "20b0b0", "2060c8", "101c50", "6a2ab0", "b030a0", "f080b0" }
local palette

local function myColors()
    if not palette then
        palette = {}
        local ok, t = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(PALETTE) or "") end)
        for _, p in ipairs(ok and type(t) == "table" and t or {}) do
            if type(p) == "table" and tostring(p.hex):match("^%x%x%x%x%x%x$") then table.insert(palette, { hex = p.hex, name = tostring(p.name or "") }) end
        end
    end
    return palette
end

local function effect(id)
    send("Fx", { char = W.char, slot = W.slot ~= "me" and W.slot or nil, fx = id })
end

local function stopTrying()
    W.next = nil
    if (W.outfit and W.outfit.preview) or W.dyeTry or W.trying then
        W.dyeTry, W.trying = false, false
        Net.Preview:SendToServer({ op = "stop", char = W.char })
    end
end

local function lookName(id)
    return id == HIDE and L("Hidden") or nameOf(id)
end

-- what a slot offers in this tab. An empty slot can only take a look.
local function offered(slot)
    local s = W.outfit and W.outfit.slots[slot]
    if not s then return false end
    if W.mode == "looks" then return true end
    return not s.empty
end

local function pickSlot(slot)
    flush()
    W.slot = slot
    W.type = nil
    refresh()
end

local function fillSide()
    local g = ui.side
    clear(g)
    if W.slot ~= "me" and not offered(W.slot) then
        W.slot = nil
        for _, slot in ipairs(SLOTS) do
            if offered(slot) and not (W.mode == "looks" and W.outfit.slots[slot].locked) then W.slot = slot break end
        end
        if not W.slot then W.slot = W.mode == "fx" and "me" or "Breast" end
    end

    -- quest pieces still show in Looks, greyed out, so it's clear why they can't change
    local function item(label, slot, locked)
        local s = g:AddSelectable(label .. "##side" .. slot)
        s.Selected = W.slot == slot
        if locked then
            s:SetColor("Text", DIM)
            s:Tooltip():AddText(locked)
        end
        s.OnClick = function(w)
            w.Selected = W.slot == slot
            if locked then return status(locked) end
            pickSlot(slot)
        end
    end
    local function group(title, list)
        local any = false
        for _, slot in ipairs(list) do if offered(slot) then any = true end end
        if not any then return end
        g:AddSeparatorText(title)
        for _, slot in ipairs(list) do
            if offered(slot) then
                item(L(SLOT_NAMES[slot]), slot, W.mode == "looks" and W.outfit.slots[slot].locked or nil)
            end
        end
    end
    if W.mode == "fx" then
        g:AddSeparatorText(L("Character"))
        item(L("Whole body"), "me")
    end
    group(L("Armour"), ARMOUR)
    group(L("Weapons"), WEAPONS)
end

local function fillHead()
    local g = ui.head
    clear(g)
    local o = W.outfit
    if W.mode == "fx" and W.slot == "me" then
        text(g, o.name or L("You"), GOLD)
        text(g, L("Effect: %s", fxName(o.fx)), DIM)
        text(g, L("Looks only. It stays through rests and saves."), DIM)
        if #(W.glows or {}) > 0 then
            g:AddSeparatorText(L("Glow from other things"))
            text(g, L("Tick one to hide how it looks, what it does stays. Counts for everyone. Shows the next time it goes on, so take the item off and on again, or reload."), DIM)
            for _, s in ipairs(W.glows) do
                local name = s.name and Ext.Loca.GetTranslatedString((tostring(s.name):gsub(";%d+$", ""))) or ""
                if name == "" then name = s.id end
                local cb = g:AddCheckbox(L("Hide: %s", name) .. "##glow" .. s.id, s.hidden == true)
                cb.OnChange = function(w) send("Fx", { char = W.char, glow = s.id, hide = w.Checked }) end
            end
        end
        return
    end
    local cur = current()
    if not cur then
        text(g, L("Nothing here can change its look."), DIM)
        return
    end
    if cur.empty then
        text(g, L("Nothing worn"), GOLD)
        text(g, L("Pick a look to show one anyway. It has no stats and goes away when you equip real gear here."), DIM)
    else
        text(g, cur.cosmetic and lookName(cur.look) or cur.name, GOLD)
        local look = cur.cosmetic and L("just for looks, no stats") or cur.changed and lookName(cur.look) or L("its own")
        text(g, L("Look: %s     Dye: %s     Effect: %s", look, cur.dye and dyeName(cur.dye) or L("none"), fxName(cur.fx)), DIM)
        if cur.look == HIDE and W.outfits and W.outfits.keep then
            text(g, L("Keep my look is on, so anything you put on here gets hidden too."), DIM)
        end
    end

    if o.preview or W.dyeTry then
        text(g, o.preview and L("Trying on %s", lookName(o.preview.look)) or L("Trying a dye"), GOLD)
        local keep = g:AddButton(L("Keep it"))
        keep.OnClick = function()
            W.dyeTry = false
            send("Preview", { op = "keep", char = W.char })
        end
        local back = g:AddButton(L("Put it back"))
        back.SameLine = true
        back.OnClick = function()
            W.dyeTry = false
            send("Preview", { op = "stop", char = W.char })
        end
        return
    end
    if W.mode == "fx" then
        local scrub = g:AddButton(L("Clear stuck effects"))
        local tip = scrub:Tooltip()
        tip:AddText(L("Takes off anything a look could have left on this piece."))
        tip:AddText(L("That includes Light and weapon bonds."))
        scrub.OnClick = function() send("Fx", { char = W.char, slot = W.slot, scrub = true }) end
        return
    end

    local line = false
    if W.mode == "looks" and not cur.empty and not cur.cosmetic then
        local hidden = cur.look == HIDE
        local hide = g:AddButton(hidden and L("Show again") or L("Hide piece"))
        hide.OnClick = function()
            if not hidden then return send("Apply", { char = W.char, slot = W.slot, look = HIDE }) end
            if cur.prev then return send("Apply", { char = W.char, slot = W.slot, look = cur.prev }) end
            send("Restore", { char = W.char, slot = W.slot })
        end
        line = true
    end
    if cur.changed or cur.cosmetic then
        local back = g:AddButton(cur.cosmetic and L("Take it off") or L("Restore original look"))
        back.SameLine = line
        back.OnClick = function() send("Restore", { char = W.char, slot = W.slot }) end
        line = true
    end
    local rnd = g:AddButton(L("Surprise me"))
    rnd.SameLine = line
    rnd.OnClick = function()
        if W.mode == "dyes" then
            local list = {}
            for _, r in ipairs(ui.rows) do if r.dye and r.line.Visible then list[#list + 1] = r.dye end end
            if #list > 0 then dye(list[math.random(#list)]) end
        else
            local list = {}
            -- not the Hidden row, a surprise that takes the piece away isn't one. not the look it already
            -- has either, or a short list makes the button do nothing every few clicks
            for _, r in ipairs(ui.rows) do
                if r.look and not r.always and r.look ~= cur.look and r.line.Visible then list[#list + 1] = r.look end
            end
            if #list > 0 then wear(list[math.random(#list)]) end
        end
    end
end

-- favourites are the player's own, for every save: template ids, dye colours and effect ids
local FAV = "TrueTransmog/favourites.json"
local favs

local function favId(r)
    return not r.always and (r.look or r.dye or r.fx) or nil
end

local function isFav(id)
    if not favs then
        favs = {}
        local ok, t = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(FAV) or "") end)
        for _, x in ipairs(ok and type(t) == "table" and t or {}) do favs[x] = true end
    end
    return id ~= nil and favs[id] == true
end

local function toggleFav(id)
    favs[id] = not isFav(id) or nil
    local list = {}
    for x in pairs(favs) do list[#list + 1] = x end
    table.sort(list)
    Ext.IO.SaveFile(FAV, Ext.Json.Stringify(list))
end

-- everything but the search and the type
local function passes(id)
    if W.src then
        local s = metaOf(id).src
        if W.src == MODS and s == GAME or W.src ~= MODS and s ~= W.src then return false end
    end
    if W.favOnly and not isFav(id) then return false end
    if W.fits and BODY_KINDS[kind()] and not fitsBody(id) then return false end
    return fitsHands(id)
end

-- the options depend on each other, and can't be rebuilt from inside their own click
local function again()
    fillList()
    Ext.Timer.WaitFor(1, refresh)
end

local function fillOpts()
    local g = ui.opts
    clear(g)
    local cur = current()
    if W.mode ~= "fx" and (not cur or cur.locked) then return end
    local fav = g:AddCheckbox(L("Favourites"), W.favOnly)
    fav:Tooltip():AddText(L("Right-click anything in the list to add or remove it."))
    fav.OnChange = function(w)
        W.favOnly = w.Checked
        again()
    end
    if W.mode == "fx" then return end
    local try = g:AddCheckbox(L("Try on first"), W.tryOn)
    try.SameLine = true
    try.OnChange = function(w)
        W.tryOn = w.Checked
        if not W.tryOn then stopTrying() end
    end
    if W.mode ~= "looks" then return end
    if BODY_KINDS[kind()] and W.outfit.body then
        local fits = g:AddCheckbox(L("Only looks made for %s", W.outfit.name or L("this body")), W.fits)
        fits.SameLine = true
        fits.OnChange = function(w)
            W.fits = w.Checked
            again()
        end
    end
    local types, seen = { N("Any type") }, {}
    for _, id in ipairs((W.looks or {})[kind()] or {}) do
        local t = passes(id) and metaOf(id).type
        if t and not seen[t] then
            seen[t] = true
            types[#types + 1] = t
        end
    end
    if W.type and not seen[W.type] then W.type = nil end
    if #types > 2 then
        table.sort(types, function(a, b) return a == "Any type" or (b ~= "Any type" and a < b) end)
        local combo = g:AddCombo("##type")
        local shown = {}
        for i, t in ipairs(types) do shown[i] = L(t) end
        combo.Options = shown
        combo.SelectedIndex = 0
        combo.ItemWidth = 200
        for i, t in ipairs(types) do if t == W.type then combo.SelectedIndex = i - 1 end end
        combo.OnChange = function(w)
            local t = types[w.SelectedIndex + 1]
            W.type = t ~= "Any type" and t or nil
            fillList()
        end
    end
    local from, have = {}, {}
    for _, id in ipairs((W.looks or {})[kind()] or {}) do
        local s = fitsHands(id) and metaOf(id).src
        if s and not have[s] then
            have[s] = true
            if s ~= GAME then from[#from + 1] = s end
        end
    end
    if #from == 0 then
        W.src = nil
        return
    end
    table.sort(from, function(a, b) return a:lower() < b:lower() end)
    table.insert(from, 1, MODS)
    table.insert(from, 1, GAME)
    table.insert(from, 1, ANY_SRC)
    if W.src and W.src ~= MODS and not have[W.src] then W.src = nil end
    local combo = g:AddCombo("##src")
    local shown = {}
    for i, s in ipairs(from) do shown[i] = L(s) end
    combo.Options = shown
    combo.SelectedIndex = 0
    combo.ItemWidth = 260
    combo.SameLine = #types > 2
    for i, s in ipairs(from) do if s == W.src then combo.SelectedIndex = i - 1 end end
    combo.OnChange = function(w)
        local s = from[w.SelectedIndex + 1]
        W.src = s ~= ANY_SRC and s or nil
        again()
    end
end

-- One list row: icon, then the name next to it. Each row gets its own group so a row always
-- starts on a new line, even when an icon comes out empty (they do on some clients and
-- then everything ran together on one line).
local function entry(g, icon, text, del)
    local line = g:AddGroup("##" .. text)
    if del then
        local x = line:AddButton("x##" .. text)
        x:Tooltip():AddText(L("Delete this preset"))
        x.OnClick = del
    end
    if W.icons and icon then
        local ok = pcall(function() line:AddImage(icon, { 40, 40 }) end)
        if not ok then W.icons = false end
    end
    local row = line:AddSelectable(text)
    row.SameLine = del ~= nil or W.icons and icon ~= nil
    return row, line
end

-- The lists are built once per slot and tab. Search and filters only hide rows and a change
-- only moves the "> " and the highlight, so the icons aren't made over and over.
local function wearing(r)
    if W.mode == "fx" then
        local have = W.slot == "me" and W.outfit.fx or (current() or {}).fx
        return (have or false) == (r.fx or false)
    end
    local cur = current()
    if not cur then return false end
    if r.dye == false then return not cur.dye end
    if r.dye then return cur.dye == r.dye end
    local pv = W.outfit.preview
    if pv and pv.slot == W.slot then return pv.look == r.look end
    return not cur.empty and cur.look == r.look
end

local function mark()
    for _, r in ipairs(ui.rows) do
        local on = wearing(r)
        r.row.Label = (on and "> " or "") .. (isFav(favId(r)) and "* " or "") .. r.label .. "##" .. r.id
        r.row.Selected = on
    end
end

-- string.lower only does ASCII, "плащ" has to find "Плащ" too
local function fold(s)
    return (s:lower():gsub("[\xC3-\xC5\xCE\xD0][\x80-\xBF]", function(ch)
        local cp = (ch:byte(1) - 0xC0) * 64 + ch:byte(2) - 0x80
        if cp >= 0x410 and cp <= 0x42F or cp >= 0x391 and cp <= 0x3A9 or cp >= 0xC0 and cp <= 0xDE and cp ~= 0xD7 then
            cp = cp + 0x20
        elseif cp >= 0x400 and cp <= 0x40F then
            cp = cp + 0x50
        elseif cp >= 0x100 and cp <= 0x137 or cp >= 0x14A and cp <= 0x177 then
            if cp % 2 == 0 then cp = cp + 1 end
        elseif cp >= 0x139 and cp <= 0x148 or cp >= 0x179 and cp <= 0x17E then
            if cp % 2 == 1 then cp = cp + 1 end
        else
            return ch
        end
        return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
    end))
end

local function filter()
    local q = fold(W.search)
    local shown = 0
    for _, r in ipairs(ui.rows) do
        if q ~= "" and not r.low then r.low = fold(r.label) end
        local vis = r.always or q == "" or r.low:find(q, 1, true) ~= nil
        if vis and r.look and not r.always then
            if W.type and metaOf(r.look).type ~= W.type then vis = false end
            if vis and not passes(r.look) then vis = false end
        end
        if r.on == "body" and W.slot ~= "me" or r.on == "weapon" and not HANDS[W.slot] then
            vis = wearing(r)
        end
        if W.favOnly and not r.always and not isFav(favId(r)) then vis = false end
        r.line.Visible = vis == true
        if vis and not r.always then shown = shown + 1 end
    end
    if ui.empty then
        local none = W.favOnly and L("No favourites here yet. Right-click something in the list to add it.")
            or q == "" and W.mode == "looks" and L("No looks for this slot.") or L("Nothing matches that.")
        ui.empty.Label = shown > 0 and "" or none
        ui.empty.Visible = shown == 0
    end
    ui.count.Label = W.mode == "dyes" and L("%d dyes", shown) or W.mode == "fx" and L("%d effects", shown) or L("%d looks", shown)
end

-- clicking a selectable toggles its highlight by itself, so it's put straight back until
-- the host says the change is on
local function addRow(g, icon, label, id, r)
    r.label, r.id = label, id
    r.row, r.line = entry(g, icon, label .. "##" .. id, r.del)
    r.row.OnClick = function(w)
        w.Selected = wearing(r)
        if W.mode == "fx" then effect(r.fx or nil)
        elseif r.look then wear(r.look)
        else dye(r.dye or nil) end
    end
    r.row.OnRightClick = function()
        local f = favId(r)
        if not f then return end
        toggleFav(f)
        filter()
        mark()
    end
    ui.rows[#ui.rows + 1] = r
end

local function buildRows(g)
    ui.rows, ui.empty = {}, nil
    if W.mode == "fx" then
        addRow(g, nil, L("No effect"), "fxnone", { fx = false, always = true })
        for _, f in ipairs(FX) do addRow(g, nil, L(f.name), f.id, { fx = f.id, on = f.on }) end
        ui.empty = g:AddText("")
        return
    end
    if W.mode == "dyes" then
        addRow(g, nil, L("No dye"), "dyenone", { dye = false, always = true })
        for i, d in ipairs(myDyes()) do
            addRow(g, nil, d.name, "mine" .. i, { dye = d.dye, del = function()
                for k, x in ipairs(W.mine) do if x == d then table.remove(W.mine, k) break end end
                saveMine()
                -- not from inside the button's own click
                Ext.Timer.WaitFor(1, fillList)
            end })
        end
        local list = {}
        for _, d in ipairs(W.dyes or {}) do list[#list + 1] = d end
        table.sort(list, function(a, b) return nameOf(a.tpl) < nameOf(b.tpl) end)
        for _, d in ipairs(list) do addRow(g, iconOf(d.tpl), nameOf(d.tpl), "dye" .. d.color, { dye = d.color }) end
        ui.empty = g:AddText("")
        return
    end
    addRow(g, nil, L("Hidden (shows nothing)"), "lookhide", { look = HIDE, always = true })
    local list = {}
    for _, id in ipairs((W.looks or {})[kind()] or {}) do list[#list + 1] = id end
    table.sort(list, function(a, b) return nameOf(a) < nameOf(b) end)
    local seen = {}
    for _, id in ipairs(list) do
        local n = nameOf(id)
        seen[n] = (seen[n] or 0) + 1
        addRow(g, iconOf(id), seen[n] > 1 and (n .. " (" .. seen[n] .. ")") or n, "look" .. id, { look = id })
    end
    ui.empty = g:AddText("")
end

local function fillColors()
    local g = ui.colors
    if not g then return end
    local cur = current()
    if W.mode ~= "dyes" or not cur or cur.empty or cur.locked then
        clear(g)
        ui.pick, ui.pickKey = {}, nil
        return
    end
    if W.edit and W.edit.item == cur.item then return end
    local live = Paint.get(W.char, cur.item)
    -- being redrawn, or it's the outfit that isn't on
    if not live and ui.pickKey and ui.pickKey:find(cur.item, 1, true) then live = {} for n in pairs(ui.pick) do live[n] = false end end
    local seen = live ~= nil
    if not live then
        live = {}
        for _, n in ipairs(CHANNELS) do live[n] = false end
    end
    local c = Colors.parse(cur.dye) or { set = {} }
    local params = cur.dye and Colors.params(cur.dye) or {}
    local own = Colors.natural(cur.look)
    local names, known = {}, {}
    for _, n in ipairs(CHANNELS) do
        known[n] = true
        if live[n] ~= nil then names[#names + 1] = n end
    end
    local more = {}
    for n in pairs(live) do if not known[n] then more[#more + 1] = n end end
    table.sort(more)
    for _, n in ipairs(more) do names[#names + 1] = n end

    local key = W.char .. cur.item .. table.concat(names, ",")
    if ui.pickKey ~= key then
        clear(g)
        ui.pick, ui.pickKey = {}, key
        if #names == 0 then
            text(g, L("Nothing on this one can change colour."), DIM)
        else
            if not seen then text(g, L("You can't see this one right now, so these start out white."), DIM) end
            local t = g:AddTable("colors", 3)
            local row
            for i, n in ipairs(names) do
                if i % 3 == 1 then row = t:AddRow() end
                local cell = row:AddCell()
                local tick = cell:AddCheckbox("##t" .. n, W.ticks[n] == true)
                tick:Tooltip():AddText(L("Ticked parts blink red and white on your character so you can find them, and change together"))
                tick.OnChange = function(w)
                    W.ticks[n] = w.Checked or nil
                    startBlink()
                end
                local p = cell:AddColorEdit(L(CH_NAMES[n] or chName(n)) .. "###c" .. n)
                p.SameLine = true
                p.NoInputs = true
                p.NoAlpha = true
                p.OnChange = function(w) edit(n, Colors.hexOf(w.Color)) end
                local x = cell:AddButton("x##r" .. n)
                x.SameLine = true
                x:Tooltip():AddText(L("Back to how it was"))
                x.OnClick = function() edit(n, nil) end
                ui.pick[n] = { p = p, x = x }
            end
            local cols = {}
            for _, hex in ipairs(BASIC) do cols[#cols + 1] = { hex = hex, name = "" } end
            local basic = #cols
            for _, m in ipairs(myColors()) do cols[#cols + 1] = m end
            local q = W.search:lower():gsub("^#", "")
            local shown = 0
            for i, m in ipairs(cols) do
                -- the search box finds your own colours too
                if i <= basic or q == "" or m.hex:find(q, 1, true) or m.name:lower():find(q, 1, true) then
                    local b = g:AddButton("   ##pal" .. i)
                    local rgba = Colors.rgba(m.hex)
                    for _, k in ipairs({ "Button", "ButtonHovered", "ButtonActive" }) do b:SetColor(k, rgba) end
                    b.SameLine = shown % 19 ~= 0
                    shown = shown + 1
                    local tip = b:Tooltip()
                    tip:AddText((m.name ~= "" and m.name .. "  " or "") .. "#" .. m.hex:upper())
                    if i > basic then tip:AddText(L("Right-click to forget it")) end
                    b.OnClick = function()
                        W.last = m.hex
                        local any = false
                        for n in pairs(ui.pick) do
                            if W.ticks[n] then
                                any = true
                                editOne(n, m.hex)
                                ui.pick[n].p.Color = Colors.rgba(m.hex)
                            end
                        end
                        if not any then status(L("Tick the parts that should get it first.")) end
                    end
                    if i > basic then
                        b.OnRightClick = function()
                            for k, x in ipairs(palette) do if x == m then table.remove(palette, k) break end end
                            Ext.IO.SaveFile(PALETTE, Ext.Json.Stringify(palette))
                            ui.pickKey = nil
                            Ext.Timer.WaitFor(1, refresh)
                        end
                    end
                end
            end
            local undo = g:AddButton(L("Undo"))
            undo.OnClick = function() step(W.undo, W.redo) end
            local redo = g:AddButton(L("Redo"))
            redo.SameLine = true
            redo.OnClick = function() step(W.redo, W.undo) end
            local lock = g:AddButton(L("Keep ticked on new gear"))
            lock.SameLine = true
            local ltip = lock:Tooltip()
            ltip:AddText(L("Ticked parts keep their colour when you wear something else here."))
            ltip:AddText(L("Those get a star. Nothing ticked turns it off again."))
            lock.OnClick = function()
                local set = {}
                for n in pairs(ui.pick) do if W.ticks[n] then set[n] = ui.shown[n] end end
                send("Dye", { char = W.char, slot = W.slot, lock = Colors.make(nil, set) or "tt:" })
            end
            local copy = g:AddButton(L("Copy"))
            copy.SameLine = true
            copy.OnClick = function()
                W.copied = Colors.make(nil, ui.shown)
                status(L("Copied. Go to another piece and paste."))
            end
            local paste = g:AddButton(L("Paste"))
            paste.SameLine = true
            paste.OnClick = function()
                if not W.copied then return status(L("Copy some colours first.")) end
                dye(W.copied)
            end
            if not HANDS[W.slot] then
                local all = g:AddButton(L("Use on all armour"))
                all.SameLine = true
                all:Tooltip():AddText(L("Helmet, chest, gloves, boots and cloak all get these colours."))
                all.OnClick = function()
                    if not next(ui.shown) then return end
                    flush()
                    sendDye({ char = W.char, slot = W.slot, color = Colors.make(nil, ui.shown), all = true },
                        { "Helmet", "Breast", "Gloves", "Boots", "Cloak" })
                end
            end
            local name = g:AddInputText("##dyename", W.dyeName)
            name.Hint = L("Name these colours")
            name.ItemWidth = 220
            name.OnChange = function(w) W.dyeName = w.Text end
            local save = g:AddButton(L("Save as preset"))
            save.SameLine = true
            save.OnClick = function()
                local s = W.dyeName:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 40)
                if s == "" then return status(L("Give it a name first.")) end
                if not next(ui.shown) then return end
                local d
                for _, m in ipairs(myDyes()) do if m.name == s then d = m end end
                if not d then
                    d = { name = s }
                    table.insert(W.mine, d)
                end
                d.dye = Colors.make(nil, ui.shown)
                saveMine()
                W.dyeName = ""
                name.Text = ""
                fillList()
                status(L("Saved. It's at the top of the list."))
            end
            local one = g:AddButton(L("Save colour"))
            one.SameLine = true
            one:Tooltip():AddText(L("Adds the colour you picked last to your own, with that name if there is one."))
            one.OnClick = function()
                if not W.last then return status(L("Pick a colour first.")) end
                for _, m in ipairs(myColors()) do if m.hex == W.last then return status(L("That one's already there.")) end end
                if #palette >= 500 then return status(L("That's 500 colours already.")) end
                table.insert(palette, { hex = W.last, name = W.dyeName:sub(1, 40) })
                Ext.IO.SaveFile(PALETTE, Ext.Json.Stringify(palette))
                W.dyeName = ""
                ui.pickKey = nil
                Ext.Timer.WaitFor(1, refresh)
            end
        end
    end
    ui.shown = {}
    for n, w in pairs(ui.pick) do
        local v = params[n] or live[n]
        local hex = v and Colors.hex(v)
        ui.shown[n] = hex or nil
        if hex then w.p.Color = Colors.rgba(hex) end
        local kept = W.outfit.locks and W.outfit.locks[W.slot] and W.outfit.locks[W.slot][n]
        w.p.Label = L(CH_NAMES[n] or chName(n)) .. (kept and " *" or "") .. "###c" .. n
        w.x.Visible = c.set[n] ~= nil and (c.base ~= nil or not own[n] or Colors.hex(own[n]) ~= c.set[n])
    end
    startBlink()
end

-- outfit files: Script Extender/TrueTransmog/Outfits/<name>.json, plus any a mod ships at
-- Mods/<its folder>/TrueTransmog/Outfits.json as { outfits = { ... } }
local DIR = "TrueTransmog/Outfits/"

local function fileName(name)
    local file = name:gsub("[^%w%-_ ]", ""):gsub("%s+", "_")
    -- SE can't write non-ASCII file names, a Cyrillic name came out as ".json"
    if name:find("[\128-\255]") then
        local sum = 0
        for i = 1, #name do sum = (sum * 31 + name:byte(i)) % 1000000 end
        file = file:gsub("^_+", "")
        file = (file == "" and "outfit" or file) .. "_" .. sum
    end
    return file
end

local function readJson(path, ctx)
    local ok, t = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(path, ctx) or "") end)
    return ok and type(t) == "table" and t or nil
end

local function savedFiles()
    local idx = readJson(DIR .. "index.json") or {}
    return type(idx.files) == "table" and idx.files or {}
end

local function export(name)
    Net.Export:RequestToServer({ char = W.char, name = name }, function(r)
        if type(r) ~= "table" or not r.outfit then return status(L("Can't: that outfit is gone")) end
        local f = fileName(name)
        Ext.IO.SaveFile(DIR .. f .. ".json", Ext.Json.Stringify(r.outfit))
        local files = savedFiles()
        local have = false
        for _, x in ipairs(files) do if x == f then have = true end end
        if not have then
            files[#files + 1] = f
            Ext.IO.SaveFile(DIR .. "index.json", Ext.Json.Stringify({ files = files }))
        end
        status(L("Saved to %s", "Script Extender/" .. DIR .. f .. ".json"))
        refresh()
    end)
end

local function modOutfits()
    local out = {}
    for _, id in ipairs(Ext.Mod.GetLoadOrder()) do
        local m = Ext.Mod.GetMod(id)
        local dir = m and m.Info and m.Info.Directory
        if dir and dir ~= "" then
            local t = readJson("Mods/" .. dir .. "/TrueTransmog/Outfits.json", "data")
            for _, o in ipairs(t and t.outfits or {}) do
                if type(o) == "table" then out[#out + 1] = { from = m.Info.Name, outfit = o } end
            end
        end
    end
    return out
end

local function import(o)
    if type(o) ~= "table" then return status(L("Can't: that file isn't an outfit")) end
    send("Outfits", { char = W.char, op = "import", outfit = o })
end

-- a two column table: name on the left, buttons on the right
local function rows(g, id)
    local t = g:AddTable(id, 2)
    t:AddColumn("name", "WidthStretch")
    t:AddColumn("do", "WidthFixed")
    return t
end

local function fillOutfits(g)
    local o = W.outfits or { list = {} }
    g:AddSeparatorText(L("Keep my look"))
    local keep = g:AddCheckbox(L("Keep my look when I put on new gear"), o.keep == true)
    keep.OnChange = function(w) send("Outfits", { char = W.char, op = "keep", on = w.Checked }) end
    text(g, L("New gear gets the look, dye and effect you have on now, as soon as you equip it."), DIM)

    g:AddSeparatorText(L("Portrait"))
    local por = g:AddCheckbox(L("My portrait shows what I look like"), Portraits.on())
    por.OnChange = function(w)
        Portraits.set(w.Checked)
        refresh()
    end
    text(g, Portraits.crashed() and L("Turned itself off because the game crashed while drawing one.") or L("Never saved, so your real portrait is always still there."), DIM)

    if W.outfit.statue then
        g:AddSeparatorText(L("Statue"))
        local st = g:AddButton(L("Update my statue"))
        st.OnClick = function()
            if W.waiting then return end
            W.done = L("Done, your statue looks like this now.")
            send("Outfits", { char = W.char, op = "statue" })
        end
        text(g, L("Your statue from the circus gets what you're wearing now."), DIM)
    end

    g:AddSeparatorText(L("Back to normal"))
    local all = g:AddButton(W.sure and L("Really restore everything?") or L("Restore everything"))
    local tip = all:Tooltip()
    tip:AddText(L("Everything this character wears or carries gets its own look back."))
    tip:AddText(L("Their effects go away and Keep my look is turned off. Dyes stay."))
    all.OnClick = function()
        if not W.sure then
            W.sure = true
            return refresh()
        end
        W.sure = false
        send("Restore", { char = W.char, all = true })
    end

    g:AddSeparatorText(L("Saved outfits"))
    local name = g:AddInputText("##outfitname", W.outfitName)
    name.Hint = L("Name this look")
    name.ItemWidth = 260
    name.OnChange = function(w) W.outfitName = w.Text end
    local save = g:AddButton(L("Save"))
    save.SameLine = true
    save.OnClick = function() send("Outfits", { char = W.char, op = "save", name = W.outfitName }) end
    local others = {}
    for _, c in ipairs(W.chars or {}) do if c.char ~= W.char then others[#others + 1] = c end end
    if #o.list == 0 then text(g, L("No saved outfits yet."), DIM) end
    local t = rows(g, "saved")
    for i, it in ipairs(o.list) do
        local r = t:AddRow()
        r:AddCell():AddText(it.name)
        local c = r:AddCell()
        local wearB = c:AddButton(L("Wear##ow") .. i)
        wearB.OnClick = function() send("Outfits", { char = W.char, op = "wear", name = it.name }) end
        local only = c:AddButton(L("Colours##oo") .. i)
        only.SameLine = true
        only:Tooltip():AddText(L("Only its dyes and colours, on what you're wearing now."))
        only.OnClick = function() send("Outfits", { char = W.char, op = "wear", name = it.name, colors = true }) end
        local ex = c:AddButton(L("Export##oe") .. i)
        ex.SameLine = true
        ex.OnClick = function() export(it.name) end
        if #others > 0 then
            local opts = { L("Copy to...") }
            for _, x in ipairs(others) do opts[#opts + 1] = x.name end
            local to = c:AddCombo("##oc" .. i)
            to.Options = opts
            to.SelectedIndex = 0
            to.SameLine = true
            to.WidthFitPreview = true
            to.OnChange = function(w)
                local x = others[w.SelectedIndex]
                w.SelectedIndex = 0
                if x then send("Outfits", { char = W.char, op = "copy", name = it.name, to = x.char }) end
            end
        end
        local del = c:AddButton(L("Delete##od") .. i)
        del.SameLine = true
        del.OnClick = function() send("Outfits", { char = W.char, op = "delete", name = it.name }) end
    end

    g:AddSeparatorText(L("Party outfits"))
    text(g, L("Everyone you control, saved and put back on at once."), DIM)
    local pname = g:AddInputText("##partyname", W.partyName)
    pname.Hint = L("Name this party look")
    pname.ItemWidth = 260
    pname.OnChange = function(w) W.partyName = w.Text end
    local psave = g:AddButton(L("Save##party"))
    psave.SameLine = true
    psave.OnClick = function() send("Outfits", { char = W.char, op = "partySave", name = W.partyName }) end
    local pt = rows(g, "party")
    for i, it in ipairs(W.party or {}) do
        local r = pt:AddRow()
        r:AddCell():AddText(L("%s  (%d people)", it.name, it.n))
        local c = r:AddCell()
        local pw = c:AddButton(L("Wear##pw") .. i)
        pw.OnClick = function() send("Outfits", { char = W.char, op = "partyWear", name = it.name }) end
        local pd = c:AddButton(L("Delete##pd") .. i)
        pd.SameLine = true
        pd.OnClick = function() send("Outfits", { char = W.char, op = "partyDelete", name = it.name }) end
    end

    g:AddSeparatorText(L("Import"))
    text(g, L("Exported outfits go in %s. Drop a friend's file there too.", "Script Extender/" .. DIR), DIM)
    local fname = g:AddInputText("##importname", W.importName)
    fname.Hint = L("File name")
    fname.ItemWidth = 260
    fname.OnChange = function(w) W.importName = w.Text end
    local imp = g:AddButton(L("Import##file"))
    imp.SameLine = true
    imp.OnClick = function()
        local f = readJson(DIR .. W.importName:gsub("%.json$", "") .. ".json")
        if not f then return status(L("Can't: no outfit file called %s", W.importName)) end
        import(f)
    end
    local ft = rows(g, "files")
    local function offer(label, id, get)
        local r = ft:AddRow()
        r:AddCell():AddText(label)
        local b = r:AddCell():AddButton(L("Import##if") .. id)
        b.OnClick = function() import(get()) end
    end
    for i, f in ipairs(savedFiles()) do
        offer(f, "f" .. i, function() return readJson(DIR .. f .. ".json") end)
    end
    for i, m in ipairs(modOutfits()) do
        offer(L("%s  (from %s)", tostring(m.outfit.name), tostring(m.from)), "m" .. i, function() return m.outfit end)
    end
end

function fillList()
    local g = ui.list
    local cur = current()
    if W.mode == "looks" and cur and cur.locked then
        clear(g)
        ui.rows, ui.empty, W.built = {}, nil, nil
        ui.count.Label = ""
        return
    end
    -- only a new slot or tab, or the list arriving from the host, builds the rows again
    local key = W.mode == "dyes" and ("dyes|" .. #(W.dyes or {}))
        or W.mode == "fx" and "fx"
        or ("looks|" .. kind() .. "|" .. #((W.looks or {})[kind()] or {}))
    if W.built ~= key then
        clear(g)
        buildRows(g)
        W.built = key
    end
    filter()
    mark()
end

-- the parts below the tabs. Only a new tab rebuilds them, everything else just refills.
local function layout()
    clear(ui.body)
    ui.rows, ui.empty, W.built = {}, nil, nil
    if W.mode == "outfits" then
        ui.list = ui.body:AddChildWindow("outfits")
        return refresh()
    end
    local t = ui.body:AddTable("layout", 2)
    t:AddColumn("slots", "WidthFixed", 200)
    t:AddColumn("main", "WidthStretch")
    local row = t:AddRow()
    ui.side = row:AddCell():AddChildWindow("slots")
    local main = row:AddCell()
    ui.head = main:AddGroup("head")
    main:AddDummy(0, 4)
    ui.opts = main:AddGroup("opts")
    ui.colors = W.mode == "dyes" and main:AddGroup("colors") or nil
    ui.pick, ui.pickKey, ui.shown = {}, nil, {}
    main:AddSeparator()
    local search = main:AddInputText("##search", W.search)
    search.Hint = L("Search")
    search.ItemWidth = 300
    search.OnChange = function(w)
        W.search = w.Text
        if W.mode == "dyes" and #myColors() > 0 then
            ui.pickKey = nil
            fillColors()
        end
        fillList()
    end
    ui.count = main:AddText("")
    ui.count.SameLine = true
    ui.count:SetColor("Text", DIM)
    ui.list = main:AddChildWindow("list")
    refresh()
end

function refresh()
    if not W.outfit or not ui.list then return end
    W.win.Label = L("%s's wardrobe###TrueTransmogWardrobe", W.outfit.name or "")
    if W.mode == "outfits" then
        clear(ui.list)
        return fillOutfits(ui.list)
    end
    fillSide()
    fillHead()
    fillOpts()
    fillColors()
    fillList()
end

local function close()
    flush()
    stopTrying()
    if W.win then W.win.Open = false end
end

local function build()
    W.win = Lang.font(Ext.IMGUI.NewWindow(L("Wardrobe###TrueTransmogWardrobe")))
    W.win.Closeable = true
    W.win.OnClose = function()
        flush()
        stopTrying()
    end
    local vp = Ext.IMGUI.GetViewportSize()
    local wide = Lang.mine() == "English" and 1 or 1.25
    W.win:SetSize({ math.max(760, vp[1] * 0.36 * wide), math.max(640, vp[2] * 0.75) }, "Always")

    local tabs = W.win:AddTabBar("modes")
    ui.tabs = {}
    for _, m in ipairs({ { "looks", L("Looks") }, { "dyes", L("Dyes") }, { "fx", L("Effects") }, { "outfits", L("Outfits") } }) do
        local tab = tabs:AddTabItem(m[2])
        ui.tabs[m[1]] = tab
        tab.OnActivate = function()
            if W.mode == m[1] then return end
            W.sure = false
            W.mode = m[1]
            if W.mode ~= "fx" and W.slot == "me" then W.slot = "Breast" end
            layout()
        end
    end
    ui.status = W.win:AddText(" ")
    ui.status:SetColor("Text", GOLD)
    ui.body = W.win:AddGroup("body")
    layout()
end

local HIDDEN = { camp = N("It's on, but you can't see it while you're showing your camp clothes."),
    armour = N("It's on, but you can't see it while you're showing your armour."),
    helmet = N("It's on, but your helmet is set to hidden.") }

local function got(r)
    if type(r) ~= "table" then return end
    W.waiting = false
    if r.looks then W.looks = r.looks end
    if r.dyes then W.dyes = r.dyes end
    local e = W.edit
    if e and e.sent then
        W.edit, Paint.busy = nil, nil
        if r.error and e.before then Paint.item(e.item, e.before) end
        -- it's drawn again when the dye lands, have another look after that
        Ext.Timer.WaitFor(800, function() if W.win and W.win.Open and ui.colors then fillColors() end end)
    end
    -- a late reply for whoever the window showed before, clicks already go to someone else
    if r.outfit and r.outfit.char ~= W.char then return end
    if r.outfits then W.outfits = r.outfits end
    if r.party then W.party = r.party end
    if r.chars then W.chars = r.chars end
    if r.outfit then W.outfit = r.outfit end
    if r.glows then W.glows = r.glows end
    local hid = W.wore and W.outfit and W.outfit.hidden and W.outfit.hidden[W.wore]
    status(r.error and L("Can't: %s", r.error) or W.done or hid and L(HIDDEN[hid]) or "")
    W.done, W.wore = nil, nil
    local want = W.want and W.outfit and W.outfit.slots[W.want]
    if want and want.locked then
        W.slot = nil
        status(want.locked)
    end
    W.want = nil
    if W.win and W.win.Open then refresh() end
    local n = W.next
    W.next = nil
    if n and n.char == W.char and n.slot == W.slot then wear(n.look) end
end

Net.Wardrobe:SetHandler(got)

-- the wardrobe goes along when another character gets selected
local function follow()
    if not W.win or not W.win.Open then
        W.following = nil
        return
    end
    local now, n = nil, 0
    for _, e in pairs(Ext.Entity.GetAllEntitiesWithComponent("ClientControl")) do
        n = n + 1
        now = e.Uuid and e.Uuid.EntityUuid
    end
    if n == 1 and now ~= W.sel and not W.waiting and not W.edit then
        if W.sel then
            for _, x in ipairs(W.chars or {}) do
                if x.char == now and now ~= W.char then W.show(now) end
            end
        end
        W.sel = now
    end
    Ext.Timer.WaitFor(600, follow)
end

local function show(char)
    if not W.win then build() end
    if W.char and W.char ~= char then
        flush()
        stopTrying()
    end
    W.char = char
    W.win.Open = true
    W.win.Visible = true
    if not W.following then
        W.following, W.sel = true, nil
        follow()
    end
    Net.Wardrobe:RequestToServer({ char = char, looks = W.looks == nil }, got)
end

W.show = show

-- straight to one piece, for the right-click menu
function OpenWardrobe(char, slot)
    flush()
    W.slot, W.type, W.want = slot, nil, slot
    show(char)
    -- the outfits tab has no slots to show it in
    if W.mode == "outfits" then
        W.mode = "looks"
        layout()
        ui.tabs.looks.SetSelected = true
        Ext.Timer.WaitFor(200, function() ui.tabs.looks.SetSelected = false end)
    end
end

-- Escape closes the wardrobe, and the game doesn't also open its menu
Ext.Events.KeyInput:Subscribe(function(e)
    if e.Event ~= "KeyDown" or e.Repeat or tostring(e.Key) ~= "ESCAPE" then return end
    if W.win and W.win.Open then
        close()
        pcall(function() e:PreventAction() end)
    end
end)

Net.Open:SetHandler(function(data)
    if type(data) == "table" and data.char then show(data.char) end
end)

-- SE queues every click for IMGUI from the start but only plays the queue once some mod makes
-- something there. Without MCM that was our window, so old world clicks landed on looks.
Ext.IMGUI.EnableDemo(false)
