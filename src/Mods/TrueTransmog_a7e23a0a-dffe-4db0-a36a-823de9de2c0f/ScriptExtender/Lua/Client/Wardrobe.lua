-- The wardrobe: pick a slot, click a look, you're wearing it.
local wardrobe = {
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
    from = nil,      -- armour slot whose looks are listed, nil for the slot itself
    src = nil,       -- where the look is from: GAME, MODS or a mod's name, nil for any
    dyeSrc = nil,    -- same for dyes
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
local BODY_ORDER = { "Helmet", "Breast", "Gloves", "Boots", "Cloak", "Underwear" }

-- which body a race borrows visuals from when a piece has none for it. Read from the game's
-- own list, races from mods bring theirs.
local parents

local function parentOf(bodyType)
    if not parents then
        parents = {}
        local function readRaces(folder)
            local xml = Ext.IO.LoadFile("Mods/" .. folder .. "/EquipmentSettings/EquipmentRaces.lsx", "data") or ""
            for xmlNode in xml:gmatch('<node id="EquipmentRace">(.-)</node>') do
                local raceId = xmlNode:match('id="Guid"[^>]-value="([^"]+)"')
                local parent = xmlNode:match('id="DefaultParent"[^>]-value="([^"]+)"')
                if raceId then parents[raceId] = uid(parent) end
            end
        end
        readRaces("Shared")
        readRaces("SharedDev")
        for _, modId in ipairs(Ext.Mod.GetLoadOrder()) do
            local modInfo = Ext.Mod.GetMod(modId)
            if modInfo and not modInfo.Info.Directory:find("^Shared") then readRaces(modInfo.Info.Directory) end
        end
    end
    return parents[bodyType]
end

-- every race's underwear is just called Underwear
local UNDERWEAR = { Elves = "Elf", HalfOrcs = "HalfOrc", Dwarves = "Dwarf", Humans = "Human", Halflings = "Halfling", Gnomes = "Gnome",
    Tieflings = "Tiefling", Githyanki = "Githyanki", Dragonborn = "Dragonborn" }
local raceNames

local function raceOf(templateName)
    local wanted = UNDERWEAR[templateName:match("^Underwear_(%a+)") or ""]
    if not wanted then return end
    if not raceNames then
        raceNames = {}
        for _, raceId in ipairs(Ext.StaticData.GetAll("Race")) do
            local race = Ext.StaticData.Get(raceId, "Race")
            raceNames[tostring(race.Name)] = race.DisplayName:Get()
        end
    end
    return raceNames[wanted]
end

local function nameOf(templateId)
    local cached = names[templateId]
    if cached then return cached end
    local template = Ext.Template.GetTemplate(templateId)
    local handle = template and template.DisplayName and template.DisplayName.Handle and template.DisplayName.Handle.Handle
    cached = handle and Ext.Loca.GetTranslatedString(handle) or ""
    if cached == "" then cached = template and tostring(template.Name):gsub("_", " ") or templateId end
    local race = template and raceOf(tostring(template.Name))
    if race then cached = cached .. " (" .. race .. ")" end
    names[templateId] = cached
    return cached
end

local function iconOf(templateId)
    local template = Ext.Template.GetTemplate(templateId)
    return template and template.Icon ~= "" and template.Icon or nil
end

local GAME, MODS = N("Base game"), N("All mods")
local ANY_SRC = N("Base game and mods")
local VANILLA = { Gustav = true, GustavDev = true, GustavX = true, Shared = true, SharedDev = true, Honour = true }
local modNames

-- the folder the template was loaded from. A vanilla item a mod re-skins counts as the mod's.
local function srcOf(template)
    local folder = tostring(template.FileName):match("/Data/Public/([^/]+)/")
    if not folder then return N("Other") end
    if VANILLA[folder] then return GAME end
    if not modNames then
        modNames = {}
        for _, modId in ipairs(Ext.Mod.GetLoadOrder()) do
            local modInfo = Ext.Mod.GetMod(modId)
            if modInfo then modNames[modInfo.Info.Directory] = modInfo.Info.Name end
        end
    end
    return modNames[folder] or folder
end

-- armour type or weapon type, and which bodies have a visual, read once per look
local function metaOf(templateId)
    local info = meta[templateId]
    if info then return info end
    info = { bodies = {}, from = {} }
    local template = Ext.Template.GetTemplate(templateId)
    pcall(function() info.src = srcOf(template) end)
    pcall(function()
        info.stats = tostring(template.Stats)
        local statEntry = Ext.Stats.Get(info.stats)
        if statEntry.ModifierList == "Weapon" then
            -- the list mixes the weapon type with Simple/Martial in any order
            for _, proficiency in ipairs(statEntry["Proficiency Group"]) do
                proficiency = tostring(proficiency)
                if proficiency ~= "SimpleWeapons" and proficiency ~= "MartialWeapons" then info.type = proficiency break end
            end
        else
            info.type = tostring(statEntry.ArmorType or "")
        end
    end)
    pcall(function() for raceId in pairs(template.Equipment.Visuals) do info.bodies[tostring(raceId)] = true end end)
    pcall(function() for raceId, parentRace in pairs(template.Equipment.ParentRace) do info.from[tostring(raceId)] = tostring(parentRace) end end)
    if info.type == "" or info.type == "None" then info.type = nil end
    -- what it's held as, the stats of modded ones are often something else
    local statEntry = Ext.Stats.Get(info.stats or "")
    local grip = statEntry and statEntry.ModifierList == "Weapon" and gripOf(templateId)
    if grip then info.type = grip:gsub("(%l)(%u)", "%1 %2") end
    meta[templateId] = info
    return info
end

-- what the type filter can show, the game gives these in English
local _ = { N"Cloth", N"Padded", N"Leather", N"StuddedLeather", N"Hide", N"ChainShirt", N"ScaleMail", N"BreastPlate", N"HalfPlate", N"RingMail", N"ChainMail", N"Splint", N"Plate", N"Battleaxe", N"Club", N"Dagger", N"Flail", N"Glaive", N"Greataxe", N"Greatclub", N"Greatsword", N"Halberd", N"Hand Crossbow", N"Handaxe", N"Heavy Crossbow", N"Javelin", N"Light Crossbow", N"Light Hammer", N"Longbow", N"Longsword", N"Mace", N"Maul", N"Morningstar", N"Pike", N"Quarterstaff", N"Rapier", N"Scimitar", N"Shortbow", N"Shortsword", N"Sickle", N"Sling", N"Spear", N"Trident", N"War Pick", N"Warhammer", N"Dart", N"Moon Lantern" }

-- "Hide" is also the armour type, the button gets its own key
Lang.add("English", { ["Hide piece"] = "Hide" })

local function fitsBody(lookId)
    local bodyType = wardrobe.outfit and wardrobe.outfit.body
    if not bodyType then return true end
    local info = metaOf(lookId)
    -- Karlach goes through the strong tiefling to the strong human
    for _ = 1, 4 do
        if info.bodies[bodyType] then return true end
        bodyType = uid(info.from[bodyType]) or parentOf(bodyType)
        if not bodyType then break end
    end
    return false
end

local MINE = "TrueTransmog/dyes.json"

local function myDyes()
    if not wardrobe.mine then
        wardrobe.mine = {}
        local ok, parsed = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(MINE) or "") end)
        for _, preset in ipairs(ok and type(parsed) == "table" and parsed or {}) do
            if type(preset) == "table" and type(preset.name) == "string" and Colors.parse(preset.dye) then table.insert(wardrobe.mine, { name = preset.name, dye = preset.dye }) end
        end
    end
    return wardrobe.mine
end

local function saveMine()
    Ext.IO.SaveFile(MINE, Ext.Json.Stringify(wardrobe.mine))
    wardrobe.built = nil
end

local function dyeName(color)
    for _, preset in ipairs(myDyes()) do
        if preset.dye == color then return preset.name end
    end
    if Colors.parse(color) then return L("your own colours") end
    for _, preset in ipairs(wardrobe.dyes or {}) do
        if preset.color == color then return nameOf(preset.tpl) end
    end
    return L("a dye")
end

local function fxName(fxId)
    for _, effect in ipairs(FX) do if effect.id == fxId then return L(effect.name) end end
    return L("none")
end

-- BG3's gold for headings, and a faded white for the small print
local GOLD = { 0.9, 0.78, 0.55, 1 }
local DIM = { 1, 1, 1, 0.55 }
local WARN = { 1, 0.7, 0.35, 1 }

local BORROW_WARNING = N("Can look bad. A look from another slot stays where it was made to go, so a hat look on your boots sits on your head. This slot's own piece won't show, it can clip with what you wear there, and Hide Helmet only hides the helmet slot.")
local FOUND_NOTE = N("Only what your party has picked up is listed here. You can change that in True Transmog's MCM page.")
local FOUND_NONE = N("Nothing found for this slot yet.")

local function foundOnly()
    return tostring(wardrobe.listSig):find("^found") ~= nil
end

local function setStatus(message)
    if not ui.status then return end
    -- always there, or everything below jumps up and down
    ui.status.Label = (message or "") ~= "" and message or " "
end

local function addText(panel, content, textColor)
    local label = panel:AddText(content)
    -- wraps at the window's edge, other languages run longer than English
    label.TextWrapPos = 0
    if textColor then label:SetColor("Text", textColor) end
    return label
end

local function clearChildren(panel)
    for _, child in ipairs(panel.Children or {}) do child:Destroy() end
end

-- SE frees an icon's texture a few frames late, and one that's back by then still counts twice.
-- On Vulkan it loads no more after 2000 of those, every icon is empty until the game restarts.
-- So whatever has icons gets built again first, and what was there before goes after
local function childrenOf(panel)
    local children = {}
    for i, child in ipairs(panel.Children or {}) do children[i] = child end
    return children
end

local fillList, refresh

local function send(channel, data)
    if wardrobe.waiting then return end
    wardrobe.waiting = true
    setStatus(L("Changing..."))
    Net[channel]:SendToServer(data)
    -- in case the reply gets lost
    Ext.Timer.WaitFor(6000, function()
        if wardrobe.waiting then
            wardrobe.waiting = false
            wardrobe.next = nil
            if wardrobe.edit and wardrobe.edit.sent then wardrobe.edit, Paint.busy = nil, nil end
            setStatus("")
        end
    end)
end

local function current()
    if wardrobe.mode == "fx" and wardrobe.slot == "me" then return nil end
    return wardrobe.outfit and wardrobe.outfit.slots[wardrobe.slot]
end

-- weapon looks held the other way never show, the server refuses them anyway
local function fitsHands(lookId)
    local selected = current()
    if not HANDS[wardrobe.slot or ""] or not selected or not selected.stats then return true end
    return handsFit(wardrobe.slot, selected.stats, selected.orig, lookId)
end

local function currentKind()
    local selected = current()
    return selected and selected.kind or KIND[wardrobe.slot]
end

-- the list on show: an armour slot can borrow another armour slot's looks
local function listKind()
    local kind = currentKind()
    return BODY_KINDS[kind] and wardrobe.from or kind
end

local function listedLooks()
    local looks, kind = wardrobe.looks or {}, listKind()
    if kind ~= "all" then return looks[kind] or {} end
    local everything = {}
    for _, bodyKind in ipairs(BODY_ORDER) do
        for _, lookId in ipairs(looks[bodyKind] or {}) do everything[#everything + 1] = lookId end
    end
    return everything
end

-- the other armour slot a worn look was made for, nil when it's this slot's own
local function madeFor(lookId)
    local own = currentKind()
    if not BODY_KINDS[own] or not lookId or lookId == HIDE then return nil end
    local function listed(kind)
        for _, id in ipairs((wardrobe.looks or {})[kind] or {}) do
            if id == lookId then return true end
        end
    end
    if listed(own) then return nil end
    for _, kind in ipairs(BODY_ORDER) do
        if listed(kind) then return kind end
    end
end

local function wearLook(lookId)
    local selected = current()
    if not selected then return setStatus(L("Nothing worn there to change.")) end
    if selected.locked then return setStatus(selected.locked) end
    -- still busy with the last one, this one goes right after it
    if wardrobe.waiting then
        wardrobe.next = { char = wardrobe.char, slot = wardrobe.slot, look = lookId }
        return
    end
    wardrobe.wore = wardrobe.slot
    if wardrobe.tryOn then
        wardrobe.trying = true
        return send("Preview", { op = "look", char = wardrobe.char, slot = wardrobe.slot, look = lookId })
    end
    if selected.look == lookId then return end
    send("Apply", { char = wardrobe.char, slot = wardrobe.slot, look = lookId })
end

-- what the pieces have now, so it can be undone
local function remember(slots)
    local outfit = { char = wardrobe.char, slots = {} }
    for _, slotName in ipairs(slots) do
        local savedSlot = wardrobe.outfit.slots[slotName]
        if savedSlot and savedSlot.item then outfit.slots[slotName] = { item = savedSlot.item, dye = savedSlot.dye or false } end
    end
    return outfit
end

local function sendDye(data, slots)
    table.insert(wardrobe.undo, remember(slots))
    if #wardrobe.undo > 50 then table.remove(wardrobe.undo, 1) end
    wardrobe.redo = {}
    send("Dye", data)
end

local function stepHistory(fromStack, toStack)
    if wardrobe.waiting or wardrobe.edit then return end
    while #fromStack > 0 do
        local outfit = table.remove(fromStack)
        if outfit.char == wardrobe.char then
            local slots, changed = {}, false
            for slotName, saved in pairs(outfit.slots) do
                local nowSlot = wardrobe.outfit.slots[slotName]
                if nowSlot and nowSlot.item == saved.item and (nowSlot.dye or false) ~= saved.dye then
                    slots[#slots + 1] = slotName
                    changed = true
                end
            end
            if changed then
                table.insert(toStack, remember(slots))
                return send("Dye", { char = wardrobe.char, slot = slots[1], many = outfit.slots })
            end
        end
    end
    setStatus(L("Nothing left to go back to."))
end

local function applyDye(color)
    local selected = current()
    if not selected or selected.empty then return setStatus(L("Nothing worn there to dye.")) end
    if wardrobe.tryOn then
        wardrobe.dyeTry = true
        return send("Preview", { op = "dye", char = wardrobe.char, slot = wardrobe.slot, color = color })
    end
    if selected.dye == color then return end
    sendDye({ char = wardrobe.char, slot = wardrobe.slot, color = color }, { wardrobe.slot })
end

local CHANNELS = { "Cloth_Primary", "Cloth_Secondary", "Cloth_Tertiary", "Leather_Primary", "Leather_Secondary", "Leather_Tertiary",
    "Metal_Primary", "Metal_Secondary", "Metal_Tertiary", "Accent_Color", "Custom_1", "Custom_2" }
local CH_NAMES = { Accent_Color = N("Accent"), Custom_1 = N("Extra 1"), Custom_2 = N("Extra 2"),
    Cloth_Primary = N("Cloth 1"), Cloth_Secondary = N("Cloth 2"), Cloth_Tertiary = N("Cloth 3"),
    Leather_Primary = N("Leather 1"), Leather_Secondary = N("Leather 2"), Leather_Tertiary = N("Leather 3"),
    Metal_Primary = N("Metal 1"), Metal_Secondary = N("Metal 2"), Metal_Tertiary = N("Metal 3") }

local function chName(channel)
    return (channel:gsub("_", " "):gsub("(%l)(%u)", "%1 %2"):gsub("Color", "colour"))
end

-- The colour shows on you right away, the host only hears about it once you stop moving the picker.
local function flush()
    local editing = wardrobe.edit
    if not editing or editing.sent then return end
    if wardrobe.waiting then return Ext.Timer.WaitFor(150, function() if wardrobe.edit == editing then flush() end end) end
    editing.sent = true
    -- nothing left that isn't its own colour
    local plain = not editing.base
    for channel, hexColor in pairs(editing.set) do if not editing.own[channel] or Colors.hex(editing.own[channel]) ~= hexColor then plain = false end end
    local color = not plain and Colors.make(editing.base, editing.set) or nil
    if wardrobe.tryOn then
        wardrobe.dyeTry = true
        send("Preview", { op = "dye", char = editing.char, slot = editing.slot, color = color })
    else
        sendDye({ char = editing.char, slot = editing.slot, color = color }, { editing.slot })
    end
end

local function editOne(channel, hexColor)
    local selected = current()
    if not selected or selected.empty or selected.locked then return end
    local editing = wardrobe.edit
    if editing and editing.item ~= selected.item then
        if not editing.sent then return end
        editing = nil
    end
    if not editing then
        local parsed = Colors.parse(selected.dye) or { base = selected.dye, set = {} }
        local natural = Colors.natural(selected.look)
        if not selected.dye then
            for paramName, value in pairs(natural) do if Colors.dyeable(paramName) then parsed.set[paramName] = Colors.hex(value) end end
        end
        editing = { item = selected.item, char = wardrobe.char, slot = wardrobe.slot, base = parsed.base, set = parsed.set, own = natural, before = Paint.get(wardrobe.char, selected.item), n = 0 }
        wardrobe.edit = editing
    end
    Paint.busy = true
    editing.sent = false
    editing.n = editing.n + 1
    editing.set[channel] = hexColor or not editing.base and editing.own[channel] and Colors.hex(editing.own[channel]) or nil
    if hexColor then Paint.item(editing.item, { [channel] = Colors.linear(hexColor) }) end
    -- a blinking part goes back to this when it stops
    local holding = Paint.hold
    if holding and holding.item == editing.item and holding.cols[channel] then
        holding.cols[channel] = hexColor and Colors.linear(hexColor) or editing.own[channel] or holding.cols[channel]
    end
    local count = editing.n
    Ext.Timer.WaitFor(hexColor and 600 or 1, function()
        if wardrobe.edit == editing and editing.n == count then flush() end
    end)
end

-- a ticked part takes the other ticked ones along
local function editColor(channel, hexColor)
    if hexColor then wardrobe.last = hexColor end
    if not wardrobe.ticks[channel] then return editOne(channel, hexColor) end
    for picked in pairs(ui.pick) do
        if wardrobe.ticks[picked] then
            editOne(picked, hexColor)
            if hexColor then ui.pick[picked].p.Color = Colors.rgba(hexColor) end
        end
    end
end

-- ticked parts blink bright red and white on the character so you can find them
local RED, WHITE = { 1, 0, 0 }, { 1, 1, 1 }
local blinking, lit = false, false

local function unblink(keep)
    local holding = Paint.hold
    if not holding then return end
    local restore = {}
    for channel, value in pairs(holding.cols) do
        if not (keep and keep[channel]) then
            restore[channel] = value
            holding.cols[channel] = nil
        end
    end
    Paint.item(holding.item, restore)
    if not next(holding.cols) then Paint.hold = nil end
end

local function blinkStep()
    local selected = current()
    local active = {}
    if wardrobe.win and wardrobe.win.Open and wardrobe.mode == "dyes" and selected and not selected.empty and not selected.locked then
        for channel in pairs(ui.pick or {}) do
            if wardrobe.ticks[channel] then active[channel] = true end
        end
    end
    if Paint.hold and (not selected or Paint.hold.item ~= selected.item) then unblink() end
    unblink(active)
    if not next(active) then return false end
    -- remember the real colour of a part before its first flash
    Paint.hold = Paint.hold or { item = selected.item, cols = {} }
    local holding = Paint.hold
    local liveColors
    for channel in pairs(active) do
        if not holding.cols[channel] then
            liveColors = liveColors or Paint.get(wardrobe.char, selected.item) or {}
            holding.cols[channel] = liveColors[channel]
        end
    end
    lit = not lit
    local params = {}
    for channel in pairs(active) do
        if holding.cols[channel] then params[channel] = lit and RED or WHITE end
    end
    Paint.item(holding.item, params)
    return true
end

local function blink()
    local ok, again = pcall(blinkStep)
    if ok and again then return Ext.Timer.WaitFor(350, blink) end
    blinking = false
    if not ok then
        Paint.hold = nil
        Ext.Utils.PrintWarning("[TrueTransmog] " .. tostring(again))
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
        local ok, parsed = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(PALETTE) or "") end)
        for _, entry in ipairs(ok and type(parsed) == "table" and parsed or {}) do
            if type(entry) == "table" and tostring(entry.hex):match("^%x%x%x%x%x%x$") then table.insert(palette, { hex = entry.hex, name = tostring(entry.name or "") }) end
        end
    end
    return palette
end

local function effectName(fxId)
    send("Fx", { char = wardrobe.char, slot = wardrobe.slot ~= "me" and wardrobe.slot or nil, fx = fxId })
end

local function stopTrying()
    wardrobe.next = nil
    if (wardrobe.outfit and wardrobe.outfit.preview) or wardrobe.dyeTry or wardrobe.trying then
        wardrobe.dyeTry, wardrobe.trying = false, false
        Net.Preview:SendToServer({ op = "stop", char = wardrobe.char })
    end
end

local function lookName(lookId)
    return lookId == HIDE and L("Hidden") or nameOf(lookId)
end

-- what a slot offers in this tab. An empty slot can only take a look.
local function offered(slotName)
    local saved = wardrobe.outfit and wardrobe.outfit.slots[slotName]
    if not saved then return false end
    if wardrobe.mode == "looks" then return true end
    return not saved.empty
end

local function pickSlot(slotName)
    flush()
    wardrobe.slot = slotName
    wardrobe.type = nil
    wardrobe.from = nil
    refresh()
end

local function fillSide()
    local panel = ui.side
    clearChildren(panel)
    if wardrobe.slot ~= "me" and not offered(wardrobe.slot) then
        wardrobe.slot = nil
        for _, slotName in ipairs(SLOTS) do
            if offered(slotName) and not (wardrobe.mode == "looks" and wardrobe.outfit.slots[slotName].locked) then wardrobe.slot = slotName break end
        end
        if not wardrobe.slot then wardrobe.slot = wardrobe.mode == "fx" and "me" or "Breast" end
    end

    -- quest pieces still show in Looks, greyed out, so it's clear why they can't change
    local function addSideItem(label, slotName, locked)
        local selectable = panel:AddSelectable(label .. "##side" .. slotName)
        selectable.Selected = wardrobe.slot == slotName
        if locked then
            selectable:SetColor("Text", DIM)
            selectable:Tooltip():AddText(locked)
        end
        selectable.OnClick = function(widget)
            widget.Selected = wardrobe.slot == slotName
            if locked then return setStatus(locked) end
            pickSlot(slotName)
        end
    end
    local function group(title, entries)
        local anyShown = false
        for _, slotName in ipairs(entries) do if offered(slotName) then anyShown = true end end
        if not anyShown then return end
        panel:AddSeparatorText(title)
        for _, slotName in ipairs(entries) do
            if offered(slotName) then
                addSideItem(L(SLOT_NAMES[slotName]), slotName, wardrobe.mode == "looks" and wardrobe.outfit.slots[slotName].locked or nil)
            end
        end
    end
    if wardrobe.mode == "fx" then
        panel:AddSeparatorText(L("Character"))
        addSideItem(L("Whole body"), "me")
    end
    group(L("Armour"), ARMOUR)
    group(L("Weapons"), WEAPONS)
end

local function fillHead()
    local panel = ui.head
    clearChildren(panel)
    local outfit = wardrobe.outfit
    if wardrobe.mode == "fx" and wardrobe.slot == "me" then
        addText(panel, outfit.name or L("You"), GOLD)
        addText(panel, L("Effect: %s", fxName(outfit.fx)), DIM)
        addText(panel, L("Looks only. It stays through rests and saves."), DIM)
        if #(wardrobe.glows or {}) > 0 then
            panel:AddSeparatorText(L("Glow from other things"))
            addText(panel, L("Tick one to hide how it looks, what it does stays. Counts for everyone. Shows the next time it goes on, so take the item off and on again, or reload."), DIM)
            for _, glow in ipairs(wardrobe.glows) do
                local glowName = glow.name and Ext.Loca.GetTranslatedString((tostring(glow.name):gsub(";%d+$", ""))) or ""
                if glowName == "" then glowName = glow.id end
                local checkbox = panel:AddCheckbox(L("Hide: %s", glowName) .. "##glow" .. glow.id, glow.hidden == true)
                checkbox.OnChange = function(widget) send("Fx", { char = wardrobe.char, glow = glow.id, hide = widget.Checked }) end
            end
        end
        return
    end
    local selected = current()
    if not selected then
        addText(panel, L("Nothing here can change its look."), DIM)
        return
    end
    if selected.empty then
        addText(panel, L("Nothing worn"), GOLD)
        addText(panel, L("Pick a look to show one anyway. It has no stats and goes away when you equip real gear here."), DIM)
    else
        addText(panel, selected.cosmetic and lookName(selected.look) or selected.name, GOLD)
        local lookId = selected.cosmetic and L("just for looks, no stats") or selected.changed and lookName(selected.look) or L("its own")
        addText(panel, L("Look: %s     Dye: %s     Effect: %s", lookId, selected.dye and dyeName(selected.dye) or L("none"), fxName(selected.fx)), DIM)
        local otherSlot = (selected.changed or selected.cosmetic) and madeFor(selected.look)
        if otherSlot then
            addText(panel, L("That look is made for the %s slot, so that's where it shows.", L(SLOT_NAMES[otherSlot])), WARN)
        end
        if selected.look == HIDE and wardrobe.outfits and wardrobe.outfits.keep and not (wardrobe.outfits.noWeapons and weaponSlot(wardrobe.slot)) then
            addText(panel, L("Keep my look is on, so anything you put on here gets hidden too."), DIM)
        end
    end

    if outfit.preview or wardrobe.dyeTry then
        addText(panel, outfit.preview and L("Trying on %s", lookName(outfit.preview.look)) or L("Trying a dye"), GOLD)
        local keepBtn = panel:AddButton(L("Keep it"))
        keepBtn.OnClick = function()
            wardrobe.dyeTry = false
            send("Preview", { op = "keep", char = wardrobe.char })
        end
        local backBtn = panel:AddButton(L("Put it back"))
        backBtn.SameLine = true
        backBtn.OnClick = function()
            wardrobe.dyeTry = false
            send("Preview", { op = "stop", char = wardrobe.char })
        end
        return
    end
    if wardrobe.mode == "fx" then
        local scrub = panel:AddButton(L("Clear stuck effects"))
        local tooltip = scrub:Tooltip()
        tooltip:AddText(L("Takes off anything a look could have left on this piece."))
        tooltip:AddText(L("That includes Light and weapon bonds."))
        scrub.OnClick = function() send("Fx", { char = wardrobe.char, slot = wardrobe.slot, scrub = true }) end
        return
    end

    local line = false
    if wardrobe.mode == "looks" and not selected.empty and not selected.cosmetic then
        local hidden = selected.look == HIDE
        local hideBtn = panel:AddButton(hidden and L("Show again") or L("Hide piece"))
        hideBtn.OnClick = function()
            if not hidden then return send("Apply", { char = wardrobe.char, slot = wardrobe.slot, look = HIDE }) end
            if selected.prev then return send("Apply", { char = wardrobe.char, slot = wardrobe.slot, look = selected.prev }) end
            send("Restore", { char = wardrobe.char, slot = wardrobe.slot })
        end
        line = true
    end
    if selected.changed or selected.cosmetic then
        local offBtn = panel:AddButton(selected.cosmetic and L("Take it off") or L("Restore original look"))
        offBtn.SameLine = line
        offBtn.OnClick = function() send("Restore", { char = wardrobe.char, slot = wardrobe.slot }) end
        line = true
    end
    local randomBtn = panel:AddButton(L("Surprise me"))
    randomBtn.SameLine = line
    randomBtn.OnClick = function()
        if wardrobe.mode == "dyes" then
            local picked = {}
            for _, entry in ipairs(ui.rows) do if entry.dye and entry.line.Visible then picked[#picked + 1] = entry.dye end end
            if #picked > 0 then applyDye(picked[math.random(#picked)]) end
        else
            local picked = {}
            -- not the Hidden row, a surprise that takes the piece away isn't one. not the look it already
            -- has either, or a short list makes the button do nothing every few clicks
            for _, entry in ipairs(ui.rows) do
                if entry.look and not entry.always and entry.look ~= selected.look and entry.line.Visible then picked[#picked + 1] = entry.look end
            end
            if #picked > 0 then wearLook(picked[math.random(#picked)]) end
        end
    end
end

-- favourites are the player's own, for every save: template ids, dye colours and effect ids
local FAV = "TrueTransmog/favourites.json"
local favs

local function favId(entry)
    return not entry.always and (entry.look or entry.dye or entry.fx) or nil
end

local function isFav(lookId)
    if not favs then
        favs = {}
        local ok, parsed = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(FAV) or "") end)
        for _, favKey in ipairs(ok and type(parsed) == "table" and parsed or {}) do favs[favKey] = true end
    end
    return lookId ~= nil and favs[lookId] == true
end

local function toggleFav(lookId)
    favs[lookId] = not isFav(lookId) or nil
    local favList = {}
    for favKey in pairs(favs) do favList[#favList + 1] = favKey end
    table.sort(favList)
    Ext.IO.SaveFile(FAV, Ext.Json.Stringify(favList))
end

local function fromSrc(picked, source)
    if picked == MODS then return source ~= GAME end
    return not picked or source == picked
end

local dyeSrcs = {}
local function dyeSrcOf(templateId)
    if not dyeSrcs[templateId] then
        local template = Ext.Template.GetTemplate(templateId)
        dyeSrcs[templateId] = template and srcOf(template) or N("Other")
    end
    return dyeSrcs[templateId]
end

-- everything but the search and the type
local function passesFilter(lookId)
    if not fromSrc(wardrobe.src, metaOf(lookId).src) then return false end
    if wardrobe.favOnly and not isFav(lookId) then return false end
    if wardrobe.fits and BODY_KINDS[currentKind()] and not fitsBody(lookId) then return false end
    return fitsHands(lookId)
end

-- the options depend on each other, and can't be rebuilt from inside their own click
local function again()
    fillList()
    Ext.Timer.WaitFor(1, refresh)
end

-- listed: every source this list has something from, as keys
local function addSrcCombo(panel, listed, picked, onPick)
    local sources = {}
    for source in pairs(listed) do
        if source ~= GAME then sources[#sources + 1] = source end
    end
    -- a mod picked on another slot stays picked, this slot just has nothing from it
    if picked and picked ~= MODS and picked ~= GAME and not listed[picked] then sources[#sources + 1] = picked end
    if #sources == 0 and not picked then return end
    table.sort(sources, function(first, second) return first:lower() < second:lower() end)
    table.insert(sources, 1, MODS)
    table.insert(sources, 1, GAME)
    table.insert(sources, 1, ANY_SRC)
    local combo = panel:AddCombo("##src")
    local labels = {}
    for i, source in ipairs(sources) do labels[i] = L(source) end
    combo.Options = labels
    combo.SelectedIndex = 0
    combo.ItemWidth = 260
    for i, source in ipairs(sources) do if source == picked then combo.SelectedIndex = i - 1 end end
    combo.OnChange = function(widget)
        local source = sources[widget.SelectedIndex + 1]
        onPick(source ~= ANY_SRC and source or nil)
        again()
    end
    return combo
end

local function fillOpts()
    local panel = ui.opts
    clearChildren(panel)
    local selected = current()
    if wardrobe.mode ~= "fx" and (not selected or selected.locked) then return end
    local favBox = panel:AddCheckbox(L("Favourites"), wardrobe.favOnly)
    favBox:Tooltip():AddText(L("Right-click anything in the list to add or remove it."))
    favBox.OnChange = function(widget)
        wardrobe.favOnly = widget.Checked
        again()
    end
    if wardrobe.mode == "fx" then return end
    local tryBox = panel:AddCheckbox(L("Try on first"), wardrobe.tryOn)
    tryBox.SameLine = true
    tryBox.OnChange = function(widget)
        wardrobe.tryOn = widget.Checked
        if not wardrobe.tryOn then stopTrying() end
    end
    if wardrobe.mode == "dyes" then
        local listed = {}
        for _, preset in ipairs(wardrobe.dyes or {}) do listed[dyeSrcOf(preset.tpl)] = true end
        addSrcCombo(panel, listed, wardrobe.dyeSrc, function(source) wardrobe.dyeSrc = source end)
        return
    end
    if BODY_KINDS[currentKind()] and wardrobe.outfit.body then
        local fitsBox = panel:AddCheckbox(L("Only looks made for %s", wardrobe.outfit.name or L("this body")), wardrobe.fits)
        fitsBox.SameLine = true
        fitsBox.OnChange = function(widget)
            wardrobe.fits = widget.Checked
            again()
        end
    end
    local looks = listedLooks()
    local types, seenTypes = { N("Any type") }, {}
    for _, lookId in ipairs(looks) do
        local typeName = passesFilter(lookId) and metaOf(lookId).type
        if typeName and not seenTypes[typeName] then
            seenTypes[typeName] = true
            types[#types + 1] = typeName
        end
    end
    if wardrobe.type and not seenTypes[wardrobe.type] then wardrobe.type = nil end
    if #types > 2 then
        table.sort(types, function(first, second) return first == "Any type" or (second ~= "Any type" and first < second) end)
        local combo = panel:AddCombo("##type")
        local labels = {}
        for i, typeName in ipairs(types) do labels[i] = L(typeName) end
        combo.Options = labels
        combo.SelectedIndex = 0
        combo.ItemWidth = 200
        for i, typeName in ipairs(types) do if typeName == wardrobe.type then combo.SelectedIndex = i - 1 end end
        combo.OnChange = function(widget)
            local typeName = types[widget.SelectedIndex + 1]
            wardrobe.type = typeName ~= "Any type" and typeName or nil
            fillList()
        end
    end
    local listed = {}
    for _, lookId in ipairs(looks) do
        local source = fitsHands(lookId) and metaOf(lookId).src
        if source then listed[source] = true end
    end
    local srcCombo = addSrcCombo(panel, listed, wardrobe.src, function(source) wardrobe.src = source end)
    if srcCombo then srcCombo.SameLine = #types > 2 end

    -- advanced, off unless ticked: wear another armour slot's look here
    if not BODY_KINDS[currentKind()] then return end
    local borrowBox = panel:AddCheckbox(L("Other slots' looks (advanced)"), wardrobe.borrow == true)
    borrowBox:Tooltip():AddText(L(BORROW_WARNING))
    borrowBox.OnChange = function(widget)
        wardrobe.borrow = widget.Checked
        if not widget.Checked and wardrobe.from then
            wardrobe.from, wardrobe.type = nil, nil
        end
        again()
    end
    if not wardrobe.borrow then return end
    local fromCombo = panel:AddCombo("##from")
    local labels = { L("All slots") }
    fromCombo.SelectedIndex = 0
    for i, kind in ipairs(BODY_ORDER) do
        labels[i + 1] = L("%s looks", L(SLOT_NAMES[kind]))
        if kind == listKind() then fromCombo.SelectedIndex = i end
    end
    fromCombo.Options = labels
    fromCombo.ItemWidth = 200
    fromCombo.SameLine = true
    fromCombo.OnChange = function(widget)
        local kind = BODY_ORDER[widget.SelectedIndex] or "all"
        wardrobe.from = kind ~= currentKind() and kind or nil
        wardrobe.type = nil
        again()
    end
    addText(panel, L(BORROW_WARNING), WARN)
end

-- One list row: icon, then the name next to it. An icon that didn't load isn't drawn at all, and
-- then the name went next to the row above, further right each time until it was out of the
-- window. The empty dummy gives it something in its own row to go next to.
local function addEntry(panel, icon, caption, onDelete)
    local line = panel:AddGroup("##" .. caption)
    if onDelete then
        local closeBtn = line:AddButton("x##" .. caption)
        closeBtn:Tooltip():AddText(L("Delete this preset"))
        closeBtn.OnClick = onDelete
    end
    if wardrobe.icons and icon then
        line:AddDummy(0, 0)
        local ok = pcall(function() line:AddImage(icon, { 40, 40 }).SameLine = true end)
        if not ok then wardrobe.icons = false end
    end
    local tableRow = line:AddSelectable(caption)
    tableRow.SameLine = onDelete ~= nil or wardrobe.icons and icon ~= nil
    return tableRow, line
end

-- The lists are built once per slot and tab. Search and filters only hide rows and a change
-- only moves the "> " and the highlight, so the icons aren't made over and over.
local function isWearing(entry)
    if wardrobe.mode == "fx" then
        local wornFx = wardrobe.slot == "me" and wardrobe.outfit.fx or (current() or {}).fx
        return (wornFx or false) == (entry.fx or false)
    end
    local selected = current()
    if not selected then return false end
    if entry.dye == false then return not selected.dye end
    if entry.dye then return selected.dye == entry.dye end
    local preview = wardrobe.outfit.preview
    if preview and preview.slot == wardrobe.slot then return preview.look == entry.look end
    return not selected.empty and selected.look == entry.look
end

local function markRows()
    for _, entry in ipairs(ui.rows) do
        local isOn = isWearing(entry)
        entry.row.Label = (isOn and "> " or "") .. (isFav(favId(entry)) and "* " or "") .. entry.label .. "##" .. entry.id
        entry.row.Selected = isOn
    end
end

-- string.lower only does ASCII, "плащ" has to find "Плащ" too
local function foldText(input)
    return (input:lower():gsub("[\xC3-\xC5\xCE\xD0][\x80-\xBF]", function(pair)
        local codepoint = (pair:byte(1) - 0xC0) * 64 + pair:byte(2) - 0x80
        if codepoint >= 0x410 and codepoint <= 0x42F or codepoint >= 0x391 and codepoint <= 0x3A9 or codepoint >= 0xC0 and codepoint <= 0xDE and codepoint ~= 0xD7 then
            codepoint = codepoint + 0x20
        elseif codepoint >= 0x400 and codepoint <= 0x40F then
            codepoint = codepoint + 0x50
        elseif codepoint >= 0x100 and codepoint <= 0x137 or codepoint >= 0x14A and codepoint <= 0x177 then
            if codepoint % 2 == 0 then codepoint = codepoint + 1 end
        elseif codepoint >= 0x139 and codepoint <= 0x148 or codepoint >= 0x179 and codepoint <= 0x17E then
            if codepoint % 2 == 1 then codepoint = codepoint + 1 end
        else
            return pair
        end
        return string.char(0xC0 + math.floor(codepoint / 64), 0x80 + codepoint % 64)
    end))
end

local function filter()
    local query = foldText(wardrobe.search)
    local shownCount = 0
    for _, entry in ipairs(ui.rows) do
        if query ~= "" and not entry.low then entry.low = foldText(entry.label) end
        local visible = entry.always or query == "" or entry.low:find(query, 1, true) ~= nil
        if visible and entry.look and not entry.always then
            if wardrobe.type and metaOf(entry.look).type ~= wardrobe.type then visible = false end
            if visible and not passesFilter(entry.look) then visible = false end
        end
        -- your own colours aren't from any mod, they only show with nothing picked
        if entry.dye and wardrobe.dyeSrc and not (entry.tpl and fromSrc(wardrobe.dyeSrc, dyeSrcOf(entry.tpl))) then visible = false end
        if entry.on == "body" and wardrobe.slot ~= "me" or entry.on == "weapon" and not HANDS[wardrobe.slot] then
            visible = isWearing(entry)
        end
        if wardrobe.favOnly and not entry.always and not isFav(favId(entry)) then visible = false end
        entry.line.Visible = visible == true
        if visible and not entry.always then shownCount = shownCount + 1 end
    end
    if ui.empty then
        local none = wardrobe.favOnly and L("No favourites here yet. Right-click something in the list to add it.")
            or query == "" and not wardrobe.src and wardrobe.mode == "looks" and L(foundOnly() and FOUND_NONE or "No looks for this slot.") or L("Nothing matches that.")
        ui.empty.Label = shownCount > 0 and "" or none
        ui.empty.Visible = shownCount == 0
    end
    ui.count.Label = wardrobe.mode == "dyes" and L("%d dyes", shownCount) or wardrobe.mode == "fx" and L("%d effects", shownCount) or L("%d looks", shownCount)
end

-- clicking a selectable toggles its highlight by itself, so it's put straight back until
-- the host says the change is on
local function addRow(panel, icon, label, rowId, entry)
    entry.label, entry.id = label, rowId
    entry.row, entry.line = addEntry(panel, icon, label .. "##" .. rowId, entry.del)
    entry.row.OnClick = function(widget)
        widget.Selected = isWearing(entry)
        if wardrobe.mode == "fx" then effectName(entry.fx or nil)
        elseif entry.look then wearLook(entry.look)
        else applyDye(entry.dye or nil) end
    end
    entry.row.OnRightClick = function()
        local favKey = favId(entry)
        if not favKey then return end
        toggleFav(favKey)
        filter()
        markRows()
    end
    ui.rows[#ui.rows + 1] = entry
end

local function buildRows(panel)
    ui.rows, ui.empty = {}, nil
    if wardrobe.mode == "fx" then
        addRow(panel, nil, L("No effect"), "fxnone", { fx = false, always = true })
        for _, effect in ipairs(FX) do addRow(panel, nil, L(effect.name), effect.id, { fx = effect.id, on = effect.on }) end
        ui.empty = panel:AddText("")
        return
    end
    if foundOnly() and wardrobe.mode ~= "fx" then addText(panel, L(FOUND_NOTE), DIM) end
    if wardrobe.mode == "dyes" then
        addRow(panel, nil, L("No dye"), "dyenone", { dye = false, always = true })
        for i, preset in ipairs(myDyes()) do
            addRow(panel, nil, preset.name, "mine" .. i, { dye = preset.dye, del = function()
                for index, mineDye in ipairs(wardrobe.mine) do if mineDye == preset then table.remove(wardrobe.mine, index) break end end
                saveMine()
                -- not from inside the button's own click
                Ext.Timer.WaitFor(1, fillList)
            end })
        end
        local presets = {}
        for _, preset in ipairs(wardrobe.dyes or {}) do presets[#presets + 1] = preset end
        table.sort(presets, function(first, second) return nameOf(first.tpl) < nameOf(second.tpl) end)
        for _, preset in ipairs(presets) do addRow(panel, iconOf(preset.tpl), nameOf(preset.tpl), "dye" .. preset.color, { dye = preset.color, tpl = preset.tpl }) end
        ui.empty = panel:AddText("")
        return
    end
    addRow(panel, nil, L("Hidden (shows nothing)"), "lookhide", { look = HIDE, always = true })
    local looks = {}
    for _, lookId in ipairs(listedLooks()) do looks[#looks + 1] = lookId end
    table.sort(looks, function(first, second) return nameOf(first) < nameOf(second) end)
    local nameCount = {}
    for _, lookId in ipairs(looks) do
        local shownName = nameOf(lookId)
        nameCount[shownName] = (nameCount[shownName] or 0) + 1
        addRow(panel, iconOf(lookId), nameCount[shownName] > 1 and (shownName .. " (" .. nameCount[shownName] .. ")") or shownName, "look" .. lookId, { look = lookId })
    end
    ui.empty = panel:AddText("")
end

local function fillColors()
    local panel = ui.colors
    if not panel then return end
    local selected = current()
    if wardrobe.mode ~= "dyes" or not selected or selected.empty or selected.locked then
        clearChildren(panel)
        ui.pick, ui.pickKey = {}, nil
        return
    end
    if wardrobe.edit and wardrobe.edit.item == selected.item then return end
    local liveColors = Paint.get(wardrobe.char, selected.item)
    -- being redrawn, or it's the outfit that isn't on
    if not liveColors and ui.pickKey and ui.pickKey:find(selected.item, 1, true) then liveColors = {} for channel in pairs(ui.pick) do liveColors[channel] = false end end
    local wasLive = liveColors ~= nil
    if not liveColors then
        liveColors = {}
        for _, channel in ipairs(CHANNELS) do liveColors[channel] = false end
    end
    local parsed = Colors.parse(selected.dye) or { set = {} }
    local params = selected.dye and Colors.params(selected.dye) or {}
    local natural = Colors.natural(selected.look)
    local names, known = {}, {}
    for _, channel in ipairs(CHANNELS) do
        known[channel] = true
        if liveColors[channel] ~= nil then names[#names + 1] = channel end
    end
    local more = {}
    for channel in pairs(liveColors) do if not known[channel] then more[#more + 1] = channel end end
    table.sort(more)
    for _, channel in ipairs(more) do names[#names + 1] = channel end

    local cacheKey = wardrobe.char .. selected.item .. table.concat(names, ",")
    if ui.pickKey ~= cacheKey then
        clearChildren(panel)
        ui.pick, ui.pickKey = {}, cacheKey
        if #names == 0 then
            addText(panel, L("Nothing on this one can change colour."), DIM)
        else
            if not wasLive then addText(panel, L("You can't see this one right now, so these start out white."), DIM) end
            local grid = panel:AddTable("colors", 3)
            local tableRow
            for i, channel in ipairs(names) do
                if i % 3 == 1 then tableRow = grid:AddRow() end
                local cell = tableRow:AddCell()
                local tick = cell:AddCheckbox("##t" .. channel, wardrobe.ticks[channel] == true)
                tick:Tooltip():AddText(L("Ticked parts blink red and white on your character so you can find them, and change together"))
                tick.OnChange = function(widget)
                    wardrobe.ticks[channel] = widget.Checked or nil
                    startBlink()
                end
                local picker = cell:AddColorEdit(L(CH_NAMES[channel] or chName(channel)) .. "###c" .. channel)
                picker.SameLine = true
                picker.NoInputs = true
                picker.NoAlpha = true
                picker.OnChange = function(widget) editColor(channel, Colors.hexOf(widget.Color)) end
                local clearBtn = cell:AddButton("x##r" .. channel)
                clearBtn.SameLine = true
                clearBtn:Tooltip():AddText(L("Back to how it was"))
                clearBtn.OnClick = function() editColor(channel, nil) end
                ui.pick[channel] = { p = picker, x = clearBtn }
            end
            local swatches = {}
            for _, hexColor in ipairs(BASIC) do swatches[#swatches + 1] = { hex = hexColor, name = "" } end
            local basic = #swatches
            for _, saved in ipairs(myColors()) do swatches[#swatches + 1] = saved end
            local query = wardrobe.search:lower():gsub("^#", "")
            local shownCount = 0
            for i, swatch in ipairs(swatches) do
                -- the search box finds your own colours too
                if i <= basic or query == "" or swatch.hex:find(query, 1, true) or swatch.name:lower():find(query, 1, true) then
                    local swatchBtn = panel:AddButton("   ##pal" .. i)
                    local rgba = Colors.rgba(swatch.hex)
                    for _, colorKey in ipairs({ "Button", "ButtonHovered", "ButtonActive" }) do swatchBtn:SetColor(colorKey, rgba) end
                    swatchBtn.SameLine = shownCount % 19 ~= 0
                    shownCount = shownCount + 1
                    local tooltip = swatchBtn:Tooltip()
                    tooltip:AddText((swatch.name ~= "" and swatch.name .. "  " or "") .. "#" .. swatch.hex:upper())
                    if i > basic then tooltip:AddText(L("Right-click to forget it")) end
                    swatchBtn.OnClick = function()
                        wardrobe.last = swatch.hex
                        local anyPicked = false
                        for channel in pairs(ui.pick) do
                            if wardrobe.ticks[channel] then
                                anyPicked = true
                                editOne(channel, swatch.hex)
                                ui.pick[channel].p.Color = Colors.rgba(swatch.hex)
                            end
                        end
                        if not anyPicked then setStatus(L("Tick the parts that should get it first.")) end
                    end
                    if i > basic then
                        swatchBtn.OnRightClick = function()
                            for index, paletteHex in ipairs(palette) do if paletteHex == swatch then table.remove(palette, index) break end end
                            Ext.IO.SaveFile(PALETTE, Ext.Json.Stringify(palette))
                            ui.pickKey = nil
                            Ext.Timer.WaitFor(1, refresh)
                        end
                    end
                end
            end
            local undo = panel:AddButton(L("Undo"))
            undo.OnClick = function() stepHistory(wardrobe.undo, wardrobe.redo) end
            local redo = panel:AddButton(L("Redo"))
            redo.SameLine = true
            redo.OnClick = function() stepHistory(wardrobe.redo, wardrobe.undo) end
            local lock = panel:AddButton(L("Keep ticked on new gear"))
            lock.SameLine = true
            local lockTip = lock:Tooltip()
            lockTip:AddText(L("Ticked parts keep their colour when you wear something else here."))
            lockTip:AddText(L("Those get a star. Nothing ticked turns it off again."))
            lock.OnClick = function()
                local locked = {}
                for channel in pairs(ui.pick) do if wardrobe.ticks[channel] then locked[channel] = ui.shown[channel] end end
                send("Dye", { char = wardrobe.char, slot = wardrobe.slot, lock = Colors.make(nil, locked) or "tt:" })
            end
            local copy = panel:AddButton(L("Copy"))
            copy.SameLine = true
            copy.OnClick = function()
                wardrobe.copied = Colors.make(nil, ui.shown)
                setStatus(L("Copied. Go to another piece and paste."))
            end
            local paste = panel:AddButton(L("Paste"))
            paste.SameLine = true
            paste.OnClick = function()
                if not wardrobe.copied then return setStatus(L("Copy some colours first.")) end
                applyDye(wardrobe.copied)
            end
            if not HANDS[wardrobe.slot] then
                local allBtn = panel:AddButton(L("Use on all armour"))
                allBtn.SameLine = true
                allBtn:Tooltip():AddText(L("Helmet, chest, gloves, boots and cloak all get these colours."))
                allBtn.OnClick = function()
                    if not next(ui.shown) then return end
                    flush()
                    sendDye({ char = wardrobe.char, slot = wardrobe.slot, color = Colors.make(nil, ui.shown), all = true },
                        { "Helmet", "Breast", "Gloves", "Boots", "Cloak" })
                end
            end
            local nameInput = panel:AddInputText("##dyename", wardrobe.dyeName)
            nameInput.Hint = L("Name these colours")
            nameInput.ItemWidth = 220
            nameInput.OnChange = function(widget) wardrobe.dyeName = widget.Text end
            local saveBtn = panel:AddButton(L("Save as preset"))
            saveBtn.SameLine = true
            saveBtn.OnClick = function()
                local trimmed = wardrobe.dyeName:gsub("^%s+", ""):sub(1, 40):gsub("%s+$", "")
                if trimmed == "" then return setStatus(L("Give it a name first.")) end
                if not next(ui.shown) then return end
                local found
                for _, saved in ipairs(myDyes()) do if saved.name == trimmed then found = saved end end
                if not found then
                    found = { name = trimmed }
                    table.insert(wardrobe.mine, found)
                end
                found.dye = Colors.make(nil, ui.shown)
                saveMine()
                wardrobe.dyeName = ""
                nameInput.Text = ""
                fillList()
                setStatus(L("Saved. It's at the top of the list."))
            end
            local oneBtn = panel:AddButton(L("Save colour"))
            oneBtn.SameLine = true
            oneBtn:Tooltip():AddText(L("Adds the colour you picked last to your own, with that name if there is one."))
            oneBtn.OnClick = function()
                if not wardrobe.last then return setStatus(L("Pick a colour first.")) end
                for _, saved in ipairs(myColors()) do if saved.hex == wardrobe.last then return setStatus(L("That one's already there.")) end end
                if #palette >= 500 then return setStatus(L("That's 500 colours already.")) end
                local colourName = wardrobe.dyeName:gsub("^%s+", ""):sub(1, 40):gsub("%s+$", "")
                table.insert(palette, { hex = wardrobe.last, name = colourName })
                Ext.IO.SaveFile(PALETTE, Ext.Json.Stringify(palette))
                wardrobe.dyeName = ""
                ui.pickKey = nil
                Ext.Timer.WaitFor(1, refresh)
            end
        end
    end
    ui.shown = {}
    for channel, picker in pairs(ui.pick) do
        local value = params[channel] or liveColors[channel]
        local hexColor = value and Colors.hex(value)
        ui.shown[channel] = hexColor or nil
        if hexColor then picker.p.Color = Colors.rgba(hexColor) end
        local kept = wardrobe.outfit.locks and wardrobe.outfit.locks[wardrobe.slot] and wardrobe.outfit.locks[wardrobe.slot][channel]
        picker.p.Label = L(CH_NAMES[channel] or chName(channel)) .. (kept and " *" or "") .. "###c" .. channel
        picker.x.Visible = parsed.set[channel] ~= nil and (parsed.base ~= nil or not natural[channel] or Colors.hex(natural[channel]) ~= parsed.set[channel])
    end
    startBlink()
end

-- outfit files: Script Extender/TrueTransmog/Outfits/<name>.json, plus any a mod ships at
-- Mods/<its folder>/TrueTransmog/Outfits.json as { outfits = { ... } }
local DIR = "TrueTransmog/Outfits/"

local function fileName(outfitName)
    local file = outfitName:gsub("[^%w%-_ ]", ""):gsub("%s+", "_")
    -- SE can't write non-ASCII file names, a Cyrillic name came out as ".json"
    if outfitName:find("[\128-\255]") then
        local sum = 0
        for i = 1, #outfitName do sum = (sum * 31 + outfitName:byte(i)) % 1000000 end
        file = file:gsub("^_+", "")
        file = (file == "" and "outfit" or file) .. "_" .. sum
    end
    return file
end

local function readJson(path, context)
    local ok, parsed = pcall(function() return Ext.Json.Parse(Ext.IO.LoadFile(path, context) or "") end)
    return ok and type(parsed) == "table" and parsed or nil
end

local function savedFiles()
    local index = readJson(DIR .. "index.json") or {}
    return type(index.files) == "table" and index.files or {}
end

local function export(outfitName)
    Net.Export:RequestToServer({ char = wardrobe.char, name = outfitName }, function(reply)
        if type(reply) ~= "table" or not reply.outfit then return setStatus(L("Can't: that outfit is gone")) end
        local outFile = fileName(outfitName)
        Ext.IO.SaveFile(DIR .. outFile .. ".json", Ext.Json.Stringify(reply.outfit))
        local files = savedFiles()
        local exists = false
        for _, savedFile in ipairs(files) do if savedFile == outFile then exists = true end end
        if not exists then
            files[#files + 1] = outFile
            Ext.IO.SaveFile(DIR .. "index.json", Ext.Json.Stringify({ files = files }))
        end
        setStatus(L("Saved to %s", "Script Extender/" .. DIR .. outFile .. ".json"))
        refresh()
    end)
end

local function modOutfits()
    local result = {}
    for _, modId in ipairs(Ext.Mod.GetLoadOrder()) do
        local modInfo = Ext.Mod.GetMod(modId)
        local folder = modInfo and modInfo.Info and modInfo.Info.Directory
        if folder and folder ~= "" then
            local parsed = readJson("Mods/" .. folder .. "/TrueTransmog/Outfits.json", "data")
            for _, outfit in ipairs(parsed and parsed.outfits or {}) do
                if type(outfit) == "table" then result[#result + 1] = { from = modInfo.Info.Name, outfit = outfit } end
            end
        end
    end
    return result
end

local function importOutfit(outfit)
    if type(outfit) ~= "table" then return setStatus(L("Can't: that file isn't an outfit")) end
    send("Outfits", { char = wardrobe.char, op = "import", outfit = outfit })
end

-- a two column table: name on the left, buttons on the right
local function addGrid(panel, gridId)
    local grid = panel:AddTable(gridId, 2)
    grid:AddColumn("name", "WidthStretch")
    grid:AddColumn("do", "WidthFixed")
    return grid
end

local function fillOutfits(panel)
    local outfits = wardrobe.outfits or { list = {} }
    panel:AddSeparatorText(L("Keep my look"))
    local keepBox = panel:AddCheckbox(L("Keep my look when I put on new gear"), outfits.keep == true)
    keepBox.OnChange = function(widget) send("Outfits", { char = wardrobe.char, op = "keep", on = widget.Checked }) end
    addText(panel, L("New gear gets the look, dye and effect you have on now, as soon as you equip it."), DIM)
    if outfits.keep then
        local weaponBox = panel:AddCheckbox(L("Not on weapons"), outfits.noWeapons == true)
        weaponBox.OnChange = function(widget) send("Outfits", { char = wardrobe.char, op = "keepWeapons", on = not widget.Checked }) end
        addText(panel, L("New weapons, shields and instruments keep their own look. What you're holding now gets its own back when you take it off."), DIM)
    end

    panel:AddSeparatorText(L("Portrait"))
    local portraitBox = panel:AddCheckbox(L("My portrait shows what I look like"), Portraits.on())
    portraitBox.OnChange = function(widget)
        Portraits.set(widget.Checked)
        refresh()
    end
    if Portraits.on() then
        local hatBox = panel:AddCheckbox(L("With my headgear on"), Portraits.hats())
        hatBox.OnChange = function(widget) Portraits.setHats(widget.Checked) end
        addText(panel, L("Untick this if a hat or mask makes you look bald in your portrait."), DIM)
    end
    addText(panel, Portraits.crashed() and L("Turned itself off because the game crashed while drawing one.") or L("Never saved, so your real portrait is always still there."), DIM)

    if wardrobe.outfit.statue then
        panel:AddSeparatorText(L("Statue"))
        local statueBtn = panel:AddButton(L("Update my statue"))
        statueBtn.OnClick = function()
            if wardrobe.waiting then return end
            wardrobe.done = L("Done, your statue looks like this now.")
            send("Outfits", { char = wardrobe.char, op = "statue" })
        end
        addText(panel, L("Your statue from the circus gets what you're wearing now."), DIM)
    end

    panel:AddSeparatorText(L("Back to normal"))
    local restoreBtn = panel:AddButton(wardrobe.sure and L("Really restore everything?") or L("Restore everything"))
    local tooltip = restoreBtn:Tooltip()
    tooltip:AddText(L("Everything this character wears or carries gets its own look back."))
    tooltip:AddText(L("Their effects go away and Keep my look is turned off. Dyes stay."))
    restoreBtn.OnClick = function()
        if not wardrobe.sure then
            wardrobe.sure = true
            return refresh()
        end
        wardrobe.sure = false
        send("Restore", { char = wardrobe.char, all = true })
    end

    panel:AddSeparatorText(L("Saved outfits"))
    local nameInput = panel:AddInputText("##outfitname", wardrobe.outfitName)
    nameInput.Hint = L("Name this look")
    nameInput.ItemWidth = 260
    nameInput.OnChange = function(widget) wardrobe.outfitName = widget.Text end
    local saveBtn = panel:AddButton(L("Save"))
    saveBtn.SameLine = true
    saveBtn.OnClick = function() send("Outfits", { char = wardrobe.char, op = "save", name = wardrobe.outfitName }) end
    local others = {}
    for _, otherChar in ipairs(wardrobe.chars or {}) do if otherChar.char ~= wardrobe.char then others[#others + 1] = otherChar end end
    if #outfits.list == 0 then addText(panel, L("No saved outfits yet."), DIM) end
    local grid = addGrid(panel, "saved")
    for i, saved in ipairs(outfits.list) do
        local tableRow = grid:AddRow()
        tableRow:AddCell():AddText(saved.name)
        local cell = tableRow:AddCell()
        local wearB = cell:AddButton(L("Wear##ow") .. i)
        wearB.OnClick = function() send("Outfits", { char = wardrobe.char, op = "wear", name = saved.name }) end
        local colorsBtn = cell:AddButton(L("Colours##oo") .. i)
        colorsBtn.SameLine = true
        colorsBtn:Tooltip():AddText(L("Only its dyes and colours, on what you're wearing now."))
        colorsBtn.OnClick = function() send("Outfits", { char = wardrobe.char, op = "wear", name = saved.name, colors = true }) end
        local exportBtn = cell:AddButton(L("Export##oe") .. i)
        exportBtn.SameLine = true
        exportBtn.OnClick = function() export(saved.name) end
        if #others > 0 then
            local choices = { L("Copy to...") }
            for _, otherChar in ipairs(others) do choices[#choices + 1] = otherChar.name end
            local copyTo = cell:AddCombo("##oc" .. i)
            copyTo.Options = choices
            copyTo.SelectedIndex = 0
            copyTo.SameLine = true
            copyTo.WidthFitPreview = true
            copyTo.OnChange = function(widget)
                local target = others[widget.SelectedIndex]
                widget.SelectedIndex = 0
                if target then send("Outfits", { char = wardrobe.char, op = "copy", name = saved.name, to = target.char }) end
            end
        end
        local deleteBtn = cell:AddButton(L("Delete##od") .. i)
        deleteBtn.SameLine = true
        deleteBtn.OnClick = function() send("Outfits", { char = wardrobe.char, op = "delete", name = saved.name }) end
    end

    panel:AddSeparatorText(L("Party outfits"))
    addText(panel, L("Everyone you control, saved and put back on at once."), DIM)
    local pname = panel:AddInputText("##partyname", wardrobe.partyName)
    pname.Hint = L("Name this party look")
    pname.ItemWidth = 260
    pname.OnChange = function(widget) wardrobe.partyName = widget.Text end
    local psave = panel:AddButton(L("Save##party"))
    psave.SameLine = true
    psave.OnClick = function() send("Outfits", { char = wardrobe.char, op = "partySave", name = wardrobe.partyName }) end
    local partyGrid = addGrid(panel, "party")
    for i, partyOutfit in ipairs(wardrobe.party or {}) do
        local tableRow = partyGrid:AddRow()
        tableRow:AddCell():AddText(L("%s  (%d people)", partyOutfit.name, partyOutfit.n))
        local cell = tableRow:AddCell()
        local wearBtn = cell:AddButton(L("Wear##pw") .. i)
        wearBtn.OnClick = function() send("Outfits", { char = wardrobe.char, op = "partyWear", name = partyOutfit.name }) end
        local deleteBtn = cell:AddButton(L("Delete##pd") .. i)
        deleteBtn.SameLine = true
        deleteBtn.OnClick = function() send("Outfits", { char = wardrobe.char, op = "partyDelete", name = partyOutfit.name }) end
    end

    panel:AddSeparatorText(L("Import"))
    addText(panel, L("Exported outfits go in %s. Drop a friend's file there too.", "Script Extender/" .. DIR), DIM)
    local fname = panel:AddInputText("##importname", wardrobe.importName)
    fname.Hint = L("File name")
    fname.ItemWidth = 260
    fname.OnChange = function(widget) wardrobe.importName = widget.Text end
    local importBtn = panel:AddButton(L("Import##file"))
    importBtn.SameLine = true
    importBtn.OnClick = function()
        local imported = readJson(DIR .. wardrobe.importName:gsub("%.json$", "") .. ".json")
        if not imported then return setStatus(L("Can't: no outfit file called %s", wardrobe.importName)) end
        importOutfit(imported)
    end
    local fileGrid = addGrid(panel, "files")
    local function offer(label, fileId, loader)
        local tableRow = fileGrid:AddRow()
        tableRow:AddCell():AddText(label)
        local button = tableRow:AddCell():AddButton(L("Import##if") .. fileId)
        button.OnClick = function() importOutfit(loader()) end
    end
    for i, savedFile in ipairs(savedFiles()) do
        offer(savedFile, "f" .. i, function() return readJson(DIR .. savedFile .. ".json") end)
    end
    for i, modOutfit in ipairs(modOutfits()) do
        offer(L("%s  (from %s)", tostring(modOutfit.outfit.name), tostring(modOutfit.from)), "m" .. i, function() return modOutfit.outfit end)
    end
end

function fillList()
    local panel = ui.list
    local selected = current()
    if wardrobe.mode == "looks" and selected and selected.locked then
        clearChildren(panel)
        ui.rows, ui.empty, wardrobe.built = {}, nil, nil
        ui.count.Label = ""
        return
    end
    -- only a new slot or tab, or the list arriving from the host, builds the rows again
    local cacheKey = wardrobe.mode == "dyes" and ("dyes|" .. tostring(wardrobe.listSig))
        or wardrobe.mode == "fx" and "fx"
        or ("looks|" .. listKind() .. "|" .. tostring(wardrobe.listSig))
    if wardrobe.built ~= cacheKey then
        local oldRows = childrenOf(panel)
        buildRows(panel)
        for _, child in ipairs(oldRows) do child:Destroy() end
        wardrobe.built = cacheKey
    end
    filter()
    markRows()
end

-- the parts below the tabs. Only a new tab rebuilds them, everything else just refills.
local function layout()
    local oldParts = childrenOf(ui.body)
    ui.rows, ui.empty, wardrobe.built = {}, nil, nil
    if wardrobe.mode == "outfits" then
        clearChildren(ui.body)
        ui.list = ui.body:AddChildWindow("outfits")
        return refresh()
    end
    local grid = ui.body:AddTable("layout", 2)
    grid:AddColumn("slots", "WidthFixed", 200)
    grid:AddColumn("main", "WidthStretch")
    local tableRow = grid:AddRow()
    ui.side = tableRow:AddCell():AddChildWindow("slots")
    local main = tableRow:AddCell()
    ui.head = main:AddGroup("head")
    main:AddDummy(0, 4)
    ui.opts = main:AddGroup("opts")
    ui.colors = wardrobe.mode == "dyes" and main:AddGroup("colors") or nil
    ui.pick, ui.pickKey, ui.shown = {}, nil, {}
    main:AddSeparator()
    local search = main:AddInputText("##search", wardrobe.search)
    search.Hint = L("Search")
    search.ItemWidth = 300
    search.OnChange = function(widget)
        wardrobe.search = widget.Text
        if wardrobe.mode == "dyes" and #myColors() > 0 then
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
    for _, child in ipairs(oldParts) do child:Destroy() end
end

function refresh()
    if not wardrobe.outfit or not ui.list then return end
    wardrobe.win.Label = L("%s's wardrobe###TrueTransmogWardrobe", wardrobe.outfit.name or "")
    if wardrobe.mode == "outfits" then
        clearChildren(ui.list)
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
    if wardrobe.win then wardrobe.win.Open = false end
end

local function build()
    wardrobe.win = Lang.font(Ext.IMGUI.NewWindow(L("Wardrobe###TrueTransmogWardrobe")))
    wardrobe.win.Closeable = true
    wardrobe.win.OnClose = function()
        flush()
        stopTrying()
    end
    local viewport = Ext.IMGUI.GetViewportSize()
    local widthMult = Lang.mine() == "English" and 1 or 1.25
    wardrobe.win:SetSize({ math.max(760, viewport[1] * 0.36 * widthMult), math.max(640, viewport[2] * 0.75) }, "Always")

    local tabs = wardrobe.win:AddTabBar("modes")
    ui.tabs = {}
    for _, mode in ipairs({ { "looks", L("Looks") }, { "dyes", L("Dyes") }, { "fx", L("Effects") }, { "outfits", L("Outfits") } }) do
        local tab = tabs:AddTabItem(mode[2])
        ui.tabs[mode[1]] = tab
        tab.OnActivate = function()
            if wardrobe.mode == mode[1] then return end
            wardrobe.sure = false
            wardrobe.mode = mode[1]
            if wardrobe.mode ~= "fx" and wardrobe.slot == "me" then wardrobe.slot = "Breast" end
            layout()
        end
    end
    ui.status = wardrobe.win:AddText(" ")
    ui.status:SetColor("Text", GOLD)
    ui.body = wardrobe.win:AddGroup("body")
    layout()
end

local HIDDEN = { camp = N("It's on, but you can't see it while you're showing your camp clothes."),
    armour = N("It's on, but you can't see it while you're showing your armour."),
    helmet = N("It's on, but your helmet is set to hidden.") }

local function onReply(reply)
    if type(reply) ~= "table" then return end
    wardrobe.waiting = false
    if reply.looks then wardrobe.looks, wardrobe.dyes, wardrobe.listSig = reply.looks, reply.dyes, reply.listSig end
    local editing = wardrobe.edit
    if editing and editing.sent then
        wardrobe.edit, Paint.busy = nil, nil
        if reply.error and editing.before then Paint.item(editing.item, editing.before) end
        -- it's drawn again when the dye lands, have another look after that
        Ext.Timer.WaitFor(800, function() if wardrobe.win and wardrobe.win.Open and ui.colors then fillColors() end end)
    end
    -- a late reply for whoever the window showed before, clicks already go to someone else
    if reply.outfit and reply.outfit.char ~= wardrobe.char then return end
    if reply.outfits then wardrobe.outfits = reply.outfits end
    if reply.party then wardrobe.party = reply.party end
    if reply.chars then wardrobe.chars = reply.chars end
    if reply.outfit then wardrobe.outfit = reply.outfit end
    if reply.glows then wardrobe.glows = reply.glows end
    local wasHidden = wardrobe.wore and wardrobe.outfit and wardrobe.outfit.hidden and wardrobe.outfit.hidden[wardrobe.wore]
    setStatus(reply.error and L("Can't: %s", reply.error) or wardrobe.done or wasHidden and L(HIDDEN[wasHidden]) or "")
    wardrobe.done, wardrobe.wore = nil, nil
    local wanted = wardrobe.want and wardrobe.outfit and wardrobe.outfit.slots[wardrobe.want]
    if wanted and wanted.locked then
        wardrobe.slot = nil
        setStatus(wanted.locked)
    end
    wardrobe.want = nil
    if wardrobe.win and wardrobe.win.Open then refresh() end
    local nextUp = wardrobe.next
    wardrobe.next = nil
    if nextUp and nextUp.char == wardrobe.char and nextUp.slot == wardrobe.slot then wearLook(nextUp.look) end
end

Net.Wardrobe:SetHandler(onReply)

-- the wardrobe goes along when another character gets selected
local function follow()
    if not wardrobe.win or not wardrobe.win.Open then
        wardrobe.following = nil
        return
    end
    local found, count = nil, 0
    for _, entity in pairs(Ext.Entity.GetAllEntitiesWithComponent("ClientControl")) do
        count = count + 1
        found = entity.Uuid and entity.Uuid.EntityUuid
    end
    if count == 1 and found ~= wardrobe.sel and not wardrobe.waiting and not wardrobe.edit then
        if wardrobe.sel then
            for _, member in ipairs(wardrobe.chars or {}) do
                if member.char == found and found ~= wardrobe.char then wardrobe.show(found) end
            end
        end
        wardrobe.sel = found
    end
    Ext.Timer.WaitFor(600, follow)
end

local function showWindow(charGuid)
    if not wardrobe.win then build() end
    if wardrobe.char and wardrobe.char ~= charGuid then
        flush()
        stopTrying()
    end
    wardrobe.char = charGuid
    wardrobe.win.Open = true
    wardrobe.win.Visible = true
    if not wardrobe.following then
        wardrobe.following, wardrobe.sel = true, nil
        follow()
    end
    Net.Wardrobe:RequestToServer({ char = charGuid, looks = wardrobe.looks == nil, have = wardrobe.listSig }, onReply)
end

wardrobe.show = showWindow

-- straight to one piece for the right-click menu, no slot from the MCM button
function OpenWardrobe(charGuid, slotName)
    flush()
    if not slotName then return showWindow(charGuid) end
    wardrobe.slot, wardrobe.type, wardrobe.want = slotName, nil, slotName
    showWindow(charGuid)
    -- the outfits tab has no slots to show it in
    if wardrobe.mode == "outfits" then
        wardrobe.mode = "looks"
        layout()
        ui.tabs.looks.SetSelected = true
        Ext.Timer.WaitFor(200, function() ui.tabs.looks.SetSelected = false end)
    end
end

-- Escape closes the wardrobe, and the game doesn't also open its menu
Ext.Events.KeyInput:Subscribe(function(event)
    if event.Event ~= "KeyDown" or event.Repeat or tostring(event.Key) ~= "ESCAPE" then return end
    if wardrobe.win and wardrobe.win.Open then
        close()
        pcall(function() event:PreventAction() end)
    end
end)

Net.Open:SetHandler(function(data)
    if type(data) == "table" and data.char then showWindow(data.char) end
end)

-- SE queues every click for IMGUI from the start but only plays the queue once some mod makes
-- something there. Without MCM that was our window, so old world clicks landed on looks.
Ext.IMGUI.EnableDemo(false)
