# WinTurbo Optimizer

A safe, reversible Windows 10 & Windows 11 performance and UI-smoothness optimizer built for both **Laptops** and **Desktop PCs**, with zero external dependencies (pure built-in PowerShell 5.1 + WPF GUI).

## Quick Start

1. Double-click **`Launch_WinTurbo.bat`** (it automatically requests Administrator elevation).
2. Review your detected hardware & power status at the top.
3. Choose a preset:
   - **Laptop Smooth & Cool (Recommended)**: Snappy menus, zero startup delay, disables GPU-heavy transparency, eliminates Game DVR/background UWP stutter, and uses thermal-smart CPU power tuning (prevents laptop overheating/throttling).
   - **Max Blazing Performance (AC / Gaming)**: Best when plugged into AC power or on a Desktop PC.
4. Click **Preview (Dry Run)** to inspect every change without touching your system.
5. Click **Apply Optimizations**. A Windows System Restore Point and a JSON undo snapshot in `backups\` are created automatically.
6. Click **Restart Explorer** (or sign out/reboot) for all UI changes to take immediate effect.

## Command-Line Usage

```powershell
# Preview all changes without modifying anything
powershell -NoProfile -ExecutionPolicy Bypass -File .\WinTurbo.ps1 -Headless -DryRun -Profile BalancedSmooth

# Apply silently and run post-apply verification (run as Administrator)
powershell -NoProfile -ExecutionPolicy Bypass -File .\WinTurbo.ps1 -Headless -Profile MaxPerformance

# Verify whether a profile's tweaks are currently applied on the system
powershell -NoProfile -ExecutionPolicy Bypass -File .\WinTurbo.ps1 -Verify -Profile BalancedSmooth

# Undo the latest optimization run
powershell -NoProfile -ExecutionPolicy Bypass -File .\WinTurbo.ps1 -Revert
```

## Safety & Reversibility

- **No snake-oil or destructive tweaks**: Does not disable Windows Defender, Windows Update, or essential system services.
- **Thermal-aware laptop tuning**: Avoids forcing `Min CPU = 100%` on laptops (which causes thermal throttling and *reduces* speed).
- **1-Click Undo**: Every modified registry value, service startup mode, and power plan GUID is saved to `backups\backup_*.json` and can be reverted anytime via **Undo / Restore Last Backup** or `-Revert`.
