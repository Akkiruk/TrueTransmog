#!/bin/sh
# Turns the loca xml and the look copies into game formats inside src, then packs it.
# Run from Git Bash: sh build.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../src"
divine="${DIVINE:-Divine.exe}"
w() { cygpath -w "$1"; }

mod="TrueTransmog_a7e23a0a-dffe-4db0-a36a-823de9de2c0f"
# a global nothing sets is nil in game and fails quietly, catch it here
python -I "$here/../../tools/lua-globals.py" "$src/Mods/$mod/ScriptExtender/Lua"
# quest blacklist first, against the game and the mods installed right now
sh "$here/refresh_blacklist.sh" || echo "blacklist refresh failed, using the old one"
mkdir -p "$src/Localization/English" "$src/Public/$mod/RootTemplates" "$here/../ready"
"$divine" -g bg3 -a convert-loca -s "$(w "$here/TrueTransmog.xml")" -d "$(w "$src/Localization/English/TrueTransmog.loca")"
# other languages, same handles: loca/<Language>.xml
for f in "$here"/loca/*.xml; do
    [ -f "$f" ] || continue
    lang="$(basename "$f" .xml)"
    mkdir -p "$src/Localization/$lang"
    "$divine" -g bg3 -a convert-loca -s "$(w "$f")" -d "$(w "$src/Localization/$lang/TrueTransmog.loca")"
done
# Latin American Spanish is a language of its own in the game
mkdir -p "$src/Localization/LatinSpanish"
cp "$src/Localization/Spanish/TrueTransmog.loca" "$src/Localization/LatinSpanish/"
# the MCM page, from tools/translate.py
for f in "$here"/mcm/*.xml; do
    lang="$(basename "$f" .xml)"
    mkdir -p "$src/Localization/$lang"
    "$divine" -g bg3 -a convert-loca -s "$(w "$f")" -d "$(w "$src/Localization/$lang/TrueTransmogMCM.loca")"
done
# the story-safe copies of vanilla looks, made by clones.py
"$divine" -g bg3 -a convert-resource -s "$(w "$here/_merged.lsx")" -d "$(w "$src/Public/$mod/RootTemplates/_merged.lsf")"
# what portraits get drawn with, see Client/Portrait.lua
"$divine" -g bg3 -a convert-resource -s "$(w "$here/portrait.lsx")" -d "$(w "$src/Public/$mod/RootTemplates/Portrait.lsf")"
# empty colour presets for custom dyes, see Shared/Colors.lua
mkdir -p "$src/Public/$mod/Content/[PAK]_TrueTransmog"
"$divine" -g bg3 -a convert-resource -s "$(w "$here/dyes.lsx")" -d "$(w "$src/Public/$mod/Content/[PAK]_TrueTransmog/_merged.lsf")"
"$divine" -g bg3 -a create-package -c lz4 -s "$(w "$src")" -d "$(w "$here/../ready/TrueTransmog.pak")"
