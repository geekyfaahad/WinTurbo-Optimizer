<#
.SYNOPSIS
    WinTurbo Optimizer - Safe, reversible performance & smoothness optimizer for Windows 10/11 PCs and Laptops.
.PARAMETER Profile
    Preset to apply or verify in headless mode: BalancedSmooth or MaxPerformance.
.PARAMETER Headless
    Run without opening the WPF GUI.
.PARAMETER DryRun
    Simulate all changes without modifying the registry, services, or power settings.
.PARAMETER Verify
    Validate live Windows settings against the selected profile without making changes.
.PARAMETER Revert
    Restore settings from the most recent backup snapshot in .\backups\.
#>
[CmdletBinding()]
param(
    [ValidateSet("BalancedSmooth", "MaxPerformance")]
    [string]$Profile = "BalancedSmooth",
    [switch]$Headless,
    [switch]$DryRun,
    [switch]$Verify,
    [switch]$Revert
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Ensure STA apartment state for WPF when launching GUI
if (-not $Headless -and -not $Revert -and -not $Verify) {
    if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne [System.Threading.ApartmentState]::STA) {
        $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-STA", "-File", "`"$PSCommandPath`"", "-Profile", $Profile)
        if ($DryRun) { $argList += "-DryRun" }
        & powershell.exe @argList
        exit $LASTEXITCODE
    }
}

. (Join-Path $ScriptDir "modules\CoreEngine.ps1")
. (Join-Path $ScriptDir "modules\SystemInfo.ps1")
. (Join-Path $ScriptDir "modules\Tweaks.ps1")

$Paths = Initialize-WinTurboPaths -RootDir $ScriptDir
$LogFile = Join-Path $Paths.Logs ("winturbo_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".log")
$SysInfo = Get-WinTurboSystemInfo

function Invoke-OptimizationRun {
    param(
        [string]$SelectedProfile,
        [bool]$DoUI,
        [bool]$DoTransparency,
        [bool]$DoSnappyAnim,
        [bool]$DoPower,
        [bool]$DoGpuGaming,
        [bool]$DoBloatSearch,
        [bool]$DoBgUWP,
        [bool]$DoTelemetry,
        [bool]$DoNetwork,
        [bool]$DoFastDns,
        [bool]$DoCleanup,
        [bool]$DoTrimSSD,
        [bool]$CreateRestorePoint,
        [bool]$IsDryRun,
        [scriptblock]$OnLogLine
    )

    $emit = {
        param([string]$Line)
        if ($OnLogLine) { & $OnLogLine $Line } else { Write-Host $Line }
    }

    # Build ordered list of enabled steps so completion count is exact
    $plannedSteps = [System.Collections.ArrayList]::new()
    if ($CreateRestorePoint) { $plannedSteps.Add("Safety Backup") | Out-Null }
    if ($DoUI)               { $plannedSteps.Add("UI Responsiveness") | Out-Null }
    if ($DoPower)            { $plannedSteps.Add("Power & Thermal") | Out-Null }
    if ($DoGpuGaming)        { $plannedSteps.Add("GPU & Frame Pacing") | Out-Null }
    if ($DoBloatSearch)      { $plannedSteps.Add("Bloat & Search") | Out-Null }
    if ($DoNetwork)          { $plannedSteps.Add("Network Latency") | Out-Null }
    if ($DoCleanup)          { $plannedSteps.Add("Storage & Cleanup") | Out-Null }
    $plannedSteps.Add("Post-Apply Validation") | Out-Null

    $stepsTotal = $plannedSteps.Count
    $stepsCompleted = 0

    & $emit (Write-TurboLog -Level "INFO" -Message "Starting WinTurbo ($SelectedProfile) | DryRun=$IsDryRun | Device=$($SysInfo.DeviceType) | Planned Steps=$stepsTotal" -LogFile $LogFile)

    if (-not $IsDryRun -and -not $SysInfo.IsAdmin) {
        & $emit (Write-TurboLog -Level "WARN" -Message "Not running as Administrator. Machine-wide (HKLM/Service/Power) tweaks may fail. Use Launch_WinTurbo.bat to elevate." -LogFile $LogFile)
    }

    $backupList = [System.Collections.ArrayList]::new()
    $verifyList = [System.Collections.ArrayList]::new()
    $origPowerGuid = Get-ActivePowerSchemeGuid
    $savedBackupFile = $null

    if ($CreateRestorePoint) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Creating System Restore Point & backup snapshot..." -LogFile $LogFile)
        & $emit (New-SafetyRestorePoint -DryRun:$IsDryRun -LogFile $LogFile)
    }

    if ($DoUI) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Applying UI & input responsiveness tweaks..." -LogFile $LogFile)
        foreach ($l in (Invoke-UISmoothnessTweaks -BackupList $backupList -VerifyList $verifyList -DisableTransparency:$DoTransparency -SnappyAnimations:$DoSnappyAnim -DryRun:$IsDryRun -LogFile $LogFile)) { & $emit $l }
    }
    if ($DoPower) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Applying CPU, power & thermal-smart tuning..." -LogFile $LogFile)
        foreach ($l in (Invoke-PowerAndThermalTweaks -IsLaptop $SysInfo.IsLaptop -Mode $SelectedProfile -VerifyList $verifyList -DryRun:$IsDryRun -LogFile $LogFile)) { & $emit $l }
    }
    if ($DoGpuGaming) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Applying GPU & smooth frame pacing tweaks..." -LogFile $LogFile)
        foreach ($l in (Invoke-GpuAndGamingTweaks -BackupList $backupList -VerifyList $verifyList -DryRun:$IsDryRun -LogFile $LogFile)) { & $emit $l }
    }
    if ($DoBloatSearch) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Applying Start search & background bloat tweaks..." -LogFile $LogFile)
        foreach ($l in (Invoke-BloatAndSearchTweaks -BackupList $backupList -VerifyList $verifyList -DisableBackgroundUWP:$DoBgUWP -TrimTelemetryService:$DoTelemetry -DryRun:$IsDryRun -LogFile $LogFile)) { & $emit $l }
    }
    if ($DoNetwork) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Applying network & DNS optimizations..." -LogFile $LogFile)
        foreach ($l in (Invoke-NetworkTweaks -VerifyList $verifyList -SetFastDns:$DoFastDns -DryRun:$IsDryRun -LogFile $LogFile)) { & $emit $l }
    }
    if ($DoCleanup) {
        $stepsCompleted++
        & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Running temp cleanup & SSD TRIM..." -LogFile $LogFile)
        foreach ($l in (Invoke-StorageAndCleanup -TrimSSD:$DoTrimSSD -DryRun:$IsDryRun -LogFile $LogFile)) { & $emit $l }
    }

    if (-not $IsDryRun -and $backupList.Count -gt 0) {
        $savedBackupFile = Save-BackupSnapshot -BackupList $backupList -BackupDir $Paths.Backups -ProfileName $SelectedProfile -ActivePowerSchemeGuid $origPowerGuid
        & $emit (Write-TurboLog -Level "OK" -Message "Saved undo snapshot: $savedBackupFile" -LogFile $LogFile)
    }

    # Final Step: Validate all applied changes against live Windows state
    $stepsCompleted++
    & $emit (Write-TurboLog -Level "INFO" -Message "[Step $stepsCompleted/$stepsTotal] Validating applied changes..." -LogFile $LogFile)
    $valResult = Test-AppliedOptimizations -VerifyList $verifyList -DryRun:$IsDryRun -LogFile $LogFile
    foreach ($vl in $valResult.Logs) { & $emit $vl }

    $allSuccess = ($stepsCompleted -eq $stepsTotal) -and $valResult.AllVerified
    if ($IsDryRun) {
        & $emit (Write-TurboLog -Level "DRYRUN" -Message "CONFIRMATION (DRY RUN): All $stepsCompleted/$stepsTotal steps simulated; $($valResult.Total) validation checks queued. No changes were written." -LogFile $LogFile)
    } elseif ($allSuccess) {
        & $emit (Write-TurboLog -Level "OK" -Message "CONFIRMATION: All $stepsCompleted/$stepsTotal steps completed and $($valResult.Passed)/$($valResult.Total) changes applied & verified successfully!" -LogFile $LogFile)
    } else {
        & $emit (Write-TurboLog -Level "WARN" -Message "COMPLETED WITH WARNINGS: $stepsCompleted/$stepsTotal steps ran; $($valResult.Passed)/$($valResult.Total) checks verified ($($valResult.Failed) failed). Review log above." -LogFile $LogFile)
    }

    return [PSCustomObject]@{
        IsDryRun       = $IsDryRun
        StepsTotal     = $stepsTotal
        StepsCompleted = $stepsCompleted
        ChecksTotal    = $valResult.Total
        ChecksPassed   = $valResult.Passed
        ChecksFailed   = $valResult.Failed
        AllSuccess     = $allSuccess
        BackupFile     = $savedBackupFile
        LogFile        = $LogFile
    }
}

function Invoke-VerifyCurrentState {
    param(
        [string]$SelectedProfile,
        [bool]$DoUI,
        [bool]$DoTransparency,
        [bool]$DoSnappyAnim,
        [bool]$DoPower,
        [bool]$DoGpuGaming,
        [bool]$DoBloatSearch,
        [bool]$DoBgUWP,
        [bool]$DoTelemetry,
        [bool]$DoNetwork,
        [scriptblock]$OnLogLine
    )

    $emit = {
        param([string]$Line)
        if ($OnLogLine) { & $OnLogLine $Line } else { Write-Host $Line }
    }

    # Collect expected checks using DryRun=$true without touching any system state
    $dummyBackup = [System.Collections.ArrayList]::new()
    $verifyList  = [System.Collections.ArrayList]::new()

    if ($DoUI)          { Invoke-UISmoothnessTweaks -BackupList $dummyBackup -VerifyList $verifyList -DisableTransparency:$DoTransparency -SnappyAnimations:$DoSnappyAnim -DryRun | Out-Null }
    if ($DoPower)       { Invoke-PowerAndThermalTweaks -IsLaptop $SysInfo.IsLaptop -Mode $SelectedProfile -VerifyList $verifyList -DryRun | Out-Null }
    if ($DoGpuGaming)   { Invoke-GpuAndGamingTweaks -BackupList $dummyBackup -VerifyList $verifyList -DryRun | Out-Null }
    if ($DoBloatSearch) { Invoke-BloatAndSearchTweaks -BackupList $dummyBackup -VerifyList $verifyList -DisableBackgroundUWP:$DoBgUWP -TrimTelemetryService:$DoTelemetry -DryRun | Out-Null }
    if ($DoNetwork)     { Invoke-NetworkTweaks -VerifyList $verifyList -DryRun | Out-Null }

    $valResult = Test-AppliedOptimizations -VerifyList $verifyList -LogFile $LogFile
    foreach ($vl in $valResult.Logs) { & $emit $vl }

    if ($valResult.AllVerified) {
        & $emit (Write-TurboLog -Level "OK" -Message "VALIDATION CONFIRMED: All $($valResult.Passed)/$($valResult.Total) settings for '$SelectedProfile' are active on this system." -LogFile $LogFile)
    } else {
        & $emit (Write-TurboLog -Level "WARN" -Message "VALIDATION INCOMPLETE: $($valResult.Passed)/$($valResult.Total) settings active ($($valResult.Failed) not applied or different)." -LogFile $LogFile)
    }
    return $valResult
}

# Handle CLI Revert
if ($Revert) {
    $latest = Get-ChildItem -Path $Paths.Backups -Filter "backup_*.json" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $latest) {
        Write-Host "No backup snapshots found in $($Paths.Backups)" -ForegroundColor Yellow
        exit 1
    }
    Write-Host "Restoring from $($latest.FullName)..." -ForegroundColor Cyan
    $res = Restore-FromBackupSnapshot -BackupFile $latest.FullName -LogFile $LogFile
    $res | ForEach-Object { Write-Host $_ }
    exit 0
}

# Handle CLI Verify-Only Mode
if ($Verify) {
    $isMax = ($Profile -eq "MaxPerformance")
    $vRes = Invoke-VerifyCurrentState `
        -SelectedProfile $Profile `
        -DoUI $true -DoTransparency $true -DoSnappyAnim $isMax `
        -DoPower $true -DoGpuGaming $true `
        -DoBloatSearch $true -DoBgUWP $true -DoTelemetry $true `
        -DoNetwork $true
    if ($vRes.AllVerified) { exit 0 } else { exit 2 }
}

# Handle Headless CLI Mode
if ($Headless) {
    $isMax = ($Profile -eq "MaxPerformance")
    $summary = Invoke-OptimizationRun `
        -SelectedProfile $Profile `
        -DoUI $true -DoTransparency $true -DoSnappyAnim $isMax `
        -DoPower $true -DoGpuGaming $true `
        -DoBloatSearch $true -DoBgUWP $true -DoTelemetry $true `
        -DoNetwork $true -DoFastDns $false `
        -DoCleanup $true -DoTrimSSD $true `
        -CreateRestorePoint $true `
        -IsDryRun ([bool]$DryRun)
    if ($summary.AllSuccess) { exit 0 } else { exit 2 }
}

# --- Launch WPF Dark-Mode GUI ---
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

[xml]$Xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinTurbo Optimizer — PC &amp; Laptop Speed Suite"
        Height="780" Width="960" MinHeight="690" MinWidth="840"
        WindowStartupLocation="CenterScreen"
        Background="#0F172A" Foreground="#E2E8F0" FontFamily="Segoe UI">
    <Window.Resources>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Margin" Value="0,4,0,4"/>
        </Style>
        <Style TargetType="Button" x:Key="ActionBtn">
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="14,9"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
    </Window.Resources>

    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header & System Telemetry Card -->
        <Border Grid.Row="0" Background="#1E293B" CornerRadius="10" Padding="16" Margin="0,0,0,12" BorderBrush="#334155" BorderThickness="1">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                    <StackPanel Orientation="Horizontal">
                        <TextBlock Text="WinTurbo Optimizer" FontSize="22" FontWeight="Bold" Foreground="#38BDF8"/>
                        <Border x:Name="AdminBadge" Background="#065F46" CornerRadius="6" Padding="8,3" Margin="12,3,0,0" VerticalAlignment="Center">
                            <TextBlock x:Name="AdminBadgeText" Text="ADMIN READY" FontSize="11" FontWeight="Bold" Foreground="#6EE7B7"/>
                        </Border>
                    </StackPanel>
                    <TextBlock x:Name="SysSummaryText" Text="Detecting hardware..." FontSize="12.5" Foreground="#94A3B8" Margin="0,6,0,0" TextWrapping="Wrap"/>
                </StackPanel>
                <StackPanel Grid.Column="1" VerticalAlignment="Center" HorizontalAlignment="Right">
                    <TextBlock x:Name="PowerSummaryText" Text="Power: --" FontSize="12.5" FontWeight="SemiBold" Foreground="#FBBF24" HorizontalAlignment="Right"/>
                    <TextBlock x:Name="RamDiskSummaryText" Text="RAM / Disk: --" FontSize="12" Foreground="#CBD5E1" Margin="0,4,0,0" HorizontalAlignment="Right"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Preset Selector Bar -->
        <Border Grid.Row="1" Background="#1E293B" CornerRadius="10" Padding="12" Margin="0,0,0,12" BorderBrush="#334155" BorderThickness="1">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="Quick Preset:" FontWeight="SemiBold" FontSize="13.5" VerticalAlignment="Center" Margin="0,0,12,0" Foreground="#F8FAFC"/>
                    <Button x:Name="PresetLaptopBtn" Content="Laptop Smooth &amp; Cool (Recommended)" Style="{StaticResource ActionBtn}" Background="#0284C7" Margin="0,0,10,0"/>
                    <Button x:Name="PresetMaxBtn" Content="Max Blazing Performance (AC / Gaming)" Style="{StaticResource ActionBtn}" Background="#7C3AED"/>
                </StackPanel>
                <Button x:Name="RefreshStartupBtn" Grid.Column="1" Content="Inspect Startup Apps" Style="{StaticResource ActionBtn}" Background="#334155"/>
            </Grid>
        </Border>

        <!-- Main Content: Checkboxes Left + Live Log Right -->
        <Grid Grid.Row="2">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="1.1*"/>
                <ColumnDefinition Width="14"/>
                <ColumnDefinition Width="1*"/>
            </Grid.ColumnDefinitions>

            <Border Grid.Column="0" Background="#1E293B" CornerRadius="10" Padding="14" BorderBrush="#334155" BorderThickness="1">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel>
                        <TextBlock Text="Optimization Modules" FontSize="15" FontWeight="Bold" Foreground="#38BDF8" Margin="0,0,0,8"/>

                        <CheckBox x:Name="ChkRestorePoint" Content="Create System Restore Point &amp; Undo Snapshot (Recommended)" IsChecked="True" FontWeight="SemiBold" Foreground="#6EE7B7"/>

                        <TextBlock Text="1. UI &amp; Input Responsiveness" FontSize="13" FontWeight="Bold" Foreground="#93C5FD" Margin="0,10,0,2"/>
                        <CheckBox x:Name="ChkUI" Content="Instant menus (MenuShowDelay=0), zero startup delay &amp; fast shutdown" IsChecked="True"/>
                        <CheckBox x:Name="ChkTransparency" Content="Disable heavy acrylic transparency blur (big GPU boost on laptops)" IsChecked="True"/>
                        <CheckBox x:Name="ChkSnappyAnim" Content="Disable window minimize/taskbar slide animations (keeps sharp fonts)" IsChecked="False"/>

                        <TextBlock Text="2. CPU, Power &amp; Thermal-Smart Boost" FontSize="13" FontWeight="Bold" Foreground="#93C5FD" Margin="0,10,0,2"/>
                        <CheckBox x:Name="ChkPower" Content="Tune AC/Battery CPU floor, Active cooling, disable USB &amp; PCIe lag" IsChecked="True"/>

                        <TextBlock Text="3. GPU &amp; Smooth Frame Pacing" FontSize="13" FontWeight="Bold" Foreground="#93C5FD" Margin="0,10,0,2"/>
                        <CheckBox x:Name="ChkGpuGaming" Content="Enable HAGS + Game Mode, disable Game DVR capture &amp; throttling" IsChecked="True"/>

                        <TextBlock Text="4. Bloat, Search &amp; Background Overhead" FontSize="13" FontWeight="Bold" Foreground="#93C5FD" Margin="0,10,0,2"/>
                        <CheckBox x:Name="ChkBloatSearch" Content="Instant Start search (no Bing web lag) &amp; remove Windows ads/tips" IsChecked="True"/>
                        <CheckBox x:Name="ChkBgUWP" Content="Stop Store/UWP apps running silently in background (saves RAM/battery)" IsChecked="True"/>
                        <CheckBox x:Name="ChkTelemetry" Content="Trim telemetry &amp; set DiagTrack/MapsBroker services to Manual" IsChecked="True"/>

                        <TextBlock Text="5. Network &amp; Storage Maintenance" FontSize="13" FontWeight="Bold" Foreground="#93C5FD" Margin="0,10,0,2"/>
                        <CheckBox x:Name="ChkNetwork" Content="Optimize TCP autotuning, RSS &amp; flush DNS cache" IsChecked="True"/>
                        <CheckBox x:Name="ChkFastDns" Content="Set Cloudflare Fast DNS (1.1.1.1 / 1.0.0.1) on active adapters" IsChecked="False"/>
                        <CheckBox x:Name="ChkCleanup" Content="Clean safe Temp folders (skips in-use files)" IsChecked="True"/>
                        <CheckBox x:Name="ChkTrimSSD" Content="Run SSD Re-TRIM on system drive" IsChecked="True"/>
                    </StackPanel>
                </ScrollViewer>
            </Border>

            <Border Grid.Column="2" Background="#0B1120" CornerRadius="10" Padding="14" BorderBrush="#334155" BorderThickness="1">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <TextBlock Text="Activity, Validation &amp; Preview Log" FontSize="15" FontWeight="Bold" Foreground="#38BDF8" Margin="0,0,0,8"/>
                    <TextBox x:Name="LogBox" Grid.Row="1" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                             Background="#020617" Foreground="#CBD5E1" BorderBrush="#1E293B" FontFamily="Consolas" FontSize="12" Padding="8"/>
                </Grid>
            </Border>
        </Grid>

        <!-- Confirmation & Validation Status Banner -->
        <Border x:Name="StatusBanner" Grid.Row="3" Background="#1E293B" CornerRadius="8" Padding="10,8" Margin="0,12,0,0" BorderBrush="#334155" BorderThickness="1">
            <TextBlock x:Name="StatusBannerText" Text="Status: Ready. Click 'Preview (Dry Run)' to simulate, 'Apply Optimizations' to apply + validate, or 'Verify Applied Changes' to check current state."
                       FontSize="12.5" FontWeight="SemiBold" Foreground="#CBD5E1" TextWrapping="Wrap"/>
        </Border>

        <!-- Bottom Action Bar -->
        <Grid Grid.Row="4" Margin="0,12,0,0">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>

            <StackPanel Orientation="Horizontal" Grid.Column="0">
                <Button x:Name="RevertBtn" Content="Undo / Restore Last Backup" Style="{StaticResource ActionBtn}" Background="#B45309" Margin="0,0,10,0"/>
                <Button x:Name="RestartExplorerBtn" Content="Restart Explorer" Style="{StaticResource ActionBtn}" Background="#475569"/>
            </StackPanel>

            <StackPanel Orientation="Horizontal" Grid.Column="2">
                <Button x:Name="VerifyBtn" Content="Verify Applied Changes" Style="{StaticResource ActionBtn}" Background="#0369A1" Margin="0,0,10,0"/>
                <Button x:Name="PreviewBtn" Content="Preview (Dry Run)" Style="{StaticResource ActionBtn}" Background="#334155" Margin="0,0,10,0"/>
                <Button x:Name="ApplyBtn" Content="Apply Optimizations" Style="{StaticResource ActionBtn}" Background="#059669"/>
            </StackPanel>
        </Grid>
    </Grid>
</Window>
"@

$Reader = New-Object System.Xml.XmlNodeReader $Xaml
$Window = [Windows.Markup.XamlReader]::Load($Reader)

# Grab Controls
$AdminBadge         = $Window.FindName("AdminBadge")
$AdminBadgeText     = $Window.FindName("AdminBadgeText")
$SysSummaryText     = $Window.FindName("SysSummaryText")
$PowerSummaryText   = $Window.FindName("PowerSummaryText")
$RamDiskSummaryText = $Window.FindName("RamDiskSummaryText")
$PresetLaptopBtn    = $Window.FindName("PresetLaptopBtn")
$PresetMaxBtn       = $Window.FindName("PresetMaxBtn")
$RefreshStartupBtn  = $Window.FindName("RefreshStartupBtn")
$LogBox             = $Window.FindName("LogBox")
$StatusBanner       = $Window.FindName("StatusBanner")
$StatusBannerText   = $Window.FindName("StatusBannerText")

$ChkRestorePoint    = $Window.FindName("ChkRestorePoint")
$ChkUI              = $Window.FindName("ChkUI")
$ChkTransparency    = $Window.FindName("ChkTransparency")
$ChkSnappyAnim      = $Window.FindName("ChkSnappyAnim")
$ChkPower           = $Window.FindName("ChkPower")
$ChkGpuGaming       = $Window.FindName("ChkGpuGaming")
$ChkBloatSearch     = $Window.FindName("ChkBloatSearch")
$ChkBgUWP           = $Window.FindName("ChkBgUWP")
$ChkTelemetry       = $Window.FindName("ChkTelemetry")
$ChkNetwork         = $Window.FindName("ChkNetwork")
$ChkFastDns         = $Window.FindName("ChkFastDns")
$ChkCleanup         = $Window.FindName("ChkCleanup")
$ChkTrimSSD         = $Window.FindName("ChkTrimSSD")

$RevertBtn          = $Window.FindName("RevertBtn")
$RestartExplorerBtn = $Window.FindName("RestartExplorerBtn")
$VerifyBtn          = $Window.FindName("VerifyBtn")
$PreviewBtn         = $Window.FindName("PreviewBtn")
$ApplyBtn           = $Window.FindName("ApplyBtn")

# Populate System Telemetry
if (-not $SysInfo.IsAdmin) {
    $AdminBadge.Background = "#7F1D1D"
    $AdminBadgeText.Text = "STANDARD USER (RUN LAUNCHER AS ADMIN)"
    $AdminBadgeText.Foreground = "#FCA5A5"
}
$SysSummaryText.Text = "$($SysInfo.DeviceType): $($SysInfo.Model) | $($SysInfo.CPUName) ($($SysInfo.CPUCores)) | $($SysInfo.OSName)"
$PowerSummaryText.Text = "Power: $($SysInfo.PowerSource) | Plan: $($SysInfo.ActivePowerPlan)"
$RamDiskSummaryText.Text = "RAM: $($SysInfo.FreeRamGB)/$($SysInfo.TotalRamGB) GB Free ($($SysInfo.UsedRamPct)% used) | Disk: $($SysInfo.SystemDiskType)"

$Script:CurrentPreset = if ($SysInfo.IsLaptop) { "BalancedSmooth" } else { "MaxPerformance" }

function Append-GuiLog {
    param([string]$Text)
    $LogBox.AppendText("$Text`r`n")
    $LogBox.ScrollToEnd()
}

function Set-StatusBanner {
    param(
        [string]$Message,
        [ValidateSet("Info", "Success", "Warn")]
        [string]$Tone = "Info"
    )
    $StatusBannerText.Text = $Message
    switch ($Tone) {
        "Success" {
            $StatusBanner.Background = "#064E3B"
            $StatusBanner.BorderBrush = "#10B981"
            $StatusBannerText.Foreground = "#A7F3D0"
        }
        "Warn" {
            $StatusBanner.Background = "#78350F"
            $StatusBanner.BorderBrush = "#F59E0B"
            $StatusBannerText.Foreground = "#FDE68A"
        }
        default {
            $StatusBanner.Background = "#1E293B"
            $StatusBanner.BorderBrush = "#334155"
            $StatusBannerText.Foreground = "#CBD5E1"
        }
    }
}

Append-GuiLog "Ready. Detected $($SysInfo.DeviceType) ($($SysInfo.SystemDiskType))."
Append-GuiLog "Tip: Click 'Preview (Dry Run)' first, or 'Verify Applied Changes' to check current system state."

$PresetLaptopBtn.Add_Click({
    $Script:CurrentPreset = "BalancedSmooth"
    $ChkUI.IsChecked = $true
    $ChkTransparency.IsChecked = $true
    $ChkSnappyAnim.IsChecked = $false
    $ChkPower.IsChecked = $true
    $ChkGpuGaming.IsChecked = $true
    $ChkBloatSearch.IsChecked = $true
    $ChkBgUWP.IsChecked = $true
    $ChkTelemetry.IsChecked = $true
    $ChkNetwork.IsChecked = $true
    $ChkCleanup.IsChecked = $true
    $ChkTrimSSD.IsChecked = $true
    Append-GuiLog "Loaded preset: Laptop Smooth & Cool (thermal-smart CPU boost, quiet battery, snappy UI)."
    Set-StatusBanner -Message "Preset loaded: Laptop Smooth & Cool. Ready to preview or apply." -Tone "Info"
})

$PresetMaxBtn.Add_Click({
    $Script:CurrentPreset = "MaxPerformance"
    $ChkUI.IsChecked = $true
    $ChkTransparency.IsChecked = $true
    $ChkSnappyAnim.IsChecked = $true
    $ChkPower.IsChecked = $true
    $ChkGpuGaming.IsChecked = $true
    $ChkBloatSearch.IsChecked = $true
    $ChkBgUWP.IsChecked = $true
    $ChkTelemetry.IsChecked = $true
    $ChkNetwork.IsChecked = $true
    $ChkCleanup.IsChecked = $true
    $ChkTrimSSD.IsChecked = $true
    Append-GuiLog "Loaded preset: Max Blazing Performance (best plugged into AC / Desktop)."
    Set-StatusBanner -Message "Preset loaded: Max Blazing Performance. Ready to preview or apply." -Tone "Info"
})

$RefreshStartupBtn.Add_Click({
    Append-GuiLog "--- Current Registry Startup Entries ---"
    $entries = Get-StartupEntries
    if ($entries.Count -eq 0) {
        Append-GuiLog "No Run-key startup entries found."
    } else {
        foreach ($e in $entries) {
            Append-GuiLog "[$($e.Scope)] $($e.Name) -> $($e.Command)"
        }
        Append-GuiLog "Tip: Disable unwanted startup items safely via Task Manager -> Startup apps."
    }
})

$RunAction = {
    param([bool]$IsDry)
    $LogBox.Clear()
    $summary = Invoke-OptimizationRun `
        -SelectedProfile $Script:CurrentPreset `
        -DoUI ([bool]$ChkUI.IsChecked) `
        -DoTransparency ([bool]$ChkTransparency.IsChecked) `
        -DoSnappyAnim ([bool]$ChkSnappyAnim.IsChecked) `
        -DoPower ([bool]$ChkPower.IsChecked) `
        -DoGpuGaming ([bool]$ChkGpuGaming.IsChecked) `
        -DoBloatSearch ([bool]$ChkBloatSearch.IsChecked) `
        -DoBgUWP ([bool]$ChkBgUWP.IsChecked) `
        -DoTelemetry ([bool]$ChkTelemetry.IsChecked) `
        -DoNetwork ([bool]$ChkNetwork.IsChecked) `
        -DoFastDns ([bool]$ChkFastDns.IsChecked) `
        -DoCleanup ([bool]$ChkCleanup.IsChecked) `
        -DoTrimSSD ([bool]$ChkTrimSSD.IsChecked) `
        -CreateRestorePoint ([bool]$ChkRestorePoint.IsChecked) `
        -IsDryRun $IsDry `
        -OnLogLine { param($line) Append-GuiLog $line }

    if ($IsDry) {
        Set-StatusBanner -Message "DRY RUN COMPLETE: $($summary.StepsCompleted)/$($summary.StepsTotal) steps simulated ($($summary.ChecksTotal) validation checks queued). No changes written." -Tone "Info"
    } elseif ($summary.AllSuccess) {
        Set-StatusBanner -Message "CONFIRMED: All $($summary.StepsCompleted)/$($summary.StepsTotal) steps completed & $($summary.ChecksPassed)/$($summary.ChecksTotal) changes verified successfully!" -Tone "Success"
        [System.Windows.MessageBox]::Show(
            "All $($summary.StepsCompleted) of $($summary.StepsTotal) optimization steps completed!`n`nValidation Confirmed: $($summary.ChecksPassed)/$($summary.ChecksTotal) changes verified on your system.`n`nUndo Snapshot: $($summary.BackupFile)`n`nTip: Click 'Restart Explorer' or sign out/reboot so all visual tweaks take full effect.",
            "WinTurbo Optimization Confirmed",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Information
        ) | Out-Null
    } else {
        Set-StatusBanner -Message "COMPLETED WITH WARNINGS: $($summary.StepsCompleted)/$($summary.StepsTotal) steps ran; $($summary.ChecksPassed)/$($summary.ChecksTotal) checks verified ($($summary.ChecksFailed) failed)." -Tone "Warn"
        [System.Windows.MessageBox]::Show(
            "Completed $($summary.StepsCompleted)/$($summary.StepsTotal) steps, with $($summary.ChecksFailed) validation warning(s)/failure(s).`n`nVerified: $($summary.ChecksPassed)/$($summary.ChecksTotal)`nCheck the log panel for details (make sure you launched via Launch_WinTurbo.bat as Administrator).",
            "WinTurbo Completed With Warnings",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Warning
        ) | Out-Null
    }
}

$PreviewBtn.Add_Click({ & $RunAction $true })

$VerifyBtn.Add_Click({
    $LogBox.Clear()
    $vRes = Invoke-VerifyCurrentState `
        -SelectedProfile $Script:CurrentPreset `
        -DoUI ([bool]$ChkUI.IsChecked) `
        -DoTransparency ([bool]$ChkTransparency.IsChecked) `
        -DoSnappyAnim ([bool]$ChkSnappyAnim.IsChecked) `
        -DoPower ([bool]$ChkPower.IsChecked) `
        -DoGpuGaming ([bool]$ChkGpuGaming.IsChecked) `
        -DoBloatSearch ([bool]$ChkBloatSearch.IsChecked) `
        -DoBgUWP ([bool]$ChkBgUWP.IsChecked) `
        -DoTelemetry ([bool]$ChkTelemetry.IsChecked) `
        -DoNetwork ([bool]$ChkNetwork.IsChecked) `
        -OnLogLine { param($line) Append-GuiLog $line }

    if ($vRes.AllVerified) {
        Set-StatusBanner -Message "VALIDATION CONFIRMED: All $($vRes.Passed)/$($vRes.Total) selected tweaks are currently applied and active." -Tone "Success"
        [System.Windows.MessageBox]::Show(
            "Validation Confirmed!`n`nAll $($vRes.Passed)/$($vRes.Total) selected optimizations are actively applied on this system.",
            "Validation Passed",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Information
        ) | Out-Null
    } else {
        Set-StatusBanner -Message "VALIDATION REPORT: $($vRes.Passed)/$($vRes.Total) tweaks currently active ($($vRes.Failed) not yet applied or different)." -Tone "Warn"
        [System.Windows.MessageBox]::Show(
            "Validation checked $($vRes.Total) settings:`n- Active / Verified: $($vRes.Passed)`n- Not Applied / Different: $($vRes.Failed)`n`nSee the log panel for exact items.",
            "Validation Report",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Warning
        ) | Out-Null
    }
})

$ApplyBtn.Add_Click({
    $confirm = [System.Windows.MessageBox]::Show(
        "Apply selected optimizations? A backup snapshot will be saved in .\backups\ so you can undo anytime.",
        "Confirm WinTurbo Optimization",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($confirm -eq [System.Windows.MessageBoxResult]::Yes) {
        & $RunAction $false
    }
})

$RevertBtn.Add_Click({
    $latest = Get-ChildItem -Path $Paths.Backups -Filter "backup_*.json" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $latest) {
        [System.Windows.MessageBox]::Show("No backup snapshots found in $($Paths.Backups).", "Nothing to Restore", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        return
    }
    $confirm = [System.Windows.MessageBox]::Show(
        "Restore all registry values, services, and power plan from:`n$($latest.Name)?",
        "Confirm Restore",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($confirm -eq [System.Windows.MessageBoxResult]::Yes) {
        $LogBox.Clear()
        $res = Restore-FromBackupSnapshot -BackupFile $latest.FullName -LogFile $LogFile
        foreach ($l in $res) { Append-GuiLog $l }
        Set-StatusBanner -Message "RESTORE COMPLETE: Reverted settings from $($latest.Name)." -Tone "Success"
        [System.Windows.MessageBox]::Show(
            "All backed-up settings were restored from $($latest.Name).`nSign out or restart Windows for all settings to refresh.",
            "Restore Confirmed",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Information
        ) | Out-Null
    }
})

$RestartExplorerBtn.Add_Click({
    try {
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
        Start-Process explorer.exe
        Append-GuiLog "Restarted Windows Explorer to apply UI/taskbar changes immediately."
        Set-StatusBanner -Message "Windows Explorer restarted cleanly." -Tone "Info"
    } catch {
        Append-GuiLog "Could not restart Explorer: $($_.Exception.Message)"
    }
})

$Window.ShowDialog() | Out-Null
