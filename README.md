# CorsixTH+

A pure-Lua Mod Loader, native Mod Manager UI, and three flagship gameplay/QoL mods for **CorsixTH v0.70.3** (Lua 5.5), built to feel native at both 640x480 (`ui_scale = 1`) and 4K (`ui_scale = 3`) while keeping savegames 100% vanilla-loadable.

## What's Included

### 1. CorsixTH+ Mod Loader & Mod Manager (`loader/`)
- Automatic mod discovery in `%APPDATA%\CorsixTH\Mods\<mod_id>\` via `mod.lua` manifests.
- Native `UIResizable` **Mod Manager** dialog (`F9`, Main Menu **Mods** button, and in-game top-bar **MODS** / **OPTIONS** menus) with enable/disable checkboxes, version/author/hotkey/status inspector, load-error reporting, and one-click restart.
- Fault-isolated `ModLoader.wrapMethod` and event bus (`xpcall`), Map Editor isolation (`ModLoader.isMapEditor`), `TH.stringProxy` unwrapping (`ModLoader.unwrapString`), crash-resilient per-mod storage under `%APPDATA%\CorsixTH\ModData\<mod_id>\` with `.bak` auto-recovery, and automatic pre-save cleanup of transient mod windows (`mod_transient = true`) so CorsixTH's `persistance.lua` savegames stay clean and vanilla-compatible even if mods are later disabled.

### 2. Flagship Mod 1: Room Blueprints & Relocator (`mods/room_blueprints/`)
Solves CorsixTH's long-standing room-relocation and late-game cloning tedium:
- **Copy Room Layouts**: Capture any finished room's dimensions, single or swing doors, interior wall windows, and buyable objects (skipping transient litter/ratholes) via `Ctrl+Shift+C` on a hovered room, map picker (**Pick Copy**), or the **Hospital** tab.
- **Persistent Blueprint Library (`F6`)**: Rename, duplicate, delete, inspect exact build costs, and reuse saved layouts across saves and levels.
- **90-Degree Rotation & One-Click Stamp Blueprint**: Press `R` or click **Rotate (R)** during Stamp or Move to rotate the entire room, doors, windows, and multi-tile object footprints 90 degrees clockwise (`0 / 90 / 180 / 270`). Live color-coded tile footprint preview with door/window markers, reachability validation, cost badge, and `Shift+Click` multi-stamping.
- **Move Room Intact**: Evacuates staff and patients cleanly without stranding humanoids (even supporting partial self-overlap and in-place rotation), preserves machine `strength` / `times_used` / `total_usage` and plant hydration, remaps resting staff's `last_room`, re-queues repairs for worn machines, and charges only a modest relocation fee (10% of room shell, capped at $250, $0 in Free Build) instead of double-charging for equipment.

### 3. Flagship Mod 2: Hospital Director QoL (`mods/director_qol/`)
Addresses CorsixTH's highest-voted community feature requests in one cohesive suite:
- **Drug Casebook Bulk Price Controls** (`#2316`): Transient companion bar docked cleanly to the left side of the Drug Casebook with `-10%`, `100%`, `+10%`, and **Set Fair Max (Rep-Safe)** buttons respecting CorsixTH's `[50%, 200%]` bounds and worst-case reputation pricing formula.
- **Hospital Director Dashboard (`F8`)** with five live tabs:
  - **Unbuilt Cures** (`#3132`): Lists discovered or active diseases missing cure/diagnosis rooms or specialists, ranked by waiting patient count.
  - **Bottlenecks**: Ranked queues, unstaffed active rooms, worn/smoking machines (<40% strength), and low-health waiting patients, with stale-safe click-to-scroll camera jump.
  - **VIP Audit** (`#2657`): Live breakdown of all 10 scoring criteria from CorsixTH's `vip.lua` (`PASS`/`OK`/`WARN`/`FAIL`, rating impact, estimated 1-15 score, active VIP detection, and last VIP report).
  - **Handymen**: Assign handymen to owned hospital plots (`All Plots` or specific `Plot N`, synced with vanilla staff zoning and persisted across save/load), inspect current plot/fatigue/task, and jump camera directly to them.
  - **Policies**: Persisted toggles for **Auto-Training** (respects lecture chair capacity and never pulls the sole clinic doctor), **Auto-Grant Wage Raises** (`#2649`, with configurable max `%` cap and low-cash guard), **Urgent Machine Repair Priority** (<30% strength prioritized ahead of watering/cleaning), **Smart Parcel Zoning**, and the **Casebook Bulk Bar**.

### 4. Flagship Mod 3: Hospital Rush (`mods/hospital_rush/`)
An endlessly replayable Wave, Mutator, and Perk Draft challenge mode playable on any campaign map, custom level, or sandbox:
- **Rush Control Panel (`F7`) & Compact HUD Pill**: Start, Pause (cleanly suspending all modifiers), Resume, or Reset a Rush run on any map while tracking Wave, Quarter, countdown to next roll, arrival multiplier, active Mutator, stacked Perks, and high score.
- **6 Quarterly Mutators**: *Flu Surge*, *Heatwave*, *Power Surge*, *Insurance Boom*, *VIP Audit Season*, and *Research Breakthrough* - each announced by the Adviser with real gameplay effects and smooth per-year wave escalation.
- **3-Choice Perk Draft Dialog**: Triggers on run start (starter perk), at the end of every survived Rush year, or in read-only **Preview Perks** mode, offering 3 randomly drawn stackable perks (with 1 free reroll per draft and balanced multi-stack caps) from 8 perks: *Turbo Handymen*, *Research Grant*, *Ergonomic Chairs*, *VIP Insurance Deals*, *Heavy-Duty Machinery*, *Fast-Track Residency*, *Hospital Prestige*, and *Bulk Medical Supply*.

---

## Hotkeys & Menu Access

| Hotkey | Action | Scope |
| --- | --- | --- |
| `F9` | Toggle CorsixTH+ Mod Manager | Main Menu & In-Game |
| `F6` | Toggle Room Blueprints & Relocator | In-Game |
| `Ctrl+Shift+C` | Copy hovered room to Blueprints (or open Pick Copy) | In-Game |
| `R` | Rotate blueprint 90 degrees clockwise | While stamping or moving room |
| `Shift+Click` | Stamp multiple room copies in a row | While stamping blueprint |
| `F8` | Toggle Hospital Director Dashboard | In-Game |
| `F7` | Toggle Hospital Rush Control Panel | In-Game |
| `Right-Click` / `Esc` | Cancel active blueprint/move overlay or close dialog | In-Game |

All mod actions are also accessible from the in-game top-bar **MODS** menu (and **Mod Manager (F9)** appears in both the Main Menu and **OPTIONS** menu).

---

## Installation & Uninstallation

### Prerequisites
- CorsixTH v0.70.3 installed on Windows (default path: `D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX\`).
- PowerShell 5.1+ (built into Windows).

### Install
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Optional custom paths:
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 `
  -GameDir "C:\Path\To\CorsixTH" `
  -AppDataDir "$env:APPDATA\CorsixTH"
```

What `install.ps1` does:
1. Backs up vanilla `CorsixTH.lua` to `CorsixTH.lua.vanilla` once (never overwrites an existing backup).
2. Injects a single idempotent bootstrap block into `CorsixTH.lua` before `assert(TheApp:init())`.
3. Copies `loader\mod_loader.lua` and `loader\mod_manager_dialog.lua` into `<GameDir>\Lua\`.
4. Copies all mods from `mods\*` into `%APPDATA%\CorsixTH\Mods\` while preserving `%APPDATA%\CorsixTH\ModData\` and `mods_enabled.lua`.

### Check Install Status
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Status
```

### Uninstall
Restore CorsixTH cleanly to vanilla (preserves your saved mods and data by default):
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

To also remove installed mods and saved mod data:
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveMods -RemoveData
```

### Verification Harness
Run static Lua 5.5 syntax (against CorsixTH's bundled `lua.dll`), manifest, and `strict.lua` lints:
```powershell
powershell -ExecutionPolicy Bypass -File .\tests\verify.ps1 -SkipLive -RequireAllMods
```

Run full live verification (uninstall/install round-trip, idempotency, real CorsixTH boot, automated in-game UI/feature tests including rotated room stamp & move intact, save/load round-trip, Map Editor safety, and gamelog/stdout audit):
```powershell
powershell -ExecutionPolicy Bypass -File .\tests\verify.ps1 -RequireAllMods -TestUninstall -E2E
```

---

## Writing Your Own Mod

Create a folder under `%APPDATA%\CorsixTH\Mods\<your_mod_id>\` containing `mod.lua` and `init.lua`.

### 1. Manifest (`mod.lua`)
```lua
return {
  id = "my_cool_mod",          -- Must match folder name
  name = "My Cool Mod",
  version = "1.0.0",
  author = "Your Name",
  description = "Adds a helpful shortcut and custom hospital perk.",
  default_enabled = true,
  entry = "init.lua",
}
```

### 2. Entry Point (`init.lua`)
```lua
local MOD_ID = "my_cool_mod"

-- Load extra helper files inside your mod directory:
-- local Helpers = ModLoader.requireModFile(MOD_ID, "helpers.lua")

-- Persisted user settings stored in %APPDATA%\CorsixTH\ModData\my_cool_mod\settings.lua
local settings = ModLoader.loadData(MOD_ID, "settings.lua") or { bonus_cash = 500 }

-- Lifecycle events: app_init, main_menu_ready, world_created, world_loaded,
-- game_ui_ready, world_exited, tick, world_tick, key_press, save_pre, save_post
ModLoader.on("game_ui_ready", function(ui, world)
  if ui.map_editor then return end
  ModLoader.notify(ui, "My Cool Mod is active!")
end, MOD_ID)

-- Fault-isolated, save-safe method wrapping on any CorsixTH class
ModLoader.wrapMethod(Hospital, "updateCuredCounts", function(orig, self, patient, ...)
  local r1, r2 = orig(self, patient, ...)
  if self:isPlayerHospital() and patient and not patient.is_debug then
    self:receiveMoney(settings.bonus_cash, "Community Mod Cure Bonus")
  end
  return r1, r2
end, MOD_ID)

-- Register an in-game hotkey and top-bar Mods menu item
ModLoader.registerHotkey("f10", { "shift" }, "Save Mod Settings", function(ui)
  ModLoader.saveData(MOD_ID, settings, "settings.lua")
  ModLoader.notify(ui, "Saved My Cool Mod settings!")
  return true
end, { ingame_only = true })

ModLoader.addMenuAction("My Cool Mod: Save Settings", function(ui)
  ModLoader.saveData(MOD_ID, settings, "settings.lua")
  ModLoader.notify(ui, "Settings saved.")
end)
```

### Key Rules for CorsixTH v0.70.3 Mods
1. **`strict.lua` compliance**: Always use `local` for module variables and functions. Use `rawget(_G, "ClassName")` when checking optional globals, and declare dialogs with CorsixTH's `class "UIMyDialog" (UIResizable)`.
2. **`persistance.lua` save-game safety**: Never attach closures, functions, or custom tables to `TheApp.world`, `Hospital`, `Room`, `Entity`, or `GameUI`. Keep runtime state in module-local tables (cleared on `world_exited`), store persistent data with `ModLoader.saveData` / `ModLoader.loadData`, open dialogs via `ModLoader.openWindow(ui, win)` (so they auto-close before `persist.dump`), and pass class methods (`self.onClick`) rather than anonymous closures to `makeButton`.
3. **Localized strings (`TH.stringProxy`)**: Vanilla `.name` and `_S.*` values are `TH.stringProxy` userdata, not plain Lua strings. Use `ModLoader.unwrapString(val, fallback)` before `table.concat` or string comparisons.
4. **Map Editor safety**: Check `ModLoader.isMapEditor(ui)` if a hotkey or menu action is gameplay-only; `ModLoader` automatically skips gameplay `world_created`, `game_ui_ready`, and `world_tick` events inside Map Editor.
5. **`Font01V` glyphs & 4K scaling**: CorsixTH's default bevel-panel font (`Font01V`) does not include standard glyphs for `|`, `/`, `[`, or `]`. Prefer `-`, `,`, `:`, and `( )` in labels, and keep `UIResizable` dialogs within ~600x440 logical pixels so they fit cleanly at both `ui_scale = 1` and `ui_scale = 3`.
