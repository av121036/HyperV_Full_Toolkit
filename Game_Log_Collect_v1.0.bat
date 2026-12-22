@echo off
REM ============================================================
REM  Game_Log_Collect_v1.0.bat - collect clues after a game error
REM
REM  Run it right after the game shows its error. Read-only.
REM  Writes Desktop\GameLog_<time>.txt and opens it in Notepad:
REM    1. Event logs (Application / System / CodeIntegrity / Hyper-V)
REM    2. Windows Error Reporting crash folders
REM    3. Recently updated .log/.txt files (game folders + AppData)
REM
REM  Default range = last 1 hour. For a longer range, run it from cmd
REM  with hours as the first argument, e.g.  Game_Log_Collect_v1.0.bat 3
REM ============================================================
setlocal
title Game Log Collect v1.0
set "PS1=%~dp0Game_Log_Collect_v1.0.ps1"
if not exist "%PS1%" goto nops1

set "HRS=%~1"
if "%HRS%"=="" set "HRS=1"

echo Collecting the last %HRS% hour(s) of logs, please wait ...
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Hours %HRS%
echo.
echo Done. The report is on your Desktop (GameLog_*.txt).
pause
exit /b 0

:nops1
echo [X] Missing file: %PS1%
pause
exit /b 1
