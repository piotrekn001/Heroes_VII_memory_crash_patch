@echo off
title Heroes VII ship crash fix
rem The game may run as administrator (compatibility setting); a non-elevated
rem script cannot touch it ("Access denied"), so relaunch elevated via UAC.
fltmc >nul 2>&1
if errorlevel 1 (
    set "H7SELF=%~f0"
    "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "Start-Process -FilePath $env:H7SELF -Verb RunAs"
    exit /b
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0H7ShipFix.ps1"
echo.
pause
