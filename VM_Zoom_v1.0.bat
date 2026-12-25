@echo off
rem =====================================================================
rem  VM_Zoom v1.0 - run on the HOST (double-click)
rem
rem  Changes the zoom level of the Hyper-V VM window (vmconnect) when the
rem  window is too small to reach its View menu.
rem  It closes the open VM windows, saves the new zoom, and opens them
rem  again. The VMs themselves keep running.
rem
rem  Optional: VM_Zoom_v1.0.bat 100     (25 50 75 100 125 150 200, 0 = auto)
rem =====================================================================
setlocal
title VM Zoom v1.0
set "PS1_SELF=%~f0"
set "ZOOM_ARG=%~1"

net session >nul 2>&1
if not errorlevel 1 goto :admin
echo Asking for administrator rights...
powershell.exe -NoProfile -Command "$a=@{FilePath=$env:PS1_SELF;Verb='RunAs'}; if($env:ZOOM_ARG -match '^\d+$'){$a.ArgumentList=$env:ZOOM_ARG}; try{Start-Process @a -ErrorAction Stop}catch{exit 1}"
if errorlevel 1 goto :noadmin
exit /b 0

:admin
rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_DIR=%TEMP%\VM_Zoom_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\VM_Zoom_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" goto :noextract

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Zoom "%ZOOM_ARG%"
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
if not "%RC%"=="0" pause
exit /b %RC%

:noadmin
echo [X] Administrator rights are needed. Nothing was changed.
pause
exit /b 1

:noextract
echo [X] Failed to extract the PowerShell part to the TEMP folder.
pause
exit /b 1

#:PS1_FILE VM_Zoom_v1.0.ps1
# =========================================================
#  VM_Zoom v1.0 - 調整 Hyper-V 虛擬機視窗的縮放比例
#  在主機執行。做法:關掉 VM 視窗 -> 改 vmconnect.config 的 ZoomLevel -> 重開視窗。
#  關的只是視窗,虛擬機會繼續執行。
# =========================================================
param([string]$Zoom)

$levels = 25, 50, 75, 100, 125, 150, 200, 0      # 0 = 自動 (vmconnect 只認這幾個值)
$config = Join-Path $env:APPDATA 'Microsoft\Windows\Hyper-V\Client\1.0\vmconnect.config'
$section = 'Microsoft.Virtualization.Client.InteractiveSession.InteractiveSessionConfigurationOptions'
$exe = Join-Path $env:windir 'System32\vmconnect.exe'

function Show-Level($n) { if ($n -eq 0) { '自動' } else { "$n%" } }

if (-not (Test-Path -LiteralPath $exe)) {
    Write-Host '[X] 這台電腦沒有 Hyper-V 連線工具。請在主機執行,不是在虛擬機裡面。' -ForegroundColor Red
    exit 1
}

# 1. 選比例
if ($Zoom) {
    if ($Zoom -notmatch '^\d{1,3}$' -or [int]$Zoom -notin $levels) {
        Write-Host "[X] 不支援 $Zoom,可用:25 50 75 100 125 150 200,0 是自動。" -ForegroundColor Red
        exit 1
    }
    $level = [int]$Zoom
} else {
    Write-Host ''
    Write-Host '虛擬機視窗要用多大的比例?' -ForegroundColor Cyan
    for ($i = 0; $i -lt $levels.Count; $i++) { Write-Host ('  {0}. {1}' -f ($i + 1), (Show-Level $levels[$i])) }
    do { $pick = (Read-Host '輸入 1-8 (直接按 Enter = 100%)').Trim(); if (-not $pick) { $pick = '4' } } until ($pick -match '^[1-8]$')
    $level = $levels[[int]$pick - 1]
}

# 2. 記下開著的 VM 視窗,再正常關閉 (vmconnect 關閉時會存設定,所以要等它關完才能改)
$session = (Get-Process -Id $PID).SessionId
$windows = @(Get-CimInstance Win32_Process -Filter "Name='vmconnect.exe'" | Where-Object { $_.SessionId -eq $session })
$reopen = @()
foreach ($w in $windows) {
    if ($w.CommandLine -match '^\s*(?:"[^"]*"|\S+)\s*(.*)$') { $reopen += $Matches[1].Trim() }
    $p = Get-Process -Id $w.ProcessId -ErrorAction SilentlyContinue
    if (-not $p) { continue }
    [void]$p.CloseMainWindow()
    if (-not $p.WaitForExit(10000)) {
        Write-Host "[X] 視窗「$($p.MainWindowTitle)」關不掉,比例沒有改。請手動關掉它再重跑。" -ForegroundColor Red
        exit 1
    }
}

# 3. 寫入比例
$rc = 0
try {
    $xml = New-Object Xml.XmlDocument
    if (Test-Path -LiteralPath $config) { $xml.Load($config) }
    else {
        [void][IO.Directory]::CreateDirectory((Split-Path $config))
        $xml.LoadXml("<?xml version=`"1.0`" encoding=`"utf-8`"?><configuration><$section /></configuration>")
    }
    $sec = $xml.SelectSingleNode("/configuration/*[local-name()='$section']")
    if (-not $sec) { $sec = $xml.DocumentElement.AppendChild($xml.CreateElement($section)) }
    $set = $sec.SelectSingleNode("setting[@name='ZoomLevel']")
    if (-not $set) {
        $set = $sec.AppendChild($xml.CreateElement('setting'))
        $set.SetAttribute('name', 'ZoomLevel')
        $set.SetAttribute('type', 'System.UInt32')
    }
    $val = $set.SelectSingleNode('value')
    if (-not $val) { $val = $set.AppendChild($xml.CreateElement('value')) }
    $val.InnerText = "$level"
    $xml.Save($config)
    Write-Host "[OK] 比例已改成 $(Show-Level $level)" -ForegroundColor Green
} catch {
    Write-Host "[X] 設定寫不進去:$($_.Exception.Message)" -ForegroundColor Red
    $rc = 1
}

# 4. 重開剛才的視窗 (就算設定失敗也要開回來)
foreach ($a in $reopen) {
    if ($a) { Start-Process $exe -ArgumentList $a } else { Start-Process $exe }
}
if ($reopen.Count) { Write-Host "[OK] 已重開 $($reopen.Count) 個虛擬機視窗。" -ForegroundColor Green }
else { Write-Host '目前沒有開著的虛擬機視窗,下次開啟時就會用新的比例。' }
if ($rc -eq 0) { Start-Sleep -Seconds 3 }
exit $rc
