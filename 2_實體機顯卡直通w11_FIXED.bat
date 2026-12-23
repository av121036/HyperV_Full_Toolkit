@echo off
chcp 950 >nul
title Win11 專用 - Hyper-V 多開顯卡直通工具
color 0B

:: 1. 檢查系統管理員權限
>nul 2>&1 "%SYSTEMROOT%\system32\cacls.exe" "%SYSTEMROOT%\system32\config\system"
if '%errorlevel%' NEQ '0' (
    echo ===================================================
    echo [警告] 權限不足！請對此檔案按右鍵「以系統管理員身分執行」!
    echo ===================================================
    pause
    exit /b
)

echo ===================================================
echo   Windows 11 專屬 - 雙開/多開掛載工具 (1G/8G 通道)
echo ===================================================
echo.

set /p vmName=">> 請輸入你要掛載外顯的「虛擬機名稱」: "

if "%vmName%"=="" exit /b

set "extra="
set /p tmpDis=">> Host is Windows 10 (no GPU selection)? Allow temporarily disabling the iGPU while the VM starts, no reboot (Y/N): "
if /i "%tmpDis%"=="Y" set "extra=-TempDisableOthers"
if defined extra echo.
if defined extra echo [!] 執行期間可能暫時停用其他顯示卡 (螢幕可能會黑約 2 分鐘)，請勿關閉本視窗。
if defined extra echo     若中途被關閉，顯示卡重開機後仍會是停用狀態，請手動啟用:
if defined extra echo     裝置管理員 - 顯示卡 - 對停用的裝置按右鍵 - 啟用裝置

echo.
echo [*] 正在執行 Windows 11 底層掛載手術...
echo.

:: 2. 呼叫 PowerShell 執行 Win11 核心指令 (移除舊顯卡 -> 設定 1G/8G 通道 -> 重新掛載)
rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Keep this file in Big5 (cp950) encoding. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\gpu_bind_nvidia_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\gpu_bind_nvidia.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
set "RC=1"
if not exist "%PS1%" goto bindfail
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -VMName "%vmName%" %extra%
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
:bindfail
if "%RC%"=="2" (
    echo.
    echo ===================================================
    echo [!] 已執行完畢，但主機端無法確認 VM 綁到哪張顯示卡。
    echo     請進 VM 開裝置管理員，確認看到的是 NVIDIA。
    echo ===================================================
    pause
    exit /b 2
)
if not "%RC%"=="0" (
    echo.
    echo ===================================================
    echo [ERR] Failed. See the message above. VM settings may be partly changed.
    echo       Fix the cause and run this tool again.
    echo ===================================================
    pause
    exit /b 1
)

echo.
echo ===================================================
echo [!] 腳本執行完畢！顯卡已成功配對！
echo ===================================================
pause
exit /b 0

#:PS1_FILE gpu_bind_nvidia.ps1
# gpu_bind_nvidia.ps1 - bind a VM's GPU partition adapter to the NVIDIA GPU.
# Works on new Hyper-V modules (-InstancePath) and old ones (WMI HostResource fallback).
# ASCII only on purpose (PS 5.1 reads BOM-less files as ANSI).
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory = $true)][string]$VMName,
    [string]$VendorMatch = '*VEN_10DE*',
    # Old Hyper-V (Win10) ignores HostResource. With this switch: temporarily disable every
    # non-target display adapter on the host, re-add the partition adapter, start the VM,
    # then re-enable the adapters. No host reboot needed.
    [switch]$TempDisableOthers
)
$ErrorActionPreference = 'Stop'

function Fail($msg) { Write-Host "[ERR] $msg" -ForegroundColor Red; exit 1 }

# 1. VM must exist and be Off
# Exact match only (Get-VM -Name expands wildcards); all later cmdlets use this VM object.
$vmObj = @(Get-VM -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $VMName })
if ($vmObj.Count -eq 0) { Fail "VM not found: $VMName" }
if ($vmObj.Count -gt 1) { Fail "More than one VM is named '$VMName'. Rename one of them first." }
$vmObj = $vmObj[0]
if ([string]$vmObj.State -like '*Saved') { Fail 'VM is in Saved state. Start it, shut it down normally inside the VM, then run again. (The saved state is never discarded by this tool.)' }
if ($vmObj.State -ne 'Off') { Fail "VM must be Off (current: $($vmObj.State)). Shut it down and run again." }

# 2. Enumerate partitionable GPUs (new or old cmdlet)
$all = $null
try {
    if (Get-Command Get-VMHostPartitionableGpu -ErrorAction SilentlyContinue) { $all = @(Get-VMHostPartitionableGpu) }
    elseif (Get-Command Get-VMPartitionableGpu -ErrorAction SilentlyContinue) { $all = @(Get-VMPartitionableGpu) }
    else { Fail 'No partitionable-GPU cmdlet in this Hyper-V module.' }
}
catch {
    Write-Host "[!] GPU enumeration failed: $($_.Exception.Message)" -ForegroundColor Yellow
    if (-not $TempDisableOthers) { Fail 'Cannot enumerate partitionable GPUs. Re-run with -TempDisableOthers (Path C does not need enumeration).' }
    Write-Host '[!] Skipping enumeration, going straight to Path C.' -ForegroundColor Yellow
}
if ($null -ne $all -and $all.Count -eq 0) { Fail 'Host has no partitionable GPU (driver missing or no GPU-PV support). Nothing changed.' }
$target = $null
if ($all) {
    Write-Host '[*] Partitionable GPUs on host:'
    $all | ForEach-Object { Write-Host "    $($_.Name)" }
    $g = @($all | Where-Object Name -like $VendorMatch)
    if ($g.Count -eq 0) { Fail "No GPU matching $VendorMatch found. Nothing changed." }
    $target = $g[0].Name
    Write-Host "[*] Target GPU: $target" -ForegroundColor Cyan
}

# 3. MMIO settings (same as original bat)
Set-VM -VM $vmObj -GuestControlledCacheTypes $true -LowMemoryMappedIoSpace 1Gb -HighMemoryMappedIoSpace 8Gb

# 4. Bind
$addHasPath = (Get-Command Add-VMGpuPartitionAdapter).Parameters.ContainsKey('InstancePath')
if (-not $target) {
    Write-Host '[*] No target path available, skipping Path A/B.'
    $bound = @()
}
elseif ($addHasPath) {
    Write-Host '[*] Path A: Add-VMGpuPartitionAdapter -InstancePath'
    Remove-VMGpuPartitionAdapter -VM $vmObj -ErrorAction SilentlyContinue
    Add-VMGpuPartitionAdapter -VM $vmObj -InstancePath $target
}
else {
    Write-Host '[*] Path B: old module, setting HostResource via WMI' -ForegroundColor Yellow
    if (@(Get-VMGpuPartitionAdapter -VM $vmObj).Count -eq 0) { Add-VMGpuPartitionAdapter -VM $vmObj }

    $ns = 'root\virtualization\v2'
    $cs = Get-CimInstance -Namespace $ns -ClassName Msvm_ComputerSystem -Filter "Name='$($vmObj.Id.ToString().ToUpper())'"
    if (-not $cs) { Fail 'WMI: Msvm_ComputerSystem not found for VM.' }
    $vssd = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_VirtualSystemSettingData |
            Where-Object { $_.VirtualSystemType -eq 'Microsoft:Hyper-V:System:Realized' } | Select-Object -First 1
    if (-not $vssd) { Fail 'WMI: realized Msvm_VirtualSystemSettingData not found.' }
    $gpsd = @(Get-CimAssociatedInstance -InputObject $vssd -ResultClassName Msvm_GpuPartitionSettingData)
    if ($gpsd.Count -eq 0) { Fail 'WMI: Msvm_GpuPartitionSettingData not found (adapter missing?).' }
    $gpsd = $gpsd[0]
    Write-Host "[*] Current HostResource: $($gpsd.HostResource -join ';')"
    $gpsd.HostResource = [string[]]@($target)

    $ser = [Microsoft.Management.Infrastructure.Serialization.CimSerializer]::Create()
    $opt = [Microsoft.Management.Infrastructure.Serialization.InstanceSerializationOptions]::None
    $xml = [Text.Encoding]::Unicode.GetString($ser.Serialize($gpsd, $opt))
    $svc = Get-CimInstance -Namespace $ns -ClassName Msvm_VirtualSystemManagementService
    $r = Invoke-CimMethod -InputObject $svc -MethodName ModifyResourceSettings -Arguments @{ ResourceSettings = [string[]]@($xml) }
    Write-Host "[*] WMI ModifyResourceSettings ReturnValue: $($r.ReturnValue)"
    if ($r.ReturnValue -eq 4096) {
        $job = $r.Job
        do { Start-Sleep -Milliseconds 300; $job = Get-CimInstance -InputObject $job } while ($job.JobState -lt 7)
        if ($job.JobState -ne 7) { Fail "WMI job failed: state=$($job.JobState) code=$($job.ErrorCode) $($job.ErrorDescription)" }
    }
    elseif ($r.ReturnValue -ne 0) { Fail "WMI ModifyResourceSettings returned $($r.ReturnValue)" }
}

# 5. Verify (only meaningful when Path A/B ran)
$ad = @(Get-VMGpuPartitionAdapter -VM $vmObj)
if (-not $target) {
    $bound = @()
}
elseif ($ad.Count -eq 0) { Fail 'Verification failed: VM has no GPU partition adapter.' }
elseif ($ad[0].PSObject.Properties['InstancePath']) {
    $bound = @($ad | ForEach-Object { $_.InstancePath })
}
else {
    # old module: cmdlet object has no InstancePath, read HostResource back from WMI
    $ns = 'root\virtualization\v2'
    $cs = Get-CimInstance -Namespace $ns -ClassName Msvm_ComputerSystem -Filter "Name='$($vmObj.Id.ToString().ToUpper())'"
    $vssd = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_VirtualSystemSettingData |
            Where-Object { $_.VirtualSystemType -eq 'Microsoft:Hyper-V:System:Realized' } | Select-Object -First 1
    $gpsd = @(Get-CimAssociatedInstance -InputObject $vssd -ResultClassName Msvm_GpuPartitionSettingData)
    $bound = @($gpsd | ForEach-Object { $_.HostResource })
}
Write-Host "[*] Bound now: $($bound -join ';')"
$chk = @($bound | Where-Object { $_ -like $VendorMatch })
if ($chk.Count -gt 0) {
    Write-Host "[OK] VM $VMName is now bound to: $($chk[0])" -ForegroundColor Green
    exit 0
}
if (-not $TempDisableOthers) {
    Fail "Verification failed. Adapter HostResource is: '$($bound -join ';')' (empty = this Hyper-V build picks the GPU itself; re-run with -TempDisableOthers)"
}

# 6. Last resort for old Hyper-V: hide the other GPUs while the VM picks one.
Write-Host '[*] Path C: temporarily disabling non-target display adapters on host' -ForegroundColor Yellow
# Never disable anything unless a working target adapter is there to take over.
$targetDev = @(Get-PnpDevice -Class Display -Status OK -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like $VendorMatch })
if ($targetDev.Count -eq 0) { Fail "No working display adapter matching $VendorMatch on this host. No adapter was disabled." }
Write-Host "[*] Target adapter: $($targetDev[0].FriendlyName) [$($targetDev[0].InstanceId)]"
$others = @(Get-PnpDevice -Class Display -Status OK | Where-Object { $_.InstanceId -notlike $VendorMatch })
Get-PnpDevice -Class Display | ForEach-Object { Write-Host "    display adapter: $($_.FriendlyName) status=$($_.Status)" }
if ($others.Count -eq 0) { Write-Host '[!] No other ENABLED display adapter found (already disabled?). Continuing with only the target visible.' -ForegroundColor Yellow }
$others | ForEach-Object { Write-Host "    disabling: $($_.FriendlyName) [$($_.InstanceId)]" }
if ($others.Count -gt 0) {
    Write-Host '[!] Do NOT close this window. If it is closed midway, the adapters stay disabled even after a reboot.' -ForegroundColor Yellow
    Write-Host '    To re-enable by hand: Device Manager > Display adapters > right-click > Enable device,' -ForegroundColor Yellow
    Write-Host '    or run in an elevated PowerShell:' -ForegroundColor Yellow
    $others | ForEach-Object { Write-Host "    Enable-PnpDevice -InstanceId '$($_.InstanceId)' -Confirm:`$false" -ForegroundColor Yellow }
    Start-Sleep -Seconds 5
}
$disabled = @()
$notEnabled = @()
try {
    foreach ($d in $others) {
        # record first: a disable call can report an error after the device already went down
        $disabled += $d
        Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false
    }
    Start-Sleep -Seconds 3
    Remove-VMGpuPartitionAdapter -VM $vmObj -ErrorAction SilentlyContinue
    Add-VMGpuPartitionAdapter -VM $vmObj
    Write-Host '[*] Starting VM so it binds the GPU while only the target is visible...'
    Start-VM -VM $vmObj
    # Heartbeat enum, not the integration service name/status text (those are localized)
    $deadline = (Get-Date).AddSeconds(90)
    do {
        Start-Sleep -Seconds 3
        $hb = [string](Get-VM -Id $vmObj.Id).Heartbeat
    } while ($hb -notlike 'Ok*' -and (Get-Date) -lt $deadline)
    Write-Host "[*] VM heartbeat: $hb (waited until $(Get-Date -Format HH:mm:ss))"
    Start-Sleep -Seconds 10
}
finally {
    foreach ($d in $disabled) {
        Write-Host "    re-enabling: $($d.FriendlyName)"
        try { Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop }
        catch { Write-Host "    [!] $($_.Exception.Message)" -ForegroundColor Yellow }
    }
    foreach ($d in $disabled) {
        # judge by the real device status, allow a few seconds to come back
        $st = ''
        for ($i = 0; $i -lt 10; $i++) {
            $st = [string](Get-PnpDevice -InstanceId $d.InstanceId -ErrorAction SilentlyContinue).Status
            if ($st -eq 'OK') { break }
            Start-Sleep -Seconds 1
        }
        if ($st -ne 'OK') { $notEnabled += $d }
    }
    foreach ($d in $notEnabled) {
        Write-Host "[ERR] Still disabled: $($d.FriendlyName). Enable it in Device Manager, or run:" -ForegroundColor Red
        Write-Host "      Enable-PnpDevice -InstanceId '$($d.InstanceId)' -Confirm:`$false" -ForegroundColor Red
    }
}
if ($notEnabled.Count -gt 0) { Fail 'Some host display adapters could not be re-enabled (listed above).' }

# 7. Verify Path C as far as the host can see
$vmNow = Get-VM -Id $vmObj.Id
if ($vmNow.State -ne 'Running') { Fail "VM is not running after Path C (state: $($vmNow.State))." }
$ad = @(Get-VMGpuPartitionAdapter -VM $vmObj)
if ($ad.Count -eq 0) { Fail 'VM has no GPU partition adapter after Path C.' }
$path = ''
if ($ad[0].PSObject.Properties['InstancePath']) { $path = [string]$ad[0].InstancePath }
if ($path -and $path -notlike $VendorMatch) { Fail "VM is bound to another GPU: $path" }
Write-Host '[!] NOTE: on this Hyper-V build the choice is made at VM start. If a later VM start picks the iGPU again, run this tool again.' -ForegroundColor Yellow
if ($path -and $hb -like 'Ok*') {
    Write-Host "[OK] VM $VMName is running and bound to: $path" -ForegroundColor Green
    exit 0
}
if ($hb -notlike 'Ok*') { Write-Host '[!] The VM did not report a heartbeat within 90 seconds.' -ForegroundColor Yellow }
Write-Host '[!] The host cannot confirm which GPU the VM got. Check inside the VM (dxdiag / Device Manager) that it shows the NVIDIA GPU.' -ForegroundColor Yellow
exit 2
