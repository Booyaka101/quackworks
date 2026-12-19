<#
.SYNOPSIS
  Installs the QuackWorks Mod Loader and all mods in mods\ into CorsixTH v0.70.3.

.DESCRIPTION
  1. Backs up vanilla CorsixTH.lua to CorsixTH.lua.vanilla (once; never overwrites an existing backup).
  2. Injects a single idempotent bootstrap block into CorsixTH.lua before assert(TheApp:init()).
  3. Copies loader\mod_loader.lua and loader\mod_manager_dialog.lua into <GameDir>\Lua\.
  4. Copies all mods from mods\* into <AppDataDir>\Mods\ (preserving ModData\ and mods_enabled.lua).

.PARAMETER GameDir
  Path to the CorsixTH directory containing CorsixTH.lua and Lua\.

.PARAMETER AppDataDir
  Path to the CorsixTH user data directory (default: %APPDATA%\CorsixTH).

.PARAMETER Status
  Inspect and print current QuackWorks installation status (backup, bootstrap, loader files, and enabled mods) without modifying any files.
#>
[CmdletBinding()]
param(
  [string]$GameDir = "D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX",
  [string]$AppDataDir = (Join-Path $env:APPDATA "CorsixTH"),
  [switch]$Status
)

$ErrorActionPreference = "Stop"

$RepoRoot     = $PSScriptRoot
$LoaderSrcDir = Join-Path $RepoRoot "loader"
$ModsSrcDir   = Join-Path $RepoRoot "mods"

$CorsixLua    = Join-Path $GameDir "CorsixTH.lua"
$VanillaBak   = Join-Path $GameDir "CorsixTH.lua.vanilla"
$LuaDestDir   = Join-Path $GameDir "Lua"

$ModsDestDir  = Join-Path $AppDataDir "Mods"
$DataDestDir  = Join-Path $AppDataDir "ModData"

$StartMarker       = "-- >>> QUACKWORKS MOD LOADER START >>>"
$EndMarker         = "-- <<< QUACKWORKS MOD LOADER END <<<"
$LegacyStartMarker = "-- >>> CORSIXTH-PLUS MOD LOADER START >>>"
$LegacyEndMarker   = "-- <<< CORSIXTH-PLUS MOD LOADER END <<<"

$BootstrapBlock = @"
$StartMarker
do
  local _ml_ok, _ml_err = pcall(corsixth.require, "mod_loader")
  if not _ml_ok then
    print("[QuackWorks] Warning: Failed to load mod_loader: " .. tostring(_ml_err))
  end
end
$EndMarker
"@

function Write-Utf8NoBom {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Content
  )
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Remove-BootstrapBlock {
  param([string]$Text)
  $result = $Text
  foreach ($pair in @(
    @($StartMarker, $EndMarker),
    @($LegacyStartMarker, $LegacyEndMarker)
  )) {
    $pattern = "(?ms)[ \t]*\r?\n?" + [regex]::Escape($pair[0]) + ".*?" + [regex]::Escape($pair[1]) + "\r?\n?"
    $result = [regex]::Replace($result, $pattern, "`r`n")
  }
  return $result
}

$LoaderFiles = @("mod_loader.lua", "mod_manager_dialog.lua", "hud_quickbar.lua", "game_modes_dialog.lua")

function Show-InstallStatus {
  Write-Host "=== QuackWorks Status ===" -ForegroundColor Cyan
  Write-Host "Game dir:    $GameDir"
  Write-Host "AppData dir: $AppDataDir"

  # Vanilla backup
  if (Test-Path -LiteralPath $VanillaBak -PathType Leaf) {
    Write-Host "Vanilla backup:  PRESENT ($VanillaBak)" -ForegroundColor Green
  } else {
    Write-Host "Vanilla backup:  ABSENT" -ForegroundColor Yellow
  }

  # CorsixTH.lua bootstrap
  if (-not (Test-Path -LiteralPath $CorsixLua -PathType Leaf)) {
    Write-Host "CorsixTH.lua:    MISSING ($CorsixLua)" -ForegroundColor Red
  } else {
    $txt = [System.IO.File]::ReadAllText($CorsixLua)
    $count = ([regex]::Matches($txt, [regex]::Escape($StartMarker))).Count
    if ($count -eq 1) {
      Write-Host "CorsixTH.lua:    PATCHED (1 bootstrap block)" -ForegroundColor Green
    } elseif ($count -eq 0) {
      Write-Host "CorsixTH.lua:    VANILLA (not patched)" -ForegroundColor Yellow
    } else {
      Write-Host "CorsixTH.lua:    WARNING ($count bootstrap blocks found; re-run install.ps1)" -ForegroundColor Red
    }
  }

  # Loader files
  Write-Host "Loader files:"
  foreach ($file in $LoaderFiles) {
    $src  = Join-Path $LoaderSrcDir $file
    $dest = Join-Path $LuaDestDir $file
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
      Write-Host "  - $file : MISSING" -ForegroundColor Yellow
    } elseif (Test-Path -LiteralPath $src -PathType Leaf) {
      $hSrc  = (Get-FileHash -LiteralPath $src  -Algorithm SHA256).Hash
      $hDest = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
      if ($hSrc -eq $hDest) {
        Write-Host "  - $file : INSTALLED (up to date)" -ForegroundColor Green
      } else {
        Write-Host "  - $file : INSTALLED (out of date vs repo)" -ForegroundColor Yellow
      }
    } else {
      Write-Host "  - $file : INSTALLED" -ForegroundColor Green
    }
  }

  # Enabled state map from mods_enabled.lua
  $enabledStateFile = Join-Path $AppDataDir "mods_enabled.lua"
  $enabledMap = @{}
  if (Test-Path -LiteralPath $enabledStateFile -PathType Leaf) {
    $enabledText = [System.IO.File]::ReadAllText($enabledStateFile)
    $kvMatches = [regex]::Matches($enabledText, '(?:\["([^"]+)"\]|([A-Za-z_][A-Za-z0-9_]*))\s*=\s*(true|false)')
    foreach ($m in $kvMatches) {
      $modKey = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
      $enabledMap[$modKey] = ($m.Groups[3].Value -eq "true")
    }
  }

  # Installed mods in AppData\Mods
  Write-Host "Installed mods ($ModsDestDir):"
  if (Test-Path -LiteralPath $ModsDestDir -PathType Container) {
    $dirs = Get-ChildItem -LiteralPath $ModsDestDir -Directory | Sort-Object Name
    $foundAny = $false
    foreach ($d in $dirs) {
      $manifest = Join-Path $d.FullName "mod.lua"
      if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { continue }
      $foundAny = $true
      $stateLabel = if ($enabledMap.ContainsKey($d.Name)) {
        if ($enabledMap[$d.Name]) { "ENABLED" } else { "DISABLED" }
      } else {
        "DEFAULT"
      }
      $color = if ($stateLabel -eq "DISABLED") { "DarkGray" } else { "Green" }
      Write-Host "  - $($d.Name) : $stateLabel" -ForegroundColor $color
    }
    if (-not $foundAny) {
      Write-Host "  (none)" -ForegroundColor DarkGray
    }
  } else {
    Write-Host "  (Mods directory does not exist)" -ForegroundColor DarkGray
  }
}

if ($Status) {
  Show-InstallStatus
  return
}

Write-Host "=== QuackWorks Installer ===" -ForegroundColor Cyan
Write-Host "Game dir:    $GameDir"
Write-Host "AppData dir: $AppDataDir"

# 1. Validate paths
if (-not (Test-Path -LiteralPath $CorsixLua -PathType Leaf)) {
  throw "CorsixTH.lua not found at '$CorsixLua'. Pass -GameDir to specify your CorsixTH folder."
}
if (-not (Test-Path -LiteralPath $LuaDestDir -PathType Container)) {
  throw "CorsixTH Lua directory not found at '$LuaDestDir'."
}

foreach ($file in $LoaderFiles) {
  $src = Join-Path $LoaderSrcDir $file
  if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
    throw "Required loader file missing: '$src'"
  }
}

# 2. Backup vanilla CorsixTH.lua once (never overwrite an existing backup)
if (-not (Test-Path -LiteralPath $VanillaBak -PathType Leaf)) {
  $currentText = [System.IO.File]::ReadAllText($CorsixLua)
  if ($currentText.Contains($StartMarker) -or $currentText.Contains($LegacyStartMarker)) {
    Write-Warning "CorsixTH.lua already contains a QuackWorks loader block, but CorsixTH.lua.vanilla was missing. Reconstructing clean vanilla backup."
    $cleanText = Remove-BootstrapBlock -Text $currentText
    Write-Utf8NoBom -Path $VanillaBak -Content $cleanText
  } else {
    Copy-Item -LiteralPath $CorsixLua -Destination $VanillaBak
    Write-Host "[OK] Created vanilla backup: $VanillaBak" -ForegroundColor Green
  }
} else {
  Write-Host "[OK] Preserving existing vanilla backup: $VanillaBak" -ForegroundColor DarkGray
}

# 3. Inject idempotent 1-block bootstrap into CorsixTH.lua (derived cleanly from vanilla backup)
$vanillaText = [System.IO.File]::ReadAllText($VanillaBak)
$baseText    = Remove-BootstrapBlock -Text $vanillaText

$initPattern = '(?m)^assert\(TheApp:init\(\)\)'
if (-not [regex]::IsMatch($baseText, $initPattern)) {
  throw "Could not find 'assert(TheApp:init())' anchor in '$VanillaBak'. Refusing to patch CorsixTH.lua."
}

$replacement = ($BootstrapBlock.TrimEnd("`r", "`n")) + "`r`nassert(TheApp:init())"
$patchedText = [regex]::Replace($baseText, $initPattern, { param($m) $replacement }, 1)

# Sanity check: marker must appear exactly once
$markerCount = ([regex]::Matches($patchedText, [regex]::Escape($StartMarker))).Count
if ($markerCount -ne 1) {
  throw "Unexpected bootstrap block count ($markerCount) after patching CorsixTH.lua."
}

Write-Utf8NoBom -Path $CorsixLua -Content $patchedText
Write-Host "[OK] Injected QuackWorks bootstrap into $CorsixLua" -ForegroundColor Green

# 4. Copy loader files into <GameDir>\Lua\
foreach ($file in $LoaderFiles) {
  $src  = Join-Path $LoaderSrcDir $file
  $dest = Join-Path $LuaDestDir $file
  Copy-Item -LiteralPath $src -Destination $dest -Force
  Write-Host "[OK] Installed loader: $dest" -ForegroundColor Green
}

# 5. Ensure AppData\CorsixTH\Mods and ModData exist
if (-not (Test-Path -LiteralPath $ModsDestDir -PathType Container)) {
  New-Item -ItemType Directory -Path $ModsDestDir -Force | Out-Null
}
if (-not (Test-Path -LiteralPath $DataDestDir -PathType Container)) {
  New-Item -ItemType Directory -Path $DataDestDir -Force | Out-Null
}

# 6. Copy all mods from mods\* into AppData\CorsixTH\Mods\<id>\
# Migrate legacy ModData folder (bullfrog_diseases -> strange_symptoms) once if present
$LegacyModData = Join-Path $DataDestDir "bullfrog_diseases"
$NewModData    = Join-Path $DataDestDir "strange_symptoms"
if ((Test-Path -LiteralPath $LegacyModData -PathType Container) -and -not (Test-Path -LiteralPath $NewModData -PathType Container)) {
  Copy-Item -LiteralPath $LegacyModData -Destination $NewModData -Recurse -Force
  Write-Host "[OK] Migrated ModData: bullfrog_diseases -> strange_symptoms" -ForegroundColor Green
}

# Track QuackWorks-managed mod folders so removed official mods are cleaned up
# without ever deleting third-party user mods.
$ManagedFile       = Join-Path $AppDataDir ".quackworks_managed.txt"
$LegacyManagedFile = Join-Path $AppDataDir ".corsixth_plus_managed.txt"
$prevManaged = @()
foreach ($mf in @($ManagedFile, $LegacyManagedFile)) {
  if (Test-Path -LiteralPath $mf -PathType Leaf) {
    $prevManaged += @(Get-Content -LiteralPath $mf | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" })
  }
}
$prevManaged = @($prevManaged | Select-Object -Unique)

$installedMods = @()
if (Test-Path -LiteralPath $ModsSrcDir -PathType Container) {
  $modDirs = Get-ChildItem -LiteralPath $ModsSrcDir -Directory | Sort-Object Name
  foreach ($dir in $modDirs) {
    $manifest = Join-Path $dir.FullName "mod.lua"
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
      Write-Host "[SKIP] $($dir.Name) (no mod.lua manifest)" -ForegroundColor Yellow
      continue
    }
    $targetDir = Join-Path $ModsDestDir $dir.Name
    if (Test-Path -LiteralPath $targetDir -PathType Container) {
      Remove-Item -LiteralPath $targetDir -Recurse -Force
    }
    Copy-Item -LiteralPath $dir.FullName -Destination $targetDir -Recurse -Force
    $installedMods += $dir.Name
    Write-Host "[OK] Installed mod: $($dir.Name) -> $targetDir" -ForegroundColor Green
  }
} else {
  Write-Host "[INFO] No mods\ directory found yet at '$ModsSrcDir' (loader installed)." -ForegroundColor Yellow
}

foreach ($oldMod in $prevManaged) {
  if ($installedMods -notcontains $oldMod) {
    $staleDir = Join-Path $ModsDestDir $oldMod
    if (Test-Path -LiteralPath $staleDir -PathType Container) {
      Remove-Item -LiteralPath $staleDir -Recurse -Force
      Write-Host "[OK] Removed stale QuackWorks mod: $oldMod" -ForegroundColor Yellow
    }
  }
}
Write-Utf8NoBom -Path $ManagedFile -Content (($installedMods -join "`r`n") + "`r`n")
if (Test-Path -LiteralPath $LegacyManagedFile -PathType Leaf) {
  Remove-Item -LiteralPath $LegacyManagedFile -Force
}

Write-Host ""
Write-Host "Installation complete!" -ForegroundColor Cyan
Write-Host "  Loader files: $($LoaderFiles -join ', ')"
if ($installedMods.Count -gt 0) {
  Write-Host "  Mods installed ($($installedMods.Count)): $($installedMods -join ', ')"
} else {
  Write-Host "  Mods installed: 0"
}
Write-Host "  Launch CorsixTH and click 'Mods' on the Main Menu or press Ctrl+F9 anytime."
