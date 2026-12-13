# Spirit Master Hall Trait Filter — project context

> Maintenance note: read this file before changing code. It is the technical hand-off for future development sessions. Inspect only the modules relevant to the task unless the change affects module boundaries or shared contracts. When code changes alter architecture, runtime integration, filtering behavior, persistence, UI behavior, configuration, or troubleshooting, update this file in the same change.

## Project identity

- **Game:** Amazing Cultivation Simulator (ACS), game version metadata currently targets 1.177.
- **Current mod version:** 1.06.
- **Mod name:** `SpiritMasterTraitFilter`.
- **Author:** Carryonnaire.
- **Display name:** Spirit Master Hall Trait Filter / 灵官殿特质筛选.
- **Implementation:** Lua-only, using the game's xLua/FairyGUI environment. No C# project, DLL, Harmony dependency, or ModLoaderLite dependency is required.
- **Repository:** `Arctomachine/ACS-SpiritMasterTraitFilter`.
- **Entry point:** `Scripts/main.lua`.
- **User settings are outside the mod directory** under `Application.persistentDataPath`, so updates do not overwrite them.

## Purpose and user-visible behavior

The mod filters the candidate recruits shown in the Spirit Master Hall by their recruit-card traits.

- Trait matching supports **ALL** (internal mode `AND`) and **ANY** (internal mode `OR`).
- **No trait** matches a recruit with no non-hidden, non-excluded entry in its NPC feature list.
- The selector includes the full non-hidden feature catalogue, not only traits present in the current recruit batch. Unknown non-hidden IDs seen on candidates are added as fallback options labelled with their IDs.
- The list puts currently available traits first, then unavailable favorited traits, then a dashed divider, then the remaining unavailable traits. Favorites and checkbox selection are independent.
- Traits are selected through FairyGUI check-mode buttons with a custom square indicator. The row label is also clickable; the star control toggles favorites.
- The panel is one draggable, collapsible panel. Clicking its header opens/closes the body without moving the header. Dragging the header moves the panel; it is constrained to the screen. The current position is preserved when the panel is rebuilt during the same session.
- Open/closed preference is saved between sessions. A clean install defaults to expanded.
- The panel displays up to 12 trait rows and shrinks for smaller catalogues. Scrolling supports a draggable thumb, track click-to-jump, and mouse wheel.
- F9 writes a diagnostic feature-ID dump to `SpiritMasterTraitFilter-debug.txt`.

## Repository layout and module responsibilities

```text
Info.json
README.md
CONTEXT.md
AGENTS.md
Scripts/
  main.lua
  SpiritMasterTraitFilter/
    core.lua
    traits.lua
    persistence.lua
    recruitment.lua
    ui.lua
    lifecycle.lua
```

### `Scripts/main.lua`

Small bootstrap only. ACS executes this script through a virtual xLua chunk (the observed chunk name is `[string "SpiritMasterTraitFilter"]`), so `debug.getinfo()` does not provide a real filesystem path. Do not derive `package.path` from the chunk name and do not use `require` for this mod's sibling modules.

The bootstrap resolves the installed mod directory with `CS.ModsMgr.Instance:FindMod("SpiritMasterTraitFilter", nil, true).Path`, appends `Scripts`, reads each module with `CS.System.IO.File.ReadAllText`, compiles it with `loadstring` (or `load` when that is the exposed Lua function), and calls the returned initializer. The module namespace is deliberately unique to avoid collisions in the game's shared Lua environment. Every module returns an initializer function that receives the same `app` table. This is the verified ACS-oriented file-loading strategy for this project; do not revert to `require` unless the actual game Lua loader/searcher configuration has been confirmed.

### `core.lua`

Owns constants, the shared mutable `state` table, mod object creation, logging, protected member access, and primitive conversion helpers. It exports these through `app`:
`mod`, `state`, `NO_TRAIT`, `CARD_FILTER_EXCLUDED_FEATURES`, `logInfo`, `logWarning`, `safeGet`, `safeSet`, `safeCall`, `isTrueValue`.

### `traits.lua`

Owns feature-definition enumeration and candidate feature extraction. It exports `loadFeatureRegistry` and `detectTraits`.

- Definitions are read from `NpcMgr.FeatureMgr:GetMapFeatureDefs()`.
- Enumeration tries Lua `pairs` and also the .NET dictionary enumerator, merging results without duplicate IDs.
- Definitions marked `HideInUI` and the explicit card-specific exception `NoHair` are excluded from selectable traits.
- Candidate features are read from `npc.FeatureList`, with `npc.PropertyMgr.FeatureList` as fallback. Entries use their `Name` as the feature ID.
- An unknown non-hidden ID still makes the recruit non-traitless and is added to the registry as an ID-labelled fallback option.

### `persistence.lua`

Owns player preferences and their files. Exports:
`favoriteFilePath`, `settingsFilePath`, `savePanelState`, `loadPanelState`, `loadFavorites`, `saveFavorites`, `isTraitFavorite`, `setTraitFavorite`.

Persistent files:
- `SpiritMasterTraitFilter.favorites`: one favorited trait ID per line. There are no defaults. The legacy `dragon_blood` and `demon_blood` auto-seeded keys are removed when found; other explicit favorites are retained.
- `SpiritMasterTraitFilter.settings`: stores `open` or `closed`.
- `SpiritMasterTraitFilter-debug.txt`: written on F9 by the lifecycle module; not a preference.

### `recruitment.lua`

Owns Spirit Master Hall detection, candidate collection, availability calculation, filter predicates, and virtual recruit-list synchronization. Exports `getCurrentWindow`, `syncCandidates`, `recalculateAvailability`, `applyFilter`, `restoreCards`.

Critical ACS integration details:

- Hall window class: `Wnd_ZhaoLanWindow`.
- The source candidate collection is `Wnd_ZhaoLanWindow._shownpclist`.
- The FairyGUI recruit list is `UIInfo.m_n355.m_n355`. It is a virtual `GList`: `numItems` is the logical number of candidates, while `numChildren` is only the number of materialized visible cards. Never index virtual-list children as if they were all candidates.
- The mod snapshots the original candidate sequence in `state.sourceNpcs`, then updates `_shownpclist` and the list's `numItems` when applying a filter. The game reads the backing NPC list when rendering virtual cards.
- On Hall close, restore the original backing collection. Avoid touching a disposed/closing FairyGUI ScrollPane after the hide event; when required, defer restoring `numItems` until the Hall is shown again.
- Trait records are associated with NPC objects and IDs. If a candidate list is replaced by the game or another mod, the snapshot is refreshed.

Filter semantics:

- No selection means all candidates pass.
- If trait data cannot be read, do not hide that candidate on the basis of missing data.
- ANY mode passes if any selected trait is present.
- ALL mode passes only if every selected trait is present.
- The **No trait** sentinel is `__no_trait__`; the separator is a presentation-only sentinel `__unavailable_separator__` and must never enter selection/filter data.

### `ui.lua`

Owns all custom FairyGUI panel, list rows, input handlers, and display logic. Exports `refreshPanel` and `removeFilterButton`.

Important UI invariants:

- Use the existing FairyGUI `GRoot.inst`; no extra asset bundle or UIPackage is required.
- Rebuilds should preserve the current panel X/Y before removing the old component.
- Expanded and collapsed states share exactly the same panel X/Y; toggling only changes height and body visibility.
- The panel header is both a click target and drag handle. Drag uses touch capture; a completed drag must not be interpreted as a click.
- The list viewport is clipped; row hit targets stop event propagation so clicks do not activate underlying Hall UI.
- Refresh checkbox/star visuals in place when handling a click; avoid destroying/recreating the panel while FairyGUI dispatches an event.
- The scrollbar uses custom graph track/thumb, touch capture for dragging, click-to-jump, and mouse-wheel input.
- UI code currently draws its own simple colors and shapes. Do not assume a reusable default window texture is available in this Lua-only mod.

### `lifecycle.lua`

Owns ACS hook registration, state transitions when the Hall appears/disappears, periodic refresh, diagnostics, and mod callbacks.

- Registers `_Event.WindowEvent` with `eventMod:RegisterEvent(eventKind, self.OnWindowEvent, self)`.
- The bound callback signature is `function mod:OnWindowEvent(thing, objects)`.
- Window event payload convention in this mod: `objects[0]` is the window and `objects[1]` is shown (1/true) or hidden.
- A window is recognized by its `ToString()` containing `Wnd_ZhaoLanWindow`; the live window type is used with `xlua.private_accessible` when available.
- `OnStep(dt)` drives the periodic scan. `OnRender(dt)` is retained as a compatibility fallback and both call the same throttled tick handler.
- When the Hall is detected, reset per-window scan state, obtain `CS.FairyGUI.GRoot.inst`, and wait until the recruit list is synchronized before drawing the initial panel.
- The first scan is throttled through `state.nextScan`; scan interval is 0.40 seconds.
- `OnExit` saves panel preference and cleans up the panel/recruit list.

## State model

The shared state is created in `core.lua` and is scoped to the current Lua environment/session.

- `state.wnd` and `state.eventWnd`: active Spirit Master Hall window and the instance last supplied by `WindowEvent`.
- `state.list`: the Hall's FairyGUI virtual recruit `GList`.
- `state.sourceNpcs`: unfiltered source snapshot from `_shownpclist`; `state.lastAppliedNpcs`: last filtered sequence written to the game.
- `state.records`: one entry per source recruit: `{ npc, npcId, traits, featureNames, featureRead }`. `traits` is a set-like table keyed by feature ID.
- `state.available`: feature IDs present in the current source batch. It controls the "available first" ordering, not which catalogue entries are selectable.
- `state.selected`: filter selection map (`featureId = true`). `state.favorites` is a separate favorite map and must not be used as filter selection.
- `state.featureRegistry` and `state.hiddenFeatureIds`: discovered feature definitions and `HideInUI` IDs.
- `state.visibleTraits`: current presentation order, including the `__no_trait__` item and optionally the presentation-only `__unavailable_separator__` item.
- `state.mode`: `AND` or `OR`; visible labels are ALL and ANY.
- `state.panelOpen`: saved preference. `state.panelX`/`state.panelY` retain the panel position only for the current session.
- The other state fields track scan throttling, UI component references, scroll position/drag state, diagnostics, and deferred restoration. Keep those fields session-local; only favorites and the open/closed preference are currently persisted.

## Shared state and contracts

The single `app` table is created in `main.lua` and passed to each module initializer. Modules are loaded in this order:

1. `core`
2. `traits`
3. `persistence`
4. `recruitment`
5. `ui`
6. `lifecycle`

The order is intentional:
- `core` creates `app.state` and exports low-level helpers.
- `traits` needs core state/utilities.
- `persistence` needs core state/utilities and must be available before recruitment availability sorting and UI construction.
- `recruitment` needs trait extraction and favorite lookup.
- `ui` needs recruitment filtering and persistence functions.
- `lifecycle` attaches the mod hooks after all services are available.

Do not reorder modules without checking their dependencies. Do not initialize the same module twice: the lifecycle module registers one event listener and attaches the hooks to the mod object.

## Development and validation

- Keep the implementation Lua-only and compatible with the xLua runtime used by ACS.
- Load the six modules from the resolved installed mod path using `ModsMgr.FindMod`, `System.IO.File.ReadAllText`, and `loadstring`/`load`. Do not use `require` for this mod's modules: ACS executes the entrypoint under a virtual chunk name, which does not expose a source filesystem path for `package.path` setup.
- Keep module names namespaced under `SpiritMasterTraitFilter.*` to avoid collisions in the game's shared Lua environment.
- Do not change the virtual-list model, WindowEvent binding signature, or hide-time restoration behavior without understanding the lifecycle constraints above.
- Do not claim in-game testing unless the mod has actually been run in ACS. Static inspection and repository verification are not runtime testing.
- When changing a function, work in its responsible module rather than searching/re-reading the entire project. Read the relevant module plus this context first.
- Keep player-facing installation and controls in `README.md`; keep internal architecture, data paths, integration notes, and agent guidance here.
- **Update `CONTEXT.md` in the same change** whenever module boundaries, shared `app` exports, filtering semantics, UI interaction, persisted files, or ACS integration/lifecycle behavior changes. Update the file map and version when the project layout or mod version changes.
- For every release, increment `Info.json` `Version` and make sure the README/context accurately describe user-visible behavior. Keep the README free of internal version-by-version history.

## Recent regression note (v1.05 → v1.06)

The v1.05 bootstrap attempted to add its own source directory to `package.path` using `debug.getinfo(1, "S").source`. In ACS the entrypoint is executed as a virtual source chunk named `[string "SpiritMasterTraitFilter"]`, not a path beginning with `@`; the path detection therefore returned without adding the mod's `Scripts` folder. `require("SpiritMasterTraitFilter.core")` then failed and no lifecycle hooks or UI were installed.

Version 1.06 removes that dependency. It obtains the installed mod folder through `CS.ModsMgr.Instance:FindMod(MOD_NAME, nil, true).Path`, reads each module from `Scripts/SpiritMasterTraitFilter/<name>.lua`, compiles the source in the current xLua environment, and invokes the initializer. On failure, the bootstrap logs the concrete path/read/compile error to help distinguish lookup problems from Lua syntax errors.

## Known limitations and non-goals

- Tooltips using the exact recruit-card description field have not been implemented; that field and the game tooltip window wiring were not verified.
- Matching uses feature IDs from recruit NPCs and feature definitions. It is not a general-purpose NPC trait editor.
- The panel's dragged X/Y is currently retained only during the current running session. The persisted setting stores only open/closed state.
- No automated ACS runtime test harness is available in this repository.
