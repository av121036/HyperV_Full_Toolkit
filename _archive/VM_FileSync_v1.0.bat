@echo off
rem =====================================================================
rem  VM FileSync v1.0 - launcher
rem  ASCII ONLY on purpose: cmd.exe parses .bat bytes using the console
rem  codepage (cp950 here), so CJK text inside a .bat corrupts parsing and
rem  can swallow adjacent lines. Chinese notes live in the README .txt.
rem  Also: never expand %~dp0 inside an ( ) block - a folder name that
rem  contains ')' terminates the block early and the script dies.
rem =====================================================================
rem
rem  No arguments = GUI. With arguments = command line engine, e.g.
rem    VM_FileSync_v1.0.bat -ListOnly
rem    VM_FileSync_v1.0.bat -VMName 2,3 -Dest 'C:\VMShare' -DryRun
setlocal
set "VFS_ARGS=%*"
set "VFS_SELF=%~f0"
title VM FileSync v1.0

net session >nul 2>&1
if %errorLevel% neq 0 goto :elevate

rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\VM_FileSync_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\VM_FileSync_GUI_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" goto :nogui
echo Do NOT close this window while a sync is running (the VHDX would stay mounted).
if defined VFS_ARGS goto :cli

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%PS1%"
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
exit /b %RC%

:cli
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$global:LASTEXITCODE=1; Invoke-Expression ('& (Join-Path $env:PS1_DIR ''VM_FileSync_v1.0.ps1'') ' + $env:VFS_ARGS); exit $LASTEXITCODE"
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
echo.
pause
exit /b %RC%

:elevate
echo Requesting administrator privileges...
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $f=$env:VFS_SELF; if($env:VFS_ARGS){$q=[char]34; $p=Start-Process cmd.exe -ArgumentList ('/s /c '+$q+$q+$f+$q+' '+$env:VFS_ARGS+$q) -Verb RunAs -Wait -PassThru; if($null -eq $p.ExitCode){exit 1}; exit $p.ExitCode}else{Start-Process -FilePath $f -Verb RunAs}"
exit /b %errorlevel%

:nogui
echo.
echo   Failed to extract the PowerShell part:
echo   %PS1%
echo.
pause
exit /b 1

#:PS1_FILE VM_FileSync_GUI_v1.0.ps1
# =========================================================
#  VM_FileSync_GUI_v1.0.ps1  -  VM_FileSync 引擎的 WinForms 圖形介面
#
#  純 UI 層:所有同步邏輯都呼叫 VM_FileSync_v1.0.ps1(dot-source進來),
#  本檔不重寫掛載 VHDX / robocopy / PowerShell Direct / Defender 排除等邏輯。
#
#  流程:勾選 VM -> 設定來源/目的路徑 -> (可選)VM 內加 Defender 排除 /
#        鏡像模式 / 乾跑 -> 開始同步,log 依等級即時上色顯示。
#
#  參數:
#    -SelfTest   不開視窗,只印偵測結果 + 驗證 UI 建構 (自動化驗證用)
#
#  ⚠ 本檔含中文,必須以 UTF-8 with BOM 存檔,否則 PowerShell 5.1 會用 cp950 解析而炸掉。
# =========================================================
param([switch]$SelfTest)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

# =========================================================
#  dot-source 引擎(不重寫它的邏輯,只呼叫它的函式)
# =========================================================
$script:EnginePath = Join-Path $PSScriptRoot 'VM_FileSync_v1.0.ps1'
if (-not (Test-Path $script:EnginePath)) {
    [System.Windows.Forms.MessageBox]::Show(('找不到引擎檔: ' + $script:EnginePath), 'VM_FileSync GUI', 'OK', 'Error') | Out-Null
    exit 1
}
try {
    . $script:EnginePath
} catch {
    [System.Windows.Forms.MessageBox]::Show(('載入引擎失敗: ' + $_.Exception.Message), 'VM_FileSync GUI', 'OK', 'Error') | Out-Null
    exit 1
}

# 引擎頂層會把 $ErrorActionPreference 設成 'Stop'(給 CLI 用);
# GUI 事件處理常見非終止錯誤(如控件取值失敗),這裡改回 Continue,
# 避免任何一個非終止錯誤就把整個視窗炸掉。
$ErrorActionPreference = 'Continue'

# 長時間 robocopy 期間要靠這個旗標讓引擎抽送 DoEvents,視窗才不會沒回應
$script:GuiMode = $true

$script:IsElevated = $false
try { $script:IsElevated = Test-Elevated } catch { $script:IsElevated = $false }

$script:GuestCred = $null
$script:VmRows    = @()

# =========================================================
#  -SelfTest:不開視窗,先印偵測結果(UI 建構驗證在檔案最下面)
# =========================================================
if ($SelfTest) {
    Write-Host '=== SelfTest: 提權狀態 ==='
    Write-Host ('  已提權: ' + $script:IsElevated)
    Write-Host ''
    Write-Host '=== SelfTest: Hyper-V VM 清單 + 同步可行性 ==='
    try {
        Import-Module Hyper-V -ErrorAction Stop
        $vms = @(Get-VM -ErrorAction Stop | Sort-Object Name)
        $parentUse = Get-ParentVhdUse
        foreach ($v in $vms) {
            $i = Get-VmSyncInfo -Name $v.Name -ParentUse $parentUse
            $mark = '可同步'
            if (-not $i.Safe) { $mark = '擋下: ' + $i.BlockReason }
            Write-Host ('  ' + $i.Name + ' 狀態=' + $i.State + ' 路線=' + $i.Route + '  ' + $mark)
        }
        Write-Host ('共 ' + $vms.Count + ' 台 VM')
    } catch {
        Write-Host ('  VM 清單失敗(可能沒有系統管理員權限): ' + $_.Exception.Message)
    }
    Write-Host ''
    Write-Host 'SelfTest 偵測部分完成,接著驗證 UI 建構...'
}

# =========================================================
#  GUI 建構
# =========================================================
$uiFont     = New-Object System.Drawing.Font('LXGW WenKai Mono TC', 10)
$uiFontBold = New-Object System.Drawing.Font('LXGW WenKai Mono TC', 10, [System.Drawing.FontStyle]::Bold)
$uiFontLog  = New-Object System.Drawing.Font('LXGW WenKai Mono TC', 9)

$form = New-Object System.Windows.Forms.Form
$form.Text = 'VM 檔案同步工具 v1.0  (VM_FileSync GUI)'
$form.Size = New-Object System.Drawing.Size(960, 860)
$form.StartPosition = 'CenterScreen'
$form.Font = $uiFont
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false

# ---- log(先建,後面的函式要用它)----
$rtbLog = New-Object System.Windows.Forms.RichTextBox
$rtbLog.Location = New-Object System.Drawing.Point(15, 484)
$rtbLog.Size = New-Object System.Drawing.Size(920, 300)
$rtbLog.ReadOnly = $true
$rtbLog.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 28)
$rtbLog.ForeColor = [System.Drawing.Color]::Gainsboro
$rtbLog.Font = $uiFontLog
$form.Controls.Add($rtbLog)

function Add-LogLine {
    param([string]$Msg, [System.Drawing.Color]$Color = [System.Drawing.Color]::Gainsboro)
    $rtbLog.SelectionStart = $rtbLog.TextLength
    $rtbLog.SelectionColor = $Color
    $rtbLog.AppendText($Msg + "`r`n")
    $rtbLog.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}
function Log-Blank  { Add-LogLine '' }
function Log-Step($m) { Add-LogLine ('>> ' + $m)    ([System.Drawing.Color]::Cyan) }
function Log-OK($m)   { Add-LogLine ('[OK]  ' + $m) ([System.Drawing.Color]::LightGreen) }
function Log-Warn($m) { Add-LogLine ('[警告] ' + $m) ([System.Drawing.Color]::Orange) }
function Log-Err($m)  { Add-LogLine ('[錯誤] ' + $m) ([System.Drawing.Color]::Salmon) }
function Log-Info($m) { Add-LogLine ('      ' + $m) ([System.Drawing.Color]::Gainsboro) }

# 掛上引擎的 LogSink:引擎(含所有巢狀函式,如 Mount-VmSystemDisk / Invoke-Robocopy)
# 呼叫 Write-L 時,訊息會經這裡轉成上色的 log 行。這個 scriptblock 在頂層(此處)
# 建立,PowerShell scriptblock 用「建立時的作用域」查變數,不是「呼叫時的作用域」,
# 所以不管從多深的巢狀函式呼叫,都看得到這裡的 $rtbLog。
$script:LogSink = {
    param($msg, $level)
    switch ($level) {
        'STEP'  { Log-Step $msg }
        'OK'    { Log-OK   $msg }
        'WARN'  { Log-Warn $msg }
        'ERR'   { Log-Err  $msg }
        default { Log-Info $msg }
    }
}

# ---- 提權提示 ----
$lblElevation = New-Object System.Windows.Forms.Label
$lblElevation.Location = New-Object System.Drawing.Point(15, 10)
$lblElevation.Size = New-Object System.Drawing.Size(920, 24)
$lblElevation.Font = $uiFontBold
if ($script:IsElevated) {
    $lblElevation.Text = '已以系統管理員身分執行,可以開始同步。'
    $lblElevation.ForeColor = [System.Drawing.Color]::ForestGreen
} else {
    $lblElevation.Text = '⚠ 目前不是系統管理員身分執行,Hyper-V 與 Defender 設定會被拒。請關閉後以系統管理員身分重新執行。'
    $lblElevation.ForeColor = [System.Drawing.Color]::Red
}
$form.Controls.Add($lblElevation)

# ---- VM 清單 ----
$lblVMs = New-Object System.Windows.Forms.Label
$lblVMs.Text = '目標 VM(勾選要同步的;每列顯示狀態與可否同步):'
$lblVMs.Location = New-Object System.Drawing.Point(15, 42)
$lblVMs.AutoSize = $true
$form.Controls.Add($lblVMs)

$clbVMs = New-Object System.Windows.Forms.CheckedListBox
$clbVMs.Location = New-Object System.Drawing.Point(15, 66)
$clbVMs.Size = New-Object System.Drawing.Size(780, 170)
$clbVMs.CheckOnClick = $true
$clbVMs.HorizontalScrollbar = $true
$clbVMs.Font = $uiFont
$form.Controls.Add($clbVMs)

$btnVMRefresh = New-Object System.Windows.Forms.Button
$btnVMRefresh.Text = '重新整理 VM'
$btnVMRefresh.Location = New-Object System.Drawing.Point(805, 66)
$btnVMRefresh.Size = New-Object System.Drawing.Size(130, 34)
$form.Controls.Add($btnVMRefresh)

# ---- 來源 / 目的 ----
$lblSource = New-Object System.Windows.Forms.Label
$lblSource.Text = '來源資料夾:'
$lblSource.Location = New-Object System.Drawing.Point(15, 250)
$lblSource.AutoSize = $true
$form.Controls.Add($lblSource)

$txtSource = New-Object System.Windows.Forms.TextBox
$txtSource.Location = New-Object System.Drawing.Point(150, 246)
$txtSource.Size = New-Object System.Drawing.Size(650, 28)
$txtSource.Text = (Join-Path $env:USERPROFILE 'Desktop\share_folder')
$form.Controls.Add($txtSource)

$btnBrowseSource = New-Object System.Windows.Forms.Button
$btnBrowseSource.Text = '瀏覽...'
$btnBrowseSource.Location = New-Object System.Drawing.Point(810, 244)
$btnBrowseSource.Size = New-Object System.Drawing.Size(125, 30)
$form.Controls.Add($btnBrowseSource)

$lblDest = New-Object System.Windows.Forms.Label
$lblDest.Text = '目的路徑(VM 內):'
$lblDest.Location = New-Object System.Drawing.Point(15, 288)
$lblDest.AutoSize = $true
$form.Controls.Add($lblDest)

$txtDest = New-Object System.Windows.Forms.TextBox
$txtDest.Location = New-Object System.Drawing.Point(150, 284)
$txtDest.Size = New-Object System.Drawing.Size(300, 28)
$txtDest.Text = 'C:\VMShare'
$form.Controls.Add($txtDest)

# ---- 勾選項 ----
$chkExclusion = New-Object System.Windows.Forms.CheckBox
$chkExclusion.Text = '在 VM 內加入 Defender 排除資料夾'
$chkExclusion.Location = New-Object System.Drawing.Point(15, 324)
$chkExclusion.AutoSize = $true
$chkExclusion.Checked = $true
$form.Controls.Add($chkExclusion)

$chkMirror = New-Object System.Windows.Forms.CheckBox
$chkMirror.Text = '鏡像模式(會刪除目的端多餘檔案!)'
$chkMirror.Location = New-Object System.Drawing.Point(15, 356)
$chkMirror.AutoSize = $true
$chkMirror.Checked = $false
$form.Controls.Add($chkMirror)

$chkDryRun = New-Object System.Windows.Forms.CheckBox
$chkDryRun.Text = '乾跑(不動任何檔案)'
$chkDryRun.Location = New-Object System.Drawing.Point(15, 388)
$chkDryRun.AutoSize = $true
$chkDryRun.Checked = $false
$form.Controls.Add($chkDryRun)

$chkMirror.Add_CheckedChanged({
    if ($chkMirror.Checked) {
        $chkMirror.ForeColor = [System.Drawing.Color]::Red
        $chkMirror.Font = $uiFontBold
    } else {
        $chkMirror.ForeColor = [System.Drawing.Color]::Black
        $chkMirror.Font = $uiFont
    }
})

# ---- VM 登入帳密(開機中的 VM 走 PowerShell Direct 才需要)----
$btnCred = New-Object System.Windows.Forms.Button
$btnCred.Text = '設定 VM 登入帳密'
$btnCred.Location = New-Object System.Drawing.Point(470, 320)
$btnCred.Size = New-Object System.Drawing.Size(190, 32)
$form.Controls.Add($btnCred)

$lblCredStatus = New-Object System.Windows.Forms.Label
$lblCredStatus.Text = '尚未設定(開機中的 VM 需要)'
$lblCredStatus.ForeColor = [System.Drawing.Color]::DimGray
$lblCredStatus.Location = New-Object System.Drawing.Point(670, 326)
$lblCredStatus.AutoSize = $true
$form.Controls.Add($lblCredStatus)

$btnCred.Add_Click({
    try {
        $cred = Get-Credential -Message '輸入開機中 VM 內的登入帳密(PowerShell Direct 用)'
        if ($cred) {
            $script:GuestCred = $cred
            $lblCredStatus.Text = ('已設定 (帳號: ' + $cred.UserName + ')')
            $lblCredStatus.ForeColor = [System.Drawing.Color]::ForestGreen
            Log-OK ('VM 登入帳密已設定,帳號: ' + $cred.UserName)
        } else {
            Log-Info '已取消設定 VM 登入帳密'
        }
    } catch {
        Log-Err ('設定帳密失敗: ' + $_.Exception.Message)
    }
})

# ---- 開始同步 ----
$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Text = '開始同步'
$btnStart.Location = New-Object System.Drawing.Point(15, 424)
$btnStart.Size = New-Object System.Drawing.Size(200, 46)
$btnStart.Font = $uiFontBold
$btnStart.BackColor = [System.Drawing.Color]::FromArgb(255, 180, 90)
if (-not $script:IsElevated) { $btnStart.Enabled = $false }
$form.Controls.Add($btnStart)

$lblStartNote = New-Object System.Windows.Forms.Label
$lblStartNote.Text = "流程:VM 關機 -> 掛載 VHDX + robocopy;VM 開機中 -> PowerShell Direct(需先設定登入帳密)。`r`n大型資料夾可能要跑一段時間,期間視窗仍會回應,請耐心等候(勿關閉)。"
$lblStartNote.Location = New-Object System.Drawing.Point(230, 424)
$lblStartNote.Size = New-Object System.Drawing.Size(705, 46)
$lblStartNote.ForeColor = [System.Drawing.Color]::DimGray
$form.Controls.Add($lblStartNote)

# =========================================================
#  資料函式
# =========================================================
function Refresh-VMList {
    $clbVMs.Items.Clear()
    $script:VmRows = @()
    try {
        Import-Module Hyper-V -ErrorAction Stop
    } catch {
        Log-Err ('載入 Hyper-V 模組失敗: ' + $_.Exception.Message)
        return
    }
    $vms = $null
    try {
        $vms = @(Get-VM -ErrorAction Stop | Sort-Object Name)
    } catch {
        Log-Err ('讀取 VM 清單失敗: ' + $_.Exception.Message)
        Log-Info '請確認是用「以系統管理員身分執行」開啟本工具'
        return
    }
    $parentUse = $null
    try { $parentUse = Get-ParentVhdUse } catch { Log-Warn ('父碟檢查失敗: ' + $_.Exception.Message) }
    foreach ($vm in $vms) {
        $info = $null
        try {
            $info = Get-VmSyncInfo -Name $vm.Name -ParentUse $parentUse
        } catch {
            $info = [PSCustomObject]@{ Name = $vm.Name; State = [string]$vm.State; Route = $null; Safe = $false; BlockReason = ('查詢失敗: ' + $_.Exception.Message) }
        }
        $summary = $null
        if ($info.Safe) {
            $routeTxt = '關機掛載'
            if ($info.Route -ne 'offline') { $routeTxt = 'PowerShell Direct' }
            $summary = '可同步 (' + $routeTxt + ')'
        } else {
            $reason = [string]$info.BlockReason
            if ($reason.Length -gt 46) { $reason = $reason.Substring(0, 46) + '...' }
            $summary = '擋下: ' + $reason
        }
        $label = '{0,-10} 狀態={1,-9} {2}' -f $info.Name, $info.State, $summary
        $script:VmRows += [PSCustomObject]@{ Name = $info.Name; Label = $label }
        [void]$clbVMs.Items.Add($label, $false)
    }
    Log-OK ('VM 清單已更新: ' + $vms.Count + ' 台')
}

function Get-CheckedVmNames {
    $idx = @($clbVMs.CheckedIndices)
    return @($idx | ForEach-Object { $script:VmRows[$_].Name })
}

$btnVMRefresh.Add_Click({ Refresh-VMList })

$btnBrowseSource.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '選擇要同步進 VM 的來源資料夾'
    if (Test-Path -LiteralPath $txtSource.Text) { $dlg.SelectedPath = $txtSource.Text }
    if ($dlg.ShowDialog() -eq 'OK') { $txtSource.Text = $dlg.SelectedPath }
})

# ---- 開始同步:全部呼叫引擎,這裡不重寫同步邏輯 ----
$btnStart.Add_Click({
    $btnStart.Enabled = $false
    try {
        $names = Get-CheckedVmNames
        if (@($names).Count -eq 0) { Log-Err '請先勾選至少一個要同步的 VM'; return }

        $src = $txtSource.Text.Trim()
        if (-not $src -or -not (Test-Path -LiteralPath $src)) { Log-Err ('來源資料夾不存在: ' + $src); return }

        $dest = $txtDest.Text.Trim()
        if (-not $dest) { Log-Err '目的路徑不能是空的'; return }

        if ($chkMirror.Checked) {
            $ans = [System.Windows.Forms.MessageBox]::Show(
                ('鏡像模式會刪除 VM 內目的資料夾中、主機來源沒有的多餘檔案。' + "`r`n`r`n" + '確定要繼續嗎?'),
                '鏡像模式確認', 'YesNo', 'Warning')
            if ($ans -ne 'Yes') { Log-Info '已取消(鏡像模式未確認)'; return }
        }

        Log-Blank
        Log-Step ('開始同步: ' + (@($names) -join ', ') + '  來源=' + $src + '  目的=' + $dest)
        if ($chkDryRun.Checked) { Log-Warn '乾跑模式:不會真的動任何檔案' }

        $results = Invoke-VmFileSync -Targets $names -SourcePath $src -GuestDest $dest `
            -WantExclusion:$chkExclusion.Checked -UseMirror:$chkMirror.Checked `
            -WhatIfOnly:$chkDryRun.Checked -Cred $script:GuestCred

        $okN   = @($results | Where-Object { $_.Result -eq '成功' -or $_.Result -eq '乾跑' }).Count
        $failN = @($results | Where-Object { $_.Result -eq '失敗' -or $_.Result -eq '擋下' }).Count
        $summaryLines = @($results | ForEach-Object { $_.VM + ': ' + $_.Result })
        $summary = $summaryLines -join "`r`n"

        Log-Blank
        Log-OK ('全部完成: 成功/乾跑 ' + $okN + ' 台,擋下/失敗 ' + $failN + ' 台')

        $icon = 'Information'
        if ($failN -gt 0) { $icon = 'Warning' }
        [System.Windows.Forms.MessageBox]::Show(('同步結束' + "`r`n`r`n" + $summary), 'VM 檔案同步 - 總結', 'OK', $icon) | Out-Null

    } catch {
        Log-Err ('同步流程發生例外: ' + $_.Exception.Message)
    } finally {
        $btnStart.Enabled = $true
    }
})

# =========================================================
#  啟動
# =========================================================
$form.Add_Shown({
    Log-Info ('VM 檔案同步工具 v1.0  |  主機: ' + $env:COMPUTERNAME)
    if (-not $script:IsElevated) {
        Log-Warn '目前不是系統管理員身分執行,已停用「開始同步」。請關閉後以系統管理員身分重新執行。'
    }
    Refresh-VMList
})

if ($SelfTest) {
    Write-Host ('UI 建構 OK: ' + $form.Controls.Count + ' 個頂層控件')
    $form.Dispose()
    exit 0
}

[void]$form.ShowDialog()
#:PS1_FILE VM_FileSync_v1.0.ps1
# =============================================================================
#  VM_FileSync v1.0 - 把主機資料夾同步進 Hyper-V VM(開機/關機都能用)
# =============================================================================
#  關機中的 VM  -> 掛載 VHDX + robocopy(離線路線)
#  開機中的 VM  -> PowerShell Direct(不走網路);Copy-VMFile 為備援
#  另可在 VM 內加 Windows Defender 排除資料夾,避免複製進去的檔案被砍。
#
#  ⚠ 本檔含中文,必須以 UTF-8 with BOM 存檔,否則 PowerShell 5.1 會用 cp950 解析而炸掉。
#  用法範例(請以系統管理員身分執行):
#    .\VM_FileSync_v1.0.ps1 -VMName 4 -Dest 'C:\VMShare' -AddExclusion -DryRun
#    .\VM_FileSync_v1.0.ps1 -VMName 2,3,4 -Dest 'C:\VMShare' -AddExclusion
# =============================================================================

# PositionalBinding=$false:全部參數只能具名。
# 少了這個,漏打一個參數名就會讓路徑字串位移到 -GuestCredential 上,
# PSCredential 型別收到字串會當成帳號並跳出「認證要求」對話框卡住整個流程。
[CmdletBinding(PositionalBinding = $false)]
param(
    [string]   $Source = (Join-Path $env:USERPROFILE 'Desktop\share_folder'),
    [string[]] $VMName,
    [string]   $Dest = 'C:\VMShare',
    [switch]   $AddExclusion,
    [switch]   $Mirror,
    [switch]   $DryRun,
    [switch]   $ListOnly,
    [System.Management.Automation.PSCredential] $GuestCredential
)

$ErrorActionPreference = 'Stop'

# 客體服務介面的 GUID(用 GUID 比對才不會被系統語言影響)
$script:GSI_GUID     = '6C09BB55-D683-4DA0-8931-C9BF705F6480'
# 本次執行「由本工具加上」的主機排除路徑,收尾時只移除這些
$script:HostExclAdded = New-Object System.Collections.Generic.List[string]

# =============================================================================
#  記錄
# =============================================================================
$script:LogSink = $null    # GUI 層可掛上 scriptblock: param($msg,$level)
$script:GuiMode = $false   # GUI 層要設成 $true,長時間動作才會抽送視窗訊息

function Write-L {
    param([string]$Msg, [ValidateSet('INFO', 'STEP', 'OK', 'WARN', 'ERR')][string]$Level = 'INFO')
    if ($script:LogSink) {
        & $script:LogSink $Msg $Level
        return
    }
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

# 呼叫原生 exe 的統一入口。
# PowerShell 5.1 對原生程式做 2>&1 會把 stderr 每一行包成 ErrorRecord,
# 在 $ErrorActionPreference='Stop' 之下就算 exit code 是 0 也會變成終止錯誤。
# 這裡暫時降級成 Continue,只用 exit code 判斷成敗。
function Invoke-Native {
    param([Parameter(Mandatory)][string]$Exe, [string[]]$Arguments)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out  = & $Exe @Arguments 2>&1 | Out-String
        $code = $LASTEXITCODE
        return [PSCustomObject]@{ Code = $code; Output = $out.Trim() }
    } finally {
        $ErrorActionPreference = $prev
    }
}

# =============================================================================
#  安全檢查:這台 VM 現在能不能離線寫入?
#  回傳物件 { Name State DiskPath Safe BlockReason Warnings }
#  ⚠ 這是資料保護的關鍵。掛錯差異磁碟鏈會讓整條鏈報廢。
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

function Get-VmSyncInfo {
    param([Parameter(Mandatory)][string]$Name, [hashtable]$ParentUse)

    $info = [PSCustomObject]@{
        Name        = $Name
        VM          = $null
        State       = $null
        DiskPath    = $null
        DiskCount   = 0
        VhdType     = $null
        ParentPath  = $null
        Checkpoints = 0
        Route       = $null      # 'offline' | 'online' | $null
        Safe        = $false
        BlockReason = $null
        Warnings    = @()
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

    # --- 路線判定 ---
    switch ([string]$vm.State) {
        'Off'     { $info.Route = 'offline' }
        'Running' { $info.Route = 'online' }
        'Saved' {
            $info.BlockReason = 'VM 處於「已儲存」狀態:記憶體狀態尚未寫回,離線寫入登錄檔會被開機時的還原蓋掉。請先正常關機(或捨棄儲存狀態)後再試。'
            return $info
        }
        default {
            $info.BlockReason = "VM 狀態為 $($vm.State),既不是關機也不是執行中,本工具不處理。"
            return $info
        }
    }

    # --- 檢查點防呆(只對離線路線致命)---
    $snaps = @(Get-VMSnapshot -VM $vm -ErrorAction SilentlyContinue)
    $info.Checkpoints = $snaps.Count

    # --- 磁碟 ---
    $disks = @(Get-VMHardDiskDrive -VM $vm -ErrorAction SilentlyContinue)
    $info.DiskCount = $disks.Count

    if ($info.Route -eq 'offline') {
        if ($disks.Count -eq 0) {
            $info.BlockReason = '這台 VM 沒有掛任何虛擬硬碟。'
            return $info
        }
        if ($disks.Count -gt 1) {
            $info.BlockReason = "這台 VM 有 $($disks.Count) 顆虛擬硬碟,無法自動判斷哪一顆是系統碟。請先手動確認後改用開機路線。"
            return $info
        }

        $info.DiskPath = $disks[0].Path
        try {
            $vhd = Get-VHD -Path $info.DiskPath -ErrorAction Stop
        } catch {
            $info.BlockReason = "讀不到虛擬硬碟資訊($($info.DiskPath)):$($_.Exception.Message)"
            return $info
        }
        $info.VhdType    = [string]$vhd.VhdType
        $info.ParentPath = $vhd.ParentPath

        if ($info.Checkpoints -gt 0) {
            $info.BlockReason = "這台 VM 有 $($info.Checkpoints) 個檢查點。離線寫入差異磁碟鏈可能讓整條鏈報廢,已擋下。請先刪除檢查點(Hyper-V 管理員 > 刪除檢查點)再試。"
            return $info
        }
        if ($info.VhdType -eq 'Differencing') {
            $info.BlockReason = "虛擬硬碟是差異磁碟(父檔:$($info.ParentPath))。寫入差異鏈有毀損風險,已擋下。"
            return $info
        }
        if ($null -eq $ParentUse) { $ParentUse = Get-ParentVhdUse }
        if ($ParentUse.ContainsKey($info.DiskPath)) {
            $info.BlockReason = "這個 VHDX 是 VM「$($ParentUse[$info.DiskPath])」差異磁碟/檢查點的父碟,寫入它會讓那些磁碟全部損壞,已擋下。"
            return $info
        }
        if ($vhd.Attached) {
            $info.BlockReason = '這個 VHDX 目前已被掛載/佔用中(Attached=True)。請先卸載(Dismount-VHD)再試。'
            return $info
        }
    }

    $info.Safe = $true
    return $info
}

# =============================================================================
#  主機端 Defender 排除(掛載後的磁碟機也會被主機即時保護掃描)
# =============================================================================
function Add-HostExclusion {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $cur = @((Get-MpPreference -ErrorAction Stop).ExclusionPath)
        if ($cur -contains $Path) {
            Write-L "主機排除已存在,略過:$Path"
            return
        }
        Add-MpPreference -ExclusionPath $Path -ErrorAction Stop
        $script:HostExclAdded.Add($Path) | Out-Null
        Write-L "已加主機 Defender 排除:$Path" 'OK'
    } catch {
        Write-L "加主機排除失敗(複製途中檔案可能被即時保護攔截):$($_.Exception.Message)" 'WARN'
    }
}

function Remove-AddedHostExclusions {
    foreach ($p in @($script:HostExclAdded)) {
        try {
            Remove-MpPreference -ExclusionPath $p -ErrorAction Stop
            Write-L "已移除主機暫時排除:$p"
        } catch {
            Write-L "移除主機暫時排除失敗($p):$($_.Exception.Message)" 'WARN'
        }
    }
    $script:HostExclAdded.Clear()
}

# =============================================================================
#  VM 內 Defender 排除
# =============================================================================

# 關機路線:寫「群組原則」原則檔(Registry.pol)進離線 VHDX。
#
# 為什麼不是直接改 SOFTWARE hive?
#   本機(Win11 26200)的 RegLoadKey 一律回 err=87,reg.exe load 也全滅,而 reg save 正常。
#   檔案放 C:\ 根目錄、Windows\Temp、使用者 Temp 都一樣,權限(SeRestore/SeBackup)也確認
#   enable 成功 —— 是系統層擋掉 hive 載入,不是用法問題。2026-08-04 實測。
#
# Registry.pol 由 VM 內的群組原則用戶端在開機/gpupdate 時套用成登錄檔值,
# 落點正好是 Defender 讀的原則分支,而且該分支不受 VM 內竄改防護影響。
# ⚠ 代價:不是立即生效,要等 VM 下次開機。
#
# 安全紀律:只「附加」條目,絕不覆寫既有內容(VM 可能已有其他本機原則)。
function New-PolEntry {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$ValueName,
        [Parameter(Mandatory)][int]$Type,
        [Parameter(Mandatory)][byte[]]$Data
    )
    # PReg 條目格式:[ Key<NUL> ; ValueName<NUL> ; Type ; Size ; Data ]
    # 中括號、分號本身也是 UTF-16LE 字元(各 2 bytes)。
    $u   = [System.Text.Encoding]::Unicode
    $ms  = New-Object System.IO.MemoryStream
    $bw  = New-Object System.IO.BinaryWriter($ms)
    $nul = [byte[]]@(0, 0)
    try {
        $bw.Write($u.GetBytes('['))
        $bw.Write($u.GetBytes($Key));       $bw.Write($nul)
        $bw.Write($u.GetBytes(';'))
        $bw.Write($u.GetBytes($ValueName)); $bw.Write($nul)
        $bw.Write($u.GetBytes(';'))
        $bw.Write([BitConverter]::GetBytes([int]$Type))
        $bw.Write($u.GetBytes(';'))
        $bw.Write([BitConverter]::GetBytes([int]$Data.Length))
        $bw.Write($u.GetBytes(';'))
        $bw.Write($Data)
        $bw.Write($u.GetBytes(']'))
        $bw.Flush()
        return $ms.ToArray()
    } finally {
        $bw.Dispose(); $ms.Dispose()
    }
}

function Test-BytesContain {
    param([byte[]]$Haystack, [byte[]]$Needle)
    if (-not $Haystack -or $Haystack.Length -lt $Needle.Length) { return $false }
    $last = $Haystack.Length - $Needle.Length
    for ($i = 0; $i -le $last; $i++) {
        $hit = $true
        for ($j = 0; $j -lt $Needle.Length; $j++) {
            if ($Haystack[$i + $j] -ne $Needle[$j]) { $hit = $false; break }
        }
        if ($hit) { return $true }
    }
    return $false
}

function Set-GuestExclusionOffline {
    param(
        [Parameter(Mandatory)][string]$SystemDrive,   # 例:'E:'
        [Parameter(Mandatory)][string]$GuestPath      # 例:'C:\VMShare'(VM 內部看到的路徑)
    )

    $gpDir   = Join-Path $SystemDrive 'Windows\System32\GroupPolicy'
    $macDir  = Join-Path $gpDir 'Machine'
    $polFile = Join-Path $macDir 'Registry.pol'
    $gptFile = Join-Path $gpDir 'gpt.ini'

    if (-not (Test-Path (Join-Path $SystemDrive 'Windows\System32'))) {
        Write-L "找不到 $SystemDrive\Windows\System32,略過 VM 內排除設定。" 'WARN'
        return $false
    }

    try {
        if (-not (Test-Path $macDir)) {
            New-Item -Path $macDir -ItemType Directory -Force | Out-Null
            Write-L "已建立 $macDir"
        }

        # 對應 WindowsDefender.admx 的「路徑排除」:啟用值 Exclusions_Paths=1(DWORD),清單值為 REG_SZ "0"
        $polKey   = 'Software\Policies\Microsoft\Windows Defender\Exclusions'
        $enable   = New-PolEntry -Key $polKey -ValueName 'Exclusions_Paths' -Type 4 -Data ([BitConverter]::GetBytes([int]1))
        $pathItem = New-PolEntry -Key "$polKey\Paths" -ValueName $GuestPath -Type 1 -Data ([System.Text.Encoding]::Unicode.GetBytes("0`0"))
        $entry    = [byte[]]($enable + $pathItem)

        $existing = $null
        if (Test-Path $polFile) {
            $existing = [System.IO.File]::ReadAllBytes($polFile)
            if ($existing.Length -ge 4 -and
                $existing[0] -eq 0x50 -and $existing[1] -eq 0x52 -and
                $existing[2] -eq 0x65 -and $existing[3] -eq 0x67) {
                if (Test-BytesContain -Haystack $existing -Needle $entry) {
                    Write-L "VM 內排除原則已存在,略過:$GuestPath"
                    return $true
                }
                # 備份後附加,絕不改動既有位元組
                $bak = "$polFile.bak-$(Get-Date -Format 'yyyyMMddHHmmss')"
                Copy-Item $polFile $bak -Force -ErrorAction Stop
                Write-L "既有 Registry.pol 已備份:$bak"
                $out = New-Object byte[] ($existing.Length + $entry.Length)
                [Array]::Copy($existing, 0, $out, 0, $existing.Length)
                [Array]::Copy($entry, 0, $out, $existing.Length, $entry.Length)
            } else {
                Write-L "既有 Registry.pol 沒有 PReg 標頭(可能損毀),不敢動它,略過 VM 內排除設定。" 'ERR'
                return $false
            }
        } else {
            # PReg 標頭 = 'PReg' + 版本 DWORD 1
            $hdr = [byte[]]@(0x50, 0x52, 0x65, 0x67) + [BitConverter]::GetBytes([int]1)
            $out = New-Object byte[] ($hdr.Length + $entry.Length)
            [Array]::Copy($hdr, 0, $out, 0, $hdr.Length)
            [Array]::Copy($entry, 0, $out, $hdr.Length, $entry.Length)
        }

        [System.IO.File]::WriteAllBytes($polFile, $out)

        # 讀回驗證:檔案裡真的有我們那段位元組
        $back = [System.IO.File]::ReadAllBytes($polFile)
        if (-not (Test-BytesContain -Haystack $back -Needle $entry)) {
            Write-L 'Registry.pol 寫入後讀回驗證失敗' 'ERR'
            return $false
        }

        Update-GptIni -GptPath $gptFile
        Write-L "VM 內 Defender 排除已寫入群組原則檔:$GuestPath"
        Write-L 'ⓘ 這條排除要等 VM「下次開機」由群組原則套用,本工具無法確認是否生效。請在 VM 內用系統管理員 PowerShell 執行 (Get-MpPreference).ExclusionPath 確認。' 'WARN'
        return $true

    } catch {
        Write-L "寫入 VM 內排除原則失敗:$($_.Exception.Message)" 'ERR'
        return $false
    }
}

# 群組原則用戶端靠 gpt.ini 的 Version 判斷要不要重新套用;版本號的低 16 位元是機器端、高 16 位元是使用者端(MS-GPOL)。
function Update-GptIni {
    param([Parameter(Mandatory)][string]$GptPath)

    # 登錄檔 CSE 與系統管理範本工具的 GUID,少了它群組原則不會處理 Registry.pol
    $cse = '[{35378EAC-683F-11D2-A89A-00C04FBBCFA2}{D02B1F72-3407-48AE-BA88-E8213C6761F1}]'

    if (-not (Test-Path $GptPath)) {
        $content = "[General]`r`ngPCMachineExtensionNames=$cse`r`nVersion=1`r`n"
        [System.IO.File]::WriteAllText($GptPath, $content, [System.Text.Encoding]::ASCII)
        Write-L '已建立 gpt.ini(版本 1)'
        return
    }

    $lines   = @(Get-Content $GptPath -ErrorAction Stop)
    $newVer  = 1
    $hasVer  = $false
    $hasCse  = $false
    $result  = @()
    foreach ($line in $lines) {
        if ($line -match '^\s*Version\s*=\s*(\d+)') {
            # 機器端版本(低 16 位元)+1,使用者端(高 16 位元)維持不動
            $oldVer  = [long]$Matches[1]
            $machine = ($oldVer % 65536) + 1
            if ($machine -gt 65535) { $machine = 1 }
            $newVer  = $oldVer - ($oldVer % 65536) + $machine
            $result += "Version=$newVer"
            $hasVer  = $true
        } elseif ($line -match '^\s*gPCMachineExtensionNames\s*=') {
            $hasCse = $true
            if ($line -notmatch '35378EAC-683F-11D2-A89A-00C04FBBCFA2') {
                # 規格要求各組 GUID 依序排列
                $sets = @([regex]::Matches($line + $cse, '\[[^\]]*\]') | ForEach-Object { $_.Value.ToUpperInvariant() } | Sort-Object)
                $result += ('gPCMachineExtensionNames=' + ($sets -join ''))
            } else {
                $result += $line
            }
        } else {
            $result += $line
        }
    }
    if (-not $hasCse) { $result += "gPCMachineExtensionNames=$cse" }
    if (-not $hasVer) { $result += "Version=$newVer" }

    Copy-Item $GptPath "$GptPath.bak-$(Get-Date -Format 'yyyyMMddHHmmss')" -Force -ErrorAction Stop
    [System.IO.File]::WriteAllText($GptPath, (($result -join "`r`n") + "`r`n"), [System.Text.Encoding]::ASCII)
    Write-L "gpt.ini 版本已更新為 $newVer"
}

# 開機路線:透過 PowerShell Direct 在 VM 內下 Add-MpPreference
function Set-GuestExclusionOnline {
    param(
        [Parameter(Mandatory)][System.Management.Automation.Runspaces.PSSession]$Session,
        [Parameter(Mandatory)][string]$GuestPath
    )
    try {
        $r = Invoke-Command -Session $Session -ArgumentList $GuestPath -ScriptBlock {
            param($p)
            try {
                $cur = @((Get-MpPreference -ErrorAction Stop).ExclusionPath)
                if ($cur -contains $p) { return 'exists' }
                Add-MpPreference -ExclusionPath $p -ErrorAction Stop
                return 'added'
            } catch {
                return "fail:$($_.Exception.Message)"
            }
        }
        if ($r -eq 'added')  { Write-L "VM 內 Defender 排除已加入:$GuestPath" 'OK'; return $true }
        if ($r -eq 'exists') { Write-L "VM 內 Defender 排除已存在:$GuestPath" 'OK'; return $true }
        Write-L "VM 內加排除失敗:$r" 'ERR'
        return $false
    } catch {
        Write-L "VM 內加排除失敗:$($_.Exception.Message)" 'ERR'
        return $false
    }
}

# =============================================================================
#  掛載 / 卸載
# =============================================================================
function Mount-VmSystemDisk {
    param([Parameter(Mandatory)][string]$VhdPath, [switch]$ReadOnly)

    Write-L "掛載 VHDX:$VhdPath" 'STEP'
    $disk = Mount-VHD -Path $VhdPath -ReadOnly:$ReadOnly -Passthru -ErrorAction Stop
    $done = $false
    try {
        Start-Sleep -Seconds 2

        try {
            $d = Get-Disk -Number $disk.DiskNumber -ErrorAction Stop
            if ($d.IsOffline) {
                Set-Disk -Number $disk.DiskNumber -IsOffline $false -ErrorAction Stop
                Start-Sleep -Seconds 1
            }
        } catch {
            Write-L "磁碟上線檢查略過:$($_.Exception.Message)"
        }

        # 系統分割區 = 裡面有 Windows\System32 的那個(不能用大小判斷,資料分割區可能更大)
        $parts = @(Get-Partition -DiskNumber $disk.DiskNumber -ErrorAction Stop | Where-Object {
                $hit = $false
                foreach ($ap in @($_.AccessPaths)) {
                    if ($ap -like '\\?\Volume*' -and [IO.Directory]::Exists($ap + 'Windows\System32')) { $hit = $true }
                }
                $hit
            })
        if ($parts.Count -ne 1) {
            throw "找不到唯一的 Windows 系統分割區(找到 $($parts.Count) 個)。可能是 BitLocker 加密、磁碟離線或非 Windows 系統"
        }

        $sys = $parts[0]
        if (-not $sys.DriveLetter) {
            Add-PartitionAccessPath -DiskNumber $disk.DiskNumber -PartitionNumber $sys.PartitionNumber -AssignDriveLetter -ErrorAction Stop
            Start-Sleep -Seconds 1
            $sys = Get-Partition -DiskNumber $disk.DiskNumber -PartitionNumber $sys.PartitionNumber -ErrorAction Stop
            if (-not $sys.DriveLetter) { throw '系統分割區指派磁碟機代號失敗' }
        }
        $drive = "$($sys.DriveLetter):"
        Write-L "已掛載到 $drive" 'OK'

        try {
            $vol = Get-Volume -DriveLetter $sys.DriveLetter -ErrorAction SilentlyContinue
            if ($vol) {
                Write-L ('VM 系統碟剩餘空間:{0:N1} GB / {1:N1} GB' -f ($vol.SizeRemaining / 1GB), ($vol.Size / 1GB))
            }
        } catch {}

        $done = $true
        return $drive
    } finally {
        # 掛載後任何一步失敗都要卸載,否則 VM 會開不了機
        if (-not $done) { [void](Dismount-VmSystemDisk -VhdPath $VhdPath) }
    }
}

function Dismount-VmSystemDisk {
    param([Parameter(Mandatory)][string]$VhdPath)
    Write-L '卸載 VHDX ...' 'STEP'
    for ($i = 1; $i -le 3; $i++) {
        try {
            Dismount-VHD -Path $VhdPath -ErrorAction Stop
            Write-L '卸載完成' 'OK'
            return $true
        } catch {
            if ($i -eq 3) {
                Write-L "卸載失敗(可能被檔案總管或防毒佔用):$($_.Exception.Message)" 'ERR'
                Write-L "請關閉檔案總管後手動執行: Dismount-VHD -Path `"$VhdPath`"" 'INFO'
                return $false
            }
            [gc]::Collect()
            Start-Sleep -Seconds 2
        }
    }
    return $false
}

# =============================================================================
#  robocopy
# =============================================================================
function Invoke-Robocopy {
    param(
        [Parameter(Mandatory)][string]$From,
        [Parameter(Mandatory)][string]$To,
        [switch]$UseMirror,
        [string]$Tag = 'sync'
    )

    $logFile = Join-Path $env:TEMP ("vm_filesync_{0}.log" -f ($Tag -replace '[\s\\\/:*?"<>|]', '_'))
    $mode    = '/E'
    if ($UseMirror) { $mode = '/MIR' }

    # 鏡像會刪檔,log 要留下明細
    $quiet = '/NFL /NDL /NC'
    if ($UseMirror) { $quiet = '' }

    # 結尾的 \ 要多補一個,否則 \" 會被當成跳脫的引號
    $rcArgs = '"{0}" "{1}" {2} /R:1 /W:2 /MT:16 /XJ {3} /NJH /NJS /NS /NP /LOG:"{4}"' -f `
        ($From -replace '\\$', '\\'), ($To -replace '\\$', '\\'), $mode, $quiet, $logFile
    Write-L "robocopy $mode ..." 'STEP'

    $p = Start-Process robocopy.exe -ArgumentList $rcArgs -WindowStyle Hidden -PassThru
    while (-not $p.HasExited) {
        # 只有 GUI 模式才抽送訊息;CLI 模式下 WinForms 組件根本沒載入,碰型別會炸
        if ($script:GuiMode) { [System.Windows.Forms.Application]::DoEvents() }
        Start-Sleep -Milliseconds 300
    }
    $code = $p.ExitCode

    if ($code -lt 8) {
        $tagTxt = switch ($code) {
            0 { '無變更' } 1 { '複製成功' } 2 { '目的有多餘檔(未刪除)' } 3 { '複製成功 + 目的有多餘檔' }
            default { "code=$code" }
        }
        Write-L "複製完成($tagTxt)" 'OK'
        if ($UseMirror) { Write-L "鏡像的複製/刪除明細:$logFile" }
        return $true
    }
    Write-L "robocopy 失敗(code=$code),詳見 $logFile" 'ERR'
    return $false
}

# 鏡像乾跑:列出 robocopy /MIR 會刪除的項目(/L 只列不動)。失敗回傳 $false
function Show-MirrorDeletions {
    param(
        [Parameter(Mandatory)][string]$From,
        [Parameter(Mandatory)][string]$To,
        [Parameter(Mandatory)][string]$GuestDest
    )
    if (-not [IO.Directory]::Exists($To)) {
        Write-L '[乾跑] 目的資料夾還不存在,鏡像不會刪除任何檔案'
        return $true
    }
    $log = Join-Path $env:TEMP ('vm_filesync_mirror_{0}.log' -f [guid]::NewGuid().ToString('N'))
    & robocopy.exe ($From -replace '\\$', '\\') $To /L /MIR /XC /XN /XO /XL /XJ /R:1 /W:2 /NJH /NJS /NC /NS /NP /FP "/UNILOG:$log" | Out-Null
    $code = $LASTEXITCODE
    if ($code -ge 8) {
        Write-L "[乾跑] 列不出鏡像會刪除的檔案(robocopy code=$code),詳見 $log" 'ERR'
        return $false
    }
    $base = $To.TrimEnd('\') + '\'
    $list = @(Get-Content -LiteralPath $log -Encoding Unicode | ForEach-Object { $_.Trim() } |
        Where-Object { $_.StartsWith($base, [StringComparison]::OrdinalIgnoreCase) -and $_.Length -gt $base.Length } |
        ForEach-Object { Join-Path $GuestDest $_.Substring($base.Length) })
    Write-L "[乾跑] 鏡像會刪除 VM 內 $($list.Count) 個項目" 'WARN'
    foreach ($x in @($list | Select-Object -First 100)) { Write-L "  會刪除:$x" }
    if ($list.Count -gt 100) { Write-L "  ...其餘 $($list.Count - 100) 個見 $log" }
    else { Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue }
    return $true
}

# 找出會把寫入導到別處的連結(junction / 符號連結)。
# VHDX 掛在主機上時,連結目標會由「主機」解析,寫入或鏡像會動到主機自己的檔案。
# 目的路徑本身一律檢查;目的資料夾裡面的連結,只有鏡像、或來源有同名項目時才會碰到。
function Find-DestLink {
    param(
        [Parameter(Mandatory)][string]$Drive,
        [Parameter(Mandatory)][string]$Rel,
        [Parameter(Mandatory)][string]$SourcePath,
        [switch]$UseMirror
    )
    $link = [IO.FileAttributes]::ReparsePoint
    $cur = $Drive
    foreach ($seg in $Rel.Split('\')) {
        $cur = "$cur\$seg"
        if (-not ([IO.Directory]::Exists($cur) -or [IO.File]::Exists($cur))) {
            # 目標不存在的連結,Exists 也會是 False,用父層列舉再確認一次
            $parent = New-Object IO.DirectoryInfo ($cur.Substring(0, $cur.LastIndexOf('\')) + '\')
            $same = @($parent.EnumerateFileSystemInfos() | Where-Object { $_.Name -eq $seg })
            if ($same.Count -gt 0 -and ($same[0].Attributes -band $link)) { return $cur }
            return $null
        }
        if ([IO.File]::GetAttributes($cur) -band $link) { return $cur }
    }
    # 列舉時加 \\?\ 前綴,超過 260 字元的路徑才讀得到;回傳前再拿掉
    $srcBase = [IO.Path]::GetFullPath($SourcePath).TrimEnd('\')
    if ($srcBase -match '^[A-Za-z]:') { $srcBase = '\\?\' + $srcBase }
    elseif ($srcBase -match '^\\\\[^?.]') { $srcBase = '\\?\UNC' + $srcBase.Substring(1) }
    $cur = '\\?\' + $cur
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($cur)
    while ($stack.Count -gt 0) {
        $dir = New-Object IO.DirectoryInfo $stack.Pop()
        foreach ($e in $dir.EnumerateFileSystemInfos()) {
            $src = $srcBase + $e.FullName.Substring($cur.Length)
            if (-not ($UseMirror -or [IO.Directory]::Exists($src) -or [IO.File]::Exists($src))) { continue }
            if ($e.Attributes -band $link) {
                return $e.FullName.Substring(4)
            } elseif ($e -is [IO.DirectoryInfo]) {
                $stack.Push($e.FullName)
            }
        }
    }
    return $null
}

# =============================================================================
#  路線 A:VM 關機 -> 掛載 VHDX
# =============================================================================
function Copy-ToOfflineVm {
    param(
        [Parameter(Mandatory)]$Info,
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$GuestDest,
        [switch]$WantExclusion,
        [switch]$UseMirror,
        [switch]$WhatIfOnly
    )

    # VM 內路徑 -> 掛載後的主機路徑。只支援 C: (掛載的就是系統碟)
    if ($GuestDest -notmatch '^[Cc]:\\') {
        Write-L "關機路線只能寫進 VM 的 C: 磁碟(目前指定 $GuestDest)。若目的在其他磁碟,請改用開機路線。" 'ERR'
        return $false
    }
    if ($GuestDest -match '[*?"<>|]') {
        Write-L "目的路徑含有不合法字元:$GuestDest" 'ERR'
        return $false
    }
    # 先整理成標準寫法(C:\. 、C:\x\.. 、結尾的 \),再擋磁碟根目錄
    $rel = [IO.Path]::GetFullPath($GuestDest).Substring(2).Trim('\')
    if (-not $rel) {
        Write-L "目的不能是磁碟根目錄($GuestDest),請指定資料夾,例如 C:\VMShare。" 'ERR'
        return $false
    }
    $GuestDest = 'C:\' + $rel

    if ($UseMirror -and -not (Get-ChildItem -LiteralPath $SourcePath -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
        Write-L "來源沒有任何檔案($SourcePath),鏡像會把 VM 內的目的資料夾清空,已擋下。" 'ERR'
        return $false
    }

    if ($WhatIfOnly -and -not $UseMirror) {
        Write-L "[乾跑] 會掛載 $($Info.DiskPath),把 $SourcePath 複製到 VM 的 $GuestDest" 'INFO'
        if ($WantExclusion) { Write-L "[乾跑] 會在 VM 內加 Defender 排除:$GuestDest" 'INFO' }
        return $true
    }

    $drive   = $null
    $success = $false
    try {
        # 鏡像乾跑要看 VM 內現有的檔案才列得出會刪什麼,用唯讀掛載
        $drive    = Mount-VmSystemDisk -VhdPath $Info.DiskPath -ReadOnly:$WhatIfOnly
        $hostDest = "$drive\$rel"

        $linkAt = Find-DestLink -Drive $drive -Rel $rel -SourcePath $SourcePath -UseMirror:$UseMirror
        if ($linkAt) {
            throw "VM 內的 C:$($linkAt.Substring(2)) 是連結(junction / 符號連結)。掛載後會指到主機自己的磁碟,已擋下。請改用別的目的資料夾,或開機後再同步。"
        }

        if ($WhatIfOnly) {
            Write-L "[乾跑] 會把 $SourcePath 鏡像到 VM 的 $GuestDest"
            if ($WantExclusion) { Write-L "[乾跑] 會在 VM 內加 Defender 排除:$GuestDest" }
            $success = Show-MirrorDeletions -From $SourcePath -To $hostDest -GuestDest $GuestDest
        } else {
            # 排除一定要在複製之前設好,否則檔案寫入當下就被即時保護吃掉
            Add-HostExclusion -Path $hostDest

            if ($WantExclusion) {
                [void](Set-GuestExclusionOffline -SystemDrive $drive -GuestPath $GuestDest)
            }

            if (-not (Test-Path $hostDest)) {
                New-Item -Path $hostDest -ItemType Directory -Force | Out-Null
                Write-L "已建立目的資料夾:VM 的 $GuestDest" 'OK'
            }

            $success = Invoke-Robocopy -From $SourcePath -To $hostDest -UseMirror:$UseMirror -Tag ("vm{0}" -f $Info.Name)
        }

    } catch {
        Write-L "離線複製失敗:$($_.Exception.Message)" 'ERR'
        $success = $false
    } finally {
        Remove-AddedHostExclusions
        if ($drive -and -not (Dismount-VmSystemDisk -VhdPath $Info.DiskPath)) {
            Write-L 'VHDX 還掛在主機上,卸載之前請不要開這台 VM。' 'ERR'
            $success = $false
        }
    }
    return $success
}

# 去掉結尾的 \,但磁碟根目錄要保留(D: 的意思是 D 槽的「目前目錄」,不是根目錄)
function Get-SourceRoot([string]$Path) {
    $r = $Path.TrimEnd('\')
    if ($r.EndsWith(':')) { $r += '\' }
    return $r
}

# =============================================================================
#  路線 B-2:VM 開機中、沒有帳密 -> Copy-VMFile
#
#  這條是「免帳密」路線,只需要主機端啟用客體服務介面(本函式會自動啟用)。
#  限制(照實記,不要事後被驚到):
#    * 只能推,不能拉,也不能在 VM 內執行任何東西 → 無法順便設 Defender 排除
#    * 一次一個檔,沒有遞迴 → 本函式自己展開目錄樹
#    * 沒有「同檔跳過」的概念,每次都整包重傳 → 大量資料重複同步請改走 SMB
# =============================================================================
function Copy-ToRunningVmViaVMFile {
    param(
        [Parameter(Mandatory)]$Info,
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$GuestDest,
        [switch]$WantExclusion
    )

    if (-not (Enable-GuestServiceInterface -VM $Info.VM)) {
        Write-L '客體服務介面啟用失敗,Copy-VMFile 無法使用。' 'ERR'
        return $false
    }

    if ($WantExclusion) {
        Write-L 'Copy-VMFile 無法在 VM 內執行指令,這條路線設不了 Defender 排除。' 'WARN'
        Write-L '排除請擇一:①VM 關機時跑一次本工具(寫群組原則檔)②提供 -GuestCredential 走 PowerShell Direct。' 'INFO'
    }

    $root  = Get-SourceRoot $SourcePath
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue -ErrorVariable readErr)
    foreach ($e in $readErr) { Write-L "  讀不到:$($e.Exception.Message)" 'ERR' }
    if ($files.Count -eq 0 -and $readErr.Count -eq 0) {
        Write-L "來源沒有任何檔案:$root" 'WARN'
        return $true
    }

    $bytes = ($files | Measure-Object Length -Sum).Sum
    $sizeTxt = if ($bytes -ge 1GB) { '{0:N2} GB' -f ($bytes / 1GB) }
               elseif ($bytes -ge 1MB) { '{0:N1} MB' -f ($bytes / 1MB) }
               else { '{0:N1} KB' -f ($bytes / 1KB) }
    Write-L "要推送 $($files.Count) 個檔案,共 $sizeTxt(VMBus 傳輸,無增量比對)" 'STEP'
    if ($bytes -ge 1GB) {
        Write-L 'ⓘ 資料量偏大且此路線每次都整包重傳。要反覆同步大量檔案,改用 SMB 從 VM 內拉會快很多(見 README)。' 'WARN'
    }

    $ok = 0
    $fail = 0
    $i = 0
    foreach ($f in $files) {
        $i++
        $rel = $f.FullName.Substring($root.Length).TrimStart('\')
        $dst = Join-Path $GuestDest $rel
        try {
            Copy-VMFile -VM $Info.VM -SourcePath $f.FullName -DestinationPath $dst `
                        -CreateFullPath -FileSource Host -Force -ErrorAction Stop
            $ok++
            if ($i % 10 -eq 0 -or $i -eq $files.Count) {
                Write-L "  進度 $i/$($files.Count)(成功 $ok,失敗 $fail)"
            }
        } catch {
            $fail++
            Write-L "  失敗:$rel — $($_.Exception.Message)" 'ERR'
        }
        if ($script:GuiMode) { [System.Windows.Forms.Application]::DoEvents() }
    }

    if ($readErr.Count -gt 0) {
        Write-L "Copy-VMFile 結束:成功 $ok、失敗 $fail,另有 $($readErr.Count) 個來源項目讀不到,沒有推送" 'ERR'
        return $false
    }
    if ($fail -eq 0) {
        Write-L "Copy-VMFile 完成:$ok 個檔案全部推送成功" 'OK'
        return $true
    }
    Write-L "Copy-VMFile 結束:成功 $ok、失敗 $fail" 'ERR'
    return $false
}

# =============================================================================
#  路線 B-1:VM 開機中、有帳密 -> PowerShell Direct(支援遞迴,也能設 Defender 排除)
# =============================================================================
function Copy-ToRunningVm {
    param(
        [Parameter(Mandatory)]$Info,
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$GuestDest,
        [System.Management.Automation.PSCredential]$Cred,
        [switch]$WantExclusion,
        [switch]$WhatIfOnly
    )

    if ($WhatIfOnly) {
        if ($Cred) {
            Write-L "[乾跑] 有帳密 → 用 PowerShell Direct 連進「$($Info.Name)」,把 $SourcePath 複製到 $GuestDest" 'INFO'
            if ($WantExclusion) { Write-L "[乾跑] 會在 VM 內加 Defender 排除:$GuestDest" 'INFO' }
        } else {
            $n = @(Get-ChildItem -LiteralPath (Get-SourceRoot $SourcePath) -Recurse -File -Force -ErrorAction SilentlyContinue).Count
            Write-L "[乾跑] 無帳密 → 用 Copy-VMFile 逐檔推送 $n 個檔案到「$($Info.Name)」的 $GuestDest" 'INFO'
            if ($WantExclusion) { Write-L '[乾跑] 這條路線設不了 Defender 排除(見說明)' 'WARN' }
        }
        return $true
    }

    # 沒帳密就走 Copy-VMFile:只靠主機端的「客體服務介面」整合服務,不需要 VM 內任何登入資訊。
    # 空密碼帳號的 VM 只能走這條 —— Windows 預設把空密碼限制成「只能從主控台登入」,
    # PowerShell Direct 會直接回「認證無效」。2026-08-04 在 VM 4 實測確認。
    if (-not $Cred) {
        Write-L "「$($Info.Name)」執行中且未提供帳密 → 改走 Copy-VMFile(免帳密)" 'STEP'
        return (Copy-ToRunningVmViaVMFile -Info $Info -SourcePath $SourcePath -GuestDest $GuestDest -WantExclusion:$WantExclusion)
    }

    $sess    = $null
    $success = $false
    try {
        Write-L "以 PowerShell Direct 連線「$($Info.Name)」..." 'STEP'
        $sess = New-PSSession -VMId $Info.VM.Id -Credential $Cred -ErrorAction Stop
        Write-L '連線成功' 'OK'

        if ($WantExclusion) {
            [void](Set-GuestExclusionOnline -Session $sess -GuestPath $GuestDest)
        }

        Invoke-Command -Session $sess -ArgumentList $GuestDest -ScriptBlock {
            param($d)
            if (-not (Test-Path $d)) { New-Item -Path $d -ItemType Directory -Force | Out-Null }
        }
        Write-L "目的資料夾就緒:$GuestDest" 'OK'

        Write-L '複製中(VMBus,不走網路)...' 'STEP'
        Copy-Item -Path (Join-Path ([WildcardPattern]::Escape($SourcePath)) '*') -Destination $GuestDest -ToSession $sess -Recurse -Force -ErrorAction Stop
        Write-L '複製完成' 'OK'
        $success = $true

    } catch {
        Write-L "PowerShell Direct 失敗:$($_.Exception.Message)" 'ERR'
        Write-L '常見原因:VM 內的 Windows 版本過舊(需 Win10/Server 2016 以上)、帳密錯誤、或 VM 尚未開機完成。' 'INFO'
        $success = $false
    } finally {
        if ($sess) { Remove-PSSession $sess -ErrorAction SilentlyContinue }
    }
    return $success
}

# =============================================================================
#  客體服務介面(Copy-VMFile 備援路線需要,本機 6 台目前全部關閉)
# =============================================================================
function Enable-GuestServiceInterface {
    param([Parameter(Mandatory)]$VM)
    $Name = $VM.Name
    try {
        $svc = Get-VMIntegrationService -VM $VM -ErrorAction Stop |
               Where-Object { $_.Id -match $script:GSI_GUID }
        if (-not $svc) { Write-L "「$Name」找不到客體服務介面項目" 'WARN'; return $false }
        if ($svc.Enabled) { Write-L "「$Name」的客體服務介面已啟用" 'OK'; return $true }
        $svc | Enable-VMIntegrationService -ErrorAction Stop
        Write-L "「$Name」的客體服務介面已啟用" 'OK'
        return $true
    } catch {
        Write-L "啟用客體服務介面失敗($Name):$($_.Exception.Message)" 'ERR'
        return $false
    }
}

# =============================================================================
#  排程主流程
# =============================================================================
function Invoke-VmFileSync {
    param(
        [Parameter(Mandatory)][string[]]$Targets,
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$GuestDest,
        [switch]$WantExclusion,
        [switch]$UseMirror,
        [switch]$WhatIfOnly,
        [System.Management.Automation.PSCredential]$Cred
    )

    $results = @()
    foreach ($t in $Targets) {
        Write-L ''
        Write-L ('=' * 60)
        Write-L "VM「$t」" 'STEP'

        $info = Get-VmSyncInfo -Name $t
        if (-not $info.Safe) {
            Write-L $info.BlockReason 'ERR'
            $results += [PSCustomObject]@{ VM = $t; Route = $info.Route; Result = '擋下'; Detail = $info.BlockReason }
            continue
        }
        if ($UseMirror -and $info.Route -eq 'online') {
            $why = '鏡像模式只支援關機中的 VM(執行中的兩條路線都只會複製,不會刪除多餘檔案)。請先關機,或取消鏡像。'
            Write-L $why 'ERR'
            $results += [PSCustomObject]@{ VM = $t; Route = $info.Route; Result = '擋下'; Detail = $why }
            continue
        }
        $routeTxt = '關機掛載'
        if ($info.Route -eq 'online') {
            if ($Cred) { $routeTxt = 'PowerShell Direct' } else { $routeTxt = 'Copy-VMFile(免帳密)' }
        }
        Write-L "狀態:$($info.State) → 走「$routeTxt」路線"

        $ok = $false
        if ($info.Route -eq 'offline') {
            $ok = Copy-ToOfflineVm -Info $info -SourcePath $SourcePath -GuestDest $GuestDest `
                    -WantExclusion:$WantExclusion -UseMirror:$UseMirror -WhatIfOnly:$WhatIfOnly
        } else {
            $ok = Copy-ToRunningVm -Info $info -SourcePath $SourcePath -GuestDest $GuestDest `
                    -Cred $Cred -WantExclusion:$WantExclusion -WhatIfOnly:$WhatIfOnly
        }

        $resTxt = '失敗'
        if ($ok) { $resTxt = '成功' }
        if ($WhatIfOnly -and $ok) { $resTxt = '乾跑' }
        $results += [PSCustomObject]@{ VM = $t; Route = $info.Route; Result = $resTxt; Detail = '' }
    }
    return $results
}

# =============================================================================
#  進入點(直接執行本檔時)
# =============================================================================
if ($MyInvocation.InvocationName -ne '.') {

    Write-Host ''
    Write-Host '======================================================' -ForegroundColor Cyan
    Write-Host '  VM_FileSync v1.0 - 主機資料夾 → Hyper-V VM' -ForegroundColor Cyan
    Write-Host '======================================================' -ForegroundColor Cyan
    Write-Host ''

    if (-not (Test-Elevated)) {
        Write-L '需要系統管理員權限(Hyper-V cmdlet 與 Defender 設定都會被拒)。請以系統管理員身分重新執行。' 'ERR'
        exit 1
    }

    # 盤點模式:只列出各 VM 現況與可否同步
    if ($ListOnly) {
        $all = @(Get-VM | Sort-Object Name)
        $parentUse = Get-ParentVhdUse
        foreach ($vm in $all) {
            $i = Get-VmSyncInfo -Name $vm.Name -ParentUse $parentUse
            $mark = '可同步'
            if (-not $i.Safe) { $mark = '擋下' }
            Write-Host ''
            Write-Host ("VM {0,-4} 狀態={1,-8} 路線={2,-8} {3}" -f $i.Name, $i.State, $i.Route, $mark)
            if ($i.DiskPath)    { Write-Host ("     磁碟: {0} ({1})" -f $i.DiskPath, $i.VhdType) }
            if ($i.Checkpoints) { Write-Host ("     檢查點: {0}" -f $i.Checkpoints) }
            if ($i.BlockReason) { Write-Host ("     原因: {0}" -f $i.BlockReason) -ForegroundColor Yellow }
        }
        Write-Host ''
        exit 0
    }

    if (-not (Test-Path -LiteralPath $Source)) {
        Write-L "來源資料夾不存在:$Source" 'ERR'
        exit 1
    }
    if (-not $VMName -or $VMName.Count -eq 0) {
        Write-L '請用 -VMName 指定目標 VM(例:-VMName 4 或 -VMName 2,3,4),或用 -ListOnly 先看現況。' 'ERR'
        exit 1
    }

    Write-L "來源:$Source"
    Write-L "目的(VM 內路徑):$Dest"
    Write-L "目標 VM:$($VMName -join ', ')"
    if ($Mirror)       { Write-L '鏡像模式:目的端多餘的檔案會被刪除!' 'WARN' }
    if ($DryRun)       { Write-L '乾跑模式:不會真的動任何檔案' 'WARN' }
    if ($AddExclusion) { Write-L '會在 VM 內加入 Defender 排除資料夾' }

    $res = Invoke-VmFileSync -Targets $VMName -SourcePath $Source -GuestDest $Dest `
            -WantExclusion:$AddExclusion -UseMirror:$Mirror -WhatIfOnly:$DryRun -Cred $GuestCredential

    Write-Host ''
    Write-Host '=============== 總結 ===============' -ForegroundColor Cyan
    $res | Format-Table -AutoSize | Out-String | Write-Host
    $failed = @($res | Where-Object { $_.Result -eq '失敗' -or $_.Result -eq '擋下' })
    if ($failed.Count -gt 0) { exit 2 }
    exit 0
}
