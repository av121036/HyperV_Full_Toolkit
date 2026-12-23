@echo off
REM ============================================================
REM  Host_Share_v1.5.bat - Create SMB share for VMs to access host files
REM ============================================================
title Host Share - Create SMB Share for VMs (v1.5)

net session >nul 2>&1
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
set "PS1_DIR=%TEMP%\Host_Share_v1.5_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\Host_Share_v1.5.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" (
    echo [X] Failed to extract the PowerShell part to the TEMP folder.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1

echo.
if %RC% neq 0 (
    echo [!] Script ended with exit code %RC%
)
pause
exit /b %RC%

#:PS1_FILE Host_Share_v1.5.ps1
# =========================================================
#  Host_Share_v1.5.ps1 -  主機端 SMB 共享一鍵建置
#  v1.5 改進:
#    - 檔案編碼修正:UTF-8 with BOM + CRLF,避免繁中 Windows
#      PS5.1 用 Big5 誤讀,here-string 不會被破壞
#    - 版號與 toolkit 主目錄 (HyperV_Full_Toolkit_v1.5) 對齊
#    - 互動提示加上預設值,Enter 直接走最常用流程:
#        * 權限模式 -> 預設「讀寫」
#        * 完成後 -> 預設立即開啟共享資料夾
#  v1.3:
#    - VM 端改用「主機名稱」連線,IP 變動不再失效
#    - VM 端 bat 自動雙重備援:先試名稱,失敗用 IP
#    - 多產生 Update_Host_IP bat 給 VM 緊急換 IP 用
#  v1.2:
#    - 自動設定 NTFS Everyone 權限
#    - 自動關閉密碼保護共享
#    - VM 端 bat 自動修 UAC / guest 問題
# =========================================================

$ErrorActionPreference = 'Continue'
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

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

W-Title '主機端 SMB 共享建置工具 v1.5'

# =========================================================
#  0a. 取得主機名稱(v1.5 新增)
# =========================================================
$hostName = $env:COMPUTERNAME
W-OK ('主機名稱: ' + $hostName + '  (VM 將優先用名稱連線,不怕 IP 變)')

# =========================================================
#  0b. 選主機網卡(決定哪些 VM 連得進來;它的 IP 也當備援網址)
# =========================================================
# 有 VM 接著的主機網卡名稱 (vEthernet (交換器名稱));查不到就回空的,不亂猜
function Get-VMAdapterAlias {
    try {
        return @(Get-VM -ErrorAction Stop | Get-VMNetworkAdapter -ErrorAction Stop |
            Where-Object { $_.SwitchName } | ForEach-Object { 'vEthernet (' + $_.SwitchName + ')' } | Select-Object -Unique)
    } catch { return @() }
}

# 是不是 Hyper-V 內建的 Default Switch (名稱可能被翻譯,所以也用它固定的 Id 查)
function Test-DefaultSwitchAlias([string]$Alias) {
    if ($Alias -eq 'vEthernet (Default Switch)') { return $true }
    try {
        $sw = Get-VMSwitch -Id 'c08cb7b8-9b3c-408e-8e30-5e16a3aeb444' -ErrorAction Stop
        return ($Alias -eq ('vEthernet (' + $sw.Name + ')'))
    } catch { return $false }
}

W-Step '偵測主機網卡'
$hostIps = @()
try {
    $hostIps = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop `
        | Where-Object { $_.InterfaceAlias -notmatch 'Loopback' -and $_.IPAddress -ne '127.0.0.1' } `
        | Where-Object { $_.PrefixOrigin -eq 'Manual' -or $_.PrefixOrigin -eq 'Dhcp' } `
        | Sort-Object InterfaceMetric)
} catch {}

if ($hostIps.Count -eq 0) {
    W-Err '找不到任何網卡 IP'
    exit 1
}

Write-Host ''
Write-Host '主機網卡清單:' -ForegroundColor White
$vmAliases = @(Get-VMAdapterAlias)
for ($i = 0; $i -lt $hostIps.Count; $i++) {
    $ip = $hostIps[$i]
    $tag = ''
    if ($vmAliases -contains $ip.InterfaceAlias) { $tag = '  << VM 用這條' }
    Write-Host ('  [{0}] {1,-40} {2}{3}' -f ($i + 1), $ip.InterfaceAlias, $ip.IPAddress, $tag)
}
Write-Host ''
Write-Host '這個選擇決定哪些 VM 連得進來:防火牆只會替選到的網卡加規則。' -ForegroundColor White
W-Info '請選 VM 所接交換器的那張 (Hyper-V 管理員 -> VM 設定 -> 網路介面卡)'
W-Info 'VM 分別接不同交換器時,請每張各跑一次本工具'
$raw = Read-Host '請輸入網卡編號'
if (-not ($raw -as [int]) -or [int]$raw -lt 1 -or [int]$raw -gt $hostIps.Count) {
    W-Err '無效'
    exit 1
}
$hostIp = $hostIps[[int]$raw - 1].IPAddress
$hostAlias = $hostIps[[int]$raw - 1].InterfaceAlias
$failed = @()
W-OK ('選用網卡: ' + $hostAlias + '  (備援 IP: ' + $hostIp + ')')

# =========================================================
#  1. 共享資料夾
# =========================================================
Write-Host ''
$defaultPath = Join-Path ([Environment]::GetFolderPath('Desktop')) 'share_folder'
Write-Host ('預設路徑: ' + $defaultPath) -ForegroundColor Gray
$custom = Read-Host '要改路徑嗎?(Enter 用預設)'
$sharePath = if ([string]::IsNullOrWhiteSpace($custom)) { $defaultPath } else { $custom }

$existed = Test-Path -LiteralPath $sharePath
if (-not $existed) {
    W-Step ('建立資料夾 ' + $sharePath)
    New-Item -Path $sharePath -ItemType Directory -Force | Out-Null
}
if ($sharePath -notmatch '^[A-Za-z]:\\' -or -not (Test-Path -LiteralPath $sharePath -PathType Container)) {
    W-Err ('資料夾路徑無效或建立失敗: ' + $sharePath + '  (要用 D:\資料夾 這種完整路徑,前後不要加引號)')
    exit 1
}
W-OK ('共享資料夾: ' + $sharePath)

# =========================================================
#  3. 權限模式
# =========================================================
$shareName = 'share_folder'
Write-Host ''
Write-Host '權限模式:' -ForegroundColor White
Write-Host '  [1] 唯讀  - VM 只能讀,不能寫 (天堂安裝檔分發用)'
Write-Host '  [2] 讀寫  - VM 可讀可寫 (雙向檔案交換用) [預設]'
$pm = Read-Host '請選擇 (Enter 用預設 = 2 讀寫)'
if ($pm -eq '1') {
    $shareAccess = 'Read'
    $modeName = '唯讀'
} else {
    $shareAccess = 'Change'
    $modeName = '讀寫'
}
W-OK ('權限模式: ' + $modeName)

# =========================================================
#  2. NTFS 權限 — 讓 Everyone 能進(只增加,不移除原有權限)
# =========================================================
if ($shareAccess -eq 'Read') { $ntfsRight = 'RX'; $ntfsText = '讀取' } else { $ntfsRight = 'M'; $ntfsText = '讀取、修改、刪除' }
$isRoot = $sharePath -match '^[A-Za-z]:\\+$'
if ($existed -and ($isRoot -or (Get-ChildItem -LiteralPath $sharePath -Force -ErrorAction SilentlyContinue | Select-Object -First 1))) {
    Write-Host ''
    if ($isRoot) { Write-Host ('[!] ' + $sharePath + ' 是整顆磁碟!') -ForegroundColor Yellow }
    else { Write-Host ('[!] ' + $sharePath + ' 裡面已經有檔案。') -ForegroundColor Yellow }
    Write-Host ('    將對裡面「所有」檔案和子資料夾,加上 Everyone (任何帳號) 可「' + $ntfsText + '」的權限。') -ForegroundColor Yellow
    if ((Read-Host '確定要繼續嗎? (Y/N,Enter 預設 = N)') -notmatch '^[Yy]') {
        W-Err '已取消,沒有更改權限,也沒有建立共享'
        exit 1
    }
}
W-Step ('設定 NTFS 權限 (Everyone ' + $modeName + ')')
$null = icacls $sharePath /grant "Everyone:(OI)(CI)$ntfsRight" /T 2>&1
if ($LASTEXITCODE -eq 0) { W-OK 'NTFS 權限設定完成' }
else { W-Err ('NTFS 權限有檔案設定失敗 (icacls code=' + $LASTEXITCODE + ')'); $failed += 'NTFS 權限' }

# =========================================================
#  4. 建立 SMB 共享
# =========================================================
W-Step ('建立 SMB 共享: \\{0}\{1}  (或 \\{2}\{1})' -f $hostName, $shareName, $hostIp)
try {
    Get-SmbShare -Name $shareName -ErrorAction SilentlyContinue | Remove-SmbShare -Force -ErrorAction SilentlyContinue

    if ($shareAccess -eq 'Read') {
        New-SmbShare -Name $shareName -Path $sharePath -ReadAccess 'Everyone' -Description 'VM Shared Folder (RO)' -ErrorAction Stop | Out-Null
    } else {
        New-SmbShare -Name $shareName -Path $sharePath -ChangeAccess 'Everyone' -Description 'VM Shared Folder (RW)' -ErrorAction Stop | Out-Null
    }
    W-OK 'SMB 共享建立成功'
} catch {
    W-Err ('共享建立失敗: ' + $_.Exception.Message)
    W-Err ('目前沒有名為 ' + $shareName + ' 的共享可用,請排除上面的錯誤後重跑')
    exit 1
}

# =========================================================
#  5. 重啟 SMB Server
#     (不再改 EveryoneIncludesAnonymous / RestrictNullSessAccess:
#      這兩個只影響匿名連線,免密碼的訪客登入用不到)
# =========================================================
W-Step '重啟 SMB Server 服務'
try {
    Restart-Service LanmanServer -Force -ErrorAction Stop
    W-OK 'LanmanServer 已重啟'
} catch { W-Err ('重啟失敗: ' + $_.Exception.Message); $failed += 'SMB Server 服務' }

# =========================================================
#  6. 防火牆 (替選定的網卡 + 本地子網路加規則;Default Switch 會被當成公用網路,所以不限設定檔)
# =========================================================
W-Step ('防火牆放行共享、主機名稱查詢、ping (網卡: ' + $hostAlias + ')')
try {
    $fwGroup = 'VM Share Folder'
    $fwTag = ' - ' + $hostAlias
    Get-NetFirewallRule -Group $fwGroup -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName.EndsWith($fwTag) } | Remove-NetFirewallRule -ErrorAction Stop
    $fw = @{ Group = $fwGroup; Direction = 'Inbound'; Action = 'Allow'; Profile = 'Any'
             RemoteAddress = 'LocalSubnet'; ErrorAction = 'Stop' }
    $scope = @{}
    if (Test-DefaultSwitchAlias $hostAlias) {
        # Default Switch 的網卡重開機可能重建,綁網卡的規則會失效,所以改成限制主機端位址。
        # 它每次開機從這兩段私有位址挑一小段來用 (IP 會變,不能只寫現在的)
        $scope.LocalAddress = '172.16.0.0/12', '192.168.0.0/16'
        Write-Host ('注意: Default Switch 的規則照位址限制,不綁網卡。主機連的網路(家裡、公司、公用 Wi-Fi)若是 172.16-31.x 或 192.168.x,同網段的其他電腦也連得到共享埠。不要帶這台主機連公用 Wi-Fi') -ForegroundColor Yellow
    } else {
        $fw.InterfaceAlias = $hostAlias
    }
    New-NetFirewallRule @fw @scope -DisplayName ('VM Share SMB' + $fwTag) -Protocol TCP -LocalPort 445 | Out-Null
    # 主機名稱查詢: NetBIOS 137 / mDNS 5353 (.local) / LLMNR 5355
    # 查詢是送到廣播/群播位址,不能加 LocalAddress 限制,否則會查不到名稱
    New-NetFirewallRule @fw -DisplayName ('VM Share Name' + $fwTag) -Protocol UDP -LocalPort 137, 5353, 5355 | Out-Null
    # ping: VM_Share_Connect 找主機 IP 用
    New-NetFirewallRule @fw @scope -DisplayName ('VM Share Ping' + $fwTag) -Protocol ICMPv4 -IcmpType 8 | Out-Null
    W-OK ('防火牆已替網卡「' + $hostAlias + '」加上規則')
} catch { W-Err ('防火牆失敗: ' + $_.Exception.Message); $failed += '防火牆' }

# =========================================================
#  7. 產生 VM 端一鍵連接 bat (v1.5 - 名稱優先,IP 備援)
# =========================================================
W-Step '產生 VM 端 VM_Share_Connect_v1.5.bat'

$vmConnectBat = @"
@echo off
REM ============================================================
REM  VM_Share_Connect_v1.5.bat (auto-generated by Host_Share_v1.5.ps1)
REM  Run this INSIDE VM as Administrator
REM
REM  v1.5 改進:
REM    - 優先用主機名稱連線,主機 IP 變動也不怕
REM    - 名稱失敗自動 fallback 用備援 IP
REM    - 自動偵測當下主機 IP (透過 ping 名稱)
REM
REM  Auto-fixes:
REM    - AllowInsecureGuestAuth    (SMB guest login block)
REM    - EnableLinkedConnections   (UAC admin/user token split)
REM    - Clears stuck Z: mappings
REM ============================================================
title VM Share Auto-Connect v1.5
color 0B

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo [X] Please right-click and Run as Administrator
    echo.
    pause
    exit /b 1
)

set "HOST_NAME=$hostName"
set "HOST_IP_BACKUP=$hostIp"
set "SHARE_NAME=$shareName"

echo.
echo ============================================================
echo  VM to Host Share Auto-Connect v1.5
echo  Host name : %HOST_NAME%   (preferred, IP-change proof)
echo  Backup IP : %HOST_IP_BACKUP%
echo  Share     : %SHARE_NAME%
echo ============================================================
echo.

echo [1/7] Enable SMB guest auth (AllowInsecureGuestAuth)...
reg add "HKLM\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters" /v AllowInsecureGuestAuth /t REG_DWORD /d 1 /f >nul

echo [2/7] Enable UAC linked connections (EnableLinkedConnections)...
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" /v EnableLinkedConnections /t REG_DWORD /d 1 /f >nul

echo [3/7] Clear any stuck Z: and Y: mappings...
net use Z: /delete /y >nul 2>&1
net use Y: /delete /y >nul 2>&1

echo [4/7] Restart LanmanWorkstation service...
net stop LanmanWorkstation /y >nul 2>&1
net start LanmanWorkstation >nul 2>&1

echo [5/7] Try connecting via host name: \\%HOST_NAME%\%SHARE_NAME% ...
net use Z: \\%HOST_NAME%\%SHARE_NAME% /PERSISTENT:YES
if not errorlevel 1 (
    echo     [+] Connected via host name
    goto CONN_OK
)

echo     [!] Host name failed - see the error above. Trying backup IP...
echo.
echo [6/7] Try connecting via backup IP: \\%HOST_IP_BACKUP%\%SHARE_NAME% ...
net use Z: \\%HOST_IP_BACKUP%\%SHARE_NAME% /PERSISTENT:YES
if not errorlevel 1 (
    echo     [+] Connected via backup IP
    echo     [!] WARN: Host name failed - consider running Update_Host_IP_v1.5.bat
    echo              if host IP has changed permanently
    goto CONN_OK
)

echo     [!] Backup IP also failed, trying to auto-detect host IP...
echo.
echo [7/7] Auto-detect host IP via ping %HOST_NAME% ...
set "DETECTED_IP="
for /f "tokens=2 delims=[]" %%a in ('ping -n 1 -4 %HOST_NAME% 2^>nul ^| findstr /C:"["') do set "DETECTED_IP=%%a"
if defined DETECTED_IP (
    echo     Detected host IP: %DETECTED_IP%
    net use Z: \\%DETECTED_IP%\%SHARE_NAME% /PERSISTENT:YES
    if not errorlevel 1 (
        echo     [+] Connected via auto-detected IP
        goto CONN_OK
    )
)

goto CONN_FAILED

:CONN_OK
echo.
echo ============================================================
echo [+] Connected successfully
echo [+] Z: -^> Host share %SHARE_NAME%
echo ============================================================
echo.
echo If File Explorer does NOT show Z: drive:
echo   -^> First-time EnableLinkedConnections setup
echo   -^> Please REBOOT the VM once, then it will show up
echo.
start explorer Z:\
pause
exit /b 0

:CONN_FAILED
echo.
echo ============================================================
echo [X] All connection attempts failed. Diagnosis:
echo ============================================================
echo.
echo  0. Look at the "System error" number printed above:
echo        53 / 67            : host not found, or share name wrong
echo        5 / 86 / 1326      : host reached, but it wants a login
echo        1272 or signature  : this VM blocks guest logon
echo.
echo  1. Can VM reach host?
echo        ping %HOST_NAME%
echo        ping %HOST_IP_BACKUP%
echo.
echo  2. If host IP has permanently changed:
echo        Run Update_Host_IP_v1.5.bat (in this folder)
echo        and enter the new IP
echo.
echo  3. Check on host side:
echo        - SMB share exists?  (PowerShell: Get-SmbShare)
echo        - Firewall blocking? (rules named "VM Share ...")
echo.
echo  4. Verify share visible from VM:
echo        net view \\%HOST_NAME%
echo        net view \\%HOST_IP_BACKUP%
echo.
pause
exit /b 1
"@

$vmBatPath = Join-Path $sharePath 'VM_Share_Connect_v1.5.bat'
try {
    Set-Content -LiteralPath $vmBatPath -Value $vmConnectBat -Encoding ASCII -ErrorAction Stop
    W-OK ('寫入: ' + $vmBatPath)
} catch { W-Err ('寫入失敗: ' + $_.Exception.Message); $failed += 'VM_Share_Connect_v1.5.bat' }

# =========================================================
#  7b. 產生 VM 端「緊急更新主機 IP」bat (v1.5 新增)
# =========================================================
W-Step '產生 VM 端 Update_Host_IP_v1.5.bat (緊急換 IP 用)'

$updateIpBat = @"
@echo off
REM ============================================================
REM  Update_Host_IP_v1.5.bat
REM  Run INSIDE VM as Administrator
REM  Use when: host IP changed AND name resolution doesn't work
REM
REM  This script writes the new host IP into VM's hosts file,
REM  so \\$hostName\$shareName will resolve correctly again.
REM ============================================================
title Update Host IP Mapping v1.5
color 0E

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo [X] Please right-click and Run as Administrator
    pause
    exit /b 1
)

set "HOST_NAME=$hostName"
set "SHARE_NAME=$shareName"
set "HOSTS_FILE=%SystemRoot%\System32\drivers\etc\hosts"

echo.
echo ============================================================
echo  Update host IP mapping for: %HOST_NAME%
echo ============================================================
echo.
echo  This will edit VM's hosts file:
echo    %HOSTS_FILE%
echo.

set /p NEW_IP="Enter new host IP (e.g. 192.168.1.50): "
if "%NEW_IP%"=="" (
    echo [X] No IP entered, abort.
    pause
    exit /b 1
)

echo.
echo [1/3] Backup current hosts file...
if exist "%HOSTS_FILE%.bak" echo       (backup from an earlier run is kept)
if not exist "%HOSTS_FILE%.bak" copy /Y "%HOSTS_FILE%" "%HOSTS_FILE%.bak" >nul

echo [2/3] Remove old %HOST_NAME% entries...
REM Only drop lines whose host field is exactly this name (not MYPC2 or pc.xxx)
if not exist "%HOSTS_FILE%" type nul > "%HOSTS_FILE%"
del "%TEMP%\hosts.new" >nul 2>&1
powershell -NoProfile -Command "`$ErrorActionPreference='Stop'; `$e=[Text.Encoding]::GetEncoding(28591); `$n=[regex]::Escape(`$env:HOST_NAME); `$t=`$e.GetString([IO.File]::ReadAllBytes(`$env:HOSTS_FILE)); if(`$t -and -not `$t.EndsWith([string][char]10)){`$t+=[Environment]::NewLine}; `$k=@(`$t -split '\r?\n' | Where-Object { `$_ -notmatch ('^\s*[0-9a-f:.]+\s+([^#]*\s)?'+`$n+'(\s|#|`$)') }); [IO.File]::WriteAllBytes(`$env:TEMP+'\hosts.new',`$e.GetBytes(`$k -join [Environment]::NewLine))"
if not exist "%TEMP%\hosts.new" (
    echo [X] Could not read the hosts file. Nothing changed.
    pause
    exit /b 1
)
copy /Y "%TEMP%\hosts.new" "%HOSTS_FILE%" >nul
del "%TEMP%\hosts.new" >nul 2>&1

echo [3/3] Add new mapping: %NEW_IP%  %HOST_NAME%
echo %NEW_IP%    %HOST_NAME%>> "%HOSTS_FILE%"

echo.
echo Flushing DNS cache...
ipconfig /flushdns >nul

echo.
echo ============================================================
echo [+] Done! Now testing...
echo ============================================================
ping -n 1 %HOST_NAME%
echo.
echo Now try running VM_Share_Connect_v1.5.bat again.
echo.
pause
exit /b 0
"@

$updateIpBatPath = Join-Path $sharePath 'Update_Host_IP_v1.5.bat'
try {
    Set-Content -LiteralPath $updateIpBatPath -Value $updateIpBat -Encoding ASCII -ErrorAction Stop
    W-OK ('寫入: ' + $updateIpBatPath)
} catch { W-Err ('寫入失敗: ' + $_.Exception.Message); $failed += 'Update_Host_IP_v1.5.bat' }

# =========================================================
#  8. README
# =========================================================
$readme = @"
# VM 共享資料夾說明 v1.5

## 主機端(已建置完成)
- 共享路徑   : $sharePath
- 主機名稱   : $hostName              <-- VM 優先用這個連
- 共享網址   : \\$hostName\$shareName  (推薦)
- 備援網址   : \\$hostIp\$shareName    (主機 IP 變動就會失效)
- 權限模式   : $modeName
- NTFS 權限  : Everyone $modeName
- 防火牆     : 本工具替網卡「$hostAlias」的本地子網路加了規則(VM 換接別的網卡時,要重跑並選那張)
               Windows 在建立共享時,也可能自己啟用內建的「檔案及印表機共用」規則,
               那些規則不限這張網卡,本工具不會更動它們
               選 Default Switch 時,規則是照主機位址限制 (172.16-31.x 或 192.168.x),
               主機的家用/公司網路若也在這範圍,同網段的電腦也連得到
- 密碼保護   : 本工具不會更改;VM 連線時若要求登入,請輸入主機的帳號密碼

## v1.5 重點 — 解決「主機 IP 會變」的問題
VM 端 bat 連線優先順序:
1. 先用主機名稱 \\$hostName\$shareName  <-- IP 變了也不影響
2. 名稱失敗,改用建置時記錄的備援 IP
3. 還是失敗,自動 ping 主機名稱反查當下 IP 再連

只要主機名稱還能解析得到,IP 怎麼變都不用管。

## VM 端使用方式
1. 開啟 VM
2. VM 檔案總管進入 \\$hostName\$shareName  (或 \\$hostIp\$shareName)
3. 把 VM_Share_Connect_v1.5.bat 複製到 VM 桌面
4. 右鍵「以系統管理員身分執行」
5. 第一次執行後,**重開 VM 一次**讓 EnableLinkedConnections 生效
6. 重開後就會在檔案總管看到 Z: 槽

## 萬一主機名稱也解析不到怎麼辦?
通常名稱解析失敗發生於:VM 跨網段、NetBIOS 被關掉、用了 NAT 模式等。

解法 — 用 Update_Host_IP_v1.5.bat:
1. 確認主機目前的 IP (主機端打 ipconfig)
2. VM 端用系統管理員身份執行 Update_Host_IP_v1.5.bat
3. 輸入新 IP -> 它會把 \\$hostName 對應寫進 VM 的 hosts 檔
4. 之後 VM_Share_Connect_v1.5.bat 就會正常運作

以後主機 IP 再變,只要再跑一次 Update_Host_IP_v1.5.bat 改 IP 即可,
不用重新建置整個共享。

## 為什麼要重開 VM?
EnableLinkedConnections 註冊表要開機時才讀取,設完不重開的話:
- 系統管理員 PowerShell 看得到 Z:
- 檔案總管(一般使用者權限)看不到 Z:
重開後兩邊就會同步。

## 想徹底治本(可選):主機 IP 固定下來
- 在路由器後台設「DHCP 保留」,把主機 MAC 綁固定 IP
- 或主機網卡設靜態 IP
之後完全不用煩惱 IP 變動。

## 移除共享(主機端以系統管理員 PowerShell)
    Remove-SmbShare -Name $shareName -Force
    Remove-NetFirewallRule -Group 'VM Share Folder'
    icacls "$sharePath" /remove:g Everyone /T
最後一行會移除 Everyone 的資料夾權限,原本就有的 Everyone 權限也會一起移除,不需要就不要跑。
Windows 內建的「檔案及印表機共用」規則不會被移除,其他共享可能還在用。
"@
try {
    Set-Content -LiteralPath (Join-Path $sharePath 'VM_Share_README.txt') -Value $readme -Encoding UTF8 -ErrorAction Stop
    W-OK '說明文件已寫入'
} catch { W-Err ('說明文件寫入失敗: ' + $_.Exception.Message); $failed += '說明文件' }

# =========================================================
#  9. 總結
# =========================================================
if ($failed.Count -gt 0) {
    W-Title 'v1.5 共享已建立,但有步驟失敗'
    W-Err ('失敗的步驟: ' + ($failed -join '、') + '  (VM 可能連不上,請看上面的錯誤)')
} else {
    W-Title 'v1.5 共享建立完成'
}
Write-Host ''
Write-Host '主機端:' -ForegroundColor White
W-Info ('路徑       : ' + $sharePath)
W-Info ('主機名稱   : ' + $hostName)
W-Info ('推薦網址   : \\{0}\{1}' -f $hostName, $shareName)
W-Info ('備援網址   : \\{0}\{1}' -f $hostIp, $shareName)
W-Info ('權限       : ' + $modeName)
if ($failed -notcontains '防火牆') {
    W-Info ('已開放網卡 : ' + $hostAlias + '  (只有接這張的 VM 確定連得到;接別張的要重跑並選那張)')
}
W-Info '           Windows 也可能自己啟用內建的檔案共用規則,本工具不會更動它們'
W-Info ('密碼保護   : 未更改 (VM 若要求登入,請輸入主機的帳號密碼)')
Write-Host ''
Write-Host 'VM 端 (在虛擬機裡面執行):' -ForegroundColor White
Write-Host ('  1. VM 檔案總管 -> \\' + $hostName + '\' + $shareName)
Write-Host '  2. 把 VM_Share_Connect_v1.5.bat 複製到 VM 桌面'
Write-Host '  3. 右鍵「以系統管理員身分執行」'
Write-Host '  4. ★ 第一次執行完,重開 VM 一次(UAC 設定要重開生效)'
Write-Host '  5. 重開後就會看到 Z: 槽'
Write-Host ''
Write-Host '★ v1.5 賣點:' -ForegroundColor Green
Write-Host '  以後主機 IP 變了,直接重跑 VM_Share_Connect_v1.5.bat 即可'
Write-Host '  它會優先用主機名稱連,IP 變動完全無感'
Write-Host ''
Write-Host '  萬一主機名稱也解不到,跑 Update_Host_IP_v1.5.bat 輸入新 IP 即可'
Write-Host ''

$open = Read-Host '要立即開啟共享資料夾嗎? (Y/N,Enter 預設 = Y)'
if ($open -notmatch '^[Nn]') { Start-Process explorer.exe -ArgumentList $sharePath }
if ($failed.Count -gt 0) { exit 1 }
