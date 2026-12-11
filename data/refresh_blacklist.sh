#!/bin/sh
# Rebuilds Server/Blacklist.lua from the quest scripts of the game and every installed mod.
# build.sh runs this first, so each build checks against whatever is installed right now.
# Quest scripts come from tools/pull_goals.sh, shared with the Smart Bags build.
# The armour list comes from the game: True Transmog writes it on load when DevBridge is on.
here="$(cd "$(dirname "$0")" && pwd)"
se="$LOCALAPPDATA/Larian Studios/Baldur's Gate 3/Script Extender"
w() { cygpath -w "$1"; }

armour="$se/TrueTransmog/armour_templates.txt"
[ -f "$armour" ] || armour="$se/DevBridge/look_tags.txt"
if [ ! -f "$armour" ]; then
    echo "blacklist: no armour list yet, load a save with DevBridge on once. Keeping the old one."
    exit 0
fi

cache="$(sh "$here/../../tools/pull_goals.sh")"

before=$(grep -c '^    \["' "$here/../src/Mods/"*/ScriptExtender/Lua/Server/Blacklist.lua 2>/dev/null)
python -I "$here/blacklist.py" "$(w "$armour")" "$(w "$cache")" "$(w "$here/..")"
python -I "$here/story_refs.py" "$(w "$cache")" "$(w "$here/..")"
after=$(grep -c '^    \["' "$here/../src/Mods/"*/ScriptExtender/Lua/Server/Blacklist.lua)
echo "blacklist: $before -> $after (armour list from $(basename "$armour"))"
