@echo off
rem =====================================================================
rem  VM_Share_Shortcut v1.0 - run INSIDE the VM (double-click, no admin)
rem
rem  Makes desktop shortcuts to the host's shared folder use the host's
rem  COMPUTER NAME instead of its IP, so they survive an IP change:
rem    1. shortcuts like \\192.168.1.10\share -> \\HOSTNAME\share
rem    2. if there is none to fix, creates a new shortcut
rem =====================================================================
setlocal
title VM Share Shortcut v1.0

rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\VM_Share_Shortcut_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\VM_Share_Shortcut_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" goto :noextract

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
echo.
pause
exit /b %RC%

:noextract
echo [X] Failed to extract the PowerShell part to the TEMP folder.
pause
exit /b 1

#:PS1_FILE VM_Share_Shortcut_v1.0.ps1
# =========================================================
#  VM_Share_Shortcut v1.0 - 讓桌面的共享捷徑不怕主機 IP 改變
#  在 VM 內執行。做法:捷徑改用主機的「電腦名稱」,不用 IP。
#  參數(可不給):-HostName 主機名稱  -Desktop 桌面路徑
# =========================================================
param(
    [string]$HostName,
    [string]$Desktop = [Environment]::GetFolderPath('Desktop')
)

function Test-Smb([string]$Name) {
    $c = New-Object Net.Sockets.TcpClient
    try { return ($c.ConnectAsync($Name, 445).Wait(4000) -and $c.Connected) }
    catch { return $false }
    finally { $c.Close() }
}

# 1. 主機名稱:Hyper-V 會把它寫進 VM 的登錄檔
if (-not $HostName) {
    $key = 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters'
    $auto = (Get-ItemProperty $key -ErrorAction SilentlyContinue).PhysicalHostName
    if ($auto) {
        $HostName = Read-Host "主機名稱是 $auto 嗎?對就按 Enter,不對就輸入正確名稱"
        if (-not $HostName) { $HostName = $auto }
    } else {
        $HostName = Read-Host '請輸入主機的電腦名稱(在主機執行 Show_IP.bat,看 Computer Name)'
    }
}
$HostName = $HostName.Trim().TrimStart('\')
if (-not $HostName) { Write-Host '[X] 沒有輸入主機名稱。' -ForegroundColor Red; exit 1 }

# 2. 找出連得到的名稱寫法(.mshome.net 是 Default Switch 用的)
$server = $null
foreach ($n in $HostName, "$HostName.local", "$HostName.mshome.net") {
    Write-Host "測試 $n ..."
    if (Test-Smb $n) { $server = $n; break }
}
if (-not $server) {
    Write-Host "[X] 用名稱 $HostName 連不到主機,捷徑沒有改動。" -ForegroundColor Red
    Write-Host '    請檢查:名稱有沒有打錯、主機有沒有開機、主機有沒有跑過 Host_Share_v1.5.bat。'
    Write-Host '    都沒問題還是不行的話,請到路由器設定「DHCP 保留」,固定主機的 IP。'
    exit 1
}
Write-Host "[OK] 連得到主機:$server" -ForegroundColor Green

# 路徑打不開時,可能只是還沒登入:開一次視窗讓使用者登入再試
function Test-Share([string]$Path) {
    if (Test-Path -LiteralPath $Path) { return $true }
    Write-Host "打不開 $Path,可能要先登入。" -ForegroundColor Yellow
    if ((Read-Host '要開視窗登入嗎?(Y/N)') -notmatch '^[Yy]') { return $false }
    Start-Process explorer.exe -ArgumentList "`"$Path`""
    [void](Read-Host '請登入並勾選「記住我的認證」,看到資料夾後按 Enter')
    return (Test-Path -LiteralPath $Path)
}

# 3. 修好桌面上用 IP 的捷徑
$shell = New-Object -ComObject WScript.Shell
$fixed = 0
foreach ($f in Get-ChildItem -LiteralPath $Desktop -Filter *.lnk) {
    $lnk = $shell.CreateShortcut($f.FullName)
    if ($lnk.TargetPath -notmatch '^\\\\\d{1,3}(?:\.\d{1,3}){3}\\(.+)$') { continue }
    $new = "\\$server\" + $Matches[1]
    Write-Host ''
    Write-Host "找到捷徑:$($f.BaseName)"
    Write-Host "  舊:$($lnk.TargetPath)"
    Write-Host "  新:$new"
    if ((Read-Host '要改成新的嗎?(Y/N)') -notmatch '^[Yy]') { continue }
    if (-not (Test-Share $new)) { Write-Host '[X] 新路徑打不開,這個捷徑沒有改。' -ForegroundColor Red; continue }
    $lnk.TargetPath = $new
    $lnk.Save()
    $fixed++
    Write-Host '[OK] 已改好。' -ForegroundColor Green
}
if ($fixed) { Write-Host ''; Write-Host "完成,改好 $fixed 個捷徑。" -ForegroundColor Green; exit 0 }

# 4. 沒有改到任何捷徑,就建立新的
Write-Host ''
$share = Read-Host '沒有改到捷徑,來建立新的。共享資料夾名稱?(Enter = share_folder)'
if (-not $share) { $share = 'share_folder' }
$share = ($share.Trim() -replace '^\\\\[^\\]+\\', '').Trim('\')
$path = "\\$server\$share"
if (-not (Test-Share $path)) { Write-Host "[X] 打不開 $path,沒有建立捷徑。" -ForegroundColor Red; exit 1 }
$file = Join-Path $Desktop ((Split-Path $share -Leaf) + '.lnk')
if (Test-Path -LiteralPath $file) { $file = Join-Path $Desktop ((Split-Path $share -Leaf) + " ($HostName).lnk") }
$lnk = $shell.CreateShortcut($file)
$lnk.TargetPath = $path
$lnk.Save()
Write-Host "[OK] 已建立桌面捷徑:$file -> $path" -ForegroundColor Green
exit 0
