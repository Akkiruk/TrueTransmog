-- These names end up in saves. Never rename them.
local serverOnly = { Server = true, Client = false, Persistent = true }

-- on a made item: { orig = template it started as, look = look template, name = loca handle, text = story name }
Ext.Vars.RegisterUserVariable("TrueTransmog", serverOnly)
-- on a character: { list = { { name, slots } }, keep = true or nil, cur = slots it keeps,
-- waiting = { [slot] = true } for gear from a fight that doesn't have its kept look yet,
-- noWeapons = keep leaves weapons alone, oldWeapons = { [item] = kept look it still has from before that } }
Ext.Vars.RegisterUserVariable("TrueTransmog_Outfits", serverOnly)
-- on an item while a dye is only tried on: { color = what it had, or false }
Ext.Vars.RegisterUserVariable("TrueTransmog_Dye", serverOnly)
-- on an item that's off for a moment and should be on, and what it takes the place of:
-- { char, slot, old = { items } }
Ext.Vars.RegisterUserVariable("TrueTransmog_Put", serverOnly)
-- only 1.1.4 wrote this one
Ext.Vars.RegisterUserVariable("TrueTransmog_Gone", serverOnly)
Ext.Vars.RegisterModVariable(ModuleUUID, "TrueTransmog", serverOnly)
-- what's in each of our own colour presets: { list = { ["12"] = dye }, free = { 12 }, n = highest used }
Ext.Vars.RegisterModVariable(ModuleUUID, "TrueTransmog_Colors", serverOnly)
-- statuses whose glow is hidden: { [status] = the StatusEffect it had }
Ext.Vars.RegisterModVariable(ModuleUUID, "TrueTransmog_NoGlow", serverOnly)
-- gear and dyes the party has had: { tpls = { [template] = true }, dyes = { [preset] = true } }
Ext.Vars.RegisterModVariable(ModuleUUID, "TrueTransmog_Found", serverOnly)

Net = {}
for _, channelName in ipairs({ "Names", "Wardrobe", "Apply", "Restore", "Open", "Dye", "Outfits", "Preview", "Fx", "Export", "Portrait", "Colors", "Lang", "Glow", "Current" }) do
    Net[channelName] = Ext.Net.CreateChannel(ModuleUUID, "TrueTransmog_" .. channelName)
end
Lang.hello(Net.Lang)

-- other mods: Ext.ModEvents.TrueTransmog.LookChanged:Subscribe(function(e) ... end)
-- e = { character, item, slot, look, original }. item and look are nil when a cosmetic piece comes off.
Ext.RegisterModEvent("TrueTransmog", "LookChanged")

function uid(value)
    if type(value) ~= "string" or #value < 36 then return nil end
    local guid = value:sub(-36)
    if guid ~= "00000000-0000-0000-0000-000000000000" then return guid end
end

SLOTS = { "Helmet", "Breast", "Gloves", "Boots", "Cloak", "VanityBody", "VanityBoots", "Underwear",
    "Melee Main Weapon", "Melee Offhand Weapon", "Ranged Main Weapon", "Ranged Offhand Weapon", "MusicalInstrument" }

SLOT_NAMES = { Helmet = N("Helmet"), Breast = N("Chest"), Gloves = N("Gloves"), Boots = N("Boots"), Cloak = N("Cloak"),
    VanityBody = N("Camp clothes"), VanityBoots = N("Camp shoes"), Underwear = N("Underwear"),
    ["Melee Main Weapon"] = N("Main hand"), ["Melee Offhand Weapon"] = N("Off hand"),
    ["Ranged Main Weapon"] = N("Ranged"), ["Ranged Offhand Weapon"] = N("Ranged off hand"), MusicalInstrument = N("Instrument") }

-- the list of looks a slot picks from. Camp clothes share the armour lists, both hands share
-- one weapon list, and a shield in the off hand picks from shields.
KIND = { Helmet = "Helmet", Breast = "Breast", Gloves = "Gloves", Boots = "Boots", Cloak = "Cloak",
    VanityBody = "Breast", VanityBoots = "Boots", Underwear = "Underwear",
    ["Melee Main Weapon"] = "Melee", ["Melee Offhand Weapon"] = "Melee",
    ["Ranged Main Weapon"] = "Ranged", ["Ranged Offhand Weapon"] = "Ranged", MusicalInstrument = "Instrument" }
KINDS = { "Helmet", "Breast", "Gloves", "Boots", "Cloak", "Underwear", "Melee", "Ranged", "Shield", "Instrument" }

-- a plain gold ring has no visual on a body, so gear wearing its look shows nothing
HIDE = "173aad0e-0db4-4f2f-8f24-49e6898b8f90"

-- Equip picks the hand itself: a one-handed weapon goes to whichever hand is free, so the
-- old one has to come off first or the new one lands in the other hand
HANDS = { ["Melee Main Weapon"] = true, ["Melee Offhand Weapon"] = true, ["Ranged Main Weapon"] = true, ["Ranged Offhand Weapon"] = true }
-- everything in the wardrobe's Weapons group
function weaponSlot(slotName)
    return HANDS[slotName] or slotName == "MusicalInstrument"
end
-- off hand slots and the main hand that goes with them
OFF = { ["Melee Main Weapon"] = "Melee Offhand Weapon", ["Ranged Main Weapon"] = "Ranged Offhand Weapon" }
MAIN = { ["Melee Offhand Weapon"] = "Melee Main Weapon", ["Ranged Offhand Weapon"] = "Ranged Main Weapon" }

function handsOf(statsName)
    local statEntry = Ext.Stats.Get(statsName or "")
    if not statEntry or statEntry.ModifierList ~= "Weapon" then return nil end
    local props = {}
    for _, property in ipairs(statEntry["Weapon Properties"] or {}) do props[property] = true end
    return props.Twohanded and "two" or props.Versatile and "versatile" or "one"
end

-- a look gets held the way the real weapon is. A crossbow model on a hand crossbow next to
-- another hand crossbow comes out a mess, so two-handed only goes on two-handed, and the off
-- hand only takes versatile looks when the weapon there is versatile itself
local function heldAlike(slotName, realHands, lookHands)
    if (realHands == "two") ~= (lookHands == "two") then return false end
    return not (MAIN[slotName] and lookHands == "versatile" and realHands ~= "versatile")
end

-- Mods like to make a longsword out of greatsword stats, so how the model is held counts as
-- well. Either one matching is enough.
local GRIP = { Glaive = "two", Greataxe = "two", Greatclub = "two", Greatsword = "two", Halberd = "two", HeavyCrossbow = "two",
    LightCrossbow = "two", Longbow = "two", Shortbow = "two", Maul = "two", Pike = "two", Battleaxe = "versatile",
    Longsword = "versatile", Quarterstaff = "versatile", Spear = "versatile", Trident = "versatile", WarPick = "versatile",
    Warhammer = "versatile" }

function gripOf(templateId)
    local template = Ext.Template.GetTemplate(templateId or "")
    local ok, equipType = pcall(function() return Ext.StaticData.Get(tostring(template.EquipmentTypeID), "EquipmentType") end)
    return ok and equipType and equipType.Name or nil
end

-- A versatile weapon held one-handed (dual wielding, a shield) is sheathed on its type's
-- versatile bone, and daggers, maces and the rest have none. A staff with a dagger look just
-- vanished on the back. Real weapons of those types are never versatile, so only copies see this.
local function fillSheaths()
    for _, typeId in ipairs(Ext.StaticData.GetAll("EquipmentType")) do
        local equipType = Ext.StaticData.Get(typeId, "EquipmentType")
        if equipType.BoneVersatileSheathed == "NONE" and equipType.BoneMainSheathed ~= "NONE" then
            equipType.BoneVersatileSheathed = equipType.BoneMainSheathed
        end
    end
end
Ext.Events.SessionLoaded:Subscribe(fillSheaths)
Ext.Events.ResetCompleted:Subscribe(fillSheaths)

function handsFit(slotName, statsName, templateId, lookId)
    local template = Ext.Template.GetTemplate(lookId or "")
    local realHands, lookHands = handsOf(statsName), template and handsOf(template.Stats)
    if not realHands or not lookHands or heldAlike(slotName, realHands, lookHands) then return true end
    local realGrip, lookGrip = gripOf(templateId), gripOf(lookId)
    return realGrip ~= nil and lookGrip ~= nil and heldAlike(slotName, GRIP[realGrip] or "one", GRIP[lookGrip] or "one")
end

-- statuses from Stats/Generated/Data/Status_TrueTransmog.txt, looks only
FX = {
    { id = "TT_FX_Burning", name = N("Burning") },
    { id = "TT_FX_Frosted", name = N("Frosted") },
    { id = "TT_FX_Prismatic", name = N("Prismatic") },
    { id = "TT_FX_GhostBlue", name = N("Ghostly blue") },
    { id = "TT_FX_GhostRed", name = N("Ghostly red") },
    { id = "TT_FX_GhostGreen", name = N("Ghostly green") },
    { id = "TT_FX_SeeThrough", name = N("See-through") },
    { id = "TT_FX_Embers", name = N("Embers") },
    { id = "TT_FX_Starlit", name = N("Starlit") },
    { id = "TT_FX_Butterflies", name = N("Butterflies") },
    { id = "TT_FX_CrimsonGlow", name = N("Crimson glow (weapons)") },
    -- on: made for a character's bones or for a weapon, shows nothing anywhere else
    { id = "TT_FX_Bees", name = N("Bees"), on = "body" },
    { id = "TT_FX_Jellyfish", name = N("Jellyfish"), on = "body" },
    { id = "TT_FX_Spores", name = N("Spores"), on = "body" },
    { id = "TT_FX_BlissSpores", name = N("Bliss spores"), on = "body" },
    { id = "TT_FX_Bark", name = N("Bark"), on = "body" },
    { id = "TT_FX_Sparks", name = N("Sparks"), on = "body" },
    { id = "TT_FX_Lightning", name = N("Lightning"), on = "body" },
    { id = "TT_FX_Frost", name = N("Frost"), on = "body" },
    { id = "TT_FX_Agathys", name = N("Armor of Agathys"), on = "body" },
    { id = "TT_FX_Infernal", name = N("Infernal flames"), on = "body" },
    { id = "TT_FX_FlameHair", name = N("Azer flames"), on = "body" },
    { id = "TT_FX_Force", name = N("Force"), on = "body" },
    { id = "TT_FX_Heroism", name = N("Heroism"), on = "body" },
    { id = "TT_FX_Nightsong", name = N("Nightsong's blessing"), on = "body" },
    { id = "TT_FX_Harmony", name = N("Harmony"), on = "body" },
    { id = "TT_FX_Gilded", name = N("Gilded"), on = "body" },
    { id = "TT_FX_Fumes", name = N("Acid fumes"), on = "body" },
    { id = "TT_FX_Necrosis", name = N("Gale's necrosis"), on = "body" },
    { id = "TT_FX_Umbral", name = N("Umbral cloak"), on = "body" },
    { id = "TT_FX_DarkEmbrace", name = N("Dark embrace"), on = "body" },
    { id = "TT_FX_ShadowPool", name = N("Shadow underfoot"), on = "body" },
    { id = "TT_FX_DarkJusticiar", name = N("Dark Justiciar"), on = "body" },
    { id = "TT_FX_Crown", name = N("Crown of madness"), on = "body" },
    { id = "TT_FX_RageEyes", name = N("Rage"), on = "body" },
    { id = "TT_FX_TrueEyes", name = N("Eyes: truesight"), on = "body" },
    { id = "TT_FX_ArcaneEyes", name = N("Eyes: arcane"), on = "body" },
    { id = "TT_FX_IsobelEyes", name = N("Eyes: Isobel"), on = "body" },
    { id = "TT_FX_FireHands", name = N("Hands: fire"), on = "body" },
    { id = "TT_FX_ColdHands", name = N("Hands: cold"), on = "body" },
    { id = "TT_FX_LightningHands", name = N("Hands: lightning"), on = "body" },
    { id = "TT_FX_WpnFire", name = N("Fire"), on = "weapon" },
    { id = "TT_FX_WpnCold", name = N("Cold"), on = "weapon" },
    { id = "TT_FX_WpnThunder", name = N("Thunder"), on = "weapon" },
    { id = "TT_FX_WpnAcid", name = N("Acid"), on = "weapon" },
    { id = "TT_FX_WpnNecrotic", name = N("Necrotic"), on = "weapon" },
    { id = "TT_FX_WpnMagic", name = N("Magic weapon"), on = "weapon" },
    { id = "TT_FX_ButterflyStorm", name = N("Butterfly storm"), on = "body" },
    { id = "TT_FX_Insects", name = N("Insect plague"), on = "body" },
    { id = "TT_FX_Vines", name = N("Vines"), on = "body" },
    { id = "TT_FX_Air", name = N("Whirlwind"), on = "body" },
    { id = "TT_FX_FaerieFire", name = N("Faerie fire"), on = "body" },
    { id = "TT_FX_ChillShield", name = N("Fire shield (chill)"), on = "body" },
    { id = "TT_FX_WarmShield", name = N("Fire shield (warm)"), on = "body" },
    { id = "TT_FX_FlameAura", name = N("Flame aura"), on = "body" },
    { id = "TT_FX_Myrmidon", name = N("Burning rage"), on = "body" },
    { id = "TT_FX_Hellsphere", name = N("Hellsphere"), on = "body" },
    { id = "TT_FX_StaticAura", name = N("Static aura"), on = "body" },
    { id = "TT_FX_ArcaneCharge", name = N("Arcane charge"), on = "body" },
    { id = "TT_FX_Retribution", name = N("Wild magic"), on = "body" },
    { id = "TT_FX_Haste", name = N("Haste"), on = "body" },
    { id = "TT_FX_Inspiration", name = N("Bardic inspiration"), on = "body" },
    { id = "TT_FX_Bladesong", name = N("Bladesong"), on = "body" },
    { id = "TT_FX_Singing", name = N("Singing sword"), on = "body" },
    { id = "TT_FX_Shriek", name = N("Shrieking sword"), on = "body" },
    { id = "TT_FX_MirrorImage", name = N("Mirror image"), on = "body" },
    { id = "TT_FX_Trickster", name = N("Trickster's blessing"), on = "body" },
    { id = "TT_FX_GuardiansGood", name = N("Spirit guardians (radiant)"), on = "body" },
    { id = "TT_FX_GuardiansEvil", name = N("Spirit guardians (necrotic)"), on = "body" },
    { id = "TT_FX_Rampart", name = N("Rampart"), on = "body" },
    { id = "TT_FX_Terror", name = N("Aura of terror"), on = "body" },
    { id = "TT_FX_Oblivion", name = N("Vile oblivion"), on = "body" },
    { id = "TT_FX_NecroticAura", name = N("Necrotic aura"), on = "body" },
    { id = "TT_FX_GaleAura", name = N("Gale's necrotic aura"), on = "body" },
    { id = "TT_FX_Visage", name = N("Horrific visage"), on = "body" },
    { id = "TT_FX_ShadowCurse", name = N("Shadow curse"), on = "body" },
    { id = "TT_FX_Phantasm", name = N("Phantasm"), on = "body" },
    { id = "TT_FX_BaneBuff", name = N("Bane's blessing"), on = "body" },
    { id = "TT_FX_AscendedEyes", name = N("Eyes: ascended"), on = "body" },
    { id = "TT_FX_WraithEyes", name = N("Eyes: wraith"), on = "body" },
    { id = "TT_FX_WpnSacred", name = N("Sacred weapon"), on = "weapon" },
    { id = "TT_FX_WpnShillelagh", name = N("Shillelagh"), on = "weapon" },
}
FX_OK = {}
for _, effect in ipairs(FX) do FX_OK[effect.id] = effect.name end

SPELLS = {
    copy = "TrueTransmog_CopyLook",
    wardrobe = "TrueTransmog_Wardrobe",
}

