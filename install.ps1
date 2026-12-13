<#
.SYNOPSIS
  Installs the CorsixTH+ Mod Loader and all mods in mods\ into CorsixTH v0.70.3.

.DESCRIPTION
  1. Backs up vanilla CorsixTH.lua to CorsixTH.lua.vanilla (once; never overwrites an existing backup).
  2. Injects a single idempotent bootstrap block into CorsixTH.lua before assert(TheApp:init()).
  3. Copies loader\mod_loader.lua and loader\mod_manager_dialog.lua into <GameDir>\Lua\.
  4. Copies all mods from mods\* into <AppDataDir>\Mods\ (preserving ModData\ and mods_enabled.lua).

.PARAMETER GameDir
  Path to the CorsixTH directory containing CorsixTH.lua and Lua\.

.PARAMETER AppDataDir
  Path to the CorsixTH user data directory (default: %APPDATA%\CorsixTH).
#>
[CmdletBinding()]
param(
  [string]$GameDir = "D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX",
  [string]$AppDataDir = (Join-Path $env:APPDATA "CorsixTH")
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

$StartMarker  = "-- >>> CORSIXTH-PLUS MOD LOADER START >>>"
$EndMarker    = "-- <<< CORSIXTH-PLUS MOD LOADER END <<<"

$BootstrapBlock = @"
$StartMarker
do
  local _ml_ok, _ml_err = pcall(corsixth.require, "mod_loader")
  if not _ml_ok then
    print("[CorsixTH+] Warning: Failed to load mod_loader: " .. tostring(_ml_err))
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
  $pattern = "(?ms)[ \t]*\r?\n?" + [regex]::Escape($StartMarker) + ".*?" + [regex]::Escape($EndMarker) + "\r?\n?"
  return [regex]::Replace($Text, $pattern, "`r`n")
}

Write-Host "=== CorsixTH+ Installer ===" -ForegroundColor Cyan
Write-Host "Game dir:    $GameDir"
Write-Host "AppData dir: $AppDataDir"

# 1. Validate paths
if (-not (Test-Path -LiteralPath $CorsixLua -PathType Leaf)) {
  throw "CorsixTH.lua not found at '$CorsixLua'. Pass -GameDir to specify your CorsixTH folder."
}
if (-not (Test-Path -LiteralPath $LuaDestDir -PathType Container)) {
  throw "CorsixTH Lua directory not found at '$LuaDestDir'."
}

$LoaderFiles = @("mod_loader.lua", "mod_manager_dialog.lua")
foreach ($file in $LoaderFiles) {
  $src = Join-Path $LoaderSrcDir $file
  if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
    throw "Required loader file missing: '$src'"
  }
}

# 2. Backup vanilla CorsixTH.lua once (never overwrite an existing backup)
if (-not (Test-Path -LiteralPath $VanillaBak -PathType Leaf)) {
  $currentText = [System.IO.File]::ReadAllText($CorsixLua)
  if ($currentText.Contains($StartMarker)) {
    Write-Warning "CorsixTH.lua already contains a CorsixTH+ block, but CorsixTH.lua.vanilla was missing. Reconstructing clean vanilla backup."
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
Write-Host "[OK] Injected CorsixTH+ bootstrap into $CorsixLua" -ForegroundColor Green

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
$installedMods = @()
if (Test-Path -LiteralPath $ModsSrcDir -PathType Container) {
  $modDirs = Get-ChildItem -LiteralPath $ModsSrcDir -Directory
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

Write-Host ""
Write-Host "Installation complete!" -ForegroundColor Cyan
Write-Host "  Loader files: $($LoaderFiles -join ', ')"
if ($installedMods.Count -gt 0) {
  Write-Host "  Mods installed ($($installedMods.Count)): $($installedMods -join ', ')"
} else {
  Write-Host "  Mods installed: 0"
}
Write-Host "  Launch CorsixTH and click 'Mods' on the Main Menu or press F9 anytime."
