# True Transmog

Source for True Transmog, a Baldur's Gate 3 mod: https://www.nexusmods.com/baldursgate3/mods/27025

Transmog that keeps the real item. The gear keeps its own stats, name, rarity and tooltip, only the look changes. Needs Script Extender.

`src` is the mod as it goes in the pak. The Lua is under `src/Mods/TrueTransmog_.../ScriptExtender/Lua`.

`data` has what gets turned into game files at build time (loca xml, the look copies, portrait and dye templates) plus the scripts that make them. `data/build.sh` converts those and packs everything with LSLib's Divine, set `DIVINE` to your Divine.exe. Run it from Git Bash.

MIT licensed, see LICENSE. If you want to use something from here in your own mod, go for it no need to ask.
