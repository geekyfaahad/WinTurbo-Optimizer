# WinTurbo Core Backup & Logging Engine
# PowerShell 5.1 compatible

function Initialize-WinTurboPaths {
    param([string]$RootDir)
    $paths = @{
        Root    = $RootDir
        Backups = Join-Path $RootDir "backups"
        Logs    = Join-Path $RootDir "logs"
    }
    foreach ($p in $paths.Values) {
        if (-not (Test-Path $p)) {
            New-Item -ItemType Directory -Path $p -Force | Out-Null
        }
    }
    return $paths
}

function Write-TurboLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "OK", "WARN", "ERROR", "DRYRUN")]
        [string]$Level = "INFO",
        [string]$LogFile
    )
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$ts] [$Level] $Message"
    if ($LogFile) {
        Add-Content -Path $LogFile -Value $line -Encoding UTF8
    }
    return $line
}

function Get-RegistryValueSnapshot {
    param(
        [string]$Path,
        [string]$Name
    )
    if (Test-Path $Path) {
        try {
            $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
            $regKey = Get-Item -Path $Path -ErrorAction Stop
            $kind = $regKey.GetValueKind($Name).ToString()
            return @{
                Exists = $true
                Value  = $item.$Name
                Type   = $kind
            }
        } catch {
            return @{ Exists = $false; Value = $null; Type = $null }
        }
    }
    return @{ Exists = $false; Value = $null; Type = $null }
}

function Set-RegistryTweak {
    param(
        [string]$Path,
        [string]$Name,
        $Value,
        [ValidateSet("DWord", "String", "ExpandString", "Binary", "QWord")]
        [string]$Type = "DWord",
        [System.Collections.ArrayList]$BackupList,
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DryRun,
        [string]$LogFile,
        [string]$Description = ""
    )

    $prev = Get-RegistryValueSnapshot -Path $Path -Name $Name
    $BackupList.Add([PSCustomObject]@{
        Kind   = "Registry"
        Path   = $Path
        Name   = $Name
        Exists = $prev.Exists
        Value  = $prev.Value
        Type   = $prev.Type
    }) | Out-Null

    if ($null -ne $VerifyList) {
        $VerifyList.Add([PSCustomObject]@{
            Kind          = "Registry"
            Path          = $Path
            Name          = $Name
            ExpectedValue = $Value
            Type          = $Type
            Description   = $Description
        }) | Out-Null
    }

    if ($DryRun) {
        return (Write-TurboLog -Level "DRYRUN" -Message "Would set $Path\$Name = $Value ($Type) [$Description]" -LogFile $LogFile)
    }

    try {
        if (-not (Test-Path $Path)) {
            New-Item -Path $Path -Force -ErrorAction Stop | Out-Null
        }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
        return (Write-TurboLog -Level "OK" -Message "Applied: $Description ($Name = $Value)" -LogFile $LogFile)
    } catch {
        return (Write-TurboLog -Level "ERROR" -Message "Failed to apply $Description ($Path\$Name): $($_.Exception.Message)" -LogFile $LogFile)
    }
}

function Set-ServiceStartupTweak {
    param(
        [string]$ServiceName,
        [ValidateSet("Automatic", "Manual", "Disabled")]
        [string]$StartupType,
        [switch]$StopIfRunning,
        [System.Collections.ArrayList]$BackupList,
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DryRun,
        [string]$LogFile
    )

    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if (-not $svc) {
        return (Write-TurboLog -Level "WARN" -Message "Service '$ServiceName' not found; skipped." -LogFile $LogFile)
    }

    $wmiSvc = Get-CimInstance Win32_Service -Filter "Name='$ServiceName'" -ErrorAction SilentlyContinue
    $origStartMode = if ($wmiSvc) { $wmiSvc.StartMode } else { "Manual" }
    # Normalize WMI 'Auto' -> 'Automatic'
    if ($origStartMode -eq "Auto") { $origStartMode = "Automatic" }

    $BackupList.Add([PSCustomObject]@{
        Kind        = "Service"
        ServiceName = $ServiceName
        StartMode   = $origStartMode
        WasRunning  = ($svc.Status -eq "Running")
    }) | Out-Null

    if ($null -ne $VerifyList) {
        $VerifyList.Add([PSCustomObject]@{
            Kind                = "Service"
            ServiceName         = $ServiceName
            ExpectedStartupType = $StartupType
            Description         = "Service '$ServiceName' startup = $StartupType"
        }) | Out-Null
    }

    if ($DryRun) {
        return (Write-TurboLog -Level "DRYRUN" -Message "Would set service '$ServiceName' startup to $StartupType (currently $origStartMode)" -LogFile $LogFile)
    }

    try {
        Set-Service -Name $ServiceName -StartupType $StartupType -ErrorAction Stop
        if ($StopIfRunning -and $svc.Status -eq "Running") {
            Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
        }
        return (Write-TurboLog -Level "OK" -Message "Service '$ServiceName' set to $StartupType" -LogFile $LogFile)
    } catch {
        return (Write-TurboLog -Level "WARN" -Message "Could not modify service '$ServiceName': $($_.Exception.Message)" -LogFile $LogFile)
    }
}

function Test-AppliedOptimizations {
    param(
        [System.Collections.ArrayList]$VerifyList,
        [switch]$DryRun,
        [string]$LogFile
    )

    $logs = [System.Collections.ArrayList]::new()
    $total = $VerifyList.Count
    $passed = 0
    $failed = 0

    if ($DryRun) {
        $logs.Add((Write-TurboLog -Level "DRYRUN" -Message "Validation check ready: $total live state checks queued (skipped during Dry Run)." -LogFile $LogFile)) | Out-Null
        return [PSCustomObject]@{
            Total       = $total
            Passed      = 0
            Failed      = 0
            AllVerified = $true
            Logs        = $logs
        }
    }

    $logs.Add((Write-TurboLog -Level "INFO" -Message "--- Running Post-Apply Validation ($total checks) ---" -LogFile $LogFile)) | Out-Null

    foreach ($chk in $VerifyList) {
        if ($chk.Kind -eq "Registry") {
            $snap = Get-RegistryValueSnapshot -Path $chk.Path -Name $chk.Name
            if (-not $snap.Exists) {
                $failed++
                $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: Missing $($chk.Path)\$($chk.Name) [$($chk.Description)]" -LogFile $LogFile)) | Out-Null
                continue
            }
            $matches = $false
            if ($chk.Type -eq "DWord") {
                try {
                    $actualU32 = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int64]$snap.Value), 0)
                    $expectU32 = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int64]$chk.ExpectedValue), 0)
                    $matches = ($actualU32 -eq $expectU32)
                } catch {
                    $matches = ("$($snap.Value)" -eq "$($chk.ExpectedValue)")
                }
            } else {
                $matches = ("$($snap.Value)" -eq "$($chk.ExpectedValue)")
            }

            if ($matches) {
                $passed++
                $logs.Add((Write-TurboLog -Level "OK" -Message "VERIFIED: $($chk.Name) = $($snap.Value) [$($chk.Description)]" -LogFile $LogFile)) | Out-Null
            } else {
                $failed++
                $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: $($chk.Path)\$($chk.Name) expected '$($chk.ExpectedValue)', found '$($snap.Value)'" -LogFile $LogFile)) | Out-Null
            }
        } elseif ($chk.Kind -eq "Service") {
            $wmiSvc = Get-CimInstance Win32_Service -Filter "Name='$($chk.ServiceName)'" -ErrorAction SilentlyContinue
            if (-not $wmiSvc) {
                $failed++
                $logs.Add((Write-TurboLog -Level "WARN" -Message "VERIFY FAIL: Service '$($chk.ServiceName)' not found" -LogFile $LogFile)) | Out-Null
                continue
            }
            $actualMode = if ($wmiSvc.StartMode -eq "Auto") { "Automatic" } else { $wmiSvc.StartMode }
            if ($actualMode -eq $chk.ExpectedStartupType) {
                $passed++
                $logs.Add((Write-TurboLog -Level "OK" -Message "VERIFIED: Service '$($chk.ServiceName)' startup = $actualMode" -LogFile $LogFile)) | Out-Null
            } else {
                $failed++
                $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: Service '$($chk.ServiceName)' expected '$($chk.ExpectedStartupType)', found '$actualMode'" -LogFile $LogFile)) | Out-Null
            }
        } elseif ($chk.Kind -eq "PowerCfg") {
            try {
                $qOut = (& powercfg /query SCHEME_CURRENT $chk.Subgroup $chk.Setting 2>&1) -join "`n"
                $pattern = if ($chk.IsAC) { "Current AC Power Setting Index:\s*0x([0-9a-fA-F]+)" } else { "Current DC Power Setting Index:\s*0x([0-9a-fA-F]+)" }
                if ($qOut -match $pattern) {
                    $actualVal = [Convert]::ToInt32($Matches[1], 16)
                    if ($actualVal -eq [int]$chk.ExpectedValue) {
                        $passed++
                        $logs.Add((Write-TurboLog -Level "OK" -Message "VERIFIED: PowerCfg $($chk.Description) = $actualVal" -LogFile $LogFile)) | Out-Null
                    } else {
                        $failed++
                        $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: PowerCfg $($chk.Description) expected $($chk.ExpectedValue), found $actualVal" -LogFile $LogFile)) | Out-Null
                    }
                } else {
                    $failed++
                    $logs.Add((Write-TurboLog -Level "WARN" -Message "VERIFY WARN: Could not read PowerCfg $($chk.Description)" -LogFile $LogFile)) | Out-Null
                }
            } catch {
                $failed++
                $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: PowerCfg $($chk.Description): $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
            }
        } elseif ($chk.Kind -eq "NetshTcp") {
            try {
                $netOut = (& netsh int tcp show global 2>&1) -join "`n"
                if ($netOut -match $chk.RegexPattern) {
                    $passed++
                    $logs.Add((Write-TurboLog -Level "OK" -Message "VERIFIED: $($chk.Description)" -LogFile $LogFile)) | Out-Null
                } else {
                    $failed++
                    $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: $($chk.Description) did not match expected state" -LogFile $LogFile)) | Out-Null
                }
            } catch {
                $failed++
                $logs.Add((Write-TurboLog -Level "ERROR" -Message "VERIFY FAIL: $($chk.Description): $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
            }
        }
    }

    $level = if ($failed -eq 0) { "OK" } else { "WARN" }
    $logs.Add((Write-TurboLog -Level $level -Message "Validation Summary: $passed/$total checks verified ($failed failed)." -LogFile $LogFile)) | Out-Null

    return [PSCustomObject]@{
        Total       = $total
        Passed      = $passed
        Failed      = $failed
        AllVerified = ($failed -eq 0)
        Logs        = $logs
    }
}

function New-SafetyRestorePoint {
    param(
        [switch]$DryRun,
        [string]$LogFile
    )
    if ($DryRun) {
        return (Write-TurboLog -Level "DRYRUN" -Message "Would create Windows System Restore Point 'WinTurbo Optimizer Backup'" -LogFile $LogFile)
    }
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        # Bypass 24-hour restore point frequency limit safely for user-initiated optimization
        $srKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore"
        if (Test-Path $srKey) {
            Set-ItemProperty -Path $srKey -Name "SystemRestorePointCreationFrequency" -Value 0 -Type DWord -ErrorAction SilentlyContinue
        }
        Checkpoint-Computer -Description "WinTurbo Optimizer Backup" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
        return (Write-TurboLog -Level "OK" -Message "Created Windows System Restore Point." -LogFile $LogFile)
    } catch {
        return (Write-TurboLog -Level "WARN" -Message "System Restore Point skipped ($($_.Exception.Message)). JSON backup is still saved." -LogFile $LogFile)
    }
}

function Save-BackupSnapshot {
    param(
        [System.Collections.ArrayList]$BackupList,
        [string]$BackupDir,
        [string]$ProfileName,
        [string]$ActivePowerSchemeGuid
    )
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $file = Join-Path $BackupDir "backup_${stamp}_${ProfileName}.json"
    $payload = [PSCustomObject]@{
        Timestamp             = (Get-Date).ToString("o")
        Profile               = $ProfileName
        ActivePowerSchemeGuid = $ActivePowerSchemeGuid
        Items                 = $BackupList
    }
    $payload | ConvertTo-Json -Depth 6 | Set-Content -Path $file -Encoding UTF8
    return $file
}

function Restore-FromBackupSnapshot {
    param(
        [string]$BackupFile,
        [string]$LogFile
    )
    $logs = [System.Collections.ArrayList]::new()
    if (-not (Test-Path $BackupFile)) {
        $logs.Add((Write-TurboLog -Level "ERROR" -Message "Backup file not found: $BackupFile" -LogFile $LogFile)) | Out-Null
        return $logs
    }

    $data = Get-Content -Path $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json

    if ($data.ActivePowerSchemeGuid) {
        try {
            & powercfg /setactive $data.ActivePowerSchemeGuid 2>&1 | Out-Null
            $logs.Add((Write-TurboLog -Level "OK" -Message "Restored power plan: $($data.ActivePowerSchemeGuid)" -LogFile $LogFile)) | Out-Null
        } catch {
            $logs.Add((Write-TurboLog -Level "WARN" -Message "Could not restore power plan: $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
        }
    }

    # Restore in reverse order
    $items = @($data.Items)
    [array]::Reverse($items)
    foreach ($item in $items) {
        if ($item.Kind -eq "Registry") {
            try {
                if ($item.Exists) {
                    if (-not (Test-Path $item.Path)) {
                        New-Item -Path $item.Path -Force | Out-Null
                    }
                    $propType = if ($item.Type) { $item.Type } else { "DWord" }
                    New-ItemProperty -Path $item.Path -Name $item.Name -Value $item.Value -PropertyType $propType -Force | Out-Null
                    $logs.Add((Write-TurboLog -Level "OK" -Message "Restored $($item.Path)\$($item.Name)" -LogFile $LogFile)) | Out-Null
                } else {
                    if (Test-Path $item.Path) {
                        Remove-ItemProperty -Path $item.Path -Name $item.Name -ErrorAction SilentlyContinue
                        $logs.Add((Write-TurboLog -Level "OK" -Message "Removed added value $($item.Path)\$($item.Name)" -LogFile $LogFile)) | Out-Null
                    }
                }
            } catch {
                $logs.Add((Write-TurboLog -Level "WARN" -Message "Failed to restore $($item.Path)\$($item.Name): $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
            }
        } elseif ($item.Kind -eq "Service") {
            try {
                Set-Service -Name $item.ServiceName -StartupType $item.StartMode -ErrorAction Stop
                if ($item.WasRunning) {
                    Start-Service -Name $item.ServiceName -ErrorAction SilentlyContinue
                }
                $logs.Add((Write-TurboLog -Level "OK" -Message "Restored service '$($item.ServiceName)' to $($item.StartMode)" -LogFile $LogFile)) | Out-Null
            } catch {
                $logs.Add((Write-TurboLog -Level "WARN" -Message "Failed to restore service '$($item.ServiceName)': $($_.Exception.Message)" -LogFile $LogFile)) | Out-Null
            }
        }
    }

    $logs.Add((Write-TurboLog -Level "OK" -Message "Restore complete. Sign out or restart Windows for all UI/kernel settings to refresh." -LogFile $LogFile)) | Out-Null
    return $logs
}
