@echo off
REM ============================================================
REM  Game_Log_Collect_v1.0.bat - collect clues after a game error
REM
REM  Run it right after the game shows its error. Read-only.
REM  Writes Desktop\GameLog_<time>.txt and opens it in Notepad:
REM    1. Event logs (Application / System / CodeIntegrity / Hyper-V)
REM    2. Windows Error Reporting crash folders
REM    3. Recently updated .log/.txt files (game folders + AppData;
REM       Documents: .log only)
REM
REM  Default range = last 1 hour. For a longer range, run it from cmd
REM  with hours as the first argument, e.g.  Game_Log_Collect_v1.0.bat 3
REM ============================================================
setlocal
title Game Log Collect v1.0
rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\Game_Log_Collect_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\Game_Log_Collect_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" goto nops1

set "HRS=%~1"
if "%HRS%"=="" set "HRS=1"

echo Collecting the last %HRS% hour(s) of logs, please wait ...
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Hours %HRS%
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
echo.
if not "%RC%"=="0" goto failed
echo Done. The report is on your Desktop (GameLog_*.txt).
pause
exit /b 0

:failed
echo [X] The report was NOT saved. Read the message above.
pause
exit /b %RC%

:nops1
echo [X] Failed to extract the PowerShell part: %PS1%
pause
exit /b 1

#:PS1_FILE Game_Log_Collect_v1.0.ps1
# =========================================================
#  Game_Log_Collect_v1.0.ps1  (唯讀,不改任何系統設定)
#
#  遊戲報錯後跑一次,把「最近 N 小時」的線索整理成一份報告放桌面:
#    1. Windows 事件記錄:應用程式 / 系統 / CodeIntegrity / Hyper-V 客體
#       (只收 重大/錯誤/警告)
#    2. Windows 錯誤報告(WER):程式當掉會留 AppCrash_xxx.exe_ 資料夾
#    3. 最近有更新的 .log / .txt(遊戲資料夾 + AppData;「文件」只收 .log),附每檔最後 40 行
#
#  注意:GLFW #65544 那種「遊戲自己跳的錯誤視窗」不是當掉,Windows 事件
#  記錄很可能沒有任何紀錄,這是正常的;第 3 段遊戲自己的 log 才可能有。
#
#  由 Game_Log_Collect_v1.0.bat 呼叫。
# =========================================================
param([double]$Hours = 1, [switch]$NoOpen)

$ErrorActionPreference = 'Continue'
$since = (Get-Date).AddHours(-$Hours)
$desk = [Environment]::GetFolderPath('Desktop')
$out = Join-Path $desk ('GameLog_{0}.txt' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Write-Rep {
    param([string]$Text = '', [string]$Color = 'Gray')
    Write-Host $Text -ForegroundColor $Color
    try { [IO.File]::AppendAllText($out, $Text + "`r`n", $utf8Bom) } catch { $script:saveErr = $_.Exception.Message }
}

Write-Rep ('=' * 64) 'Cyan'
Write-Rep ("  遊戲報錯線索收集 v1.0   {0}   範圍: 最近 {1} 小時(從 {2:HH:mm} 起)" -f $env:COMPUTERNAME, $Hours, $since) 'Cyan'
Write-Rep ('=' * 64) 'Cyan'

# ---------------- 1. 事件記錄 ----------------
Write-Rep ''
Write-Rep '[1] Windows 事件記錄(重大 / 錯誤 / 警告)' 'Yellow'
$logs = @('Application', 'System')
$logs += @(Get-WinEvent -ListLog *CodeIntegrity*, *Hyper-V-Guest*, *DxgKrnl* -ErrorAction SilentlyContinue |
           Where-Object { $_.IsEnabled -and $_.RecordCount } | ForEach-Object { $_.LogName })
Write-Rep ("    查詢: {0}" -f ($logs -join ', '))
$ev = @(foreach ($l in $logs) {
    Get-WinEvent -FilterHashtable @{ LogName = $l; StartTime = $since; Level = 1, 2, 3 } -ErrorAction SilentlyContinue
}) | Sort-Object TimeCreated
if ($ev.Count -eq 0) {
    Write-Rep '    (這段時間沒有任何錯誤/警告事件)'
} else {
    Write-Rep ("    共 {0} 筆" -f $ev.Count)
    # 跟遊戲/顯示最相關的來源先標出來
    $hot = 'Application Error|Windows Error Reporting|Application Hang|nvlddmkm|Display|Dxg|CodeIntegrity|Hyper-V|SideBySide|\.NET Runtime'
    foreach ($e in $ev) {
        $msg = ($e.Message -replace '\s+', ' ')
        if ($msg.Length -gt 600) { $msg = $msg.Substring(0, 600) + ' ...' }
        $c = if ($e.ProviderName -match $hot -or $msg -match 'LC\.exe|Purple|opengl|d3d12|nvogl|Mesa|gallium') { 'Red' } else { 'Gray' }
        Write-Rep ''
        Write-Rep ("    {0:MM-dd HH:mm:ss}  [{1}]  {2}  ID {3}  ({4})" -f $e.TimeCreated, $e.LevelDisplayName, $e.ProviderName, $e.Id, $e.LogName) $c
        Write-Rep ("      {0}" -f $msg) $c
    }
}

# ---------------- 2. WER 當機報告 ----------------
Write-Rep ''
Write-Rep '[2] Windows 錯誤報告(程式當掉才會有)' 'Yellow'
$werDirs = @("$env:ProgramData\Microsoft\Windows\WER\ReportArchive",
             "$env:ProgramData\Microsoft\Windows\WER\ReportQueue",
             "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportArchive",
             "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportQueue")
$wer = @(foreach ($w in $werDirs) {
    Get-ChildItem $w -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $since }
})
if ($wer.Count -eq 0) {
    Write-Rep '    (沒有新的當機報告 → 遊戲是自己跳錯誤視窗,不是當掉)'
} else {
    foreach ($w in $wer) { Write-Rep ("    {0:MM-dd HH:mm:ss}  {1}" -f $w.LastWriteTime, $w.FullName) 'Red' }
}

# ---------------- 3. 最近更新的 log ----------------
Write-Rep ''
Write-Rep '[3] 最近有更新的 .log / .txt(遊戲自己的紀錄最可能在這)' 'Yellow'
$gameRoots = @("${env:ProgramFiles(x86)}\NC", "${env:ProgramFiles(x86)}\NCSOFT", "$env:ProgramFiles\NC",
                "$env:ProgramFiles\NCSOFT", 'C:\NCSOFT') | Where-Object { $_ -and (Test-Path $_) }
$docs = [Environment]::GetFolderPath('MyDocuments')
$otherRoots = @($env:LOCALAPPDATA, $env:APPDATA, $docs) |
              Where-Object { $_ -and (Test-Path $_) }
# 瀏覽器、聊天軟體、遠端桌面、NVIDIA 介面、系統元件、暫存這些會一直寫 log 的雜訊排掉
# (主機實測不排會被 Discord / Riot / NVIDIA Overlay / leveldb 洗版)
$noise = '\\(Microsoft|Google|Mozilla|Packages|Temp|Claude[^\\]*|Comms|ConnectedDevicesPlatform|D3DSCache|CrashDumps|discord|Riot Games|DeskIn|NVIDIA Corporation|Code|Local Storage|IndexedDB|leveldb|Cache[^\\]*|Steam|EBWebView|WebView2|Session Storage|shared_proto_db|npm-cache)\\'
function Find-RecentLogs($roots) {
    @(foreach ($r in $roots) {
        Get-ChildItem $r -Recurse -File -Include *.log, *.txt -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -gt $since -and $_.FullName -notmatch $noise -and $_.FullName -ne $out }
    }) | Sort-Object FullName -Unique | Sort-Object LastWriteTime -Descending
}
Write-Rep ("    遊戲資料夾: {0}" -f $(if ($gameRoots) { $gameRoots -join ', ' } else { '(沒找到 NC / NCSOFT 資料夾)' }))
# 遊戲資料夾的 log 優先,剩下名額給 AppData / 文件
$gameFiles = @(Find-RecentLogs $gameRoots | Select-Object -First 8)
# 「文件」只收 .log:裡面的 .txt 多半是使用者自己的筆記,不該跟著報告傳出去
$otherFiles = @(Find-RecentLogs $otherRoots |
    Where-Object { $_.Extension -eq '.log' -or -not $docs -or -not $_.FullName.StartsWith($docs + '\', [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First (12 - $gameFiles.Count))
$files = @($gameFiles + $otherFiles)
if ($files.Count -eq 0) {
    Write-Rep '    (沒有找到最近更新的 log 檔)'
} else {
    foreach ($f in $files) {
        Write-Rep ''
        Write-Rep ("    ── {0}  ({1:MM-dd HH:mm:ss}, {2:N0} bytes)" -f $f.FullName, $f.LastWriteTime, $f.Length) 'Green'
        try {
            Get-Content -LiteralPath $f.FullName -Tail 40 -ErrorAction Stop | ForEach-Object { Write-Rep ("      | " + $_) }
        } catch {
            Write-Rep ("      (讀不到: {0})" -f $_.Exception.Message)
        }
    }
}

Write-Rep ''
if (-not $script:saveErr) { Write-Rep "報告已存: $out" 'Cyan' }
if ($script:saveErr) {
    Write-Host "[X] 報告沒有存成功(或內容不完整): $script:saveErr" -ForegroundColor Red
    exit 1
}
if (-not $NoOpen) { Start-Process notepad.exe -ArgumentList "`"$out`"" }
exit 0
