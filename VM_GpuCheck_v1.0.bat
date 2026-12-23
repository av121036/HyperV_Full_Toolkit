@echo off
REM ============================================================
REM  VM_GpuCheck_v1.0.bat
REM  Run INSIDE the VM (double-click). Read-only, changes nothing.
REM  Shows: Windows build, display adapter status (Problem code),
REM         HostDriverStore packages + display driver versions,
REM         flattened NVIDIA (or AMD) files in System32.
REM  Result is shown on screen and saved next to this file as
REM  gpu_check_<COMPUTERNAME>.txt (falls back to %TEMP%).
REM  Pure ASCII launcher.
REM ============================================================
title VM GPU Check v1.0

set "TMPOUT=%TEMP%\gpu_check_%COMPUTERNAME%.txt"
set "OUT=%~dp0gpu_check_%COMPUTERNAME%.txt"

powershell -NoProfile -ExecutionPolicy Bypass -Command "& { $ErrorActionPreference='SilentlyContinue'; '=== COMPUTER / OS ==='; $env:COMPUTERNAME; Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' | Format-List ProductName,DisplayVersion,CurrentBuild,UBR; '=== DISPLAY DEVICES (Status / Problem) ==='; Get-PnpDevice -Class Display | Format-Table FriendlyName,Status,Problem,InstanceId -AutoSize; '=== VIDEO CONTROLLERS ==='; Get-CimInstance Win32_VideoController | Format-Table Name,DriverVersion,Status -AutoSize; '=== HostDriverStore PACKAGES ==='; $h='C:\Windows\System32\HostDriverStore\FileRepository'; if (Test-Path $h) { Get-ChildItem $h -Directory | ForEach-Object { [pscustomobject]@{Name=$_.Name; KMD=(Get-ChildItem $_.FullName -Recurse -Include nvlddmkm.sys,amdkmdag.sys | Select-Object -First 1).VersionInfo.FileVersion; Created=$_.CreationTime} } | Format-Table -AutoSize } else { 'HostDriverStore folder does not exist' }; '=== FLATTENED FILES IN SYSTEM32 ==='; $fl='C:\Windows\System32\drivers\nvlddmkm.sys','C:\Windows\System32\nvoglv64.dll','C:\Windows\System32\nvldumdx.dll'; if ((Get-ChildItem $h -Recurse -Filter amdkmdag.sys) -and -not (Get-ChildItem $h -Recurse -Filter nvlddmkm.sys)) { $fl='C:\Windows\System32\drivers\amdkmdag.sys','C:\Windows\System32\amdxc64.dll','C:\Windows\System32\atioglxx.dll' }; foreach ($f in $fl+@('C:\Windows\System32\drivers\nvdimm.sys','C:\Windows\System32\opengl32.dll')) { if (Test-Path $f) { $i=Get-Item $f; [pscustomobject]@{File=$f; Version=$i.VersionInfo.FileVersion; Modified=$i.LastWriteTime} } else { [pscustomobject]@{File=$f; Version='MISSING'; Modified=$null} } }; '=== DONE ===' } | Out-String -Width 220" > "%TMPOUT%" 2>&1

type "%TMPOUT%"
copy /y "%TMPOUT%" "%OUT%" >nul 2>&1

echo.
echo Saved to: %OUT%
echo If that file is missing, look here: %TMPOUT%
echo.
pause
