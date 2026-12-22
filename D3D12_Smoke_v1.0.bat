@echo off
REM ============================================================
REM  D3D12_Smoke_v1.0.bat - read-only D3D12 device test (VM side)
REM
REM  Runs D3D12_Smoke_v1.0.ps1 twice (64-bit, then 32-bit PowerShell)
REM  and writes D3D12_Smoke_report.txt next to this file
REM  (falls back to Desktop if this folder is read-only).
REM  Changes nothing on the system. No admin needed.
REM ============================================================
setlocal
title D3D12 Smoke Test v1.0
set "HERE=%~dp0"
set "PS1=%HERE%D3D12_Smoke_v1.0.ps1"
set "RPT=%HERE%D3D12_Smoke_report.txt"
if not exist "%PS1%" goto nops1

set "PS64=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS64=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "PS32=%SystemRoot%\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"

echo [1/2] 64-bit test ...
"%PS64%" -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Report "%RPT%"
echo.
if not exist "%PS32%" goto done
echo [2/2] 32-bit test ...
"%PS32%" -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Report "%RPT%" -Append

:done
echo.
echo Done. Report: %RPT%
echo (If that folder was read-only, the report is on the Desktop.)
pause
exit /b 0

:nops1
echo [X] Missing file: %PS1%
pause
exit /b 1
