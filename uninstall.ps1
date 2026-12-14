<#
.SYNOPSIS
  Uninstalls the QuackWorks Mod Loader and restores vanilla CorsixTH.lua.

.DESCRIPTION
  1. Restores CorsixTH.lua from CorsixTH.lua.vanilla (or strips the bootstrap block cleanly if backup is absent).
  2. Removes mod_loader.lua and mod_manager_dialog.lua from <GameDir>\Lua\.
  3. By default preserves user mods and mod data in <AppDataDir>\Mods\ and <AppDataDir>\ModData\.
     Pass -RemoveMods to delete <AppDataDir>\Mods\ and -RemoveData to delete ModData\ & mods_enabled.lua.

.PARAMETER GameDir
  Path to the CorsixTH directory containing CorsixTH.lua and Lua\.

.PARAMETER AppDataDir
  Path to the CorsixTH user data directory (default: %APPDATA%\CorsixTH).

.PARAMETER RemoveMods
  Also remove installed mods in <AppDataDir>\Mods\.

.PARAMETER RemoveData
  Also remove saved mod data (<AppDataDir>\ModData\ and mods_enabled.lua).
#>
[CmdletBinding()]
param(
  [string]$GameDir = "D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX",
  [string]$AppDataDir = (Join-Path $env:APPDATA "CorsixTH"),
  [switch]$RemoveMods,
  [switch]$RemoveData
)

$ErrorActionPreference = "Stop"

$CorsixLua    = Join-Path $GameDir "CorsixTH.lua"
$VanillaBak   = Join-Path $GameDir "CorsixTH.lua.vanilla"
$LuaDestDir   = Join-Path $GameDir "Lua"

$StartMarker       = "-- >>> QUACKWORKS MOD LOADER START >>>"
$EndMarker         = "-- <<< QUACKWORKS MOD LOADER END <<<"
$LegacyStartMarker = "-- >>> CORSIXTH-PLUS MOD LOADER START >>>"
$LegacyEndMarker   = "-- <<< CORSIXTH-PLUS MOD LOADER END <<<"

function Write-Utf8NoBom {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Content
  )
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

Write-Host "=== QuackWorks Uninstaller ===" -ForegroundColor Cyan
Write-Host "Game dir:    $GameDir"
Write-Host "AppData dir: $AppDataDir"

# 1. Restore CorsixTH.lua
if (Test-Path -LiteralPath $VanillaBak -PathType Leaf) {
  Copy-Item -LiteralPath $VanillaBak -Destination $CorsixLua -Force
  Remove-Item -LiteralPath $VanillaBak -Force
  Write-Host "[OK] Restored vanilla CorsixTH.lua from backup and removed CorsixTH.lua.vanilla" -ForegroundColor Green
} elseif (Test-Path -LiteralPath $CorsixLua -PathType Leaf) {
  $currentText = [System.IO.File]::ReadAllText($CorsixLua)
  if ($currentText.Contains($StartMarker) -or $currentText.Contains($LegacyStartMarker)) {
    $cleanText = $currentText
    foreach ($pair in @(
      @($StartMarker, $EndMarker),
      @($LegacyStartMarker, $LegacyEndMarker)
    )) {
      $pattern = "(?ms)[ \t]*\r?\n?" + [regex]::Escape($pair[0]) + ".*?" + [regex]::Escape($pair[1]) + "\r?\n?"
      $cleanText = [regex]::Replace($cleanText, $pattern, "`r`n")
    }
    Write-Utf8NoBom -Path $CorsixLua -Content $cleanText
    Write-Host "[OK] Stripped QuackWorks bootstrap block from CorsixTH.lua" -ForegroundColor Green
  } else {
    Write-Host "[OK] CorsixTH.lua is already vanilla." -ForegroundColor DarkGray
  }
} else {
  Write-Warning "CorsixTH.lua not found at '$CorsixLua'."
}

# 2. Remove loader files from <GameDir>\Lua\
$LoaderFiles = @("mod_loader.lua", "mod_manager_dialog.lua", "hud_quickbar.lua", "game_modes_dialog.lua")
foreach ($file in $LoaderFiles) {
  $target = Join-Path $LuaDestDir $file
  if (Test-Path -LiteralPath $target -PathType Leaf) {
    Remove-Item -LiteralPath $target -Force
    Write-Host "[OK] Removed loader file: $target" -ForegroundColor Green
  } else {
    Write-Host "[OK] Loader file already absent: $target" -ForegroundColor DarkGray
  }
}

# 3. Optional cleanup of Mods and ModData
if ($RemoveMods) {
  $modsDir = Join-Path $AppDataDir "Mods"
  if (Test-Path -LiteralPath $modsDir -PathType Container) {
    Remove-Item -LiteralPath $modsDir -Recurse -Force
    Write-Host "[OK] Removed mods directory: $modsDir" -ForegroundColor Green
  }
  foreach ($mf in @(
    (Join-Path $AppDataDir ".quackworks_managed.txt"),
    (Join-Path $AppDataDir ".corsixth_plus_managed.txt")
  )) {
    if (Test-Path -LiteralPath $mf -PathType Leaf) {
      Remove-Item -LiteralPath $mf -Force
    }
  }
} else {
  Write-Host "[INFO] Preserved user mods in $(Join-Path $AppDataDir 'Mods') (pass -RemoveMods to delete)." -ForegroundColor DarkGray
}

if ($RemoveData) {
  $dataDir = Join-Path $AppDataDir "ModData"
  if (Test-Path -LiteralPath $dataDir -PathType Container) {
    Remove-Item -LiteralPath $dataDir -Recurse -Force
    Write-Host "[OK] Removed mod data directory: $dataDir" -ForegroundColor Green
  }
  $enabledFile = Join-Path $AppDataDir "mods_enabled.lua"
  if (Test-Path -LiteralPath $enabledFile -PathType Leaf) {
    Remove-Item -LiteralPath $enabledFile -Force
    Write-Host "[OK] Removed enabled state file: $enabledFile" -ForegroundColor Green
  }
} else {
  Write-Host "[INFO] Preserved mod settings/data in $AppDataDir (pass -RemoveData to delete)." -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "Uninstall complete! CorsixTH is back to vanilla." -ForegroundColor Cyan
