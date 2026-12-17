-- "Wardrobe" in the right-click menu of worn gear, so it doesn't all hang on the hotbar button.
-- The game fills that menu from a plain list on the player, our line goes on the end of it.
if not (Ext.UI and Ext.UI.Defer and Ext.UI.RegisterType) then return end

local SLOT = { Helmet = "Helmet", Breast = "Breast", Gloves = "Gloves", Boots = "Boots", Cloak = "Cloak",
    Underwear = "Underwear", VanityBody = "VanityBody", VanityBoots = "VanityBoots", MusicalInstrument = "MusicalInstrument",
    MeleeMainHand = "Melee Main Weapon", MeleeOffHand = "Melee Offhand Weapon",
    RangedMainHand = "Ranged Main Weapon", RangedOffHand = "Ranged Offhand Weapon" }

-- far past anything the game hands out, it ignores ids it doesn't know
local ID = 9999

local registered = false
local hook      -- the click handler of the last menu
local round = 0

local function openMenu()
    local layers = Ext.UI.GetRoot().VisualParent.VisualParent
    for i = 1, layers.VisualChildrenCount do
        local layer = layers:VisualChild(i)
        if layer.Type == "PopupLayer" then
            for j = 1, layer.VisualChildrenCount do
                local popup = layer:VisualChild(j)
                local menu = popup.VisualChildrenCount > 0 and popup:VisualChild(1)
                if menu and menu.Type == "ls.ContextMenu" and menu:GetProperty("IsOpen") then return menu end
            end
        end
    end
end

local function lineOf(uiNode)
    for i = 1, uiNode.VisualChildrenCount do
        local child = uiNode:VisualChild(i)
        if child.Type == "ls.ContextMenuItem" then
            if child:GetProperty("DataContext").ActionId == ID then return child end
        else
            local found = lineOf(child)
            if found then return found end
        end
    end
end

local function addLines(entries)
    if not registered then
        Ext.UI.RegisterType("TrueTransmog_MenuLine", {
            Header = { Type = "String" }, ActionId = { Type = "UInt32" }, EncumbranceStateWarning = { Type = "String" },
            IsEnabled = { Type = "Bool" }, IsLegal = { Type = "Bool" }, IsTitle = { Type = "Bool" }, IsIndented = { Type = "Bool" },
        })
        registered = true
    end
    local line = Ext.UI.Instantiate("se::TrueTransmog_MenuLine")
    line.Header = L("Wardrobe")
    line.ActionId = ID
    line.EncumbranceStateWarning = "None"
    line.IsEnabled = true
    line.IsLegal = true
    entries[#entries + 1] = line
end

local function inCombat(charGuid)
    local entity = Ext.Entity.Get(charGuid)
    local participant = entity and entity.CombatParticipant
    return participant and participant.CombatHandle ~= nil
end

-- returns true once there's nothing left to do
local function tryAdd()
    local menu = openMenu()
    local wornSlot = menu and menu:GetProperty("DataContext")
    if not wornSlot then return false end
    if wornSlot.Type ~= "ls.VMEquipmentSlot" then return true end
    local slotName, owner = SLOT[tostring(wornSlot.SlotType)], wornSlot.Item and wornSlot.Item.EquippedBy
    if not slotName or not owner or inCombat(owner.EntityUUID) then return true end
    local charGuid = owner.EntityUUID

    -- every screen points at the same player, and the menu won't hand over its list itself
    local menuRows = Ext.UI.GetRoot():Find("ContentRoot"):VisualChild(1).DataContext.CurrentPlayer.TargetActions
    if #menuRows == 0 then return false end
    if menuRows[#menuRows].ActionId ~= ID then
        addLines(menuRows)
        return false
    end
    local line = lineOf(menu)
    if not line then return false end
    if hook then line:Unsubscribe(hook) end
    hook = line:Subscribe("PreviewMouseLeftButtonUp", function()
        Ext.Timer.WaitFor(50, function() OpenWardrobe(charGuid, slotName) end)
    end)
    return true
end

-- the menu takes a few frames to open and fill
local function watch(mine, remaining)
    Ext.UI.Defer(function()
        if mine ~= round then return end
        local ok, added = pcall(tryAdd)
        if not ok then return Ext.Utils.PrintWarning("[TrueTransmog] right-click menu: " .. tostring(added)) end
        if not added and remaining > 0 then watch(mine, remaining - 1) end
    end)
end

Ext.Events.MouseButtonInput:Subscribe(function(event)
    if event.Button ~= 3 or event.Pressed then return end
    round = round + 1
    watch(round, 30)
end)
