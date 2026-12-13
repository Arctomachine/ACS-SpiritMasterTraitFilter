# Spirit Master Hall Trait Filter — Lua build

This version uses ACS's built-in Lua mod loader and FairyGUI. It contains no C# project or DLL, so there is no compilation step and no ModLoaderLite dependency.

## Features

- Filters Spirit Master Hall recruits by the nine traits shown in the reference UI: No trait, Withdrawn, Pessimist, Light sleeper, Troubled, Dragon blood, Demon blood, Warrior, and Dark dweller.
- AND mode requires every selected trait; OR mode requires at least one selected trait.
- The recruit list is filtered by hiding non-matching recruit cards. The mod restores the original card visibility and positions when the hall closes.
- Availability is based on recruits that are currently visible through the game's own filters. Unavailable traits are dimmed. A favorite remains selectable even when currently absent.
- Dragon blood and Demon blood are favorited on first launch.
- Favorite state is stored in `Application.persistentDataPath/SpiritMasterTraitFilter.favorites`, outside the mod folder.
- Press **F9** while the Spirit Master Hall is open to write a card-text diagnostic file to `Application.persistentDataPath/SpiritMasterTraitFilter-debug.txt`.

## Install

1. On the repository page, choose **Code → Download ZIP**.
2. Extract the ZIP. Rename the extracted top-level folder to `SpiritMasterTraitFilter`.
3. Move that folder into the game's `Mods` folder. The `Info.json` file should be directly inside `Mods/SpiritMasterTraitFilter`.
4. Activate **Spirit Master Hall Trait Filter** in the in-game Mod Manager, restart the game, and open the Spirit Master Hall.
5. Use the **Traits filter** control near the upper-right of the screen.

There is no build script, Visual Studio project, DLL, or separate loader requirement.

## Compatibility notes

The recurring check runs through ACS's `OnStep(dt)` mod callback (the earlier prototype used `OnRender`, which was not the reliable ACS lifecycle hook). This Lua build uses the known recruitment window type `XiaWorld.UI.InGame.Wnd_ZhaoLanWindow`, its `_shownpclist` field, and the nested recruit list at `UIInfo.m_n355.m_n355`. These names are used by the community's `SkillLevelInRecruitment` patch for ACS. See:

- https://github.com/iguanacore/iguana_acs_functions/blob/main/source/iguana_acs_functions/SkillLevelInRecruitment.cs
- https://github.com/iguanacore/acs-modding-guide-iguana/blob/main/information/Harmony_Patching.md

The game runtime was not available in this environment, so this package has not been exercised in-game. The Lua and FairyGUI bindings are based on established ACS mod patterns, but the overlay placement and card text parsing still need a live check against your exact game build. The game log should now show `OnStep callback is running` after the mod loads and `Spirit Master Hall detected` when the hall opens. If the button is still missing, send the game log lines containing `[SpiritMasterTraitFilter]`; they will show whether the callback, window lookup, or UI root failed. If the button appears but trait matching is wrong, press F9 and provide the generated debug file.

## Folder layout

```text
SpiritMasterTraitFilter/
├── Info.json
├── README.md
└── Scripts/
    └── main.lua
```
