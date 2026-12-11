@echo off
title WinTurbo Optimizer Launcher
cd /d "%~dp0"
set "APP_DIR=%~dp0"
if "%APP_DIR:~-1%"=="\" set "APP_DIR=%APP_DIR:~0,-1%"

:: Request Administrator privileges if not already elevated
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges for WinTurbo Optimizer...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -LiteralPath $env:APP_DIR -Recurse -Filter '*.ps1' | Unblock-File -ErrorAction SilentlyContinue; $q=[char]34; $ps=Join-Path $env:APP_DIR 'WinTurbo.ps1'; Start-Process -FilePath 'powershell.exe' -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -File ' + $q + $ps + $q) -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -LiteralPath $env:APP_DIR -Recurse -Filter '*.ps1' | Unblock-File -ErrorAction SilentlyContinue"
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%APP_DIR%\WinTurbo.ps1"
