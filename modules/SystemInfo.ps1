# WinTurbo System Information & Hardware Detection
# PowerShell 5.1 compatible

function Get-WinTurboSystemInfo {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue

    $isLaptop = ($null -ne $battery)
    $powerSource = "AC (Plugged In)"
    $batteryPct = $null
    if ($isLaptop) {
        $b = $battery | Select-Object -First 1
        $batteryPct = $b.EstimatedChargeRemaining
        # BatteryStatus 2 = AC Power, 1 = Discharging
        if ($b.BatteryStatus -eq 1) {
            $powerSource = "Battery ($batteryPct%)"
        } else {
            $powerSource = "AC / Charging ($batteryPct%)"
        }
    }

    $totalRamGB = if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } else { 0 }
    $freeRamGB = if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 1) } else { 0 }
    $usedRamPct = if ($totalRamGB -gt 0) { [math]::Round((($totalRamGB - $freeRamGB) / $totalRamGB) * 100, 0) } else { 0 }

    $diskType = "Unknown"
    try {
        $sysDrive = ($env:SystemDrive).TrimEnd(':')
        $part = Get-Partition -DriveLetter $sysDrive -ErrorAction Stop
        $physDisk = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq $part.DiskNumber } | Select-Object -First 1
        if ($physDisk) {
            $diskType = "$($physDisk.MediaType) ($($physDisk.BusType))"
        }
    } catch {
        $diskType = "System Drive ($env:SystemDrive)"
    }

    $activeScheme = ""
    try {
        $raw = & powercfg /getactivescheme 2>$null
        if ($raw -match "([0-9a-fA-F\-]{36})\s+\((.+)\)") {
            $activeScheme = "$($Matches[2])"
        }
    } catch {}

    return [PSCustomObject]@{
        OSName          = if ($os) { $os.Caption } else { "Windows" }
        OSBuild         = if ($os) { $os.BuildNumber } else { "" }
        DeviceType      = if ($isLaptop) { "Laptop" } else { "Desktop PC" }
        IsLaptop        = $isLaptop
        Model           = if ($cs) { "$($cs.Manufacturer) $($cs.Model)".Trim() } else { "PC" }
        CPUName         = if ($cpu) { ($cpu.Name -replace '\s+', ' ').Trim() } else { "Unknown CPU" }
        CPUCores        = if ($cpu) { "$($cpu.NumberOfCores)C / $($cpu.NumberOfLogicalProcessors)T" } else { "" }
        TotalRamGB      = $totalRamGB
        FreeRamGB       = $freeRamGB
        UsedRamPct      = $usedRamPct
        SystemDiskType  = $diskType
        PowerSource     = $powerSource
        ActivePowerPlan = $activeScheme
        IsAdmin         = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

function Get-ActivePowerSchemeGuid {
    try {
        $raw = & powercfg /getactivescheme 2>$null
        if ($raw -match "([0-9a-fA-F\-]{36})") {
            return $Matches[1]
        }
    } catch {}
    return $null
}

function Get-StartupEntries {
    $entries = [System.Collections.ArrayList]::new()
    $regLocations = @(
        @{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"; Scope = "User (HKCU)" },
        @{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run"; Scope = "Machine (HKLM)" }
    )
    foreach ($loc in $regLocations) {
        if (Test-Path $loc.Path) {
            $props = Get-ItemProperty -Path $loc.Path -ErrorAction SilentlyContinue
            if ($props) {
                foreach ($p in $props.PSObject.Properties) {
                    if ($p.Name -notin @("PSPath", "PSParentPath", "PSChildName", "PSDrive", "PSProvider")) {
                        $entries.Add([PSCustomObject]@{
                            Name    = $p.Name
                            Command = [string]$p.Value
                            Scope   = $loc.Scope
                            RegPath = $loc.Path
                            Type    = "Registry"
                        }) | Out-Null
                    }
                }
            }
        }
    }
    return $entries
}
