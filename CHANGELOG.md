# Changelog

All notable changes to QuackWorks are documented in this file.

## v1.1.0 (2026-12-19)

### HUD, UI & Hotkeys
- Collapsed `UICorsixQuickBar` by default to a compact `QW +` toggle plus active/alert pills only, with `Ctrl+Shift+B` to expand or collapse.
- Added shared `ModLoader.THEME` palette, safe-area positioning helpers (`getHudSafeTopY`, `getRightHudSafeTopY`), close buttons on docked companion cards, and a Side Panels toggle in the Mod Manager.
- Moved mod hotkeys to `Ctrl+F6` (Room Blueprints), `Ctrl+F7` (Hospital Rush), `Ctrl+F8` (Director Dashboard), and `Ctrl+F9` (Mod Manager) so vanilla `F6` to `F9` bindings remain untouched.
- Cleaned up dialog layouts and font rendering across all 11 mods, and added static `Font01V` unsafe-glyph linting in `tests/lua_check.py`.

### Fixes
- **Paused staff pickup (`director_qol`)**: Finished deferred 1-tick `idle`/`walk` waits and purely cosmetic animations (`check_watch`, `yawn`, `tap_foot`, `shake_fist`) immediately when picking up staff while paused so `UIPlaceStaff` opens at 0 ticks. Mid-task and uninterruptible staff stay untouched and show `Pickup queued (unpause to grab)` with an adviser notice.
- **Room Blueprints**: Fixed cabinet reachability BFS across rotated `Pro GP Office (4x4)` templates and starter wings.
- **Chief Surgeon RPG**: Fixed stale `profile_traits_cache` on spawned Chief hero doctors.
- **Visual Juice**: Removed Adviser spam on speed mode changes.
- **Rival Market & Roguelite Draft**: Fixed gazette/card formatting and draft tech-tree edge cases.

### Tests & Tooling
- Added paused staff pickup E2E regression assertions in `tests/e2e_driver/init.lua`.
- Added `Autosaves` backup/restore and `ModData\loader\settings.lua` E2E isolation in `tests/verify.ps1`.
- Bumped mod manifest versions (`director_qol` 1.3.0, `room_blueprints` 1.5.0, `living_staff` 2.1.0, remaining 8 mods 1.1.0).

## v1.0.0 (2026-12-14)

- Initial release of QuackWorks for CorsixTH v0.70.3 (Lua 5.5): pure-Lua Mod Loader, native Mod Manager, HUD Quick-Bar, Main Menu Game Modes Hub, 7 expansion/QoL mods (`director_qol`, `hospital_rush`, `living_staff`, `rival_market`, `room_blueprints`, `strange_symptoms`, `visual_juice`), and 4 Total-Conversion Game Modes (`mode_trauma_911`, `mode_black_market`, `mode_chief_rpg`, `mode_roguelite_draft`).
