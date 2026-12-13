# Agent instructions

Before working in this repository, read `CONTEXT.md`. It contains the architecture, module map, runtime integration details, behavioral invariants, and troubleshooting notes. Avoid reading unrelated modules; inspect only the files needed for the requested change.

When code changes affect module responsibilities, exported `app` contracts, filtering semantics, UI interaction, persistence, or ACS lifecycle/API integration, update `CONTEXT.md` in the same change. Update the repository layout and mod version there when they change. Keep `README.md` focused on player-facing information; do not put internal implementation notes or a chronological engineering log there.

Preserve the documented runtime invariants unless the task explicitly changes them. Never claim an in-game test was performed unless it actually was.
