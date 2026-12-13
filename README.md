# Spirit Master Hall Trait Filter — Lua build

Lua-only mod for Amazing Cultivation Simulator. It does not need a C# build, DLL, or ModLoaderLite dependency.

## Features

- Filter recruits by normal features actually present in the current recruit pool. The filter options and their display names are read from `NpcMgr.FeatureMgr:GetMapFeatureDefs()` and each recruit's `Npc.FeatureList` (with `PropertyMgr.FeatureList` as a fallback); there is no built-in fixed feature catalogue.
- AND mode requires every selected trait; OR mode requires at least one.
- Non-matching recruit cards are hidden. Their original visibility and positions are restored when the hall closes.
- Features not present among current recruits are omitted unless selected or favorited, in which case they remain visible and selectable. Favorites are independent of filter selection; starring or unstarring a feature never changes its checkbox.
- Dragon blood and Demon blood are favorited on first launch.
- Favorites are stored in `Application.persistentDataPath/SpiritMasterTraitFilter.favorites`, outside the mod folder.
- Press **F9** while the hall is open to write an NPC feature-ID diagnostic file to `Application.persistentDataPath/SpiritMasterTraitFilter-debug.txt`.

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

The mod uses ACS's recurring `OnStep(dt)` callback. It listens for `_Event.WindowEvent` to identify the live recruitment window. The listener is registered as a bound mod method; the callback signature follows the ACS pattern `function Mod:OnWindowEvent(thing, objects)`. Version 0.5 corrected an argument-offset bug in the event handler. Version 0.6 routes trait checkbox and favorite-star clicks through transparent FairyGUI `GGraph` hit targets, matching the event mechanism used by the working mode buttons instead of relying on `GTextField.onClick`. Version 0.7 makes every trait checkbox selectable regardless of current availability. Version 0.8 began reading feature IDs from each candidate NPC's `PropertyMgr.FeatureList`. Version 0.9 removes the fixed feature-name/key mapping entirely: it reads the normal feature registry from `NpcMgr.FeatureMgr:GetMapFeatureDefs()`, uses each definition's `DisplayName`, and builds checkbox entries from the actual feature IDs present on candidates.

Recruit data comes from `_shownpclist`, and traits are read directly from each NPC's `FeatureList` (`FeatureList[i].Name`), with `PropertyMgr.FeatureList` and collection-enumerator fallbacks, not inferred from card text. The filter checkboxes are populated from normal feature IDs found on current candidates, with favorites and selected filters retained when those definitions are absent from the current pool. The two default favorites from older versions (Dragon blood and Demon blood) are migrated by display name. The FairyGUI list comes from `UIInfo.m_n355.m_n355`; because it is virtual, the mod does not enumerate its child cards. The virtual-list update follows the documented FairyGUI data-source workflow and the ACS pattern used by community recruitment mods, including [SkillLevelInRecruitment](https://github.com/iguanacore/iguana_acs_functions/blob/main/source/iguana_acs_functions/SkillLevelInRecruitment.cs).

Version 0.91 added a .NET List enumerator fallback and detailed recruitment synchronization diagnostics. Version 0.92 fixes the virtual-list assumption: FairyGUI `numItems` is the logical data count while `numChildren` is only the number of materialized viewport cards. The mod now filters the underlying `_shownpclist` data, updates `GList.numItems`, and calls `RefreshVirtualList()`; it no longer assumes that every logical item has a live child object. It retains a source snapshot so clearing the filter or closing the hall restores the full candidate list. The runtime game is not available in this build environment, so this release has not been live-tested. After opening the hall, the log should show:

- `Registered ACS WindowEvent listener.`
- `WindowEvent callback received its first invocation.`
- `Detected Spirit Master Hall through WindowEvent`
- `Spirit Master Hall detected; preparing the filter control.`
- A successful recruit-list sync should produce `Read NPC FeatureList for N/N recruits. Feature IDs: ...`.
- Selecting a trait should produce `Trait filter applied: mode=... selected=... visible=X/Y`, with X/Y showing filtered candidates versus the source pool.
- If synchronization fails, provide the latest `Recruit-list sync: ...` line together with the checkbox result.
- After the first checkbox or star interaction: `First trait control click received: ...`.

If the hall's window class is named differently on your game build, the mod logs up to twelve other window names. If the button appears but trait options are not populated, the new sync diagnostic identifies which collection or UI binding is missing. Press F9 to write a debug file when records have been created.
