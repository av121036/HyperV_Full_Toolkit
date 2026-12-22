@echo off
rem Mesa_DLL_Check v1.0 - put this .bat and the .ps1 in the game folder, then double-click.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Mesa_DLL_Check_v1.0.ps1" -GameFolder "%~dp0."
pause
