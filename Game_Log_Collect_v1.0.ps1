# =========================================================
#  Game_Log_Collect_v1.0.ps1  (唯讀,不改任何系統設定)
#
#  遊戲報錯後跑一次,把「最近 N 小時」的線索整理成一份報告放桌面:
#    1. Windows 事件記錄:應用程式 / 系統 / CodeIntegrity / Hyper-V 客體
#       (只收 重大/錯誤/警告)
#    2. Windows 錯誤報告(WER):程式當掉會留 AppCrash_xxx.exe_ 資料夾
#    3. 最近有更新的 .log / .txt(遊戲資料夾 + AppData),附每檔最後 40 行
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
    [IO.File]::AppendAllText($out, $Text + "`r`n", $utf8Bom)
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
$otherRoots = @($env:LOCALAPPDATA, $env:APPDATA, ([Environment]::GetFolderPath('MyDocuments'))) |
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
$otherFiles = @(Find-RecentLogs $otherRoots | Select-Object -First (12 - $gameFiles.Count))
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
Write-Rep "報告已存: $out" 'Cyan'
if (-not $NoOpen) { Start-Process notepad.exe -ArgumentList "`"$out`"" }
exit 0
