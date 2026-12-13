# Spirit Master Hall Trait Filter — Lua build

Lua-only mod for Amazing Cultivation Simulator. It does not need a C# build, DLL, or ModLoaderLite dependency.

## Features

- Filter recruits by card-visible features. The selector lists the complete non-hidden feature catalogue from `NpcMgr.FeatureMgr:GetMapFeatureDefs()`, including features absent from the current recruit batch and non-Normal feature categories; current recruit IDs not found in the definitions are added using their IDs as labels. Display names come from feature definitions and `NoHair` is excluded because it is not shown on recruit cards.
- ALL mode requires every selected trait; ANY mode requires at least one.
- **No trait** matches recruits with no non-hidden, non-excluded feature entries. Unknown non-hidden feature IDs prevent a false no-trait match, even when they cannot be offered as a checkbox.
- Traits currently present in the recruit pool appear first; unavailable favorites follow at the end of that upper section, then a dashed divider separates the remaining unavailable traits. A draggable scrollbar thumb indicates position and can be dragged; clicking the track jumps to that position. Mouse-wheel scrolling remains available. The single panel has a name-only collapsed header and an expanded filter body. The header stays at the same position when toggled and can be dragged to reposition the panel. Clicking it toggles the body, and the open/closed state is saved between game sessions. The panel shows up to 12 rows and shrinks for smaller trait catalogues.
- Features absent from the current recruit batch remain visible and selectable; favorites only mark them and do not control whether they appear. Favorites are independent of filter selection; starring or unstarring a feature never changes its checkbox.
- No traits are favorited by default. Favorites are added only when the player stars them.
- Favorites are stored in `Application.persistentDataPath/SpiritMasterTraitFilter.favorites`, outside the mod folder. Panel open/closed state is stored in `Application.persistentDataPath/SpiritMasterTraitFilter.settings`.
- Press **F9** while the hall is open to write an NPC feature-ID diagnostic file to `Application.persistentDataPath/SpiritMasterTraitFilter-debug.txt`.

## Install

1. Download the repository ZIP using **Code → Download ZIP**.
2. Extract it and rename the extracted folder to `SpiritMasterTraitFilter`.
3. Place it in the game's `Mods` folder. `Info.json` must be directly inside `Mods/SpiritMasterTraitFilter`.
4. Activate **Spirit Master Hall Trait Filter** in the in-game Mod Manager and restart the game.
5. Open the Spirit Master Hall. The filter appears as one panel near the upper-right. On a clean install it starts expanded; afterwards its last open/closed state is restored.

Expected folder layout:

```text
SpiritMasterTraitFilter/
├── Info.json
├── README.md
└── Scripts/
    └── main.lua
```

## Compatibility and diagnostics

The mod uses ACS's recurring `OnStep(dt)` callback and listens for `_Event.WindowEvent` to identify the live recruitment window. The listener is registered as a bound mod method with the callback signature `function Mod:OnWindowEvent(thing, objects)`.

Recruit data comes from `Wnd_ZhaoLanWindow._shownpclist`; traits are read directly from each NPC's `FeatureList` (`FeatureList[i].Name`), with `PropertyMgr.FeatureList` and .NET collection-enumerator fallbacks. Feature labels come from `NpcMgr.FeatureMgr:GetMapFeatureDefs()`. The filter ignores definitions marked `HideInUI`, excludes the card-hidden `NoHair` entry, and treats any other non-hidden feature as evidence that the NPC is not traitless. This last rule avoids classifying an NPC as having no traits merely because one of its feature IDs is absent from the selectable normal-feature registry.

The recruit list is a FairyGUI virtual `GList` at `UIInfo.m_n355.m_n355`. The mod updates its backing NPC collection and logical `numItems` count; it does not assume each logical item has a materialized card object. The trait selector itself uses a clipped viewport with a limited number of rows per page, a draggable scrollbar thumb and mouse-wheel input. The viewport fits up to 12 rows and shrinks when the trait catalogue is smaller. Trait selection uses FairyGUI check-mode buttons with a custom-drawn square indicator; the row label is also clickable. Button captions use fixed-size text fields with centered alignment.

When the Hall reports that it is hidden, the mod restores the original NPC backing collection but does not touch the closing list's `numItems` or ScrollPane. If the same list is reused, the logical count is repaired after the Hall is shown again.

Version 0.91 added a .NET List enumerator fallback and synchronization diagnostics. Version 0.92 corrected the virtual-list assumption. Version 0.93 improves hidden-feature detection for the no-trait option, excludes `NoHair` from the card filter, bounds and clips the trait selector, and defers virtual-list count restoration until the Hall is open again. Version 0.94 expands the trait panel and viewport to use nearly the full screen height, binds each row's click handlers to its own trait ID, and logs checkbox/favorite state changes and favorite-save failures. Version 0.95 stops FairyGUI click-event propagation from the mod's hit targets and buttons so handled clicks do not bubble into parent Hall controls. Version 0.96 updates checkbox and favorite-star labels in place after clicks rather than removing and recreating the panel during FairyGUI event dispatch; it logs whether each visual update succeeded. Version 0.97 lists all non-hidden feature definitions regardless of feature type and regardless of whether a feature occurs in the current recruit batch, and adds a fallback option for unknown but non-hidden NPC feature IDs. Version 0.98 groups present traits first, keeps absent favorites at the end of that upper group, separates other absent traits with a dashed line, and adds a position scrollbar with click-to-jump support. Version 0.99 corrects the scrollbar thumb's panel-relative position, renames the visible mode choices to ALL and ANY, and opens the filter panel automatically after the first candidate scan. Version 1.00 adds touch-captured thumb dragging and centers the button labels. Version 1.01 removes the arrow buttons and sizes the panel to the current list with a 12-row maximum. Version 1.02 fixes button-caption alignment by disabling FairyGUI text auto-sizing before setting the text-field bounds, then applying centered horizontal alignment. Version 1.03 merges the collapsed control and expanded filter into one panel, persists its open/closed state, removes automatic Dragon Blood/Demon Blood favorites (including legacy auto-seeded keys), and uses FairyGUI check-mode buttons with visible square indicators for trait selection. Version 1.04 keeps the header anchored when toggling, allows the panel to be dragged by its header, and retains the dragged position while the panel is rebuilt during the current session.

The game runtime is not available in this build environment, so this release has not been live-tested. After opening the Hall, the log should show `Read NPC FeatureList for N/N recruits`. Selecting a trait should produce `Trait filter applied: mode=... selected=... visible=X/Y`. If synchronization fails, provide the latest `Recruit-list sync: ...` line. Press **F9** to write a feature-ID diagnostic file to `Application.persistentDataPath/SpiritMasterTraitFilter-debug.txt`.
