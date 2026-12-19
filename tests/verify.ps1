<#
.SYNOPSIS
    Verification harness for QuackWorks (Lua 5.5 syntax, manifests, strict.lua lints,
    install idempotency, live CorsixTH launch, gamelog audit, and optional E2E UI/save-load test).
#>
[CmdletBinding()]
param(
    [switch]$SkipLive,
    [switch]$RequireAllMods,
    [switch]$E2E,
    [switch]$TestUninstall,
    [string]$GameDir = "D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX",
    [string]$AppDataDir = (Join-Path $env:APPDATA "CorsixTH"),
    [string]$ScreenshotDir = "",
    [string]$SaveFile = "",
    [int]$BootWaitSeconds = 10,
    [int]$E2ETimeoutSeconds = 120
)

$ErrorActionPreference = "Stop"

$TestsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoDir = Split-Path -Parent $TestsDir
$LuaCheckPy = Join-Path $TestsDir "lua_check.py"
$LuaDll = Join-Path $GameDir "lua.dll"
$GameExe = Join-Path $GameDir "Theme Hospital.exe"
$CorsixTHLua = Join-Path $GameDir "CorsixTH.lua"
$CorsixTHVanilla = Join-Path $GameDir "CorsixTH.lua.vanilla"
$LogsDir = Join-Path $AppDataDir "Logs"
$ModsDir = Join-Path $AppDataDir "Mods"
$SavesDir = Join-Path $AppDataDir "Saves"

$script:Failures = New-Object System.Collections.Generic.List[string]

function Write-Section([string]$Title) {
    Write-Host ""
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

function Add-Failure([string]$Msg) {
    $script:Failures.Add($Msg)
    Write-Host "[FAIL] $Msg" -ForegroundColor Red
}

function Write-Pass([string]$Msg) {
    Write-Host "[PASS] $Msg" -ForegroundColor Green
}

function Stop-SpecificProcess([System.Diagnostics.Process]$Proc) {
    if ($null -eq $Proc) { return }
    try {
        if (-not $Proc.HasExited) {
            # Try polite close first, then force-stop ONLY this exact PID.
            $null = $Proc.CloseMainWindow()
            $exited = $Proc.WaitForExit(3000)
            if (-not $exited -and -not $Proc.HasExited) {
                Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue
                $null = $Proc.WaitForExit(3000)
            }
        }
    } catch {
        # Process already exited.
    }
}

function Get-NewestLogFile([string]$Dir, [datetime]$AfterUtc) {
    if (-not (Test-Path $Dir)) { return $null }
    $logs = Get-ChildItem -Path $Dir -Filter "*gamelog.txt" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTimeUtc -ge $AfterUtc.AddSeconds(-2) } |
        Sort-Object LastWriteTimeUtc -Descending
    if ($logs -and $logs.Count -gt 0) {
        return $logs[0]
    }
    return $null
}

function Inspect-ProcessLogs([string]$LogPath, [string]$StdOutPath, [string]$StdErrPath, [string]$Label) {
    $ok = $true
    if (-not $LogPath -or -not (Test-Path $LogPath)) {
        Add-Failure "${Label}: No gamelog file produced in $LogsDir"
        $ok = $false
    } else {
        $content = Get-Content -Path $LogPath -Raw
        Write-Host "--- Gamelog ($Label): $LogPath ---" -ForegroundColor DarkGray
        Write-Host $content.TrimEnd()
        if ($content -match "attempt to |undeclared variable|stack traceback:|syntax error|Lua error|assertion failed") {
            Add-Failure "${Label}: Gamelog contains Lua error indicators"
            $ok = $false
        }
    }

    $combined = ""
    if ($StdOutPath -and (Test-Path $StdOutPath)) {
        $outText = Get-Content -Path $StdOutPath -Raw
        if ($outText) {
            Write-Host "--- Stdout ($Label) ---" -ForegroundColor DarkGray
            Write-Host $outText.TrimEnd()
            $combined += "`n" + $outText
        }
    }
    if ($StdErrPath -and (Test-Path $StdErrPath)) {
        $errText = Get-Content -Path $StdErrPath -Raw
        if ($errText) {
            Write-Host "--- Stderr ($Label) ---" -ForegroundColor DarkGray
            Write-Host $errText.TrimEnd()
            $combined += "`n" + $errText
        }
    }

    $errorPatterns = @(
        "ERROR (",
        "FATAL bootstrap error",
        "Compile error:",
        "Runtime error:",
        "Manifest error:",
        "attempt to ",
        "undeclared variable",
        "stack traceback:",
        "Failed to load mod_loader"
    )
    $matched = @()
    foreach ($pat in $errorPatterns) {
        if ($combined -match [regex]::Escape($pat)) {
            $matched += $pat
        }
    }
    if ($matched.Count -gt 0) {
        Add-Failure "${Label}: Stdout/Stderr contains error indicators: $($matched -join ', ')"
        $ok = $false
    }

    if ($ok) {
        Write-Pass "${Label}: Gamelog & stdout/stderr clean (0 Lua/ModLoader errors)"
    }
    return $ok
}

# 1. Static Lua 5.5 syntax + manifest + strict lints
Write-Section "1. Lua 5.5 Syntax, Manifest & Strict Lints"
$pyArgs = @($LuaCheckPy, "--repo", $RepoDir, "--lua-dll", $LuaDll)
if ($RequireAllMods) {
    $pyArgs += @("--require-mods", "room_blueprints,director_qol,hospital_rush,living_staff,rival_market,visual_juice,strange_symptoms,mode_trauma_911,mode_black_market,mode_chief_rpg,mode_roguelite_draft")
}
$pyOut = & python @pyArgs 2>&1
$pyExit = $LASTEXITCODE
$pyOut | ForEach-Object { Write-Host $_ }
if ($pyExit -ne 0) {
    Add-Failure "lua_check.py reported failures (exit $pyExit)"
} else {
    Write-Pass "All Lua 5.5 syntax, manifest, and strict checks passed"
}

if ($SkipLive -and -not $E2E) {
    Write-Section "Summary (Static Only)"
    if ($script:Failures.Count -gt 0) {
        Write-Host "FAILED ($($script:Failures.Count) failure(s))" -ForegroundColor Red
        exit 1
    }
    Write-Host "ALL STATIC CHECKS PASSED" -ForegroundColor Green
    exit 0
}

# 2. Install, Optional Uninstall Round-Trip & Idempotency Check
Write-Section "2. install.ps1 Execution & Idempotency"
$installScript = Join-Path $RepoDir "install.ps1"
$uninstallScript = Join-Path $RepoDir "uninstall.ps1"
if (-not (Test-Path $installScript)) {
    Add-Failure "install.ps1 not found at $installScript"
} else {
    if ($TestUninstall -and (Test-Path $uninstallScript)) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $uninstallScript
        $leftoverLoaders = Get-ChildItem (Join-Path $RepoDir "loader") -Filter "*.lua" -File |
            Where-Object { Test-Path (Join-Path $GameDir ("Lua\" + $_.Name)) }
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "uninstall.ps1 failed during round-trip check (exit $LASTEXITCODE)"
        } elseif (($leftoverLoaders.Count -gt 0) -or (Test-Path $CorsixTHVanilla)) {
            Add-Failure "uninstall.ps1 left loader files ($($leftoverLoaders.Name -join ', ')) or CorsixTH.lua.vanilla behind"
        } else {
            Write-Pass "uninstall.ps1 cleanly restored vanilla CorsixTH.lua and removed all loader files"
        }
    }

    & powershell -NoProfile -ExecutionPolicy Bypass -File $installScript
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "First install.ps1 run failed (exit $LASTEXITCODE)"
    } else {
        if (-not (Test-Path $CorsixTHVanilla)) {
            Add-Failure "CorsixTH.lua.vanilla backup was not created"
        } else {
            $vanillaHash1 = (Get-FileHash $CorsixTHVanilla -Algorithm SHA256).Hash
            $bootContent1 = Get-Content -Path $CorsixTHLua -Raw

            # Run a second time to verify idempotency and backup preservation.
            & powershell -NoProfile -ExecutionPolicy Bypass -File $installScript
            if ($LASTEXITCODE -ne 0) {
                Add-Failure "Second install.ps1 run failed (exit $LASTEXITCODE)"
            } else {
                $vanillaHash2 = (Get-FileHash $CorsixTHVanilla -Algorithm SHA256).Hash
                $bootContent2 = Get-Content -Path $CorsixTHLua -Raw
                if ($vanillaHash1 -ne $vanillaHash2) {
                    Add-Failure "install.ps1 overwrote CorsixTH.lua.vanilla on second run"
                } elseif ($bootContent1 -ne $bootContent2) {
                    Add-Failure "install.ps1 is not idempotent (CorsixTH.lua changed on second run)"
                } else {
                    Write-Pass "install.ps1 succeeded twice idempotently; vanilla backup preserved"
                    $statusOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $installScript -Status 2>&1
                    if ($LASTEXITCODE -ne 0) {
                        Add-Failure "install.ps1 -Status failed (exit $LASTEXITCODE)"
                    } else {
                        $statusText = ($statusOut -join "`n")
                        if ($statusText -match "out of date") {
                            Add-Failure "install.ps1 -Status reported out-of-date loader files right after install"
                        } else {
                            Write-Pass "install.ps1 -Status clean (loader up to date)"
                        }
                    }
                }
            }
        }
    }
}

# 3. Clean Live Main Menu Boot Check (no test mods present)
if (-not $SkipLive -and $script:Failures.Count -eq 0) {
    Write-Section "3. Live CorsixTH Clean Boot (Main Menu)"
    $startUtc = [DateTime]::UtcNow
    $bootOut = Join-Path $env:TEMP "quackworks_boot_stdout.log"
    $bootErr = Join-Path $env:TEMP "quackworks_boot_stderr.log"
    if (Test-Path $bootOut) { Remove-Item $bootOut -Force }
    if (Test-Path $bootErr) { Remove-Item $bootErr -Force }

    $tmpBootCfg = Join-Path $AppDataDir "_verify_boot_config.txt"
    $origCfg = Join-Path $AppDataDir "config.txt"
    $bootArgs = @()
    if (Test-Path $origCfg) {
        $cfgTxt = Get-Content -Path $origCfg -Raw
        $cfgTxt = [regex]::Replace($cfgTxt, "(?m)^play_intro\s*=\s*true", "play_intro = false")
        [System.IO.File]::WriteAllText($tmpBootCfg, $cfgTxt, (New-Object System.Text.UTF8Encoding($false)))
        $bootArgs = @("--config-file=$tmpBootCfg")
    }

    $proc = $null
    try {
        $proc = Start-Process -FilePath $GameExe -ArgumentList $bootArgs -WorkingDirectory $GameDir `
            -RedirectStandardOutput $bootOut -RedirectStandardError $bootErr -PassThru
        Write-Host "Launched Theme Hospital.exe (PID $($proc.Id)); waiting ${BootWaitSeconds}s..."
        Start-Sleep -Seconds $BootWaitSeconds
        if ($proc.HasExited) {
            Add-Failure "Live Boot: CorsixTH exited prematurely with code $($proc.ExitCode)"
        } else {
            Write-Pass "Live Boot: CorsixTH remained running cleanly for ${BootWaitSeconds}s"
        }
    } finally {
        Stop-SpecificProcess $proc
        Start-Sleep -Milliseconds 800
        if (Test-Path $tmpBootCfg) { Remove-Item $tmpBootCfg -Force -ErrorAction SilentlyContinue }
    }

    $logFile = Get-NewestLogFile -Dir $LogsDir -AfterUtc $startUtc
    $null = Inspect-ProcessLogs -LogPath ($logFile.FullName) -StdOutPath $bootOut -StdErrPath $bootErr -Label "Live Boot"
    if (Test-Path $bootOut) { Remove-Item $bootOut -Force -ErrorAction SilentlyContinue }
    if (Test-Path $bootErr) { Remove-Item $bootErr -Force -ErrorAction SilentlyContinue }
}

# 4. Optional E2E In-Game Driver (UI dialogs, save/load, screenshots)
if ($E2E -and $script:Failures.Count -eq 0) {
    Write-Section "4. Live E2E In-Game & Save/Load Verification"
    $driverTemplateDir = Join-Path $TestsDir "e2e_driver"
    if (-not (Test-Path (Join-Path $driverTemplateDir "mod.lua"))) {
        Add-Failure "E2E driver template not found at $driverTemplateDir"
    } else {
        if (-not $ScreenshotDir) {
            $ScreenshotDir = Join-Path $env:TEMP "quackworks_e2e_shots"
        }
        if (-not (Test-Path $ScreenshotDir)) {
            New-Item -ItemType Directory -Path $ScreenshotDir -Force | Out-Null
        }

        # Pick save file if not explicitly provided.
        if (-not $SaveFile) {
            $autoDir = Join-Path $SavesDir "Autosaves"
            $latestAuto = Get-ChildItem -Path $autoDir -Filter "*.sav" -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
            if ($latestAuto) {
                $SaveFile = "Autosaves\$($latestAuto.Name)"
            }
        }
        if (-not $SaveFile) {
            Add-Failure "E2E: No savegame found under $SavesDir\Autosaves"
        } else {
            $stagedDriverDir = Join-Path $ModsDir "_verify_driver"
            $reportPath = Join-Path $env:TEMP "quackworks_e2e_report.txt"
            $cfgLuaPath = Join-Path $stagedDriverDir "config_generated.lua"
            $testSavePath = Join-Path $SavesDir "_verify_roundtrip.sav"
            $e2eOut = Join-Path $env:TEMP "quackworks_e2e_stdout.log"
            $e2eErr = Join-Path $env:TEMP "quackworks_e2e_stderr.log"
            $tmpE2eCfg = Join-Path $AppDataDir "_verify_e2e_config.txt"
            $origCfg = Join-Path $AppDataDir "config.txt"
            $enabledPath = Join-Path $AppDataDir "mods_enabled.lua"
            $enabledBackup = if (Test-Path $enabledPath) { Get-Content -Path $enabledPath -Raw } else { $null }
            $clipFilePath = Join-Path $AppDataDir "clipboard.txt"
            $clipFileExisted = Test-Path $clipFilePath
            $clipFileBackup = if ($clipFileExisted) { Get-Content -Path $clipFilePath -Raw } else { $null }
            $clipboardBackup = $null
            try { $clipboardBackup = Get-Clipboard -Raw -ErrorAction SilentlyContinue } catch {}
            $modDataDir = Join-Path $AppDataDir "ModData"
            $modDataBackup = Join-Path $env:TEMP "quackworks_moddata_backup"
            if (Test-Path $modDataBackup) { Remove-Item $modDataBackup -Recurse -Force -ErrorAction SilentlyContinue }
            if (Test-Path $modDataDir) { Copy-Item -Path $modDataDir -Destination $modDataBackup -Recurse -Force }
            $autoDirBackupSrc = Join-Path $SavesDir "Autosaves"
            $autoDirBackup = Join-Path $env:TEMP "quackworks_autosaves_backup"
            if (Test-Path $autoDirBackup) { Remove-Item $autoDirBackup -Recurse -Force -ErrorAction SilentlyContinue }
            if (Test-Path $autoDirBackupSrc) { Copy-Item -Path $autoDirBackupSrc -Destination $autoDirBackup -Recurse -Force }

            if (Test-Path $reportPath) { Remove-Item $reportPath -Force }
            if (Test-Path $testSavePath) { Remove-Item $testSavePath -Force }
            if (Test-Path $e2eOut) { Remove-Item $e2eOut -Force }
            if (Test-Path $e2eErr) { Remove-Item $e2eErr -Force }

            $proc = $null
            $startUtc = [DateTime]::UtcNow
            try {
                # Start E2E with default loader settings (finally restores full $modDataBackup).
                $loaderSettingsPath = Join-Path $modDataDir "loader\settings.lua"
                if (Test-Path $loaderSettingsPath) { Remove-Item $loaderSettingsPath -Force -ErrorAction SilentlyContinue }
                if (Test-Path $stagedDriverDir) { Remove-Item $stagedDriverDir -Recurse -Force }
                Copy-Item -Path $driverTemplateDir -Destination $stagedDriverDir -Recurse -Force

                # Escape backslashes for Lua string literals.
                $luaReport = $reportPath.Replace("\", "\\")
                $luaShots = $ScreenshotDir.Replace("\", "\\")
                $luaSave = $testSavePath.Replace("\", "\\")
                $cfgBody = @"
return {
  report_path = "$luaReport",
  screenshot_dir = "$luaShots",
  test_save_path = "$luaSave",
}
"@
                [System.IO.File]::WriteAllText($cfgLuaPath, $cfgBody, (New-Object System.Text.UTF8Encoding($false)))

                # Ensure all discovered mods + _verify_driver are enabled during E2E (original mods_enabled.lua is restored in finally).
                $e2eEnabledLines = @("return {")
                $e2eEnabledLines += "  _verify_driver = true,"
                foreach ($mDir in (Get-ChildItem -Path $ModsDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
                    if ($mDir.Name -ne "_verify_driver") {
                        $e2eEnabledLines += "  $($mDir.Name) = true,"
                    }
                }
                $e2eEnabledLines += "}"
                [System.IO.File]::WriteAllText($enabledPath, ($e2eEnabledLines -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))

                $e2eArgs = @("--load=$SaveFile")
                if (Test-Path $origCfg) {
                    $cfgTxt = Get-Content -Path $origCfg -Raw
                    $cfgTxt = [regex]::Replace($cfgTxt, "(?m)^play_intro\s*=\s*true", "play_intro = false")
                    $cfgTxt = [regex]::Replace($cfgTxt, "(?m)^fullscreen\s*=\s*true", "fullscreen = false")
                    [System.IO.File]::WriteAllText($tmpE2eCfg, $cfgTxt, (New-Object System.Text.UTF8Encoding($false)))
                    $e2eArgs = @("--config-file=$tmpE2eCfg", "--load=$SaveFile")
                }

                Write-Host "Launching Theme Hospital.exe $($e2eArgs -join ' ') (timeout ${E2ETimeoutSeconds}s)..."
                $proc = Start-Process -FilePath $GameExe -ArgumentList $e2eArgs -WorkingDirectory $GameDir `
                    -RedirectStandardOutput $e2eOut -RedirectStandardError $e2eErr -PassThru
                Write-Host "E2E PID: $($proc.Id)"

                $exited = $proc.WaitForExit($E2ETimeoutSeconds * 1000)
                if (-not $exited) {
                    Add-Failure "E2E: Timed out after ${E2ETimeoutSeconds}s (PID $($proc.Id))"
                } else {
                    Write-Pass "E2E: Process exited cleanly (exit code $($proc.ExitCode))"
                }
            } finally {
                Stop-SpecificProcess $proc
                Start-Sleep -Milliseconds 800
                if (Test-Path $stagedDriverDir) { Remove-Item $stagedDriverDir -Recurse -Force -ErrorAction SilentlyContinue }
                if (Test-Path $testSavePath) { Remove-Item $testSavePath -Force -ErrorAction SilentlyContinue }
                if (Test-Path $tmpE2eCfg) { Remove-Item $tmpE2eCfg -Force -ErrorAction SilentlyContinue }
                if ($null -ne $enabledBackup) {
                    [System.IO.File]::WriteAllText($enabledPath, $enabledBackup, (New-Object System.Text.UTF8Encoding($false)))
                } elseif (Test-Path $enabledPath) {
                    Remove-Item $enabledPath -Force -ErrorAction SilentlyContinue
                }
                if ($clipFileExisted) {
                    [System.IO.File]::WriteAllText($clipFilePath, $clipFileBackup, (New-Object System.Text.UTF8Encoding($false)))
                } elseif (Test-Path $clipFilePath) {
                    Remove-Item $clipFilePath -Force -ErrorAction SilentlyContinue
                }
                if ($null -ne $clipboardBackup) {
                    try { Set-Clipboard -Value $clipboardBackup -ErrorAction SilentlyContinue } catch {}
                }
                if (Test-Path $modDataBackup) {
                    if (Test-Path $modDataDir) { Remove-Item $modDataDir -Recurse -Force -ErrorAction SilentlyContinue }
                    Copy-Item -Path $modDataBackup -Destination $modDataDir -Recurse -Force
                    Remove-Item $modDataBackup -Recurse -Force -ErrorAction SilentlyContinue
                }
                if (Test-Path $autoDirBackup) {
                    if (Test-Path $autoDirBackupSrc) { Remove-Item $autoDirBackupSrc -Recurse -Force -ErrorAction SilentlyContinue }
                    Copy-Item -Path $autoDirBackup -Destination $autoDirBackupSrc -Recurse -Force
                    Remove-Item $autoDirBackup -Recurse -Force -ErrorAction SilentlyContinue
                }
            }

            $logFile = Get-NewestLogFile -Dir $LogsDir -AfterUtc $startUtc
            $null = Inspect-ProcessLogs -LogPath ($logFile.FullName) -StdOutPath $e2eOut -StdErrPath $e2eErr -Label "E2E Run"
            if (Test-Path $e2eOut) { Remove-Item $e2eOut -Force -ErrorAction SilentlyContinue }
            if (Test-Path $e2eErr) { Remove-Item $e2eErr -Force -ErrorAction SilentlyContinue }

            if (-not (Test-Path $reportPath)) {
                Add-Failure "E2E: Driver did not produce report at $reportPath"
            } else {
                $rep = Get-Content -Path $reportPath -Raw
                Write-Host "--- E2E Report ---" -ForegroundColor DarkGray
                Write-Host $rep.TrimEnd()
                Remove-Item $reportPath -Force -ErrorAction SilentlyContinue
                if ($rep -match "\[FAIL\]") {
                    Add-Failure "E2E: Report contains one or more [FAIL] assertions"
                } elseif ($rep -notmatch "\[DONE\] ALL_PASSED") {
                    Add-Failure "E2E: Report did not complete with [DONE] ALL_PASSED"
                } else {
                    Write-Pass "E2E: All in-game UI, feature, and save/load assertions passed"
                }
            }
        }
    }
}

Write-Section "Final Verification Summary"
if ($script:Failures.Count -gt 0) {
    Write-Host "FAILED with $($script:Failures.Count) issue(s):" -ForegroundColor Red
    foreach ($f in $script:Failures) {
        Write-Host "  - $f" -ForegroundColor Red
    }
    exit 1
}
Write-Host "ALL CHECKS PASSED" -ForegroundColor Green
exit 0
