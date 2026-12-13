# Spirit Master Hall Trait Filter — Lua build

This is a Lua-only mod for Amazing Cultivation Simulator. It does not need a C# build, DLL, or ModLoaderLite dependency.

## Features

- Filter Spirit Master Hall recruits by the nine visible traits: No trait, Withdrawn, Pessimist, Light sleeper, Troubled, Dragon blood, Demon blood, Warrior, and Dark dweller.
- AND mode requires every selected trait; OR mode requires at least one.
- Non-matching recruit cards are hidden. Their original visibility and positions are restored when the hall closes.
- Unavailable traits are dimmed. Favorites remain selectable even when currently absent.
- Dragon blood and Demon blood are favorited on first launch.
- Favorites are stored in `Application.persistentDataPath/SpiritMasterTraitFilter.favorites`, outside the mod folder.
- Press **F9** while the hall is open to write a card-text diagnostic file to `Application.persistentDataPath/SpiritMasterTraitFilter-debug.txt`.

## Install

1. Download the repository ZIP using **Code → Download ZIP**.
2. Extract it and rename the extracted folder to `SpiritMasterTraitFilter`.
3. Place it in the game's `Mods` folder. `Info.json` must be directly inside `Mods/SpiritMasterTraitFilter`.
4. Activate **Spirit Master Hall Trait Filter** in the in-game Mod Manager and restart the game.
5. Open the Spirit Master Hall. The **Traits filter** control should appear near the upper-right of the screen.

Expected folder layout:

```text
SpiritMasterTraitFilter/
├── Info.json
├── README.md
└── Scripts/
    └── main.lua
```

## Compatibility and diagnostics

The mod uses ACS's recurring `OnStep(dt)` callback. It detects the recruitment window from ACS's `_Event.WindowEvent` notification and the live window object's runtime name, rather than assuming a fixed `CS` namespace for `Wnd_ZhaoLanWindow`. This avoids the namespace/type-lookup failure observed on some game builds. Private access is attempted only after the actual recruitment-window instance is received.

The recruitment data still depends on the game's `_shownpclist` field and the FairyGUI list at `UIInfo.m_n355.m_n355`. The UI is based on the ACS modding patterns used by the community recruitment mods, including [SkillLevelInRecruitment](https://github.com/iguanacore/iguana_acs_functions/blob/main/source/iguana_acs_functions/SkillLevelInRecruitment.cs).

The runtime game is not available in this build environment, so this release has not been live-tested. After opening the hall, the game log should show:

- `Registered ACS WindowEvent listener.`
- `Detected Spirit Master Hall through WindowEvent`
- `Spirit Master Hall detected; preparing the filter control.`

If the specific window name differs in your game build, the mod logs a sample of other WindowEvent names. Send the log lines containing `[SpiritMasterTraitFilter]` so the target can be adjusted. If the button appears but trait matching is wrong, press F9 and provide the generated debug file.
