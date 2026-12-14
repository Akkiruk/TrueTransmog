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

local function lineOf(node)
    for i = 1, node.VisualChildrenCount do
        local kid = node:VisualChild(i)
        if kid.Type == "ls.ContextMenuItem" then
            if kid:GetProperty("DataContext").ActionId == ID then return kid end
        else
            local found = lineOf(kid)
            if found then return found end
        end
    end
end

local function add(list)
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
    list[#list + 1] = line
end

local function inCombat(char)
    local e = Ext.Entity.Get(char)
    local part = e and e.CombatParticipant
    return part and part.CombatHandle ~= nil
end

-- returns true once there's nothing left to do
local function tryAdd()
    local menu = openMenu()
    local worn = menu and menu:GetProperty("DataContext")
    if not worn then return false end
    if worn.Type ~= "ls.VMEquipmentSlot" then return true end
    local slot, owner = SLOT[tostring(worn.SlotType)], worn.Item and worn.Item.EquippedBy
    if not slot or not owner or inCombat(owner.EntityUUID) then return true end
    local char = owner.EntityUUID

    -- every screen points at the same player, and the menu won't hand over its list itself
    local list = Ext.UI.GetRoot():Find("ContentRoot"):VisualChild(1).DataContext.CurrentPlayer.TargetActions
    if #list == 0 then return false end
    if list[#list].ActionId ~= ID then
        add(list)
        return false
    end
    local line = lineOf(menu)
    if not line then return false end
    if hook then line:Unsubscribe(hook) end
    hook = line:Subscribe("PreviewMouseLeftButtonUp", function()
        Ext.Timer.WaitFor(50, function() OpenWardrobe(char, slot) end)
    end)
    return true
end

-- the menu takes a few frames to open and fill
local function watch(mine, left)
    Ext.UI.Defer(function()
        if mine ~= round then return end
        local ok, done = pcall(tryAdd)
        if not ok then return Ext.Utils.PrintWarning("[TrueTransmog] right-click menu: " .. tostring(done)) end
        if not done and left > 0 then watch(mine, left - 1) end
    end)
end

Ext.Events.MouseButtonInput:Subscribe(function(e)
    if e.Button ~= 3 or e.Pressed then return end
    round = round + 1
    watch(round, 30)
end)
