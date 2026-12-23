@echo off
REM ============================================================
REM  Mesa_OneClick_v1.4.bat - GUI launcher
REM
REM  v1.4 (vs v1.3):
REM    + Mesa pinned to 26.1.3 (26.2.6 release-msvc ships without OpenGL:
REM      no opengl32.dll / libgallium_wgl.dll, upstream known issue)
REM
REM  v1.3 (vs v1.2):
REM    + Render mode selector: d3d12 (GPU via D3D12, default) / llvmpipe (CPU)
REM    + Env-var set/remove now clears keys from both modes (no stale
REM      LIBGL_ALWAYS_SOFTWARE forcing software rendering)
REM
REM  v1.2 (vs v1.1):
REM    + Added one-click Restore (undo deployed DLLs / .exe.local / env vars)
REM    + Fixed missing graw.dll in the pre-deploy backup list
REM
REM  v1.1 (vs v1.0):
REM    + Auto-add C:\Mesa + TempDir to Defender ExclusionPath
REM    + Try to disable real-time protection during install
REM    + Auto-restore RTP when done
REM    + Tolerates Tamper Protection (falls back to exclusions only)
REM
REM  Workflow (all GUI-driven):
REM    0. (NEW) Prep Windows Defender (exclusion + RTP off)
REM    1. Auto-download 7zr.exe (if missing)
REM    2. Auto-download pal1000 Mesa msvc latest (~30-80 MB)
REM    3. Extract to C:\Mesa
REM    4. Auto-detect NC/NCSOFT game folders
REM    5. Deploy Mesa DLLs + create .exe.local in each game
REM    6. Set system-wide Mesa env vars (Machine level)
REM    7. Restore Defender RTP
REM    8. Optional: restart explorer.exe to apply env vars
REM
REM  One-click usage: open as Admin, click "OneClick" button.
REM ============================================================
title Mesa OneClick v1.4 - GUI installer for Mesa OpenGL (d3d12 / llvmpipe)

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
set "PS1_DIR=%TEMP%\Mesa_OneClick_v1.4_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\Mesa_OneClick_v1.4.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" (
    echo [X] Failed to extract the PowerShell part to the TEMP folder.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%PS1%"
rem --- safety net: if the tool was killed or crashed, turn Defender protection back on.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -RestoreDefender
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
exit /b %RC%

#:PS1_FILE Mesa_OneClick_v1.4.ps1
# =========================================================
#  Mesa_OneClick_v1.4.ps1
#
#  GUI 一鍵部署工具:
#    0. (v1.1 新增) 自動把 C:\Mesa + TempDir 加進 Defender 排除
#       並嘗試暫時關掉即時防護(Tamper Protection 擋住也沒關係,
#       排除路徑就夠用)
#    1. 自動下載 7zr.exe (如果缺)
#    2. 自動下載 pal1000 Mesa msvc 最新版
#    3. 解壓到 C:\Mesa
#    4. 掃描 NCSOFT 等遊戲資料夾
#    5. 部署 Mesa DLL + 建 .exe.local
#    6. 設系統環境變數 (Purple 啟動的 LC.exe 才繼承到)
#    7. 還原 Defender 即時防護
#    8. (v1.2 新增) 一鍵還原:把部署過 Mesa 的遊戲復原(還原/刪除 DLL、
#       刪 .exe.local)+ 移除 5 個系統環境變數,C:\Mesa 本體不動
#
#  v1.4 (vs v1.3):
#    + Mesa 版本固定 26.1.3,不再抓 GitHub「最新版」。
#      原因:26.2.6 的 release-msvc 是壞版(官方 Known issue:d3d12 影片加速
#      讓 MSVC 編譯回歸,OpenGL 整組沒產出,x64\ 裡沒有 opengl32.dll /
#      libgallium_wgl.dll),抓最新版會在「解壓後找不到 x64\opengl32.dll」中止。
#      26.1.3 已實測 x64/x86 都有 OpenGL。要換版本只改 $script:MesaVer 等三行。
#
#  v1.3 (vs v1.2):
#    + 渲染模式選擇:d3d12(OpenGL→D3D12,GPU-PV 有加速,預設)
#      / llvmpipe(純 CPU 軟渲染保底)
#    + 設定/移除環境變數會清掉兩種模式的所有鍵,避免切換模式後
#      殘留 LIBGL_ALWAYS_SOFTWARE=1 強制軟渲染
#
#  v1.2 (vs v1.1):
#    + 新增「一鍵還原」按鈕
#    + 修正備份清單漏列 graw.dll(還原判斷用得到)
#
#  使用情境:
#    GPU-PV partition 在 Win10 + Blackwell GPU 環境壞掉,
#    用 Mesa llvmpipe CPU 軟體 OpenGL 繞道。
#
#  電腦小白只要雙擊 .bat 然後按一個按鈕就好。
# =========================================================
# -RestoreDefender:不開視窗,只還原上次沒還原的 Defender 設定(.bat 收尾用)
param([switch]$RestoreDefender)

$ErrorActionPreference = 'Stop'

# UTF-8 console
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# =========================================================
#  全域設定
# =========================================================
$script:MesaDir       = 'C:\Mesa'
$script:TempDir       = Join-Path $env:TEMP 'Mesa_OneClick'
$script:Sevenzr       = Join-Path $script:TempDir '7zr.exe'
# 固定版本 + 官方 GitHub 發行頁公布的 SHA-256(換版本時兩個要一起改)
$script:SevenzrURL    = 'https://github.com/ip7z/7zip/releases/download/26.06/7zr.exe'
$script:SevenzrHash   = 'e80db2dad715a6c5adabe292d31ed54e11f4e9b99ca349827b50573b175891bc'
# v1.4:版本固定(不查 GitHub latest;26.2.6 msvc 沒有 OpenGL,見檔頭)
# 大小是 GitHub asset.size 實數,下載/快取驗證照舊用 ±5% 容差
$script:MesaVer       = '26.1.3'
$script:MesaURL       = 'https://github.com/pal1000/mesa-dist-win/releases/download/26.1.3/mesa3d-26.1.3-release-msvc.7z'
$script:MesaSize      = [long]68976104
$script:MesaHash      = '6dd431f4620cea73970b13e3ffa94f721f2a3924306b8a4283c97648cdb6eb9c'
# 先解壓到這裡,確認沒問題才換成 C:\Mesa
$script:MesaNewDir    = 'C:\Mesa_new_' + (Get-Date -Format 'yyyyMMdd_HHmmss')
# 兩種渲染模式的環境變數組合:
#   llvmpipe = 純 CPU 軟體渲染(最相容但很卡)
#   d3d12    = OpenGL 翻譯成 D3D12 交給 GPU-PV 顯卡跑(有 GPU 加速,優先試這個)
# 注意:d3d12 模式絕不能留 LIBGL_ALWAYS_SOFTWARE=1,否則會強制回軟渲染
$script:EnvVarsByMode = @{
    'llvmpipe' = [ordered]@{
        'GALLIUM_DRIVER'              = 'llvmpipe'
        'MESA_LOADER_DRIVER_OVERRIDE' = 'llvmpipe'
        'LIBGL_ALWAYS_SOFTWARE'       = '1'
        'MESA_GL_VERSION_OVERRIDE'    = '4.5'
        'MESA_GLSL_VERSION_OVERRIDE'  = '450'
    }
    'd3d12' = [ordered]@{
        'GALLIUM_DRIVER'              = 'd3d12'
        'MESA_LOADER_DRIVER_OVERRIDE' = 'd3d12'
        # 2026-07-19 實測:d3d12 後端 compat profile 報的版本太保守,
        # 天堂 Classic 跳 GLFW #65543;硬拉到 4.5COMPAT 後可正常開遊戲
        'MESA_GL_VERSION_OVERRIDE'    = '4.5COMPAT'
        'MESA_GLSL_VERSION_OVERRIDE'  = '450'
    }
}
# 移除/清場時要清掉「兩種模式用過的所有鍵」,避免切換模式殘留舊值
$script:AllMesaEnvKeys = @(
    'GALLIUM_DRIVER','MESA_LOADER_DRIVER_OVERRIDE','LIBGL_ALWAYS_SOFTWARE',
    'MESA_GL_VERSION_OVERRIDE','MESA_GLSL_VERSION_OVERRIDE'
)

function Get-SelectedMode {
    if ($radD3d12.Checked) { return 'd3d12' } else { return 'llvmpipe' }
}

# 我們動過的 Defender 設定記在登錄檔(當機也還在),還原確認成功才清掉
$script:DefKey = 'HKLM:\SOFTWARE\Mesa_OneClick'

if (-not (Test-Path $script:TempDir)) {
    New-Item -Path $script:TempDir -ItemType Directory -Force | Out-Null
}

# =========================================================
#  Helper - PE 架構偵測
# =========================================================
function Get-ExeArch {
    param([string]$Path)
    try {
        $fs = [System.IO.File]::OpenRead($Path)
        $br = New-Object System.IO.BinaryReader($fs)
        try {
            $fs.Position = 0x3C
            $peOffset = $br.ReadInt32()
            if ($peOffset -lt 0 -or $peOffset -gt $fs.Length - 6) { return 'Unknown' }
            $fs.Position = $peOffset
            if ($br.ReadUInt32() -ne 0x4550) { return 'Unknown' }
            switch ($br.ReadUInt16()) {
                0x014c  { return 'x86' }
                0x8664  { return 'x64' }
                0xAA64  { return 'arm64' }
                default { return 'Unknown' }
            }
        } finally { $br.Close(); $fs.Close() }
    } catch { return 'Error' }
}

# =========================================================
#  Helper - Windows Defender 處理 (v1.1 新增)
# =========================================================
function Get-DefenderInfo {
    try {
        $s = Get-MpComputerStatus -ErrorAction Stop
        return @{
            Available        = $true
            RTPEnabled       = [bool]$s.RealTimeProtectionEnabled
            TamperProtected  = [bool]$s.IsTamperProtected
            AntivirusEnabled = [bool]$s.AntivirusEnabled
            Passive          = ($s.AMRunningMode -eq 'Passive')
        }
    } catch {
        return @{ Available = $false; RTPEnabled = $false; TamperProtected = $false }
    }
}

function Set-DefenderRecord {
    param([string]$Name, $Value, [string]$Type)
    if (-not (Test-Path $script:DefKey)) { New-Item -Path $script:DefKey -Force -ErrorAction Stop | Out-Null }
    New-ItemProperty -Path $script:DefKey -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
}

function Add-DefenderExclusions {
    param([string[]]$Paths)
    try {
        $cur = (Get-MpPreference -ErrorAction Stop).ExclusionPath
    } catch {
        Log "  ! 讀不到 Defender 排除清單: $($_.Exception.Message)" '!'
        return
    }
    foreach ($p in $Paths) {
        if ($cur -contains $p) {
            Log "  排除路徑已存在: $p"
            continue
        }
        try {
            # 先記下來再加,收尾時才知道哪些是我們加的
            $rec = @((Get-ItemProperty $script:DefKey -ErrorAction SilentlyContinue).Exclusions | Where-Object { $_ })
            Set-DefenderRecord 'Exclusions' ([string[]](@($rec) + $p | Select-Object -Unique)) 'MultiString'
            Add-MpPreference -ExclusionPath $p -ErrorAction Stop
            Log "  + 加入排除路徑: $p" '+'
        } catch {
            Log "  ! 加入排除失敗 ($p): $($_.Exception.Message)" '!'
        }
    }
}

function Prep-DefenderForInstall {
    Log '--- [Step 0] 處理 Windows Defender ---'
    $info = Get-DefenderInfo
    if (-not $info.Available) {
        Log '  Defender 沒在跑(可能用第三方防毒),跳過'
        return
    }
    if ($info.Passive) {
        Log '  Defender 在 Passive 模式(有別的防毒當主防護)' '!'
    }
    if ($info.TamperProtected) {
        Log '  防竄改保護開啟 → 即時防護無法用指令關閉,只能靠排除路徑' '!'
    }

    # 不管 Tamper 如何,先把 C:\Mesa + TempDir 加進排除路徑
    Add-DefenderExclusions -Paths @($script:MesaDir, $script:MesaNewDir, $script:TempDir)

    # 試著關 RTP(Tamper 擋住會失敗,但已經有排除路徑當保險了)
    if ($info.RTPEnabled -and -not $info.TamperProtected) {
        try {
            # 先記錄再關:就算狀態來不及更新或中途當掉,結束時都會還原
            Set-DefenderRecord 'RTPOff' 1 'DWord'
            Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop
            Start-Sleep -Milliseconds 800
            $after = Get-DefenderInfo
            if (-not $after.RTPEnabled) {
                Log '  ✓ 即時防護已暫時關閉' '+'
            } else {
                Log '  ✗ 關閉指令送出後即時防護仍開著,改靠排除路徑' '!'
            }
        } catch {
            Log "  ✗ 關閉即時防護失敗: $($_.Exception.Message),改靠排除路徑" '!'
        }
    } elseif ($info.RTPEnabled) {
        Log '  即時防護開著但有 Tamper Protection,跳過關閉(已加排除路徑)'
    } else {
        Log '  即時防護原本就是關的,不用處理'
    }
}

function Restore-DefenderAfterInstall {
    # 沒有紀錄 = 沒動過或已還原。確認還原成功才清紀錄,失敗的下次會再試
    param([switch]$Quiet)
    $rec = Get-ItemProperty $script:DefKey -ErrorAction SilentlyContinue
    if (-not $rec) { return $true }
    Log '--- 還原 Windows Defender 設定 ---'
    $bad = @()
    if ($rec.RTPOff) {
        $on = $false
        try {
            Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
            for ($i = 0; $i -lt 10 -and -not $on; $i++) {
                Start-Sleep -Milliseconds 800
                $on = (Get-DefenderInfo).RTPEnabled
            }
            if ($on) { Remove-ItemProperty $script:DefKey -Name 'RTPOff' -ErrorAction Stop }
        } catch { Log "  ✗ 恢復失敗: $($_.Exception.Message)" 'X' }
        if ($on) { Log '  ✓ 即時防護已恢復' '+' }
        else { $bad += '即時防護目前仍是關閉的!請到「Windows 安全性 → 病毒與威脅防護 → 管理設定」手動開啟' }
    }
    $left = @()
    foreach ($p in @($rec.Exclusions | Where-Object { $_ })) {
        try {
            Remove-MpPreference -ExclusionPath $p -ErrorAction Stop
            if ((Get-MpPreference -ErrorAction Stop).ExclusionPath -contains $p) { throw '排除清單裡還看得到' }
            Log "  - 移除排除路徑: $p" '+'
        } catch {
            Log "  ✗ 移除排除失敗 ($p): $($_.Exception.Message)" 'X'
            $left += $p
        }
    }
    if ($rec.Exclusions) {
        # 只留沒移除成功的
        if ($left.Count -gt 0) { Set-DefenderRecord 'Exclusions' ([string[]]$left) 'MultiString' }
        else { Remove-ItemProperty $script:DefKey -Name 'Exclusions' -ErrorAction SilentlyContinue }
    }
    if ($left.Count -gt 0) { $bad += ('這些資料夾仍被 Defender 排除、不會掃描: ' + ($left -join ', ')) }
    if ($bad.Count -eq 0) {
        Remove-Item $script:DefKey -Force -ErrorAction SilentlyContinue
        return $true
    }
    foreach ($b in $bad) { Log "  ! $b" 'X' }
    if (-not $Quiet) {
        [System.Windows.Forms.MessageBox]::Show(($bad -join "`n`n"), 'Defender 沒有完全還原', 'OK', 'Warning') | Out-Null
    }
    return $false
}

if ($RestoreDefender) {
    function Log { param([string]$Msg, [string]$Level = 'INFO') Write-Host "[$Level] $Msg" }
    if (Restore-DefenderAfterInstall) { exit 0 } else { exit 1 }
}

# =========================================================
#  GUI 元件
# =========================================================
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Mesa OpenGL 一鍵部署工具 v1.4 (支援 d3d12 GPU 模式,Mesa 固定 26.1.3)'
$form.Size = New-Object System.Drawing.Size(760, 790)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.Font = New-Object System.Drawing.Font('Microsoft JhengHei', 9)

# --- 標題 ---
$titleLabel = New-Object System.Windows.Forms.Label
$titleLabel.Text = 'Mesa 軟體 OpenGL 部署 - 修復 NCSOFT 遊戲 OpenGL 問題'
$titleLabel.Location = New-Object System.Drawing.Point(15, 10)
$titleLabel.Size = New-Object System.Drawing.Size(720, 30)
$titleLabel.Font = New-Object System.Drawing.Font('Microsoft JhengHei', 13, [System.Drawing.FontStyle]::Bold)
$titleLabel.ForeColor = [System.Drawing.Color]::FromArgb(40, 80, 140)
$form.Controls.Add($titleLabel)

$subLabel = New-Object System.Windows.Forms.Label
$subLabel.Text = '當 VM 內 NVIDIA partition 死掉時 (GLFW Error #65542),用 CPU 軟體渲染繞道'
$subLabel.Location = New-Object System.Drawing.Point(15, 40)
$subLabel.Size = New-Object System.Drawing.Size(720, 20)
$subLabel.ForeColor = [System.Drawing.Color]::Gray
$form.Controls.Add($subLabel)

# --- Group 1: Mesa 狀態 ---
$grpMesa = New-Object System.Windows.Forms.GroupBox
$grpMesa.Text = ' Step 1. Mesa 軟體 OpenGL '
$grpMesa.Location = New-Object System.Drawing.Point(15, 70)
$grpMesa.Size = New-Object System.Drawing.Size(720, 80)
$form.Controls.Add($grpMesa)

$lblMesaStatus = New-Object System.Windows.Forms.Label
$lblMesaStatus.Text = '狀態: 檢查中...'
$lblMesaStatus.Location = New-Object System.Drawing.Point(15, 25)
$lblMesaStatus.Size = New-Object System.Drawing.Size(560, 20)
$grpMesa.Controls.Add($lblMesaStatus)

$lblMesaPath = New-Object System.Windows.Forms.Label
$lblMesaPath.Text = '位置: C:\Mesa'
$lblMesaPath.Location = New-Object System.Drawing.Point(15, 47)
$lblMesaPath.Size = New-Object System.Drawing.Size(560, 20)
$lblMesaPath.ForeColor = [System.Drawing.Color]::Gray
$grpMesa.Controls.Add($lblMesaPath)

$btnDownloadMesa = New-Object System.Windows.Forms.Button
$btnDownloadMesa.Text = '下載 Mesa'
$btnDownloadMesa.Location = New-Object System.Drawing.Point(600, 28)
$btnDownloadMesa.Size = New-Object System.Drawing.Size(100, 32)
$grpMesa.Controls.Add($btnDownloadMesa)

# --- Group 2: 遊戲清單 ---
$grpGames = New-Object System.Windows.Forms.GroupBox
$grpGames.Text = ' Step 2. 選擇要部署 Mesa 的遊戲 '
$grpGames.Location = New-Object System.Drawing.Point(15, 160)
$grpGames.Size = New-Object System.Drawing.Size(720, 200)
$form.Controls.Add($grpGames)

$lstGames = New-Object System.Windows.Forms.CheckedListBox
$lstGames.Location = New-Object System.Drawing.Point(15, 25)
$lstGames.Size = New-Object System.Drawing.Size(580, 160)
$lstGames.CheckOnClick = $true
$grpGames.Controls.Add($lstGames)

$btnScan = New-Object System.Windows.Forms.Button
$btnScan.Text = '重新掃描'
$btnScan.Location = New-Object System.Drawing.Point(600, 25)
$btnScan.Size = New-Object System.Drawing.Size(100, 32)
$grpGames.Controls.Add($btnScan)

$btnSelectAll = New-Object System.Windows.Forms.Button
$btnSelectAll.Text = '全選'
$btnSelectAll.Location = New-Object System.Drawing.Point(600, 65)
$btnSelectAll.Size = New-Object System.Drawing.Size(100, 28)
$grpGames.Controls.Add($btnSelectAll)

$btnAddCustom = New-Object System.Windows.Forms.Button
$btnAddCustom.Text = '手動加入...'
$btnAddCustom.Location = New-Object System.Drawing.Point(600, 100)
$btnAddCustom.Size = New-Object System.Drawing.Size(100, 28)
$grpGames.Controls.Add($btnAddCustom)

# --- Group 3: 動作 ---
$grpAct = New-Object System.Windows.Forms.GroupBox
$grpAct.Text = ' Step 3. 一鍵執行 '
$grpAct.Location = New-Object System.Drawing.Point(15, 370)
$grpAct.Size = New-Object System.Drawing.Size(720, 186)
$form.Controls.Add($grpAct)

# 渲染模式選擇(d3d12 = GPU 加速,GPU-PV 環境優先;llvmpipe = 純 CPU 保底)
$lblMode = New-Object System.Windows.Forms.Label
$lblMode.Text = '渲染模式:'
$lblMode.Location = New-Object System.Drawing.Point(15, 46)
$lblMode.Size = New-Object System.Drawing.Size(70, 20)
$grpAct.Controls.Add($lblMode)

$radD3d12 = New-Object System.Windows.Forms.RadioButton
$radD3d12.Text = 'd3d12 (GPU 加速,翻譯成 D3D12,GPU-PV 優先試這個)'
$radD3d12.Location = New-Object System.Drawing.Point(90, 44)
$radD3d12.Size = New-Object System.Drawing.Size(360, 22)
$radD3d12.Checked = $true
$grpAct.Controls.Add($radD3d12)

$radLlvmpipe = New-Object System.Windows.Forms.RadioButton
$radLlvmpipe.Text = 'llvmpipe (純 CPU,很卡但最相容)'
$radLlvmpipe.Location = New-Object System.Drawing.Point(455, 44)
$radLlvmpipe.Size = New-Object System.Drawing.Size(250, 22)
$grpAct.Controls.Add($radLlvmpipe)

# v1.1 新增:Defender 處理 checkbox
$chkAutoDefender = New-Object System.Windows.Forms.CheckBox
$chkAutoDefender.Text = '安裝前自動加 C:\Mesa 排除 + 嘗試暫關即時防護(Tamper 擋住也 OK,排除路徑能擋)'
$chkAutoDefender.Location = New-Object System.Drawing.Point(15, 22)
$chkAutoDefender.Size = New-Object System.Drawing.Size(700, 22)
$chkAutoDefender.Checked = $true
$grpAct.Controls.Add($chkAutoDefender)

$btnOneClick = New-Object System.Windows.Forms.Button
$btnOneClick.Text = '一鍵全自動 (下載 + 部署 + 設環境變數)'
$btnOneClick.Location = New-Object System.Drawing.Point(15, 76)
$btnOneClick.Size = New-Object System.Drawing.Size(380, 50)
$btnOneClick.Font = New-Object System.Drawing.Font('Microsoft JhengHei', 11, [System.Drawing.FontStyle]::Bold)
$btnOneClick.BackColor = [System.Drawing.Color]::FromArgb(40, 130, 60)
$btnOneClick.ForeColor = [System.Drawing.Color]::White
$btnOneClick.FlatStyle = 'Flat'
$grpAct.Controls.Add($btnOneClick)

$btnDeployOnly = New-Object System.Windows.Forms.Button
$btnDeployOnly.Text = '只部署 (Mesa 已下載)'
$btnDeployOnly.Location = New-Object System.Drawing.Point(410, 76)
$btnDeployOnly.Size = New-Object System.Drawing.Size(150, 24)
$grpAct.Controls.Add($btnDeployOnly)

$btnSetEnv = New-Object System.Windows.Forms.Button
$btnSetEnv.Text = '只設環境變數'
$btnSetEnv.Location = New-Object System.Drawing.Point(410, 102)
$btnSetEnv.Size = New-Object System.Drawing.Size(150, 24)
$grpAct.Controls.Add($btnSetEnv)

$btnRemoveEnv = New-Object System.Windows.Forms.Button
$btnRemoveEnv.Text = '移除環境變數'
$btnRemoveEnv.Location = New-Object System.Drawing.Point(570, 102)
$btnRemoveEnv.Size = New-Object System.Drawing.Size(130, 24)
$grpAct.Controls.Add($btnRemoveEnv)

$btnVerify = New-Object System.Windows.Forms.Button
$btnVerify.Text = '驗證 (LC.exe 在跑時點)'
$btnVerify.Location = New-Object System.Drawing.Point(570, 76)
$btnVerify.Size = New-Object System.Drawing.Size(130, 24)
$grpAct.Controls.Add($btnVerify)

$btnRestore = New-Object System.Windows.Forms.Button
$btnRestore.Text = '一鍵還原 (移除 Mesa + 環境變數)'
$btnRestore.Location = New-Object System.Drawing.Point(15, 130)
$btnRestore.Size = New-Object System.Drawing.Size(700, 28)
$btnRestore.Font = New-Object System.Drawing.Font('Microsoft JhengHei', 9, [System.Drawing.FontStyle]::Bold)
$btnRestore.BackColor = [System.Drawing.Color]::FromArgb(170, 60, 40)
$btnRestore.ForeColor = [System.Drawing.Color]::White
$btnRestore.FlatStyle = 'Flat'
$grpAct.Controls.Add($btnRestore)

# --- 進度條 ---
$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location = New-Object System.Drawing.Point(15, 566)
$progressBar.Size = New-Object System.Drawing.Size(720, 18)
$progressBar.Style = 'Continuous'
$form.Controls.Add($progressBar)

# --- Log 區 ---
$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Text = '日誌:'
$lblLog.Location = New-Object System.Drawing.Point(15, 591)
$lblLog.Size = New-Object System.Drawing.Size(100, 18)
$form.Controls.Add($lblLog)

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point(15, 611)
$txtLog.Size = New-Object System.Drawing.Size(720, 110)
$txtLog.Multiline = $true
$txtLog.ScrollBars = 'Vertical'
$txtLog.ReadOnly = $true
$txtLog.BackColor = [System.Drawing.Color]::Black
$txtLog.ForeColor = [System.Drawing.Color]::LightGreen
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 9)
$form.Controls.Add($txtLog)

# --- 關閉 ---
$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = '關閉'
$btnClose.Location = New-Object System.Drawing.Point(660, 726)
$btnClose.Size = New-Object System.Drawing.Size(75, 24)
$btnClose.Add_Click({ $form.Close() })
$form.Controls.Add($btnClose)

# =========================================================
#  Log 函式
# =========================================================
function Log {
    param([string]$Msg, [string]$Level = 'INFO')
    $stamp = Get-Date -Format 'HH:mm:ss'
    $line = "[$stamp][$Level] $Msg"
    $txtLog.AppendText($line + "`r`n")
    $txtLog.SelectionStart = $txtLog.Text.Length
    $txtLog.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-Progress {
    param([int]$Value)
    $progressBar.Value = [Math]::Min(100, [Math]::Max(0, $Value))
    [System.Windows.Forms.Application]::DoEvents()
}

# =========================================================
#  業務邏輯
# =========================================================

function Update-MesaStatus {
    $x64 = Test-Path (Join-Path $script:MesaDir 'x64\opengl32.dll')
    $x86 = Test-Path (Join-Path $script:MesaDir 'x86\opengl32.dll')
    if ($x64 -or $x86) {
        $lblMesaStatus.Text = '狀態: ✓ Mesa 已就緒 (x64:' + $x64 + ', x86:' + $x86 + ')'
        $lblMesaStatus.ForeColor = [System.Drawing.Color]::Green
        return $true
    } else {
        $lblMesaStatus.Text = '狀態: ✗ Mesa 尚未下載'
        $lblMesaStatus.ForeColor = [System.Drawing.Color]::Red
        return $false
    }
}

function Download-File {
    param([string]$URL, [string]$Dest)
    Log "下載: $URL"
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', 'Mozilla/5.0 Mesa_OneClick')
    try {
        $wc.DownloadFile($URL, $Dest)
        $sz = (Get-Item $Dest).Length
        Log ("已下載 {0:N2} MB -> {1}" -f ($sz / 1MB), $Dest) '+'
        return $true
    } catch {
        Log "下載失敗: $($_.Exception.Message)" 'X'
        return $false
    } finally {
        $wc.Dispose()
    }
}

# 驗證壓縮檔大小是否合理。
# - 若有 ExpectedSize(GitHub API 回報的 asset.size),允許 ±5% 偏差
# - 若沒有(走 fallback URL),用 MinBytes 門檻擋掉明顯的半截檔
function Test-ArchiveSize {
    param(
        [Parameter(Mandatory)][string]$Path,
        [long]$ExpectedSize = 0,
        [long]$MinBytes = 10MB,
        [string]$ExpectedHash
    )
    if (-not (Test-Path $Path)) {
        return @{ OK = $false; Reason = '檔案不存在'; ActualSize = 0 }
    }
    $actual = (Get-Item $Path).Length
    if ($actual -lt $MinBytes) {
        $reason = "檔案太小: {0:N2} MB (門檻 {1:N0} MB),極可能是半截下載 / 被防毒攔截" -f ($actual / 1MB), ($MinBytes / 1MB)
        return @{ OK = $false; Reason = $reason; ActualSize = $actual }
    }
    if ($ExpectedSize -gt 0) {
        $tolerance = [long]($ExpectedSize * 0.05)
        $diff = [math]::Abs($actual - $ExpectedSize)
        if ($diff -gt $tolerance) {
            $reason = "檔案大小與預期不符: 實際 {0:N2} MB / 預期 {1:N2} MB (差距 > 5%)" -f ($actual / 1MB), ($ExpectedSize / 1MB)
            return @{ OK = $false; Reason = $reason; ActualSize = $actual }
        }
    }
    if ($ExpectedHash -and (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $ExpectedHash) {
        return @{ OK = $false; Reason = 'SHA-256 與官方公布的不符,檔案可能被換過或損壞'; ActualSize = $actual }
    }
    return @{ OK = $true; Reason = $null; ActualSize = $actual }
}

function Ensure-7zr {
    if (Test-Path $script:Sevenzr) {
        # 系統裝的 7-Zip 在 Program Files,不用驗;暫存的 7zr.exe 任何程式都能換掉,一定要驗
        if ($script:Sevenzr -like 'C:\Program Files*') { return $true }
        $chk = Test-ArchiveSize -Path $script:Sevenzr -MinBytes 1 -ExpectedHash $script:SevenzrHash
        if ($chk.OK) {
            Log '7zr.exe 已存在且驗證通過'
            return $true
        }
        Log "暫存的 7zr.exe 不能用: $($chk.Reason),刪除後重新下載" '!'
        Remove-Item $script:Sevenzr -Force
    }
    # 也檢查系統有沒有裝 7-Zip
    $sysSevenZ = @(
        'C:\Program Files\7-Zip\7z.exe',
        'C:\Program Files (x86)\7-Zip\7z.exe'
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($sysSevenZ) {
        $script:Sevenzr = $sysSevenZ
        Log "找到系統 7-Zip: $sysSevenZ"
        return $true
    }
    Log '下載 7zr.exe (約 600KB)...'
    if (-not (Download-File $script:SevenzrURL $script:Sevenzr)) { return $false }
    $chk = Test-ArchiveSize -Path $script:Sevenzr -MinBytes 1 -ExpectedHash $script:SevenzrHash
    if ($chk.OK) { return $true }
    Log "下載的 7zr.exe 驗證失敗: $($chk.Reason)" 'X'
    Remove-Item $script:Sevenzr -Force -ErrorAction SilentlyContinue
    return $false
}

function Get-MesaURL {
    $name = "mesa3d-$($script:MesaVer)-release-msvc.7z"
    Log ("使用固定版本: $name ({0:N2} MB)" -f ($script:MesaSize / 1MB)) '+'
    return @{ URL = $script:MesaURL; Name = $name; Size = $script:MesaSize }
}

function Do-DownloadMesa {
    Set-Progress 5
    if (-not (Ensure-7zr)) { Log '7zr 取得失敗,中止' 'X'; return $false }
    Set-Progress 15

    $info = Get-MesaURL
    $archive = Join-Path $script:TempDir $info.Name
    Set-Progress 20

    if (Test-Path $archive) {
        $chk = Test-ArchiveSize -Path $archive -ExpectedSize $info.Size -ExpectedHash $script:MesaHash
        if ($chk.OK) {
            Log ("壓縮檔已存在且驗證通過 ({0:N2} MB),跳過下載" -f ($chk.ActualSize / 1MB))
        } else {
            Log "快取的壓縮檔有問題: $($chk.Reason)" '!'
            Log '刪除壞檔後重新下載...'
            Remove-Item $archive -Force -ErrorAction SilentlyContinue
        }
    }
    if (-not (Test-Path $archive)) {
        Log "下載 $($info.Name) (約 30~80 MB,請耐心等候)..."
        if (-not (Download-File $info.URL $archive)) { return $false }
        # 下載完再驗一次,擋住「下載階段沒爆但檔案不完整」的情況
        # (例如 Defender 一邊下載一邊把內容挖空、或 Cloudflare 中斷)
        $chk = Test-ArchiveSize -Path $archive -ExpectedSize $info.Size -ExpectedHash $script:MesaHash
        if (-not $chk.OK) {
            Log "下載完成但檔案異常: $($chk.Reason)" 'X'
            Log '可能原因: 即時防護攔截 / 網路被切斷 / 磁碟空間不足' 'X'
            Remove-Item $archive -Force -ErrorAction SilentlyContinue
            return $false
        }
        Log ("下載驗證通過 ({0:N2} MB)" -f ($chk.ActualSize / 1MB)) '+'
    }
    Set-Progress 60

    # 先解壓到新資料夾,成功才換掉 C:\Mesa
    $new = $script:MesaNewDir
    if (Test-Path $new) { Remove-Item $new -Recurse -Force }
    New-Item -Path $new -ItemType Directory -Force | Out-Null
    Set-Progress 65

    Log "解壓 $($info.Name) -> $new ..."
    $args = @('x', ('"' + $archive + '"'), "-o$new", '-y')
    # 把 stdout / stderr 都導到檔案,解壓失敗時撈出來印
    # 7zr 的錯誤訊息通常寫到 stdout(不是 stderr),所以兩個都要抓
    $stdoutFile = Join-Path $script:TempDir '7zr_stdout.log'
    $stderrFile = Join-Path $script:TempDir '7zr_stderr.log'
    $p = Start-Process -FilePath $script:Sevenzr -ArgumentList $args -Wait -NoNewWindow -PassThru `
            -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    if ($p.ExitCode -ne 0) {
        Log "解壓失敗 (exit code = $($p.ExitCode))" 'X'
        foreach ($pair in @(@{File = $stdoutFile; Label = 'stdout'}, @{File = $stderrFile; Label = 'stderr'})) {
            if (Test-Path $pair.File) {
                $raw = Get-Content $pair.File -Raw -ErrorAction SilentlyContinue
                if ($raw -and $raw.Trim()) {
                    $lines = $raw -split "`r?`n" | Where-Object { $_ }
                    # 優先列出含關鍵錯誤字眼的行;若沒有就 fallback 顯示最後 10 行
                    $errLines = $lines | Where-Object { $_ -match 'Error|ERROR|Cannot|cannot|crc|CRC|Wrong|wrong|not enough|denied|Denied' }
                    $show = if ($errLines) { $errLines } else { $lines | Select-Object -Last 10 }
                    Log "  7zr $($pair.Label):" 'X'
                    $show | ForEach-Object { Log "    $_" 'X' }
                }
            }
        }
        Log '常見原因: .7z 檔損壞 / Defender 解壓途中攔 DLL / 磁碟空間 / 沒有寫入權限' 'X'
        Log '原本的 C:\Mesa 沒有變動' 'X'
        Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    Set-Progress 90

    # 有些 7z 解壓後會有一層子資料夾 mesa3d-XX.X.X\,要扁平化
    $sub = Get-ChildItem $new -Directory -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -like 'mesa3d-*' -or $_.Name -like 'mesa-dist*' } |
           Select-Object -First 1
    if ($sub) {
        Log "扁平化子資料夾 $($sub.Name)..."
        Get-ChildItem $sub.FullName -Force | Move-Item -Destination $new -Force
        Remove-Item $sub.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }

    if (-not (Test-Path (Join-Path $new 'x64\opengl32.dll'))) {
        Log "解壓後找不到 x64\opengl32.dll,可能壓縮檔結構不對。原本的 C:\Mesa 沒有變動" 'X'
        Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }

    $oldDir = $null
    try {
        if (Test-Path $script:MesaDir) {
            $bak = $script:MesaDir + '_old_' + (Get-Date -Format 'yyyyMMdd_HHmmss')
            Rename-Item $script:MesaDir (Split-Path $bak -Leaf) -ErrorAction Stop
            $oldDir = $bak
        }
        Rename-Item $new (Split-Path $script:MesaDir -Leaf) -ErrorAction Stop
    } catch {
        Log "無法換上新的 C:\Mesa: $($_.Exception.Message)" 'X'
        if ($oldDir) { Rename-Item $oldDir (Split-Path $script:MesaDir -Leaf) }
        Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }
    if ($oldDir) { Log "原本的 C:\Mesa 已改名為 $oldDir,確認不需要後可自行刪除" '!' }
    Set-Progress 100
    Log "Mesa 部署完成: $($script:MesaDir)" '+'
    Update-MesaStatus | Out-Null
    return $true
}

function Scan-Games {
    $lstGames.Items.Clear()
    Log '掃描遊戲資料夾...'

    $roots = @()
    $pf86 = ${env:ProgramFiles(x86)}
    if (-not $pf86) { $pf86 = 'C:\Program Files (x86)' }

    foreach ($parent in @($pf86, 'C:\Program Files', 'D:\Games', 'E:\Games', 'D:\', 'E:\')) {
        if (-not (Test-Path $parent)) { continue }
        foreach ($nc in @('NC','NCSOFT','NCWest','NC West')) {
            $p = Join-Path $parent $nc
            if (Test-Path $p) {
                Get-ChildItem $p -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                    $roots += $_.FullName
                }
            }
        }
    }

    # 加入有 OpenGL 但 partition 死的常見遊戲(可手動加進來)
    # 例如 Minecraft launcher 之類

    # 去重
    $roots = $roots | Sort-Object -Unique

    if ($roots.Count -eq 0) {
        Log '未找到 NC/NCSOFT 系列遊戲。請按「手動加入」' '!'
    }

    foreach ($r in $roots) {
        $exeCount = (Get-ChildItem $r -Filter '*.exe' -File -ErrorAction SilentlyContinue).Count
        $label = "$r  ($exeCount 個 .exe)"
        $lstGames.Items.Add($label, $true) | Out-Null
    }
    Log ("找到 $($roots.Count) 個遊戲資料夾") '+'
}

function Get-SelectedGames {
    $list = @()
    for ($i = 0; $i -lt $lstGames.Items.Count; $i++) {
        if ($lstGames.GetItemChecked($i)) {
            $txt = $lstGames.Items[$i]
            # 拆掉 "  (X 個 .exe)" 後綴
            $path = $txt -replace '\s+\(\d+ 個 \.exe\)\s*$', ''
            $list += $path.Trim()
        }
    }
    return $list
}

function Deploy-Mesa-To {
    param([string]$GameFolder, [string]$Arch = 'auto')

    Log "部署到: $GameFolder"

    # 掃 .exe + 偵測架構
    $exes = Get-ChildItem $GameFolder -Filter '*.exe' -File -ErrorAction SilentlyContinue
    if ($exes.Count -eq 0) {
        Log "  $GameFolder 沒有 .exe,跳過" '!'
        return
    }
    $x86Count = 0; $x64Count = 0
    foreach ($e in $exes) {
        $a = Get-ExeArch $e.FullName
        if ($a -eq 'x86') { $x86Count++ }
        elseif ($a -eq 'x64') { $x64Count++ }
    }
    if ($Arch -eq 'auto') {
        if ($x64Count -ge $x86Count) { $Arch = 'x64' } else { $Arch = 'x86' }
    }
    Log "  架構: $Arch  (x86 exe: $x86Count, x64 exe: $x64Count)"

    $srcDir = Join-Path $script:MesaDir $Arch
    if (-not (Test-Path (Join-Path $srcDir 'opengl32.dll'))) {
        Log "  Mesa $Arch 缺檔,跳過" 'X'
        return
    }

    # 備份既有 DLL(清單要跟下面複製清單一致,不然還原時無法判斷
    # 某顆 DLL 到底是「原本就有」還是「Mesa 新增的」)
    $backupRoot = Join-Path $GameFolder '_MesaBackup'
    $dllsToBackup = @('opengl32.dll','libgallium_wgl.dll','d3d10sw.dll','dxil.dll','libglapi.dll','graw.dll')
    # 第一次部署才備份(沒東西可備份也要建資料夾),之後再部署時遊戲裡的已經是 Mesa,不能當原始檔
    if (-not (Test-Path $backupRoot)) {
        # 舊版工具部署過但沒留備份:現有的就是 Mesa,只建空資料夾
        $gl = Join-Path $GameFolder 'opengl32.dll'
        $byOldTool = (Test-Path (Join-Path $GameFolder '*.exe.local')) -and (Test-Path $gl) -and
                     ((Get-Item $gl).VersionInfo.CompanyName -match 'Mesa')
        # 先備份到暫名,全部成功才改成正式名稱
        $tmpBackup = $backupRoot + '_tmp'
        New-Item -Path $tmpBackup -ItemType Directory -Force | Out-Null
        if (-not $byOldTool) {
            foreach ($d in $dllsToBackup) {
                $src = Join-Path $GameFolder $d
                if (Test-Path $src) { Copy-Item $src (Join-Path $tmpBackup $d) -Force }
            }
        }
        Rename-Item $tmpBackup (Split-Path $backupRoot -Leaf)
    }

    # 複製 Mesa DLL
    $keyDlls = @('opengl32.dll','libgallium_wgl.dll','d3d10sw.dll','dxil.dll','libglapi.dll','graw.dll')
    $copied = 0
    foreach ($d in $keyDlls) {
        $src = Join-Path $srcDir $d
        if (Test-Path $src) {
            Copy-Item $src (Join-Path $GameFolder $d) -Force
            $copied++
        }
    }
    Log "  已複製 $copied 個 Mesa DLL" '+'

    # 建 .exe.local (繞 KnownDLLs)
    $localCount = 0
    foreach ($e in $exes) {
        $localPath = $e.FullName + '.local'
        if (-not (Test-Path $localPath)) {
            New-Item -Path $localPath -ItemType File -Force | Out-Null
            $localCount++
        }
    }
    Log "  建立 $localCount 個 .exe.local" '+'
}

function Restore-Mesa-From {
    param([string]$GameFolder)

    $backupRoot = Join-Path $GameFolder '_MesaBackup'
    $locals = @(Get-ChildItem $GameFolder -Filter '*.exe.local' -File -ErrorAction SilentlyContinue)

    if (-not (Test-Path $backupRoot) -and $locals.Count -eq 0) {
        Log "  $GameFolder 沒有偵測到 Mesa 部署痕跡,跳過" '!'
        return
    }

    Log "還原: $GameFolder"

    # 跟 Deploy-Mesa-To 的複製清單一致
    $keyDlls = @('opengl32.dll','libgallium_wgl.dll','d3d10sw.dll','dxil.dll','libglapi.dll','graw.dll')
    $restored = 0
    $removed = 0
    $failed = 0
    foreach ($d in $keyDlls) {
        $dst = Join-Path $GameFolder $d
        $bak = Join-Path $backupRoot $d
        try {
            if (Test-Path $bak) {
                # 有備份 = 部署前這台機器本來就有這顆 DLL,還原回去
                Copy-Item $bak $dst -Force -ErrorAction Stop
                $restored++
            } elseif (Test-Path $dst) {
                # 沒備份但檔案存在 = Mesa 部署時新增的,直接刪除
                Remove-Item $dst -Force -ErrorAction Stop
                $removed++
            }
        } catch {
            Log "  ✗ $d 還原失敗: $($_.Exception.Message)" 'X'
            $failed++
        }
    }
    if ($failed -gt 0) {
        # 備份和 .exe.local 先留著,關掉遊戲後才能再還原一次
        Log "  有 $failed 個 DLL 沒還原(遊戲可能還開著)。請關閉遊戲後再按一次還原" 'X'
        $script:RestoreFailed++
        return
    }
    if (Test-Path $backupRoot) {
        Remove-Item $backupRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    $localRemoved = 0
    foreach ($l in $locals) {
        Remove-Item $l.FullName -Force -ErrorAction SilentlyContinue
        $localRemoved++
    }

    Log "  還原 $restored 個原始 DLL,移除 $removed 個 Mesa DLL,移除 $localRemoved 個 .exe.local" '+'
}

function Set-EnvVars {
    param([bool]$Remove = $false)
    if ($Remove) {
        foreach ($k in $script:AllMesaEnvKeys) {
            [Environment]::SetEnvironmentVariable($k, $null, 'Machine')
            Log "  移除環境變數: $k" '+'
        }
        return
    }
    $mode = Get-SelectedMode
    $vars = $script:EnvVarsByMode[$mode]
    Log "  渲染模式: $mode"
    # 先清掉全部鍵再設定,避免從 llvmpipe 切到 d3d12 時
    # 殘留 LIBGL_ALWAYS_SOFTWARE=1 把 d3d12 蓋掉
    foreach ($k in $script:AllMesaEnvKeys) {
        if (-not $vars.Contains($k)) {
            [Environment]::SetEnvironmentVariable($k, $null, 'Machine')
        }
    }
    foreach ($k in $vars.Keys) {
        $v = $vars[$k]
        [Environment]::SetEnvironmentVariable($k, $v, 'Machine')
        Log "  設定環境變數: $k = $v" '+'
    }
}

function Restart-Explorer {
    try {
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
            Start-Process explorer.exe
        }
        Log '已重啟 explorer.exe,Purple 應該會繼承新環境變數' '+'
    } catch {
        Log "重啟 explorer 失敗: $($_.Exception.Message)" '!'
    }
}

function Do-Verify {
    Log '尋找正在跑的 LC.exe / 其他遊戲 process...'
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Modules | Where-Object { $_.ModuleName -eq 'opengl32.dll' }
    } | Select-Object -First 10

    if (-not $procs) {
        Log '沒有 process 載入 opengl32.dll。請先啟動遊戲後再點驗證' '!'
        return
    }

    foreach ($p in $procs) {
        $mod = $p.Modules | Where-Object { $_.ModuleName -eq 'opengl32.dll' } | Select-Object -First 1
        if ($mod) {
            $isMesa = $mod.FileVersionInfo.CompanyName -match 'Mesa'
            $tag = if ($isMesa) { '✓ Mesa' } else { '✗ 系統 (沒生效)' }
            Log ("  [$tag] $($p.ProcessName) PID=$($p.Id)")
            Log ("        $($mod.FileName)")
            Log ("        v$($mod.FileVersionInfo.FileVersion)  $($mod.FileVersionInfo.CompanyName)")
        }
    }
}

# =========================================================
#  事件綁定
# =========================================================
$btnDownloadMesa.Add_Click({
    $btnDownloadMesa.Enabled = $false
    try {
        if ($chkAutoDefender.Checked) { Prep-DefenderForInstall }
        Do-DownloadMesa | Out-Null
    } finally {
        Restore-DefenderAfterInstall | Out-Null
        $btnDownloadMesa.Enabled = $true
        Set-Progress 0
    }
})

$btnScan.Add_Click({ Scan-Games })

$btnSelectAll.Add_Click({
    for ($i = 0; $i -lt $lstGames.Items.Count; $i++) {
        $lstGames.SetItemChecked($i, $true)
    }
})

$btnAddCustom.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '選擇遊戲資料夾 (內含 .exe)'
    if ($dlg.ShowDialog() -eq 'OK') {
        $path = $dlg.SelectedPath
        $exeCount = (Get-ChildItem $path -Filter '*.exe' -File -ErrorAction SilentlyContinue).Count
        $lstGames.Items.Add("$path  ($exeCount 個 .exe)", $true) | Out-Null
    }
})

$btnDeployOnly.Add_Click({
    if (-not (Update-MesaStatus)) {
        [System.Windows.Forms.MessageBox]::Show('請先下載 Mesa', '錯誤', 'OK', 'Error') | Out-Null
        return
    }
    $games = Get-SelectedGames
    if ($games.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show('請先勾選至少一個遊戲', '提示', 'OK', 'Information') | Out-Null
        return
    }
    $btnDeployOnly.Enabled = $false
    try {
        $i = 0
        foreach ($g in $games) {
            $i++
            Set-Progress ([int](100 * $i / $games.Count))
            Deploy-Mesa-To $g 'auto'
        }
        Log '部署完成' '+'
    } finally {
        $btnDeployOnly.Enabled = $true
        Set-Progress 0
    }
})

$btnSetEnv.Add_Click({
    $btnSetEnv.Enabled = $false
    try {
        Set-EnvVars -Remove $false
        $ask = [System.Windows.Forms.MessageBox]::Show(
            '環境變數已寫入。要立刻重啟 explorer.exe 嗎?(會關閉所有檔案總管視窗)',
            '確認', 'YesNo', 'Question')
        if ($ask -eq 'Yes') { Restart-Explorer }
    } finally {
        $btnSetEnv.Enabled = $true
    }
})

$btnRemoveEnv.Add_Click({
    $ask = [System.Windows.Forms.MessageBox]::Show('確定要移除所有 Mesa 環境變數?', '確認', 'YesNo', 'Question')
    if ($ask -eq 'Yes') {
        Set-EnvVars -Remove $true
        Log '已移除環境變數。建議登出 / 重開 VM 完全生效' '+'
    }
})

$btnVerify.Add_Click({ Do-Verify })

$btnRestore.Add_Click({
    $games = Get-SelectedGames
    if ($games.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show('請先勾選至少一個要還原的遊戲', '提示', 'OK', 'Information') | Out-Null
        return
    }
    $ask = [System.Windows.Forms.MessageBox]::Show(
        "確定要把勾選的 $($games.Count) 個遊戲還原成部署 Mesa 前的狀態嗎?`n`n會:`n  - 還原(或刪除)Mesa 覆蓋的 DLL`n  - 刪除 .exe.local`n  - 移除所有 Mesa 系統環境變數`n`nC:\Mesa 本體不會刪除。",
        '確認還原', 'YesNo', 'Warning')
    if ($ask -ne 'Yes') { return }

    $btnRestore.Enabled = $false
    try {
        Log '========== 一鍵還原開始 ==========' '+'
        $script:RestoreFailed = 0
        $i = 0
        foreach ($g in $games) {
            $i++
            Set-Progress ([int](100 * $i / $games.Count))
            Restore-Mesa-From $g
        }
        Set-Progress 0

        Log '移除系統環境變數'
        Set-EnvVars -Remove $true

        if ($script:RestoreFailed -gt 0) {
            [System.Windows.Forms.MessageBox]::Show("有 $($script:RestoreFailed) 個遊戲沒有還原成功。請關閉遊戲後再按一次「一鍵還原」。", '還原未完成', 'OK', 'Warning') | Out-Null
            Log '========== 一鍵還原未完成 ==========' 'X'
            return
        }

        $ask2 = [System.Windows.Forms.MessageBox]::Show(
            "還原完成!`n`n要立刻重啟 explorer.exe 嗎?(讓環境變數異動生效)",
            '完成', 'YesNo', 'Question')
        if ($ask2 -eq 'Yes') { Restart-Explorer }

        Log '========== 一鍵還原完成 ==========' '+'
    } finally {
        $btnRestore.Enabled = $true
        Set-Progress 0
    }
})

$btnOneClick.Add_Click({
    $btnOneClick.Enabled = $false
    try {
        Log '========== 一鍵全自動開始 ==========' '+'

        # 0. (v1.1) 處理 Defender,讓下載 + 解壓不被擋
        if ($chkAutoDefender.Checked) {
            Prep-DefenderForInstall
        } else {
            Log '步驟 0: 跳過 Defender 處理(checkbox 沒勾)'
        }

        # 1. 下載 Mesa (如果還沒)
        if (-not (Update-MesaStatus)) {
            Log '步驟 1: 下載 Mesa'
            if (-not (Do-DownloadMesa)) {
                Log '一鍵流程中止' 'X'
                return
            }
        } else {
            Log '步驟 1: Mesa 已存在,跳過下載' '+'
        }

        # 2. 部署到所有勾選的遊戲
        $games = Get-SelectedGames
        if ($games.Count -eq 0) {
            Log '步驟 2: 沒勾選任何遊戲,跳過部署' '!'
        } else {
            Log "步驟 2: 部署到 $($games.Count) 個遊戲"
            $i = 0
            foreach ($g in $games) {
                $i++
                Set-Progress ([int](100 * $i / $games.Count))
                Deploy-Mesa-To $g 'auto'
            }
            Set-Progress 0
        }

        # 3. 設環境變數
        Log '步驟 3: 寫入系統環境變數'
        Set-EnvVars -Remove $false

        # 先還原 Defender,不要讓防護在等使用者按按鈕時一直關著
        Restore-DefenderAfterInstall | Out-Null

        # 4. 詢問重啟 explorer
        $ask = [System.Windows.Forms.MessageBox]::Show(
            "全部完成!`n`n要立刻重啟 explorer.exe 嗎?(讓 Purple 繼承新環境變數)",
            '完成', 'YesNo', 'Question')
        if ($ask -eq 'Yes') { Restart-Explorer }

        Log '========== 一鍵全自動完成 ==========' '+'
        Log '接下來:開 Purple 啟動天堂 Classic,進遊戲後點「驗證」' '+'
    } finally {
        # 5. (v1.1) 不管成功或失敗都要把 Defender 還原
        Restore-DefenderAfterInstall | Out-Null
        $btnOneClick.Enabled = $true
        Set-Progress 0
    }
})

# =========================================================
#  啟動初始化
# =========================================================
$form.Add_Shown({
    Log '工具啟動'
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole] 'Administrator')
    if (-not $isAdmin) {
        Log '警告:沒有管理員權限,設環境變數會失敗' '!'
        $btnSetEnv.Enabled = $false
        $btnRemoveEnv.Enabled = $false
        $btnOneClick.Enabled = $false
        $btnRestore.Enabled = $false
    } else {
        Log '管理員權限 OK' '+'
    }
    # 上次當機或斷電沒還原的,這裡補還原
    if ($isAdmin) { Restore-DefenderAfterInstall | Out-Null }
    Update-MesaStatus | Out-Null
    Scan-Games
})

# v1.1: 萬一使用者在安裝途中按 X 關掉視窗,還是要把 RTP 還原
$form.Add_FormClosing({
    Restore-DefenderAfterInstall -Quiet | Out-Null
})

# 顯示
[void]$form.ShowDialog()
