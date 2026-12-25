@echo off
REM ============================================================
REM  GPU_Remove_v1.0.bat - Remove GPU-PV partition from a VM
REM  Reverses Host_Master v1.7: removes GPU partition adapter,
REM  restores default MMIO/cache, optionally cleans NVIDIA
REM  driver files copied into the VHDX.
REM  Pure ASCII launcher - UI rendered by PowerShell
REM ============================================================
title GPU Remove v1.0 - Remove GPU-PV Passthrough

net session >nul 2>&1
if %errorlevel% neq 0 fltmc >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo [X] Administrator privileges required.
    echo     Right-click this file and select "Run as administrator".
    echo.
    pause
    exit /b 1
)

rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\GPU_Remove_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\GPU_Remove_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" (
    echo [X] Failed to extract the PowerShell part to the TEMP folder.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1

echo.
if %RC% neq 0 (
    echo [!] Script ended with exit code %RC%
)
pause
exit /b %RC%

#:PS1_FILE GPU_Remove_v1.0.ps1
# =========================================================
#  GPU_Remove_v1.0.ps1  -  Hyper-V GPU-PV 直通「移除」工具
#  反向還原 Host_Master v1.7 做過的三件事:
#    1. 移除 GPU 分區介面卡 (Remove-VMGpuPartitionAdapter)
#    2. 還原 VM 的 MMIO / Cache 參數為 Hyper-V 預設值
#       (Low 128MB / High 512MB / GuestControlledCacheTypes=False)
#    3. (可選) 掛載 VHDX,清掉當初複製進去的 NVIDIA 驅動檔
#       (HostDriverStore\FileRepository\nv* 整包 +
#        System32 / SysWOW64 / drivers 攤平的 nv*.dll/exe/sys)
#
#  不會動到的東西 (刻意保留,要改請自己跑對應指令):
#    - 動態記憶體 / 自動檢查點 / AutomaticStopAction (非 GPU 專屬設定)
#    - 5d 複製進 VM 的 NCSOFT 遊戲資料夾 (太大且與 GPU 無關)
#
#  參數 (給自動化用;不帶參數 = 互動模式):
#    -VMName <名稱>     直接指定 VM,跳過選單
#    -Yes               所有 Y/N 詢問一律當 Y (含關機與驅動清理)
#    -SkipDriverClean   跳過步驟 3 的 VHDX 驅動清理
# =========================================================
param(
    [string]$VMName = '',
    [switch]$Yes,
    [switch]$SkipDriverClean
)

$ErrorActionPreference = 'Stop'
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

# Hyper-V Gen2 VM 預設 MMIO 值 (還原目標)
$DEFAULT_MMIO_LOW  = [uint64](128MB)
$DEFAULT_MMIO_HIGH = [uint64](512MB)

function W-Title($t) {
    Write-Host ''
    Write-Host ('=' * 60) -ForegroundColor Cyan
    Write-Host (" $t") -ForegroundColor Cyan
    Write-Host ('=' * 60) -ForegroundColor Cyan
}
function W-Step($t) { Write-Host "[*] $t" -ForegroundColor Yellow }
function W-OK($t)   { Write-Host "[+] $t" -ForegroundColor Green }
function W-Err($t)  { Write-Host "[X] $t" -ForegroundColor Red }
function W-Info($t) { Write-Host "    $t" -ForegroundColor Gray }
function W-Warn($t) { Write-Host "[!] $t" -ForegroundColor Yellow }

# 互動詢問;-Yes 時一律回 True
function Ask-YN($prompt) {
    if ($Yes) { W-Info ("(-Yes) 自動同意: " + $prompt); return $true }
    $yn = Read-Host ($prompt + '(Y/N)')
    return ($yn -match '^[Yy]')
}

W-Title 'GPU-PV 直通移除工具 v1.0'

# =========================================================
#  0. 預檢
# =========================================================
W-Step '環境檢查'
if (-not (Get-Module -ListAvailable -Name Hyper-V)) {
    W-Err '找不到 Hyper-V 模組,這台電腦可能不是 Hyper-V 主機'
    exit 1
}
Import-Module Hyper-V -ErrorAction SilentlyContinue
W-OK 'Hyper-V 模組 OK'

# =========================================================
#  1. 選擇目標 VM
# =========================================================
if ($VMName) {
    # 精確比對 (Get-VM -Name 會吃萬用字元),必須剛好 1 台
    $vmHits = @(Get-VM -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $VMName })
    if ($vmHits.Count -ne 1) {
        W-Err ('"' + $VMName + '" 對到 ' + $vmHits.Count + ' 台 VM (必須剛好 1 台)')
        exit 1
    }
    $vm = $vmHits[0]
} else {
    W-Step '選擇目標 VM'
    $vms = @(Get-VM | Where-Object { $_.Generation -eq 2 } | Sort-Object Name)
    if ($vms.Count -eq 0) {
        W-Err '找不到 Generation 2 VM'
        exit 1
    }
    Write-Host ''
    Write-Host 'Gen 2 VM 清單 (GPU 欄 = 現有 GPU 分區介面卡數):' -ForegroundColor White
    for ($i = 0; $i -lt $vms.Count; $i++) {
        $v = $vms[$i]
        $gpuN = @(Get-VMGpuPartitionAdapter -VM $v -ErrorAction SilentlyContinue).Count
        $color = if ($gpuN -gt 0) { 'Green' } else { 'Gray' }
        Write-Host ('  [{0}] {1,-30} ({2})  GPU: {3}' -f ($i + 1), $v.Name, $v.State, $gpuN) -ForegroundColor $color
    }
    Write-Host ''
    $raw = Read-Host '請輸入 VM 編號'
    if (-not ($raw -as [int]) -or [int]$raw -lt 1 -or [int]$raw -gt $vms.Count) {
        W-Err '無效的編號'
        exit 1
    }
    $vm = $vms[[int]$raw - 1]
}
$vmName = $vm.Name
W-OK ('已選擇: ' + $vmName)

# =========================================================
#  2. 確認 VM 已關機 (移除分區與掛 VHDX 都需要)
# =========================================================
if ([string]$vm.State -match '^(Fast)?Sav') {
    W-Err 'VM 目前是「已儲存」狀態,無法修改設定。請先啟動 VM,在 VM 內正常關機後再跑一次 (本工具不會捨棄已儲存的狀態)'
    exit 1
}
if ($vm.State -ne 'Off') {
    Write-Host ''
    W-Warn ('VM 目前狀態: ' + $vm.State + '  本操作需要 VM 關機。')
    if (Ask-YN '要立即關機嗎?') {
        W-Step ('關閉 ' + $vmName)
        Stop-VM -VM $vm -Force -ErrorAction Stop
        for ($n = 0; $n -lt 15 -and (Get-VM -Id $vm.Id).State -ne 'Off'; $n++) { Start-Sleep -Seconds 2 }   # 狀態可能晚一點才變成 Off
        $vm = Get-VM -Id $vm.Id
        if ($vm.State -ne 'Off') {
            W-Err ('VM 沒有關機成功 (目前狀態: ' + $vm.State + '),未做任何變更')
            exit 1
        }
        W-OK '已關機'
    } else {
        W-Err '取消操作'
        exit 1
    }
}

# =========================================================
#  3. 移除 GPU 分區介面卡
# =========================================================
W-Title '移除 GPU 分區介面卡'
$adapters = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue)
if ($adapters.Count -eq 0) {
    W-Info '此 VM 沒有 GPU 分區介面卡,略過'
} else {
    foreach ($a in $adapters) {
        W-Step ('移除分區介面卡 Id: ' + $a.Id)
        Remove-VMGpuPartitionAdapter -VM $vm -AdapterId $a.Id -ErrorAction Stop
    }
    W-OK ('已移除 ' + $adapters.Count + ' 個 GPU 分區介面卡')
}

# =========================================================
#  4. 還原 MMIO / Cache 參數為 Hyper-V 預設
# =========================================================
W-Step '還原 MMIO / Cache 參數 (Low 128MB / High 512MB / Cache=False)'
try {
    Set-VM -VM $vm -GuestControlledCacheTypes $false
    Set-VM -VM $vm -LowMemoryMappedIoSpace $DEFAULT_MMIO_LOW
    Set-VM -VM $vm -HighMemoryMappedIoSpace $DEFAULT_MMIO_HIGH
    W-OK 'MMIO / Cache 已還原為預設值'
} catch { W-Err ('失敗: ' + $_.Exception.Message) }

# =========================================================
#  5. (可選) 掛載 VHDX 清理 NVIDIA 驅動檔
# =========================================================
$doClean = $false
$cleanFailed = $false
if (-not $SkipDriverClean) {
    Write-Host ''
    W-Warn '接下來可以掛載 VHDX,清掉當初複製進 VM 的 NVIDIA 驅動檔:'
    W-Info '  - Windows\System32\HostDriverStore\FileRepository\nv* 整包'
    W-Info '  - System32 / SysWOW64 / drivers 攤平的 nv* 檔,只刪能確認屬於 NVIDIA 顯示驅動的'
    W-Info '  - 無法確認的與 Windows 內建檔 (nvraid / nvstor 等) 一律保留'
    W-Info '不清也可以正常運作,只是 VHDX 會留幾百 MB 的無用驅動檔。'
    $doClean = Ask-YN '要清理 VHDX 內的 NVIDIA 驅動檔嗎?'
}

if ($doClean) {
    W-Title 'VHDX 掛載 + 驅動清理'
    $hdds = @(Get-VMHardDiskDrive -VM $vm | Where-Object { $_.Path })
    if ($hdds.Count -eq 0) {
        W-Warn '這個 VM 沒有掛 VHDX,略過清理'
    } else {
        $vhdPath = $null
        $mountedDisk = $null
        $vmDrive = $null
        try {
            # 逐顆找含 Windows\System32 的系統碟;不是的就卸載換下一顆
            foreach ($hdd in $hdds) {
                $vhdPath = $hdd.Path
                W-Step ('掛載 VHDX: ' + $vhdPath)
                try {
                    $mountedDisk = Mount-VHD -Path $vhdPath -Passthru -ErrorAction Stop
                } catch {
                    W-Warn ('掛載失敗: ' + $_.Exception.Message)
                    # 掛不起來的可能就是系統碟:馬上停,不要去刪別顆剛好也有 Windows 的磁碟 (實體磁碟的路徑不是 .vhdx,照舊跳過)
                    if ($vhdPath -match '\.a?vhdx?$') { throw '有磁碟掛載不起來,無法確定系統碟是哪一顆,沒有刪任何檔案。請關掉佔用它的程式後重跑' }
                    continue
                }
                try {
                    Start-Sleep -Seconds 2
                    $parts = @(Get-Partition -DiskNumber $mountedDisk.DiskNumber | Where-Object { $_.Type -eq 'Basic' -or $_.Type -eq 'IFS' -or $_.Size -gt 10GB } | Sort-Object Size -Descending)
                    if ($parts.Count -eq 0) { throw '找不到可掛載的分區' }
                    # 從大到小逐個分割區找 Windows\System32 (資料分割區可能比系統分割區大)
                    $sysPart = $null
                    foreach ($part in $parts) {
                        if (-not $part.DriveLetter) {
                            Add-PartitionAccessPath -DiskNumber $mountedDisk.DiskNumber -PartitionNumber $part.PartitionNumber -AssignDriveLetter
                            Start-Sleep -Seconds 1
                            $part = Get-Partition -DiskNumber $mountedDisk.DiskNumber -PartitionNumber $part.PartitionNumber
                        }
                        if ($part.DriveLetter -and (Test-Path ($part.DriveLetter + ':\Windows\System32'))) { $sysPart = $part; break }
                    }
                    if (-not $sysPart) { throw '找不到 Windows\System32,這個 VHDX 可能不是 Windows 系統碟' }
                    $drive = $sysPart.DriveLetter + ':'
                    $vmDrive = $drive
                    W-OK ('VHDX 已掛載到 ' + $vmDrive)
                    break
                } catch {
                    W-Warn ('不使用這顆磁碟: ' + $_.Exception.Message)
                }
                Dismount-VHD -Path $vhdPath -ErrorAction Stop
                $mountedDisk = $null
            }
            if (-not $vmDrive) { throw '這個 VM 的磁碟都找不到 Windows 系統碟' }

            # 5a. 先列出「確定屬於 NVIDIA 顯示驅動」的檔名,只有名單內的攤平檔才刪:
            #     顯示套件 (含 nvoglv64.dll / nvlddmkm.sys) 內的檔案 + 該套件 INF 提到的 nv* 檔 +
            #     Host_Master 會另外補搬的 runtime
            $hds = Join-Path $vmDrive 'Windows\System32\HostDriverStore\FileRepository'
            $driverNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($n in @('nvoglv64.dll','nvoglv32.dll','nvlddmkm.sys','nvldumdx.dll','nvapi64.dll','nvapi.dll',
                             'nvcuda.dll','nvcompiler.dll','nvfatbinaryLoader.dll','nvptxJitCompiler.dll','nvcudadebugger.dll',
                             'nvopencl.dll','nvcuvid.dll','nvencodeapi64.dll','nvencodeapi.dll','NvFBC64.dll','NvFBC.dll')) { [void]$driverNames.Add($n) }
            $hdsPkgs = @()
            if (Test-Path $hds) { $hdsPkgs = @(Get-ChildItem $hds -Filter 'nv*' -Directory) }
            foreach ($pkg in $hdsPkgs) {
                $pkgFiles = @(Get-ChildItem -LiteralPath $pkg.FullName -Recurse -File)
                if (-not ($pkgFiles | Where-Object { $_.Name -eq 'nvoglv64.dll' -or $_.Name -eq 'nvlddmkm.sys' })) { continue }
                foreach ($pf in $pkgFiles) {
                    [void]$driverNames.Add($pf.Name)
                    if ($pf.Extension -eq '.inf') {
                        $infText = [string](Get-Content -LiteralPath $pf.FullName -Raw)
                        foreach ($m in [regex]::Matches($infText, '(?i)\b(nv[\w\-]+\.(?:dll|sys|exe))\b')) { [void]$driverNames.Add($m.Value) }
                    }
                }
            }
            # Windows 內建檔,絕對不刪 (nvraid / nvstor 也標示 NVIDIA,不能只看公司名)
            $inboxNames = @('nvraid.sys','nvstor.sys','nvstor64.sys','nvdimm.sys','nvmedisk.sys','nvagent.dll','nvspinfo.exe')

            # 5b. 攤平檔案清除 (在名單內、公司名是 NVIDIA、又不是內建檔才刪)
            $targets = @(
                @{ Dir = (Join-Path $vmDrive 'Windows\System32');         Exts = @('.dll','.exe') }
                @{ Dir = (Join-Path $vmDrive 'Windows\SysWOW64');         Exts = @('.dll') }
                @{ Dir = (Join-Path $vmDrive 'Windows\System32\drivers'); Exts = @('.sys') }
            )
            $flatRemoved = 0
            $flatFailed = 0
            $flatKept = @()
            foreach ($t in $targets) {
                if (-not (Test-Path $t.Dir)) { continue }
                foreach ($fi in @(Get-ChildItem $t.Dir -Filter 'nv*' -File -ErrorAction SilentlyContinue)) {
                    if ($t.Exts -notcontains $fi.Extension) { continue }
                    if ($inboxNames -contains $fi.Name) { continue }
                    if (-not $driverNames.Contains($fi.Name) -or $fi.VersionInfo.CompanyName -notmatch 'NVIDIA') {
                        $flatKept += $fi.Name
                        continue
                    }
                    try {
                        Remove-Item -LiteralPath $fi.FullName -Force -ErrorAction Stop
                        $flatRemoved++
                    } catch {
                        $flatFailed++
                        W-Warn ('  刪不掉: ' + $fi.FullName + ' - ' + $_.Exception.Message)
                    }
                }
            }
            W-OK ('攤平驅動檔已刪除 ' + $flatRemoved + ' 個,失敗 ' + $flatFailed + ' 個')
            if ($flatKept.Count -gt 0) { W-Info ('無法確認屬於 NVIDIA 顯示驅動,保留 ' + $flatKept.Count + ' 個: ' + ($flatKept -join ', ')) }

            # HostDriverStore 內 nv* 整包刪除 (放在攤平檔之後:有攤平檔刪不掉時先留著,重跑才認得出檔名)
            $hdsRemoved = 0
            $hdsFailed = 0
            if ($flatFailed -gt 0) {
                W-Warn '有攤平檔刪不掉,先保留 HostDriverStore 的 nv* 資料夾,重跑時才能辨識'
                W-Info '若重跑還是同一個檔刪不掉,可在 VM 開機後自行刪除 C:\Windows\System32\HostDriverStore\FileRepository 內的 nv* 資料夾'
            } else {
                foreach ($pkg in $hdsPkgs) {
                    W-Step ('刪除 HostDriverStore: ' + $pkg.Name)
                    try {
                        Remove-Item -LiteralPath $pkg.FullName -Recurse -Force -ErrorAction Stop
                        $hdsRemoved++
                    } catch {
                        $hdsFailed++
                        W-Warn ('  刪不掉: ' + $pkg.Name + ' - ' + $_.Exception.Message)
                    }
                }
                # FileRepository 清空後把空殼一起收掉
                if ((Test-Path $hds) -and @(Get-ChildItem $hds -Force).Count -eq 0) {
                    Remove-Item (Join-Path $vmDrive 'Windows\System32\HostDriverStore') -Recurse -Force -ErrorAction SilentlyContinue
                }
                W-OK ('HostDriverStore 已刪除 ' + $hdsRemoved + ' 個 nv* 資料夾,失敗 ' + $hdsFailed + ' 個')
            }
            if ($flatFailed -gt 0 -or $hdsFailed -gt 0) { $cleanFailed = $true }

            # 本工具只清 NVIDIA;Host_Master_DriverOnly_v2 也會搬 AMD 驅動,有的話要講清楚沒清
            if ((Test-Path $hds) -and @(Get-ChildItem $hds -Filter 'amdkmdag.sys' -Recurse -File -ErrorAction SilentlyContinue).Count -gt 0) {
                W-Warn 'VM 內有 AMD 驅動檔 (HostDriverStore 內有 amdkmdag.sys),本工具只清 NVIDIA,AMD 的沒有清除'
            }

            # 5c. 自我檢查:關鍵檔案應該都不在了
            W-Step '自我檢查 NVIDIA 驅動檔 (以下應全部為「已清除」)'
            $checks = @(
                (Join-Path $vmDrive 'Windows\System32\nvoglv64.dll'),
                (Join-Path $vmDrive 'Windows\System32\drivers\nvlddmkm.sys'),
                (Join-Path $vmDrive 'Windows\System32\nvcuda.dll'),
                (Join-Path $vmDrive 'Windows\System32\HostDriverStore\FileRepository\nv*')
            )
            $leftover = 0
            foreach ($c in $checks) {
                if (Test-Path $c) {
                    W-Warn ('  仍存在: ' + $c)
                    $leftover++
                } else {
                    W-OK ('  已清除: ' + $c)
                }
            }
            if ($leftover -gt 0) {
                $cleanFailed = $true
                W-Warn ('有 ' + $leftover + ' 項未清乾淨 (可能被鎖定),可重跑一次本工具')
            }
        } catch {
            $cleanFailed = $true
            W-Err ('VHDX 清理失敗: ' + $_.Exception.Message)
        } finally {
            if ($mountedDisk) {
                W-Step '卸載 VHDX'
                try {
                    Dismount-VHD -Path $vhdPath -ErrorAction Stop
                    W-OK '卸載完成'
                } catch {
                    $cleanFailed = $true
                    W-Err ('卸載失敗(可能被佔用): ' + $_.Exception.Message)
                    W-Info ('請關閉檔案總管視窗後手動執行: Dismount-VHD -Path "' + $vhdPath + '"')
                }
            }
        }
    }
} else {
    W-Info '略過 VHDX 驅動清理'
}

# =========================================================
#  6. 結尾
# =========================================================
if ($cleanFailed) { W-Title '未完全完成 - VHDX 清理或卸載有失敗,請看上面的訊息' } else { W-Title '完成 - GPU-PV 直通已移除' }
$vmNow = Get-VM -Id $vm.Id
$gpuLeft = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue).Count
W-Info ('名稱           : ' + $vmNow.Name)
W-Info ('狀態           : ' + $vmNow.State)
W-Info ('GPU 分區介面卡 : ' + $gpuLeft + ' 個 (應為 0)')
W-Info ('LowMMIO        : {0:N0} MB (預設 128)' -f ((Get-VM -Id $vm.Id).LowMemoryMappedIoSpace / 1MB))
W-Info ('HighMMIO       : {0:N0} MB (預設 512)' -f ((Get-VM -Id $vm.Id).HighMemoryMappedIoSpace / 1MB))

Write-Host ''
Write-Host '說明:' -ForegroundColor Yellow
Write-Host '  1. VM 開機後顯示卡會回到 Microsoft Hyper-V 視訊卡 (基本顯示)'
Write-Host '  2. VM 裡裝置管理員若殘留 NVIDIA 裝置 (驚嘆號),右鍵解除安裝即可'
Write-Host '  3. 動態記憶體 / 檢查點 / AutomaticStopAction 未還原 (非 GPU 專屬設定)'
Write-Host '  4. 想重新啟用 GPU-PV,跑 Host_Master_v1.7.bat 即可'
Write-Host ''

if ($gpuLeft -eq 0 -and -not $cleanFailed) { exit 0 } else { exit 1 }
