@echo off
rem =====================================================================
rem  VM DiskExpand v1.0 - single-file edition (launcher + PowerShell)
rem
rem  The PowerShell script is embedded below the payload marker line.
rem  This launcher extracts it to a temp .ps1 (UTF-8 with BOM) and runs it.
rem
rem  RULES FOR EDITING THIS FILE:
rem   - Save as UTF-8 WITHOUT BOM (a BOM breaks the first line in cmd).
rem   - Everything ABOVE the marker must stay ASCII only.
rem   - cmd.exe must never reach the payload: every code path above ends
rem     with "exit /b", and every goto target sits below its goto and
rem     above the marker (goto scans forward first).
rem   - Do not expand %~dp0 / %~f0 inside an ( ) block.
rem
rem  Arguments are passed through, e.g.:
rem    VM_DiskExpand_v1.0.bat -VMName 4 -AddGB 20 -DryRun
rem  No arguments = interactive mode.
rem =====================================================================
setlocal
title VM DiskExpand v1.0
set "VDE_SELF=%~f0"
set "VDE_ARGS=%*"

net session >nul 2>&1
if %errorLevel% neq 0 goto :elevate

set "VDE_PS1=%TEMP%\VM_DiskExpand_%RANDOM%%RANDOM%.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText($env:VDE_SELF,[Text.Encoding]::UTF8); $i=$t.IndexOf('#:PS1_'+'PAYLOAD'); if($i -lt 0){exit 3}; $i=$t.IndexOf([char]10,$i)+1; [IO.File]::WriteAllText($env:VDE_PS1,$t.Substring($i),(New-Object Text.UTF8Encoding($true)))"
if %errorLevel% neq 0 goto :extractfail
if not exist "%VDE_PS1%" goto :extractfail

echo Do NOT close this window while it is running (the VHDX would stay mounted).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%VDE_PS1%" %*
set "VDE_RC=%errorLevel%"
del /f /q "%VDE_PS1%" >nul 2>&1
echo.
pause
exit /b %VDE_RC%

:elevate
echo Requesting administrator privileges...
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; if($env:VDE_ARGS){$q=[char]34; $p=Start-Process cmd.exe -ArgumentList ('/s /c '+$q+$q+$env:VDE_SELF+$q+' '+$env:VDE_ARGS+$q) -Verb RunAs -Wait -PassThru; if($null -eq $p.ExitCode){exit 1}; exit $p.ExitCode}else{Start-Process -FilePath $env:VDE_SELF -Verb RunAs}"
exit /b %errorLevel%

:extractfail
echo.
echo   Failed to extract the embedded PowerShell script to:
echo   %VDE_PS1%
echo.
pause
exit /b 3

#:PS1_PAYLOAD - do not edit or remove this line; PowerShell starts below.
# =============================================================================
#  VM_DiskExpand v1.0 - 主機一鍵擴充 Hyper-V VM 系統碟
# =============================================================================
#  流程(全部在主機端完成,不需要 VM 內帳密):
#    關機 -> 唯讀掛載檢查分割區 -> Resize-VHD 擴充 -> 掛載 ->
#    刪除擋在 C: 後面的「修復分割區」 -> 延伸 C: 到最大 -> 卸載 -> (原本開著就開回去)
#
#  取代原本在 VM 內手動做的:
#    diskpart / select disk 0 / select partition 4 / delete partition override
#    + diskmgmt.msc 延伸磁碟區
#
#  ⚠ 本段與上方 .bat 啟動器同檔(單一檔案版)。整個檔案請以 UTF-8「無 BOM」存檔;
#     啟動器會把本段解出成 UTF-8 with BOM 的暫存 .ps1 再執行,PowerShell 5.1 才不會用 cp950 解析。
#  用法範例(會自動要求系統管理員權限;不帶參數=互動模式):
#    VM_DiskExpand_v1.0.bat -ListOnly
#    VM_DiskExpand_v1.0.bat -VMName 4 -AddGB 20 -DryRun     # 只檢查,不改任何東西
#    VM_DiskExpand_v1.0.bat -VMName 4 -AddGB 20
#    VM_DiskExpand_v1.0.bat -VMName 2,3 -TargetGB 120 -Yes  # 擴到總容量 120GB,不問
#    VM_DiskExpand_v1.0.bat -VMName 4 -AddGB 0              # VHDX 不動,只清修復分割區+延伸 C:
# =============================================================================

# PositionalBinding=$false:全部參數只能具名,漏打參數名會當場報錯而不是靜默位移。
[CmdletBinding(PositionalBinding = $false)]
param(
    [string[]] $VMName,
    [int]      $AddGB = -1,      # 增加多少 GB(0 = 不擴 VHDX,只整理分割區)
    [int]      $TargetGB = 0,    # 或直接指定擴充後的總容量
    [switch]   $DryRun,
    [switch]   $ListOnly,
    [switch]   $Yes              # 不詢問(含自動關機)
)

$ErrorActionPreference = 'Stop'

$GPT_BASIC    = 'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7'
$GPT_RECOVERY = 'de94bba4-06d1-4d40-a16a-bfd50179d6ac'
$MBR_IFS      = 7
$MBR_RECOVERY = 39   # 0x27

function Write-L {
    param([string]$Msg, [ValidateSet('INFO', 'STEP', 'OK', 'WARN', 'ERR')][string]$Level = 'INFO')
    $prefix = switch ($Level) {
        'STEP' { '>> ' } 'OK' { '[OK]  ' } 'WARN' { '[警告] ' } 'ERR' { '[錯誤] ' } default { '      ' }
    }
    $color = switch ($Level) {
        'STEP' { 'Cyan' } 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERR' { 'Red' } default { 'Gray' }
    }
    Write-Host ($prefix + $Msg) -ForegroundColor $color
}

function Test-Elevated {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Format-GB {
    param([double]$Bytes)
    return ('{0:N1} GB' -f ($Bytes / 1GB))
}

# =============================================================================
#  安全檢查:這台 VM 的磁碟能不能動?
#  ⚠ 資料保護的關鍵。有檢查點/差異磁碟時動 VHDX 會讓整條鏈報廢。
# =============================================================================
# 父碟路徑 -> 使用它的 VM 名稱(含檢查點的磁碟)。寫入父碟會讓底下的差異磁碟全部損壞。
function Get-ParentVhdUse {
    $use = @{}
    foreach ($vm in @(Get-VM -ErrorAction Stop)) {
        $drives = @()
        try {
            $drives += @(Get-VMHardDiskDrive -VM $vm -ErrorAction Stop)
            foreach ($s in @(Get-VMSnapshot -VM $vm -ErrorAction Stop)) {
                $drives += @(Get-VMHardDiskDrive -VMSnapshot $s -ErrorAction Stop)
            }
        } catch {
            Write-L "讀不到 VM「$($vm.Name)」的磁碟清單,無法確認它有沒有用到別的 VHDX 當父碟:$($_.Exception.Message)" 'WARN'
        }
        foreach ($d in $drives) {
            $p = $d.Path
            if (-not $p -or $null -ne $d.DiskNumber) { continue }   # 空的或直通實體磁碟
            try {
                while ($p) {
                    $p = (Get-VHD -Path $p -ErrorAction Stop).ParentPath
                    if ($p) { $use[$p] = $vm.Name }
                }
            } catch {
                Write-L "讀不到 VM「$($vm.Name)」的磁碟鏈($p),無法確認它的父碟:$($_.Exception.Message)" 'WARN'
            }
        }
    }
    return $use
}

function Get-VmDiskInfo {
    param([Parameter(Mandatory)][string]$Name, [hashtable]$ParentUse)

    $info = [PSCustomObject]@{
        Name        = $Name
        VM          = $null
        State       = $null
        DiskPath    = $null
        VhdType     = $null
        SizeBytes   = 0
        FileBytes   = 0
        Checkpoints = 0
        Safe        = $false
        BlockReason = $null
    }

    try {
        # 名稱要完全相同(不用 -Name,避免 [ ] * 被當萬用字元而對到別台)
        $vm = @(Get-VM -ErrorAction Stop | Where-Object { $_.Name -eq $Name })
        if ($vm.Count -eq 0) { throw '沒有這個名稱的 VM' }
        if ($vm.Count -gt 1) { throw "有 $($vm.Count) 台 VM 同名,無法判斷是哪一台,請先改名" }
        $vm = $vm[0]
    } catch {
        $info.BlockReason = "找不到 VM「$Name」:$($_.Exception.Message)"
        return $info
    }
    $info.VM = $vm
    $info.State = [string]$vm.State

    $info.Checkpoints = @(Get-VMSnapshot -VM $vm -ErrorAction SilentlyContinue).Count
    $disks = @(Get-VMHardDiskDrive -VM $vm -ErrorAction SilentlyContinue)

    if ($disks.Count -eq 0) {
        $info.BlockReason = '這台 VM 沒有掛任何虛擬硬碟。'
        return $info
    }
    if ($disks.Count -gt 1) {
        $info.BlockReason = "這台 VM 有 $($disks.Count) 顆虛擬硬碟,無法自動判斷哪一顆是系統碟,已擋下。"
        return $info
    }
    $info.DiskPath = $disks[0].Path

    try {
        $vhd = Get-VHD -Path $info.DiskPath -ErrorAction Stop
    } catch {
        $info.BlockReason = "讀不到虛擬硬碟資訊($($info.DiskPath)):$($_.Exception.Message)"
        return $info
    }
    $info.VhdType   = [string]$vhd.VhdType
    $info.SizeBytes = [double]$vhd.Size
    $info.FileBytes = [double]$vhd.FileSize

    if ($info.State -ne 'Off' -and $info.State -ne 'Running') {
        $info.BlockReason = "VM 狀態為 $($info.State)(不是關機也不是執行中)。「已儲存」狀態請先正常關機或捨棄儲存狀態再試。"
        return $info
    }
    if ($info.Checkpoints -gt 0) {
        $info.BlockReason = "這台 VM 有 $($info.Checkpoints) 個檢查點,擴充會破壞差異磁碟鏈,已擋下。請先刪除檢查點再試。"
        return $info
    }
    if ($info.VhdType -eq 'Differencing') {
        $info.BlockReason = "虛擬硬碟是差異磁碟(父檔:$($vhd.ParentPath)),已擋下。"
        return $info
    }
    if ($null -eq $ParentUse) { $ParentUse = Get-ParentVhdUse }
    if ($ParentUse.ContainsKey($info.DiskPath)) {
        $info.BlockReason = "這個 VHDX 是 VM「$($ParentUse[$info.DiskPath])」差異磁碟/檢查點的父碟,改動它會讓那些磁碟全部損壞,已擋下。"
        return $info
    }
    if ($info.State -eq 'Off' -and $vhd.Attached) {
        $info.BlockReason = '這個 VHDX 目前已被掛載/佔用中(Attached=True)。請先卸載(Dismount-VHD)再試。'
        return $info
    }

    $info.Safe = $true
    return $info
}

function Show-VmList {
    $parentUse = Get-ParentVhdUse
    $rows = foreach ($vm in @(Get-VM | Sort-Object Name)) {
        $i = Get-VmDiskInfo -Name $vm.Name -ParentUse $parentUse
        [PSCustomObject]@{
            VM       = $i.Name
            狀態     = $i.State
            容量上限 = $(if ($i.SizeBytes) { Format-GB $i.SizeBytes } else { '-' })
            實際檔案 = $(if ($i.FileBytes) { Format-GB $i.FileBytes } else { '-' })
            類型     = $i.VhdType
            可擴充   = $(if ($i.Safe) { '是' } else { '否' })
            磁碟     = $i.DiskPath
        }
    }
    $rows | Format-Table -AutoSize | Out-String | Write-Host
}

# =============================================================================
#  掛載 / 卸載(不配磁碟機代號:不會跳檔案總管,也不佔代號)
# =============================================================================
function Mount-VmDisk {
    param([Parameter(Mandatory)][string]$VhdPath, [switch]$ReadOnly)

    $mode = $(if ($ReadOnly) { '唯讀' } else { '讀寫' })
    Write-L "掛載 VHDX($mode):$VhdPath" 'STEP'
    $disk = Mount-VHD -Path $VhdPath -NoDriveLetter -ReadOnly:$ReadOnly -Passthru -ErrorAction Stop
    $num = $disk.DiskNumber
    if ($null -eq $num) { $num = (Get-VHD -Path $VhdPath).DiskNumber }
    if ($null -eq $num) { throw '掛載後取不到磁碟編號' }
    Start-Sleep -Seconds 2

    try {
        $d = Get-Disk -Number $num -ErrorAction Stop
        if ($d.IsOffline) {
            Set-Disk -Number $num -IsOffline $false -ErrorAction Stop
            Start-Sleep -Seconds 1
        }
    } catch {
        Write-L "磁碟上線檢查略過:$($_.Exception.Message)"
    }
    return [int]$num
}

function Dismount-VmDisk {
    param([Parameter(Mandatory)][string]$VhdPath)
    Write-L '卸載 VHDX ...' 'STEP'
    for ($i = 1; $i -le 3; $i++) {
        try {
            Dismount-VHD -Path $VhdPath -ErrorAction Stop
            Write-L '卸載完成' 'OK'
            return $true
        } catch {
            if ($i -eq 3) {
                Write-L "卸載失敗:$($_.Exception.Message)" 'ERR'
                Write-L "請手動執行: Dismount-VHD -Path `"$VhdPath`"" 'INFO'
                return $false
            }
            [gc]::Collect()
            Start-Sleep -Seconds 2
        }
    }
    return $false
}

# =============================================================================
#  分割區判讀
#  回傳 { Os; Recovery(擋在 C: 後面的修復分割區); Foreign(擋在後面但不是修復分割區) }
# =============================================================================
function Test-PartitionKind {
    param($Part, [string]$GptGuid, [int]$MbrType)
    if ($Part.GptType) { return ([string]$Part.GptType -like "*$GptGuid*") }
    return ($Part.MbrType -eq $MbrType)
}

function Test-HasWindowsDir {
    param($Part)
    foreach ($ap in @($Part.AccessPaths)) {
        if ($ap -like '\\?\Volume*') {
            if ([IO.Directory]::Exists($ap + 'Windows\System32')) { return $true }
        }
    }
    if ($Part.DriveLetter) {
        return (Test-Path -LiteralPath ("{0}:\Windows\System32" -f $Part.DriveLetter))
    }
    return $false
}

function Get-DiskLayout {
    param([Parameter(Mandatory)][int]$DiskNumber)

    Update-HostStorageCache -ErrorAction SilentlyContinue
    $parts = @(Get-Partition -DiskNumber $DiskNumber | Sort-Object Offset)
    if ($parts.Count -eq 0) { throw '掛載後讀不到任何分割區' }

    $os = @($parts | Where-Object {
            (Test-PartitionKind -Part $_ -GptGuid $GPT_BASIC -MbrType $MBR_IFS) -and (Test-HasWindowsDir -Part $_)
        })
    if ($os.Count -ne 1) {
        throw "找不到唯一的 Windows 系統分割區(找到 $($os.Count) 個)。可能是 BitLocker 加密、磁碟離線或非 Windows 系統,已中止。"
    }
    $os = $os[0]

    $after    = @($parts | Where-Object { $_.Offset -gt $os.Offset })
    $recovery = @($after | Where-Object { Test-PartitionKind -Part $_ -GptGuid $GPT_RECOVERY -MbrType $MBR_RECOVERY })
    $foreign  = @($after | Where-Object { -not (Test-PartitionKind -Part $_ -GptGuid $GPT_RECOVERY -MbrType $MBR_RECOVERY) })

    foreach ($p in $parts) {
        $tag = ''
        if ($p.PartitionNumber -eq $os.PartitionNumber) { $tag = '<= Windows 系統碟 (C:)' }
        elseif ($recovery -contains $p) { $tag = '<= 修復分割區,擋住 C:,將刪除' }
        elseif ($foreign -contains $p) { $tag = '<= 擋住 C:,但不是修復分割區' }
        Write-L ('  分割區 {0}  {1,10}  {2,-10} {3}' -f $p.PartitionNumber, (Format-GB $p.Size), $p.Type, $tag)
    }

    return [PSCustomObject]@{ Os = $os; Recovery = $recovery; Foreign = $foreign }
}

function Remove-BlockingPartition {
    param([int]$DiskNumber, [int]$PartitionNumber)

    Write-L "刪除修復分割區 $PartitionNumber ..." 'STEP'
    try {
        Remove-Partition -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -Confirm:$false -ErrorAction Stop
    } catch {
        # 受保護分割區有時 Remove-Partition 會拒絕,退回 diskpart 的 override(與手動做法相同)
        Write-L "Remove-Partition 被拒($($_.Exception.Message)),改用 diskpart override" 'WARN'
        $tmp = Join-Path $env:TEMP ("vmdiskexpand_{0}.txt" -f ([guid]::NewGuid().ToString('N')))
        $script = "select disk $DiskNumber`r`nselect partition $PartitionNumber`r`ndelete partition override`r`n"
        [IO.File]::WriteAllText($tmp, $script, [Text.Encoding]::ASCII)
        try {
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $out = & diskpart.exe /s $tmp 2>&1 | Out-String
            $code = $LASTEXITCODE
            $ErrorActionPreference = $prev
            if ($code -ne 0) { throw "diskpart 失敗(exit $code):$($out.Trim())" }
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    Update-HostStorageCache -ErrorAction SilentlyContinue
    $still = Get-Partition -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -ErrorAction SilentlyContinue
    if ($still) { throw "分割區 $PartitionNumber 刪除後仍然存在" }
    Write-L '已刪除' 'OK'
}

# =============================================================================
#  單台 VM 主流程
# =============================================================================
function Invoke-VmDiskExpand {
    param([Parameter(Mandatory)][string]$Name)

    Write-Host ''
    Write-L "===== VM「$Name」=====" 'STEP'

    $info = Get-VmDiskInfo -Name $Name
    if (-not $info.Safe) {
        Write-L $info.BlockReason 'ERR'
        return $false
    }

    # --- 算出新容量 ---
    $newSize = $info.SizeBytes
    if ($TargetGB -gt 0) { $newSize = [double]$TargetGB * 1GB }
    elseif ($AddGB -gt 0) { $newSize = $info.SizeBytes + ([double]$AddGB * 1GB) }

    if ($newSize -lt $info.SizeBytes) {
        Write-L "目標容量 $(Format-GB $newSize) 小於目前的 $(Format-GB $info.SizeBytes)。本工具只擴充不縮小。" 'ERR'
        return $false
    }
    $grow = ($newSize -gt $info.SizeBytes)

    Write-L "磁碟:$($info.DiskPath)($($info.VhdType))"
    if ($grow) {
        Write-L "容量:$(Format-GB $info.SizeBytes) -> $(Format-GB $newSize)"
    } else {
        Write-L "容量:$(Format-GB $info.SizeBytes)(VHDX 不擴充,只整理分割區並延伸 C:)"
    }

    # 固定大小磁碟會立刻吃掉主機空間;動態磁碟只是提高上限,給個提醒就好
    try {
        $free = (Get-Volume -FilePath $info.DiskPath -ErrorAction Stop).SizeRemaining
        $need = $newSize - $info.SizeBytes
        if ($info.VhdType -eq 'Fixed' -and $need -gt $free) {
            Write-L "固定大小磁碟需要立刻配置 $(Format-GB $need),但主機磁碟只剩 $(Format-GB $free)。" 'ERR'
            return $false
        }
        if (($newSize - $info.FileBytes) -gt $free) {
            Write-L "主機磁碟剩 $(Format-GB $free),小於 VHDX 可成長的空間;VM 寫滿前主機會先滿,請留意。" 'WARN'
        }
    } catch {}

    # --- 開機中:先關機 ---
    $wasRunning = ($info.State -eq 'Running')
    if ($wasRunning) {
        if ($DryRun) {
            Write-L 'VM 執行中。乾跑模式不會關機,因此無法檢查分割區配置;實際執行時會先正常關機。' 'WARN'
            return $true
        }
        if (-not $Yes) {
            $ans = Read-Host "      VM「$Name」執行中,需要先關機才能擴充。現在正常關機?(Y/N)"
            if ($ans -notmatch '^[Yy]') { Write-L '已取消' 'WARN'; return $false }
        }
        Write-L '正常關機中(等 VM 內的 Windows 自己關,不強制斷電)...' 'STEP'
        try {
            Stop-VM -VM $info.VM -ErrorAction Stop
        } catch {
            Write-L "關機失敗:$($_.Exception.Message)" 'ERR'
            Write-L '請到 VM 內手動關機後再執行一次(本工具不會強制斷電)。'
            return $false
        }
        if ((Get-VM -Id $info.VM.Id).State -ne 'Off') {
            Write-L 'VM 沒有進入關機狀態,已中止。' 'ERR'
            return $false
        }
        Write-L '已關機' 'OK'
    }

    $ok = $false
    $mounted = $false
    try {
        # --- 第一次掛載:唯讀檢查,確認沒有意外才動手 ---
        $num = Mount-VmDisk -VhdPath $info.DiskPath -ReadOnly
        $mounted = $true
        $layout = Get-DiskLayout -DiskNumber $num
        $mounted = $false   # Dismount-VmDisk 自己會重試,失敗就不必在 finally 再試一次
        if (-not (Dismount-VmDisk -VhdPath $info.DiskPath)) {
            throw '唯讀檢查後無法卸載 VHDX,已中止。磁碟內容沒有變動,但 VHDX 還掛在主機上,請先卸載再開 VM。'
        }

        if ($layout.Foreign.Count -gt 0) {
            $nums = ($layout.Foreign | ForEach-Object { $_.PartitionNumber }) -join ','
            throw "C: 後面有不是修復分割區的分割區(編號 $nums),刪掉可能丟資料,已中止,VHDX 尚未變動。"
        }
        if (-not $grow -and $layout.Recovery.Count -eq 0) {
            Write-L 'C: 後面沒有擋路的分割區;若有未配置空間會直接延伸。'
        }

        if ($DryRun) {
            Write-L '乾跑結束:以上是實際執行時會做的事,目前沒有變動任何東西。' 'OK'
            $ok = $true
            return $true
        }

        # --- 確認 ---
        if (-not $Yes) {
            if ($layout.Recovery.Count -gt 0) {
                Write-L '將刪除上面標示的修復分割區(VM 內的 WinRE 修復環境會失效,與手動 diskpart 做法相同)。' 'WARN'
            }
            $ans = Read-Host '      確定執行?(Y/N)'
            if ($ans -notmatch '^[Yy]') {
                Write-L '已取消,沒有變動任何東西。' 'WARN'
                if ($wasRunning) {
                    try { Start-VM -VM $info.VM -ErrorAction Stop; Write-L 'VM 已重新啟動' }
                    catch { Write-L "VM 重新啟動失敗:$($_.Exception.Message)" 'ERR' }
                }
                return $false
            }
        }

        # --- 擴充 VHDX ---
        if ($grow) {
            Write-L '擴充 VHDX ...' 'STEP'
            Resize-VHD -Path $info.DiskPath -SizeBytes ([uint64]$newSize) -ErrorAction Stop
            Write-L "VHDX 容量上限已是 $(Format-GB (Get-VHD -Path $info.DiskPath).Size)" 'OK'
        }

        # --- 第二次掛載:刪修復分割區 + 延伸 C: ---
        $num = Mount-VmDisk -VhdPath $info.DiskPath
        $mounted = $true
        $layout = Get-DiskLayout -DiskNumber $num
        if ($layout.Foreign.Count -gt 0) { throw '重新掛載後分割區配置與檢查時不同,已中止。' }

        foreach ($p in $layout.Recovery) {
            Remove-BlockingPartition -DiskNumber $num -PartitionNumber $p.PartitionNumber
        }

        Update-HostStorageCache -ErrorAction SilentlyContinue
        $osNum  = $layout.Os.PartitionNumber
        $before = (Get-Partition -DiskNumber $num -PartitionNumber $osNum).Size
        $max    = (Get-PartitionSupportedSize -DiskNumber $num -PartitionNumber $osNum).SizeMax

        if (($max - $before) -lt 1MB) {
            Write-L "C: 已經是最大($(Format-GB $before)),沒有可延伸的空間。" 'WARN'
        } else {
            Write-L "延伸 C::$(Format-GB $before) -> $(Format-GB $max)" 'STEP'
            Resize-Partition -DiskNumber $num -PartitionNumber $osNum -Size $max -ErrorAction Stop
            $after = (Get-Partition -DiskNumber $num -PartitionNumber $osNum).Size
            if ($after -le $before) { throw 'Resize-Partition 沒有報錯,但 C: 大小沒有變' }
            Write-L "C: 現在是 $(Format-GB $after)" 'OK'
        }
        $ok = $true
    } catch {
        Write-L $_.Exception.Message 'ERR'
    } finally {
        if ($mounted) {
            if (-not (Dismount-VmDisk -VhdPath $info.DiskPath)) { $ok = $false }
        }
    }

    # --- 原本開著的就開回去 ---
    if ($wasRunning) {
        if ($ok) {
            Write-L '重新啟動 VM ...' 'STEP'
            try { Start-VM -VM $info.VM -ErrorAction Stop; Write-L '已啟動' 'OK' }
            catch { Write-L "擴充已完成,但 VM 啟動失敗:$($_.Exception.Message)" 'ERR'; $ok = $false }
        } else {
            Write-L 'VM 原本是開機狀態,因為流程失敗所以沒有自動開回去,請先看上面的錯誤。' 'WARN'
        }
    }
    return $ok
}

# =============================================================================
#  進入點
# =============================================================================
if (-not (Test-Elevated)) {
    Write-L '需要系統管理員權限(Hyper-V 與磁碟管理 cmdlet)。請用 VM_DiskExpand_v1.0.bat 啟動。' 'ERR'
    exit 1
}
if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) {
    Write-L '找不到 Hyper-V PowerShell 模組。' 'ERR'
    exit 1
}

if ($ListOnly) {
    Show-VmList
    exit 0
}

# powershell -File 會把「2,3」當成一個字串傳進來,這裡拆開
$VMName = @($VMName -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })

# --- 互動模式:沒給 VM 名稱就問 ---
if (-not $VMName -or $VMName.Count -eq 0) {
    Show-VmList
    $raw = Read-Host '要擴充哪一台 VM?(可用逗號分隔多台,直接 Enter 取消)'
    $VMName = @($raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($VMName.Count -eq 0) { Write-L '已取消'; exit 0 }
}
if ($TargetGB -le 0 -and $AddGB -lt 0) {
    $raw = Read-Host '要增加多少 GB?(輸入 0 = 不擴 VHDX,只刪修復分割區並延伸 C:)'
    $parsed = 0
    if (-not [int]::TryParse($raw, [ref]$parsed) -or $parsed -lt 0) {
        Write-L "「$raw」不是有效的 GB 數字。" 'ERR'
        exit 1
    }
    $AddGB = $parsed
}
if ($TargetGB -gt 0 -and $AddGB -gt 0) {
    Write-L '-AddGB 與 -TargetGB 只能擇一。' 'ERR'
    exit 1
}

$failed = @()
foreach ($n in $VMName) {
    if (-not (Invoke-VmDiskExpand -Name $n)) { $failed += $n }
}

Write-Host ''
if ($failed.Count -gt 0) {
    Write-L ("失敗/未完成:{0}" -f ($failed -join ', ')) 'ERR'
    exit 2
}
Write-L $(if ($DryRun) { '乾跑完成。' } else { '全部完成。' }) 'OK'
exit 0
