<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/banner-light.svg">
  <img alt="QuackWorks: Unofficial pure-Lua mod loader, 7 expansion and QoL mods, and 4 Total-Conversion Game Modes for CorsixTH v0.70.3." src=".github/assets/banner-dark.svg" width="100%">
</picture>

<p align="center">
  <a href="https://github.com/Booyaka101/quackworks/releases/tag/v1.1.0"><picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/btn-1-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/btn-1-light.svg">
    <img alt="Release v1.1.0" src=".github/assets/btn-1-dark.svg" height="34">
  </picture></a>&nbsp;&nbsp;<a href="#quick-start"><picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/btn-2-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/btn-2-light.svg">
    <img alt="Quick Start" src=".github/assets/btn-2-dark.svg" height="34">
  </picture></a>&nbsp;&nbsp;<a href="#hotkeys"><picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/btn-3-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/btn-3-light.svg">
    <img alt="Hotkeys &amp; Mods" src=".github/assets/btn-3-dark.svg" height="34">
  </picture></a>
</p>

<p align="center">
  <a href="https://github.com/Booyaka101/quackworks/releases"><img alt="Release" src="https://img.shields.io/github/v/release/Booyaka101/quackworks?style=flat-square&label=release&labelColor=181816&color=c24d2c"></a>
  <img alt="CorsixTH v0.70.3" src="https://img.shields.io/badge/CorsixTH-v0.70.3-1f6f4a?style=flat-square&labelColor=181816">
  <img alt="Lua 5.5" src="https://img.shields.io/badge/Lua-5.5-5c5a54?style=flat-square&labelColor=181816">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-5c5a54?style=flat-square&labelColor=181816"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick Start</a>&nbsp;&middot;&nbsp;<a href="#architecture">Architecture</a>&nbsp;&middot;&nbsp;<a href="#hotkeys">Hotkeys</a>&nbsp;&middot;&nbsp;<a href="#suite-overview">Mods &amp; Modes</a>&nbsp;&middot;&nbsp;<a href="#telemetry">Telemetry</a>&nbsp;&middot;&nbsp;<a href="#reference">Reference</a>
</p>

Unofficial pure-Lua Mod Loader, native Mod Manager UI, HUD Quick-Bar, Main Menu **Game Modes Hub**, seven flagship expansion and QoL mods, and four playable **Total-Conversion Game Modes** (11 mods total) for **CorsixTH v0.70.3** (Lua 5.5), built to feel native at both 640x480 (`ui_scale = 1`) and 4K (`ui_scale = 3`) while keeping savegames 100% vanilla-loadable.

> **Disclaimer:** QuackWorks is an unofficial third-party mod suite for CorsixTH and is not affiliated with, endorsed by, or associated with the CorsixTH project or Electronic Arts. All included Lua code and custom text are original works distributed under the MIT License; no game assets are redistributed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/demo-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/demo-light.svg">
  <img alt="QuackWorks PowerShell install and verification replay" src=".github/assets/demo-dark.svg" width="100%">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Quick Start

**Prerequisites:** CorsixTH v0.70.3 installed on Windows (default path: `D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX\`) and PowerShell 5.1+ (built into Windows).

```powershell
# Install QuackWorks (backs up vanilla CorsixTH.lua once and copies loader + 11 mods)
powershell -ExecutionPolicy Bypass -File .\install.ps1

# Check install status
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Status

# Run static Lua 5.5 syntax, manifest, and strict.lua lints across all 11 mods
powershell -ExecutionPolicy Bypass -File .\tests\verify.ps1 -SkipLive -RequireAllMods

# Restore vanilla CorsixTH (preserves saved mods and ModData by default)
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

<details><summary><strong>Custom paths, full uninstall, and live E2E verification</strong></summary>

Custom `GameDir` and `AppDataDir`:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 `
  -GameDir "C:\Path\To\CorsixTH" `
  -AppDataDir "$env:APPDATA\CorsixTH"
```

What `install.ps1` does:
1. Backs up vanilla `CorsixTH.lua` to `CorsixTH.lua.vanilla` once (never overwrites an existing backup).
2. Injects a single idempotent bootstrap block into `CorsixTH.lua` before `assert(TheApp:init())`.
3. Copies `loader\mod_loader.lua`, `loader\mod_manager_dialog.lua`, `loader\hud_quickbar.lua`, and `loader\game_modes_dialog.lua` into `<GameDir>\Lua\`.
4. Copies all mods from `mods\*` into `%APPDATA%\CorsixTH\Mods\` while preserving `%APPDATA%\CorsixTH\ModData\` and `mods_enabled.lua`.

Remove installed mods and saved mod data during uninstall:

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveMods -RemoveData
```

Run full live verification (uninstall/install round-trip, idempotency, real CorsixTH boot, automated in-game UI/feature tests across all 11 mods and 4 Total-Conversion Game Modes, save/load round-trip, Map Editor safety, and gamelog/stdout audit):

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\verify.ps1 -RequireAllMods -TestUninstall -E2E
```

</details>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/pipeline-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/pipeline-light.svg">
  <img alt="QuackWorks 5-stage bootstrap, loader, UI, mods, and save guard architecture" src=".github/assets/pipeline-dark.svg" width="100%">
</picture>

### Mod Loader, Mod Manager, HUD Quick-Bar & Game Modes Hub (`loader/`)
- Automatic mod discovery in `%APPDATA%\CorsixTH\Mods\<mod_id>\` via `mod.lua` manifests.
- Native `UIResizable` **Mod Manager** dialog (`Ctrl+F9`, Main Menu **Mods** button, and in-game top-bar **MODS** / **OPTIONS** menus) with enable/disable checkboxes, one-click **Defaults** reset, **Quick-Bar** (`Minimal / Full / Hidden`) and **Side Panels** (`ON / OFF`) toggles, version/author/hotkey/status inspector, load-error reporting, smooth scrolling across 11+ mods, and one-click restart.
- **Total-Conversion Game Modes Hub (`UIGameModesMenu`, Main Menu "Game Modes" button & Quick-Bar `Mode` pill)**: Pick Classic Theme Hospital or any registered Total-Conversion Mode with Level 1-12 & Easy/Medium/Hard selectors, launch directly from the Main Menu, or switch cleanly in-place with strict per-savegame mode isolation (`ModData\loader\gamemode.lua`, zero leakage into Classic saves).
- **Collapsible HUD Quick-Bar (`UICorsixQuickBar`, `Ctrl+Shift+B`)**: Starts collapsed (`QW +` plus active/alert pills only, hiding idle `OFF`/`1x` pills) and expands to full 1-click access across all mods and active Game Mode without overlapping docked side cards or memorizing hotkeys. Automatically hides during fullscreen dialogs, Map Editor, and Main Menu, and persists preference cleanly.
- **Shared Rendering, Docking & Game-Mode Framework (`attachDockCard`, `registerHudPill`, `registerWorldCanvasLayer`, `registerMapOverlay`, `registerGameMode`)**: Fault-isolated docking onto vanilla CorsixTH dialogs with edge-flipping and zero-orphan cleanup, ordered world-space canvas layers strictly above the map and below all UI dialogs, an exclusive Layer-4 Floor Heatmap coordinator (`Ctrl+Shift+V`), and exclusive Total-Conversion Game Mode lifecycle management.
- Fault-isolated `ModLoader.wrapMethod`, `ModLoader.on` / `ModLoader.emit` cross-mod event bus, `"window_focus"` alt-tab hook, `ModLoader.isMapEditor` isolation, `ModLoader.unwrapString` (`TH.stringProxy` helper), `ModLoader.sanitizeFont01V` and `ModLoader.formatMoney` UI helpers, pure-Lua GUI-safe clipboard helpers (`getClipboardText` / `setClipboardText`, mirrored to `%APPDATA%\CorsixTH\clipboard.txt`), crash-resilient per-mod storage under `%APPDATA%\CorsixTH\ModData\<mod_id>\` with `.bak` auto-recovery, and automatic pre-save cleanup of transient mod windows (`mod_transient = true`) so CorsixTH's `persistance.lua` savegames stay clean and vanilla-compatible even if mods are later disabled.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Hotkeys

All mod actions are also accessible from the in-game top-bar **MODS** menu (and **Mod Manager (`Ctrl+F9`)** appears in both the Main Menu and **OPTIONS** menu).

| Hotkey | Action | Scope |
| --- | --- | --- |
| <kbd>Ctrl</kbd>+<kbd>F9</kbd> | Toggle QuackWorks Mod Manager | Main Menu & In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>B</kbd> | Expand / Collapse QuackWorks HUD Quick-Bar | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>V</kbd> | Cycle Floor Heatmaps (Thermal / Queues / Hygiene / Zones / OFF) | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>N</kbd> | Toggle *The Daily Quack* Hospital Gazette | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>D</kbd> | Toggle Strange Symptoms Disease Codex | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>1</kbd> | Toggle 911 Trauma Command HUD (when mode active) | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>2</kbd> | Toggle Back-Alley Syndicate HUD (when mode active) | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>3</kbd> | Toggle Chief Surgeon RPG Command (when mode active) | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>4</kbd> | Toggle Roguelite Draft Climb HUD (when mode active) | In-Game |
| <kbd>Ctrl</kbd>+<kbd>F6</kbd> | Toggle Room Blueprints & Relocator | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>C</kbd> | Copy hovered room to Blueprints (or open Pick Copy) | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>F</kbd> | Open Corridor Auto-Furnisher & Auto-Thermostat | In-Game |
| <kbd>R</kbd> | Rotate blueprint 90 degrees clockwise | While stamping or moving room |
| <kbd>Shift</kbd>+Click | Stamp multiple room copies in a row | While stamping blueprint |
| <kbd>Ctrl</kbd>+<kbd>F8</kbd> | Toggle Hospital Director Dashboard | In-Game |
| <kbd>Ctrl</kbd>+<kbd>F7</kbd> | Toggle Hospital Rush Control Panel | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>T</kbd> | Toggle Living Staff Roster & Hall of Fame | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>M</kbd> | Toggle Rival Hospitals & Medical Market | In-Game |
| <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>J</kbd> | Toggle Visual Juice Settings & Quick Speed | In-Game |
| Right-Click / <kbd>Esc</kbd> | Cancel active blueprint/move overlay or close dialog | In-Game |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Suite Overview

| Mod ID | Type | Version | Hotkey | Focus |
| --- | --- | --- | --- | --- |
| `room_blueprints` | Expansion & QoL | `v1.5.0` | `Ctrl+F6` | Room/wing copy, `CTHBP1:`/`CTHWP1:` share codes, rotation, heatmaps, auto-furnisher |
| `director_qol` | Expansion & QoL | `v1.3.0` | `Ctrl+F8` | Patient/Machine/Policy docks, Casebook bulk pricing, Town Map+, Epidemic Radar |
| `hospital_rush` | Expansion & QoL | `v1.1.0` | `Ctrl+F7` | Wave, mutator, mega-boss, and 3-choice perk draft challenge mode |
| `living_staff` | Expansion & QoL | `v2.1.0` | `Ctrl+Shift+T` | 21 class-authentic traits, 40 bios, chemistry, commendations, Hall of Fame |
| `rival_market` | Expansion & QoL | `v1.1.0` | `Ctrl+Shift+M` | Regional AI rivals (`#967`), patents, *The Daily Quack*, 4 side contracts |
| `visual_juice` | Expansion & QoL | `v1.1.0` | `Ctrl+Shift+J` | Day/Night shift lighting, floating popups, quick speed controls |
| `strange_symptoms` | Expansion & QoL | `v1.1.0` | `Ctrl+Shift+D` | 6 multi-stage diseases inside `TheApp.diseases` and Drug Casebook |
| `mode_trauma_911` | Game Mode | `v1.1.0` | `Ctrl+Shift+1` | Emergency triage, DEFCON disaster waves, Golden Hour payouts |
| `mode_black_market` | Game Mode | `v1.1.0` | `Ctrl+Shift+2` | Ministry Heat, smuggled gear, raids, underground ops |
| `mode_chief_rpg` | Game Mode | `v1.1.0` | `Ctrl+Shift+3` | Physical Hero Doctor avatar (Lv 1-20), skill tree, active powers |
| `mode_roguelite_draft` | Game Mode | `v1.1.0` | `Ctrl+Shift+4` | Procedural tech-tree lock, department packs, relics |

<details><summary><strong>7 Expansion &amp; QoL Mods (full details)</strong></summary>

### 1. Room Blueprints & Relocator (`mods/room_blueprints/`)
Solves CorsixTH's long-standing room-relocation, room-cloning, and corridor-furnishing tedium:
- **Copy Room Layouts**: Capture any finished room's dimensions, single or swing doors, interior wall windows, and buyable objects via `Ctrl+Shift+C` on a hovered room, map picker (**Pick Copy**), or the **Hospital** tab.
- **Persistent Blueprint Library (`Ctrl+F6`) & 8-Template Pro Starter Pack**: Rename, duplicate, delete, inspect exact build costs, and stamp 8 Theme-Hospital-authentic starter templates (*Pro GP Office 4x4*, *Deluxe GP Office 5x5*, *Compact Pharmacy 4x4*, *High-Flow Ward 6x7*, *Staff Lounge 5x5* with Pool Table & Video Game, *Training Room 5x5* with Bookcases & Skeleton, *Pro Research Dept 6x5*, and *Pro Operating Theatre 6x6*) validated across legal rotations.
- **Factorio-Style Share Codes (`CTHBP1:...`)**: Export any blueprint (preserving custom blueprint names) to a compact, CRC32-checksummed ASCII share code, copy cleanly to the session clipboard and `%APPDATA%\CorsixTH\clipboard.txt`, and import community codes in one click via **Paste & Import** with strict validation (zero `load()` execution).
- **90-Degree Rotation & One-Click Stamp**: Press `R` or click **Rotate (R)** during Stamp or Move to rotate the entire room, doors, windows, and multi-tile object footprints 90 degrees clockwise (`0 / 90 / 180 / 270`), with live color-coded tile preview and `Shift+Click` multi-stamping.
- **Move Room Intact**: Safely evacuates staff and patients (supporting partial self-overlap and in-place rotation), preserves machine `strength` / `times_used` / `total_usage` and plant hydration, remaps resting staff's `last_room`, and charges only a modest relocation fee (10% of shell, capped at $250, $0 in Free Build).
- **Multi-Room Wing Blueprints & `CTHWP1:` Share Codes**: Capture multi-room wings plus connecting corridor furniture into reusable Wing Blueprints, share via strict CRC32-checksummed `CTHWP1:` codes, rotate 90 degrees, or stamp 2 built-in Pro Starter Wings (*Starter Clinic Wing* and *Diagnostic Wing*) in one click.
- **4 Live In-World Floor Heatmaps (`Ctrl+Shift+V`)**: Cycle **Thermal**, **Queues**, **Hygiene**, and **Zones** overlays across owned hospital tiles with zero Layer-4 leaks and automatic pause during room placement.
- **Native Build, Edit & Furnish Integration**: Docks directly onto vanilla **Build Room** (Quick-Stamp top blueprints & Starters), **Edit Room** (1-click **Copy Blueprint** & **Move Room Intact** on any existing room), and **Furnish Corridor** (1-click **Auto-Furnish Plot** & **Auto-Thermostat** toggle + live warmth readout).
- **Corridor Auto-Furnisher (`Ctrl+Shift+F`) & Auto-Thermostat**: Analyzes an owned hospital plot's corridor tiles (protecting doorways, hospital entrances, and narrow pinch hallways) to target coldest corridor walls with Radiators, cluster Benches near room queues, place Drinks Machines and Bins along waiting corridors, and decorate entrances with Plants, plus a persisted **Auto-Thermostat** toggle that keeps patient warmth inside the `0.24-0.34` comfort band.

### 2. Hospital Director QoL (`mods/director_qol/`)
Addresses CorsixTH's top-voted community feature requests in one cohesive dashboard:
- **Native Patient, Machine & Policy Docking**:
  - **Patient Dialog (`UIPatient`)**: Displays **`#2064` Insurance status** (`Insured: <Company>` vs `Self-Pay`), disease & cure-room status, 1-click **Priority Triage**, and 1-click **Shortest Queue** transfer.
  - **Machine Dialog (`UIMachine`)**: Displays exact numeric uses remaining, 1-click **Call Handyman**, and a persisted **Auto-Replace <20%** policy toggle that safely replaces worn idle machines automatically.
  - **Hospital Policy (`UIPolicy`)**: Docked **Director Automation** panel right beside the vanilla sliders including **Auto-Send Home Uncurable Patients** (cleanly sends home diagnosed patients whose cure room is neither built nor researched instead of clogging queues).
- **Drug Casebook Bulk Price Controls** (`#2316`): Transient companion bar docked cleanly to the left side of the Drug Casebook with `-10%`, `100%`, `+10%`, and **Set Fair Max (Rep-Safe)** buttons respecting CorsixTH's `[50%, 200%]` bounds and worst-case reputation pricing formula.
- **Live Town Map Upgrade, Overhead Room Badges & Epidemic Containment Radar**:
  - **Town Map (`UITownMap`)**: Draws live colored room outlines, smoking-machine warning dots, and plot numbers directly onto the Town Map alongside a docked **Town Logistics** card with per-plot Handyman coverage and 1-click Floor Heatmap toggles.
  - **Overhead Room Badges**: Draws world-space `SMOKING!`, `NO DOC`/`NO NURSE`, and `QUEUE 5+` pills strictly below UI dialogs, plus bright `! INFECTED !` markers during Epidemic cover-ups.
  - **Epidemic Radar (`UIEpidemicRadar`)**: Auto-opens during revealed Epidemics with infected counts, 1-click **Activate Syringe**, and **Jump Camera** buttons for every infected patient.
- **Hospital Director Dashboard (`Ctrl+F8`)** with six live tabs:
  - **Unbuilt Cures** (`#3132`), **Bottlenecks**, **VIP Audit** (`#2657`), **Handymen**, **Policies**, and **Rules** (Smart **Auto-Hire** with Living Staff drawback-trait avoidance, live **Patient Flow Multiplier** `0.5x-2.0x`, **Earthquakes/Emergencies** toggles, and Sandbox **Unlock All Rooms**).

### 3. Hospital Rush (`mods/hospital_rush/`)
An endlessly replayable Wave, Mutator, and Perk Draft challenge mode playable on any campaign map, custom level, or sandbox:
- **Rush Control Panel (`Ctrl+F7`) & Compact HUD Pill**: Start, Pause (cleanly suspending all modifiers), Resume, or Reset a Rush run on any map while tracking Wave, Quarter, countdown, arrival multiplier, active Mutator live Quarter Impact telemetry, stacked Perks, and high score.
- **6 Quarterly Mutators**: *Flu Surge* (level-valid arrivals + cure bonus), *Heatwave* (counterable ambient warmth + drinks revenue boost), *Power Surge* (accelerated wear, quarterly stipend, faster repairs & repair cash bonuses), *Insurance Boom*, *VIP Audit Season*, and *Research Breakthrough*. Each has exact 1:1 documented gameplay mechanics and smooth per-year wave escalation.
- **Mega-Boss Waves (Wave 3, 6, 9...)**: Every 3rd wave climax triggers an iconic hospital crisis (*The Great Bloaty Blitz*, *Inspector General Audit*, or *Grid Overload Blackout*) awarding permanent **Boss Trophies**, double score, *The Daily Quack* headlines, and **Epic 2-Pick Perk Drafts**.
- **3-Choice Perk Draft Dialog**: Triggers on run start (starter perk), at the end of every survived Rush year, or in read-only **Preview Perks** mode, offering 3 randomly drawn stackable perks (with 1 free reroll per draft and balanced multi-stack caps) from 8 perks: *Turbo Handymen*, *Research Grant*, *Ergonomic Chairs* (Doctors, Nurses & Handymen), *VIP Insurance Deals*, *Heavy-Duty Machinery*, *Fast-Track Residency*, *Hospital Prestige*, and *Bulk Medical Supply*.

### 4. Living Staff: Class-Authentic Traits, Bios, Career Stats & Hall of Fame (`mods/living_staff/`)
Turns hospital staff into memorable characters with strictly class-authentic traits, 40 satirical bios, live career records, and service medals:
- **21 Class-Authentic Gameplay Traits (1-2 per staff, deterministic & zero cross-class nonsense)**:
  - **Receptionist** (zero fatigue/speed/machine traits): *Fast Typist* (+35% check-in), *Warm Welcome* (+15% happiness & calm wait), *Silver Tongue* (+15% GP price tolerance & smoother VIP greeting), *Thrifty* (-35% raise asks), *Desk Gossip* (-15% wage, -20% check-in).
  - **Handyman** (zero medical machine-operation traits): *Master Mechanic* (+30% repair speed & +15% durability restored), *Green Thumb* (+35% plant watering & hydration), *Spotless Sweeper* (+35% floor sweeping), *Brisk Stride* (+20% walk speed), *Caffeine Fiend* (-25% fatigue), *Thrifty*, *Tea Breaker* (-15% wage, +20% fatigue).
  - **Nurse** (Ward, Pharmacy & Fracture Clinic accurate): *Angel of Mercy* (+15% cure success & extra recovery), *Swift Dispenser* (+25% care speed), *Bedside Manner* (+patient happiness & calm wait), *Brisk Stride*, *Caffeine Fiend*, *Thrifty*, *Fussy Care* (-15% wage, -15% care speed).
  - **Doctor** (machines, diagnosis, surgery, research & training): *Sharp Diagnostician* (+20% diagnosis certainty), *Steady Hands* (+15% cure success), *Careful Operator* (-30% medical machine wear), *Born Academic* (+25% trainee learning, +35% Consultant teaching), *Eureka Mind* (+25% research points), *Bedside Manner*, *Brisk Stride*, *Caffeine Fiend*, *Thrifty*, *Heavy-Handed* (-15% wage, +20% machine wear).
- **Native Staff Management (`F3`) & Actionable Employee Cards**: Docks directly onto **Staff Management (`F3`)** (tracking your selected employee live), **Hire Staff** (previewing traits & bio before hiring), and individual **Staff** dialogs with class-specific 1-click actions (Doctor **Send Train** / **Teach Class** + **Send Rest**, Nurse Energy + **Send Rest**, Handyman **Priority Mode** cycler + **Send Rest**, Receptionist live **Desk Status** & check-in tally).
- **Mentor Apprenticeships, Staff Chemistry & Commendations**: Doctors trained by your Consultants earn a permanent `+15%` **Protege Legacy** bonus (`Trained by Dr. X`), *Bedside Dream Team* and *Caffeine Synergy* boost shift performance with Staff Room chemistry notes, and individual staff cards offer 1-click **$250 Gold Commendations** and persisted custom **Honorifics**.
- **Roster & Hall of Fame (`Ctrl+Shift+T`)**: 6 filter tabs (*Hall of Fame*, *All Staff*, *Doctors*, *Nurses*, *Handymen*, *Reception*), top career leaderboard, Inspect Staff shortcut, and stale-safe click-to-jump camera.

### 5. Rival Hospitals, Medical Market & Dynamic Contracts (`mods/rival_market/`)
Brings simulated regional competition (`#967`) and mid-game side contracts to Theme Hospital:
- **Unlocked Vanilla Progress Report (`#967`) & Research Screen Integration**: Enables CorsixTH's disabled competitor buttons (`2..4`) right inside vanilla **Progress Report** so clicking *MULTIVAC*, *COLOSSUS*, or *HAL* updates live win-criteria bars alongside a docked **Rival Intelligence** card, and docks a **Patents & Grants** card onto vanilla **Research Policy** for 1-click patent licensing and research boosts.
- **Real Campaign AI Rival Sync**: Automatically syncs with real `AIHospital` level competitors (*ORAC*, *COLOSSUS*, *HAL*, *MULTIVAC*, *DEEP THOUGHT*, etc.) paired with 3 Rival Director Archetypes (*Luxury Private*, *Budget Discounter*, *Research Powerhouse*), mirroring stats onto vanilla annual-report fields (and falling back to *St. Greed Private*, *People Clinic*, *Apex Research* on sandbox maps).
- **Medical Market Actions**: License discovered cures for monthly passive royalties scaled by real Cure Effectiveness %, buy instant research grants, hire class-scaled headhunting specialists (Elite Consultants `$1,400-$2,600`, Veteran Doctors `$800-$1,400`, Senior Nurses `$450-$850`, Master Handymen `$350-$650`, Star Receptionists `$300-$550`), and respond to rival poaching bids on your Consultants.
- **"The Daily Quack" Hospital Gazette (`Ctrl+Shift+N`) & Rival Diplomacy**: Multi-section 1997-style front-page newspaper printing dynamic headlines, monthly rival scandals, all-time hospital records, and cross-mod `gazette_news` dispatches from all 7 mods, plus **Medical Alliances** (`+15%` royalties/trials & anti-poaching) and **Counter-PR Campaigns** (`+25 Rep` + front-page scoop).
- **4 Dynamic Side Contracts & Events**: *Overflow Patient Transfer* (prioritizes diseases with built cure rooms and flags unbuilt ones), *Clinical Trial Grant* (timed cure target for cash + visible `+10%` cure effectiveness), *TV Documentary Crew* (45-day zero-death filming audit with `+15%` publicity arrivals), and *Equipment Liquidation Auction* (discounted `+25%` fleet-wide machine refurbishment or bulk research).

### 6. Visual Juice, Floating Feedback & Day/Night Shift Cycle (`mods/visual_juice/`)
Crisp in-world visual feedback, translucent atmospheric shift lighting, and quick speed controls (`Ctrl+Shift+J`):
- **Dynamic Day/Night Shift Lighting Cycle**: Pure-Lua translucent atmospheric tinting (*Morning*, *Day*, *Evening*, *Night*) drawn strictly above the map and below all UI dialogs, with optional **Night Bonus Mode** (`+25%` night/emergency cure payouts, `0.80x` patient flow, `+15%` Doctor/Nurse fatigue).
- **World-Space Floating Popups**: Smooth rising, fading pill popups rendered strictly above the hospital map and below all UI windows at `ui_scale = 1/2/3` with combined exact post-bonus cure payouts (`+$450 CURED!`), machine repairs (`REPAIRED!`), staff promotions (`PROMOTED!`), VIP awards, and cross-mod events from all 7 mods (skipping `$0` checks, capped at 8 active popups with deduplication, clear of the HUD Quick-Bar, 100% transient).
- **Settings & Quick Speed Toggle**: Toggle popup categories, Shift Cycle mode & preview, cycle duration and style presets, spawn sample popups, or switch between **Tactical Slow**, **Normal Speed**, and **Turbo 5x** (safely restoring vanilla tick rate before saves).

### 7. Strange Symptoms (`mods/strange_symptoms/`)
Adds 6 brand-new, save-safe, animation-verified 1997-style multi-stage conditions directly into CorsixTH's real disease system (`TheApp.diseases`, `Drug Casebook`, `Clinical Trials`, `Emergencies`):
- **6 Multi-Stage Conditions**: *Chronic Indecision* (`Psych -> Ward`), *Acute Stage Fright* (`Pharmacy -> Psych`, transparent visuals), *Heavy Metal Toxicity* (`Decontamination -> Ward`, glowing effect), *Terminal Bureaucracy* (`Ward -> Op. Theatre`), *Disco Fever* (`Fracture Clinic -> Psych`), and *Soda Geyser* (`Inflation -> Pharmacy`, swollen head).
- **Disease Codex (`Ctrl+Shift+D`) & Drug Casebook Guide**: Browse all 6 conditions, toggle individual diseases on/off, spawn test patients in Free Build, view a docked **Multi-Stage Cure Guide** inside vanilla `UICasebook`, and automatically publish first-discovery headlines to *The Daily Quack*.

</details>

<details><summary><strong>4 Total-Conversion Game Modes (launch from Main Menu "Game Modes")</strong></summary>

Each mode is strictly isolated via `ModLoader.isGameModeActive(id)` and persisted per savegame snapshot, so Classic Theme Hospital saves stay 100% untouched unless you launch or activate a mode:

### 8. 911 Trauma Command (`mods/mode_trauma_911/`, `Ctrl+Shift+1`)
Turns Theme Hospital into a high-adrenaline Emergency Triage & Disaster Command game:
- **Escalating Disaster Waves (DEFCON 1 to 5 & Endless)**: Every 18-26 days, spawns low-HP (`30%-55%`) mass-casualty waves (*10-Car Highway Pileup*, *Bio-Lab Chemical Spill*, *Midnight Concert Stampede*, *Alien Crash Site*) strictly from map-valid diseases.
- **Golden Hour Payouts & 3 DEFCON Protocols**: Fast cures earn up to `2.5x` Golden Hour cash bonuses while Code Blue deaths trigger `-$250` malpractice penalties; deploy **Divert Ambulances ($600, +10d)**, **Adrenaline Surge ($800, +25% HP hospital-wide)**, and **Code Blue Airlift ($1,200, +40% staff speed for 12d)**.

### 9. Back-Alley Syndicate (`mods/mode_black_market/`, `Ctrl+Shift+2`)
Transforms your clinic into an underground black-market medical empire:
- **Ministry Heat (`0%-100%`) & Shady Toggles**: Toggle **Smuggled Surplus Gear** (`-40%` machine cost, `65%` durability, `+5%` Heat) and **Cut-Rate Experimental Drugs** (`+55%` cure profit, `10%` side-effect risk). Push Heat to `85%+` and face a **15-day Ministry Raid Countdown** (`$3,500` fine & `-40` Rep unless cooled below `70%`).
- **Underground Ops & 3 Permanent Upgrades**: **Bribe VIP / Inspector ($1,200)**, **Launder Records ($850)**, **Off-Book VIP Contracts (+$3,000 Dirty Cash)**, **Sabotage Rival Clinic ($1,400 + Daily Quack scoop)**, plus permanent *Fake Medical Diplomas*, *Offshore Cayman Account*, and *Bribed Dispatchers*.

### 10. Chief Surgeon RPG (`mods/mode_chief_rpg/`, `Ctrl+Shift+3`)
Play as a physical Hero Doctor avatar (`Dr. <Your Name>`) with XP, levels, and active powers:
- **Physical Hero Avatar & Progression (Lv 1 to Lv 20)**: Spawns your persistent, quit-protected Chief Doctor with **Jump to Chief** and **Follow Camera** controls, earning XP from diagnoses, cures, surgery, research, and teaching to climb from *Intern* to *Medical Legend*.
- **3-Branch Skill Tree & 3 Active Abilities**: Upgrade *Sharp Insight*, *Golden Scalpel*, *Iron Endurance*, and *Mentor Aura*, and cast **Miracle Diagnosis** (100% instant diagnosis for 12d), **24-Hour Shift** (0% fatigue & `+50%` speed for 15d), and **Field Rescue** (`+35%` HP & `+20%` happiness to all waiting patients).

### 11. Roguelite Draft Climb (`mods/mode_roguelite_draft/`, `Ctrl+Shift+4`)
Reworks Theme Hospital's fixed room progression into a replayable roguelite deckbuilder climb:
- **Procedural Tech-Tree Lock & Stage Climb**: Starts fresh runs with only *GP Office*, *Staff Room*, and *Toilets* unlocked (filtering patient waves strictly to unlocked rooms so you never face impossible diseases), launching **Starter Draft #1** immediately and awarding new drafts on every Stage Clear (`10, 15, 20...` cures) or 35-day drop.
- **8 Department Packs & 8 Game-Changing Relics**: Draft 1 of 3 Department Packs (including *Land Expansion Grant* for a free map plot) with 1 reroll per draft, plus powerful Relics (*Titanium Parts*, *Overclocked GP*, *Tax Haven*, *Patient Magnet*, *VIP Red Carpet*, *Zero-Interest Gov Grant*, *Instant Blueprints*, *Miracle Ward*) every 2nd Stage.

</details>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Telemetry

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/metrics-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/metrics-light.svg">
  <img alt="QuackWorks local repository Lua line and file breakdown" src=".github/assets/metrics-dark.svg" width="100%">
</picture>

<details><summary><strong>Per-module Lua breakdown (79 files, 40,040 lines)</strong></summary>

| Component | Version | Lua Files | Lines |
| --- | --- | ---: | ---: |
| `loader/` | Core | 4 | 4,310 |
| `mods/room_blueprints/` | `v1.5.0` | 12 | 7,666 |
| `mods/director_qol/` | `v1.3.0` | 15 | 5,534 |
| `mods/rival_market/` | `v1.1.0` | 8 | 5,364 |
| `mods/living_staff/` | `v2.1.0` | 7 | 4,895 |
| `mods/hospital_rush/` | `v1.1.0` | 6 | 2,303 |
| `mods/strange_symptoms/` | `v1.1.0` | 5 | 1,437 |
| `mods/visual_juice/` | `v1.1.0` | 5 | 1,389 |
| `mods/mode_roguelite_draft/` | `v1.1.0` | 5 | 2,334 |
| `mods/mode_black_market/` | `v1.1.0` | 4 | 1,770 |
| `mods/mode_chief_rpg/` | `v1.1.0` | 4 | 1,676 |
| `mods/mode_trauma_911/` | `v1.1.0` | 4 | 1,362 |
| **Total (`loader/` + `mods/`)** | `v1.1.0` | **79** | **40,040** |

</details>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Reference

<details><summary><strong>Writing Your Own Mod (`mod.lua` + `init.lua`)</strong></summary>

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
-- game_ui_ready, map_editor_ready, world_exited, tick, world_tick, key_press,
-- window_focus, save_pre, save_post (plus custom ModLoader.emit events!)
ModLoader.on("game_ui_ready", function(ui, world)
  if ModLoader.isMapEditor(ui) then return end
  ModLoader.notify(ui, "My Cool Mod is active!")
end, MOD_ID)

-- Fault-isolated, save-safe method wrapping on any CorsixTH class
ModLoader.wrapMethod(Hospital, "updateCuredCounts", function(orig, self, patient, ...)
  local r1, r2 = orig(self, patient, ...)
  if self:isPlayerHospital() and patient and not patient.is_debug then
    self:receiveMoney(settings.bonus_cash, "Community Mod Cure Bonus")
    if ModLoader.emit then
      ModLoader.emit("floating_text", { entity = patient, text = "+$500 BONUS!", color = "gold" })
    end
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

</details>

<details><summary><strong>Key Rules for CorsixTH v0.70.3 Mods</strong></summary>

1. **`strict.lua` compliance**: Always use `local` for module variables and functions. Use `rawget(_G, "ClassName")` when checking optional globals, and declare dialogs with CorsixTH's `class "UIMyDialog" (UIResizable)`.
2. **`persistance.lua` save-game safety**: Never attach closures, functions, or custom tables to `TheApp.world`, `Hospital`, `Room`, `Entity`, or `GameUI`. Keep runtime state in module-local tables (cleared on `world_exited`), store persistent data with `ModLoader.saveData` / `ModLoader.loadData`, open dialogs via `ModLoader.openWindow(ui, win)` (so they auto-close before `persist.dump`), and pass class methods (`self.onClick`) rather than anonymous closures to `makeButton`.
3. **Localized strings (`TH.stringProxy`)**: Vanilla `.name` and `_S.*` values are `TH.stringProxy` userdata, not plain Lua strings. Use `ModLoader.unwrapString(val, fallback)` before `table.concat` or string comparisons.
4. **Map Editor safety**: Check `ModLoader.isMapEditor(ui)` if a hotkey or menu action is gameplay-only; `ModLoader` automatically skips gameplay `world_created`, `game_ui_ready`, and `world_tick` events inside Map Editor.
5. **`Font01V` glyphs & 4K scaling**: CorsixTH's default bevel-panel font (`Font01V`) does not include standard glyphs for `|`, `/`, `[`, `]`, `<`, `>`, or `#`. Prefer `-`, `,`, `:`, and `( )` in labels (or sanitize dynamic strings with `ModLoader.sanitizeFont01V`), and keep `UIResizable` dialogs within ~580x420 logical pixels so they fit cleanly at both `ui_scale = 1` and `ui_scale = 3`.

</details>

See [CHANGELOG.md](CHANGELOG.md) for release notes and [LICENSE](LICENSE) for the MIT License.
