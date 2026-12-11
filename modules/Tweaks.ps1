# WinTurbo Optimization Tweaks Module
# Safe, reversible, Windows 10 & 11 tweaks for Laptops and Desktops
# PowerShell 5.1 compatible

function Invoke-UISmoothnessTweaks {
    param(
        [System.Collections.ArrayList]$BackupList,
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DisableTransparency,
        [switch]$SnappyAnimations,
        [switch]$DryRun,
        [string]$LogFile
    )
    $out = [System.Collections.ArrayList]::new()

    $out.Add((Set-RegistryTweak -Path "HKCU:\Control Panel\Desktop" -Name "MenuShowDelay" -Value "0" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Instant context/Start menu popup")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Control Panel\Mouse" -Name "MouseHoverTime" -Value "10" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Snappier hover response")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Control Panel\Desktop" -Name "WaitToKillAppTimeout" -Value "2000" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Faster shutdown wait timeout")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Control Panel\Desktop" -Name "HungAppTimeout" -Value "2000" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Faster hung app recovery")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Control Panel\Desktop" -Name "AutoEndTasks" -Value "1" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Auto-close stuck background tasks at shutdown")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize" -Name "StartupDelayInMSec" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Eliminate 10-second desktop startup delay")) | Out-Null

    if ($DisableTransparency) {
        $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "EnableTransparency" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable GPU-heavy acrylic transparency")) | Out-Null
    }

    if ($SnappyAnimations) {
        # Keep FontSmoothing & DragFullWindows intact while removing slow window minimize/taskbar slides
        $out.Add((Set-RegistryTweak -Path "HKCU:\Control Panel\Desktop\WindowMetrics" -Name "MinAnimate" -Value "0" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Instant window minimize/maximize")) | Out-Null
        $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarAnimations" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable sluggish taskbar animations")) | Out-Null
    }

    return $out
}

function Invoke-PowerAndThermalTweaks {
    param(
        [bool]$IsLaptop,
        [ValidateSet("BalancedSmooth", "MaxPerformance")]
        [string]$Mode = "BalancedSmooth",
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DryRun,
        [string]$LogFile
    )
    $out = [System.Collections.ArrayList]::new()

    $subCPU  = "54533251-82be-4824-96c1-47b60b740d00"
    $minCPU  = "893dee8e-2bef-41e0-89c6-b55d0929964c"
    $maxCPU  = "bc5038f7-23e0-4960-96da-33abaf5935ec"
    $cooling = "94d3a615-a899-4ac5-ae2b-e4d8f634367f"
    $subUSB  = "2a737441-1930-4402-8d77-b2bebba308a3"
    $usbSusp = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"
    $subPCIe = "501a4d13-42af-4429-9fd1-a8218c268e20"
    $pcieLsp = "ee12f906-d277-404b-b6da-e5fa1a576df5"

    # Try activating High Performance on Desktop + MaxPerformance, otherwise tune Balanced/Current cleanly
    # (Modern Standby laptops often lock custom plans, so tuning SCHEME_CURRENT works everywhere)
    $targetPlanName = "Current Active Plan (Thermal-Smart)"
    if ($Mode -eq "MaxPerformance" -and (-not $IsLaptop)) {
        $highPerfGuid = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
        if ($DryRun) {
            $out.Add((Write-TurboLog -Level "DRYRUN" -Message "Would activate High Performance power plan ($highPerfGuid) on Desktop PC" -LogFile $LogFile)) | Out-Null
        } else {
            & powercfg /setactive $highPerfGuid 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) {
                $targetPlanName = "High Performance"
                $out.Add((Write-TurboLog -Level "OK" -Message "Activated High Performance power plan" -LogFile $LogFile)) | Out-Null
            }
        }
    }

    # AC values: Allow low idle floor (5%) so CPU boosts higher without thermal throttling, max 100%, active cooling
    $acMinCpu = if ($Mode -eq "MaxPerformance" -and (-not $IsLaptop)) { 10 } else { 5 }
    $dcMinCpu = 5
    $dcMaxCpu = if ($Mode -eq "MaxPerformance") { 100 } else { 95 }

    $cmds = @(
        @{ Args = @("/setacvalueindex", "SCHEME_CURRENT", $subCPU, $minCPU, "$acMinCpu"); Sub = $subCPU; Set = $minCPU; IsAC = $true;  Val = $acMinCpu; Desc = "AC Min CPU = $acMinCpu% (prevents idle heat, enables max boost)" },
        @{ Args = @("/setacvalueindex", "SCHEME_CURRENT", $subCPU, $maxCPU, "100");      Sub = $subCPU; Set = $maxCPU; IsAC = $true;  Val = 100;       Desc = "AC Max CPU = 100%" },
        @{ Args = @("/setacvalueindex", "SCHEME_CURRENT", $subCPU, $cooling, "1");       Sub = $subCPU; Set = $cooling; IsAC = $true; Val = 1;         Desc = "AC Cooling Policy = Active" },
        @{ Args = @("/setacvalueindex", "SCHEME_CURRENT", $subUSB, $usbSusp, "0");       Sub = $subUSB; Set = $usbSusp; IsAC = $true; Val = 0;         Desc = "AC USB Selective Suspend = Disabled (zero mouse/dongle wake lag)" },
        @{ Args = @("/setacvalueindex", "SCHEME_CURRENT", $subPCIe, $pcieLsp, "0");      Sub = $subPCIe; Set = $pcieLsp; IsAC = $true; Val = 0;        Desc = "AC PCIe Link State Power Mgmt = Off (faster GPU/NVMe wake)" },
        @{ Args = @("/setdcvalueindex", "SCHEME_CURRENT", $subCPU, $minCPU, "$dcMinCpu"); Sub = $subCPU; Set = $minCPU; IsAC = $false; Val = $dcMinCpu; Desc = "Battery Min CPU = $dcMinCpu%" },
        @{ Args = @("/setdcvalueindex", "SCHEME_CURRENT", $subCPU, $maxCPU, "$dcMaxCpu"); Sub = $subCPU; Set = $maxCPU; IsAC = $false; Val = $dcMaxCpu; Desc = "Battery Max CPU = $dcMaxCpu%" },
        @{ Args = @("/setdcvalueindex", "SCHEME_CURRENT", $subPCIe, $pcieLsp, "1");      Sub = $subPCIe; Set = $pcieLsp; IsAC = $false; Val = 1;       Desc = "Battery PCIe Power Mgmt = Moderate" }
    )

    foreach ($c in $cmds) {
        if ($null -ne $VerifyList) {
            $VerifyList.Add([PSCustomObject]@{
                Kind          = "PowerCfg"
                Subgroup      = $c.Sub
                Setting       = $c.Set
                IsAC          = $c.IsAC
                ExpectedValue = $c.Val
                Description   = $c.Desc
            }) | Out-Null
        }
        if ($DryRun) {
            $out.Add((Write-TurboLog -Level "DRYRUN" -Message "Would apply powercfg: $($c.Desc)" -LogFile $LogFile)) | Out-Null
        } else {
            & powercfg @($c.Args) 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) {
                $out.Add((Write-TurboLog -Level "OK" -Message "$($c.Desc) [$targetPlanName]" -LogFile $LogFile)) | Out-Null
            } else {
                $out.Add((Write-TurboLog -Level "WARN" -Message "powercfg warning for $($c.Desc) (exit $LASTEXITCODE)" -LogFile $LogFile)) | Out-Null
            }
        }
    }

    if (-not $DryRun) {
        & powercfg /setactive SCHEME_CURRENT 2>&1 | Out-Null
    }

    return $out
}

function Invoke-GpuAndGamingTweaks {
    param(
        [System.Collections.ArrayList]$BackupList,
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DryRun,
        [string]$LogFile
    )
    $out = [System.Collections.ArrayList]::new()

    # Hardware-Accelerated GPU Scheduling (WDDM 2.7+)
    $out.Add((Set-RegistryTweak -Path "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name "HwSchMode" -Value 2 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Enable Hardware-Accelerated GPU Scheduling (HAGS)")) | Out-Null

    # Game Mode On, Game DVR / Background Recording Off (removes frame pacing micro-stutter)
    $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\GameBar" -Name "AllowAutoGameMode" -Value 1 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Enable Windows Auto Game Mode")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\GameBar" -Name "AutoGameModeEnabled" -Value 1 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Activate Game Mode")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable Xbox Game DVR background capture")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR" -Name "AppCaptureEnabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable background screen recording overhead")) | Out-Null

    # Multimedia & Foreground Responsiveness
    $mmPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"
    $out.Add((Set-RegistryTweak -Path $mmPath -Name "SystemResponsiveness" -Value 10 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Lower background CPU reservation to 10%")) | Out-Null
    # 0xFFFFFFFF stored safely via signed int -1 for REG_DWORD in PS 5.1
    $out.Add((Set-RegistryTweak -Path $mmPath -Name "NetworkThrottlingIndex" -Value (-1) -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable multimedia network throttling (0xFFFFFFFF)")) | Out-Null

    $gamesTaskPath = "$mmPath\Tasks\Games"
    $out.Add((Set-RegistryTweak -Path $gamesTaskPath -Name "GPU Priority" -Value 8 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Boost foreground GPU scheduling priority")) | Out-Null
    $out.Add((Set-RegistryTweak -Path $gamesTaskPath -Name "Priority" -Value 6 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Boost foreground multimedia CPU priority")) | Out-Null
    $out.Add((Set-RegistryTweak -Path $gamesTaskPath -Name "Scheduling Category" -Value "High" -Type String -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Set Games task scheduling category to High")) | Out-Null

    return $out
}

function Invoke-BloatAndSearchTweaks {
    param(
        [System.Collections.ArrayList]$BackupList,
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DisableBackgroundUWP,
        [switch]$TrimTelemetryService,
        [switch]$DryRun,
        [string]$LogFile
    )
    $out = [System.Collections.ArrayList]::new()

    # Instant local Start Menu search (disable web/Bing search lag)
    $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Policies\Microsoft\Windows\Explorer" -Name "DisableSearchBoxSuggestions" -Value 1 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Instant Start Menu search (disable web suggestions)")) | Out-Null
    $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "BingSearchEnabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable Bing web lookup in Start search")) | Out-Null

    # Stop Windows tips, lockscreen/Start suggestions & silent promotional bloat
    $cdm = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
    $out.Add((Set-RegistryTweak -Path $cdm -Name "SystemPaneSuggestionsEnabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable Start menu app suggestions")) | Out-Null
    $out.Add((Set-RegistryTweak -Path $cdm -Name "SoftLandingEnabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable Windows tips & feature popups")) | Out-Null
    $out.Add((Set-RegistryTweak -Path $cdm -Name "SubscribedContent-338388Enabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable Start suggested content")) | Out-Null
    $out.Add((Set-RegistryTweak -Path $cdm -Name "SubscribedContent-338389Enabled" -Value 0 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Disable tips notifications")) | Out-Null

    if ($DisableBackgroundUWP) {
        $out.Add((Set-RegistryTweak -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" -Name "GlobalUserDisabled" -Value 1 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Stop UWP Store apps from running silently in background")) | Out-Null
    }

    if ($TrimTelemetryService) {
        $out.Add((Set-RegistryTweak -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection" -Name "AllowTelemetry" -Value 1 -Type DWord -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile -Description "Set diagnostic telemetry to Basic/Security minimum")) | Out-Null
        $out.Add((Set-ServiceStartupTweak -ServiceName "DiagTrack" -StartupType "Manual" -StopIfRunning -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile)) | Out-Null
        $out.Add((Set-ServiceStartupTweak -ServiceName "MapsBroker" -StartupType "Manual" -StopIfRunning -BackupList $BackupList -VerifyList $VerifyList -DryRun:$DryRun -LogFile $LogFile)) | Out-Null
    }

    return $out
}

function Invoke-NetworkTweaks {
    param(
        [System.Collections.ArrayList]$VerifyList,
        [switch]$SetFastDns,
        [switch]$DryRun,
        [string]$LogFile
    )
    $out = [System.Collections.ArrayList]::new()

    if ($null -ne $VerifyList) {
        $VerifyList.Add([PSCustomObject]@{
            Kind         = "NetshTcp"
            RegexPattern = "Receive Window Auto-Tuning Level\s*:\s*normal"
            Description  = "TCP Receive Window Auto-Tuning = normal"
        }) | Out-Null
        $VerifyList.Add([PSCustomObject]@{
            Kind         = "NetshTcp"
            RegexPattern = "Receive-Side Scaling State\s*:\s*enabled"
            Description  = "TCP Receive-Side Scaling (RSS) = enabled"
        }) | Out-Null
    }

    if ($DryRun) {
        $out.Add((Write-TurboLog -Level "DRYRUN" -Message "Would optimize TCP autotuning=normal, RSS=enabled, and flush DNS cache" -LogFile $LogFile)) | Out-Null
        if ($SetFastDns) {
            $out.Add((Write-TurboLog -Level "DRYRUN" -Message "Would set Cloudflare (1.1.1.1 / 1.0.0.1) DNS on active IPv4 adapters" -LogFile $LogFile)) | Out-Null
        }
        return $out
    }

    & netsh int tcp set global autotuninglevel=normal 2>&1 | Out-Null
    & netsh int tcp set global rss=enabled 2>&1 | Out-Null
    & ipconfig /flushdns 2>&1 | Out-Null
    $out.Add((Write-TurboLog -Level "OK" -Message "TCP autotuning=normal, RSS=enabled, DNS cache flushed" -LogFile $LogFile)) | Out-Null

    if ($SetFastDns) {
        try {
            $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq "Up" }
            foreach ($ad in $adapters) {
                Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses @("1.1.1.1", "1.0.0.1") -ErrorAction Stop
                $out.Add((Write-TurboLog -Level "OK" -Message "Set fast Cloudflare DNS (1.1.1.1) on '$($ad.Name)'" -LogFile $LogFile)) | Out-Null
            }
        } catch {
            $out.Add((Write-TurboLog -Level "WARN" -Message "Could not update DNS on adapter: $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
        }
    }

    return $out
}

function Invoke-StorageAndCleanup {
    param(
        [switch]$TrimSSD,
        [switch]$DryRun,
        [string]$LogFile
    )
    $out = [System.Collections.ArrayList]::new()

    $targets = @($env:TEMP, "$env:WINDIR\Temp")
    $totalFreedBytes = 0
    $filesRemoved = 0

    foreach ($dir in $targets) {
        if (-not (Test-Path $dir)) { continue }
        $items = Get-ChildItem -Path $dir -Force -ErrorAction SilentlyContinue
        foreach ($item in $items) {
            if ($DryRun) {
                if (-not $item.PSIsContainer) { $totalFreedBytes += $item.Length }
                $filesRemoved++
            } else {
                try {
                    $size = 0
                    if ($item.PSIsContainer) {
                        $size = (Get-ChildItem $item.FullName -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                    } else {
                        $size = $item.Length
                    }
                    Remove-Item -Path $item.FullName -Recurse -Force -ErrorAction Stop
                    $totalFreedBytes += [long]$size
                    $filesRemoved++
                } catch {
                    # Locked temp file currently in use by Windows/apps — skip safely
                }
            }
        }
    }

    $mb = [math]::Round($totalFreedBytes / 1MB, 1)
    if ($DryRun) {
        $out.Add((Write-TurboLog -Level "DRYRUN" -Message "Would clean ~$mb MB across temp folders ($filesRemoved top-level items)" -LogFile $LogFile)) | Out-Null
    } else {
        $out.Add((Write-TurboLog -Level "OK" -Message "Cleaned $mb MB of safe temporary files" -LogFile $LogFile)) | Out-Null
    }

    if ($TrimSSD) {
        $sysDrive = ($env:SystemDrive).TrimEnd(':')
        if ($DryRun) {
            $out.Add((Write-TurboLog -Level "DRYRUN" -Message "Would run SSD Re-TRIM on drive ${sysDrive}:" -LogFile $LogFile)) | Out-Null
        } else {
            try {
                Optimize-Volume -DriveLetter $sysDrive -ReTrim -ErrorAction Stop | Out-Null
                $out.Add((Write-TurboLog -Level "OK" -Message "Executed SSD TRIM optimization on ${sysDrive}:" -LogFile $LogFile)) | Out-Null
            } catch {
                $out.Add((Write-TurboLog -Level "WARN" -Message "SSD Re-TRIM skipped: $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
            }
        }
    }

    return $out
}
