@echo off
cd /d "%~dp0"
if not exist "%~dp0MonitorBrightness.exe" call "%~dp0Build-Launcher.cmd"
if exist "%~dp0MonitorBrightness.exe" (
    start "" "%~dp0MonitorBrightness.exe"
) else (
    start "Monitor Brightness" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0MonitorBrightness.ps1"
)
