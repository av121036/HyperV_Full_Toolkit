@echo off
REM ============================================================
REM  D3D12_Smoke_v1.0.bat - read-only D3D12 device test (VM side)
REM
REM  Runs D3D12_Smoke_v1.0.ps1 twice (64-bit, then 32-bit PowerShell)
REM  and writes D3D12_Smoke_report.txt next to this file
REM  (falls back to Desktop if this folder is read-only).
REM  Changes nothing on the system. No admin needed.
REM ============================================================
setlocal
title D3D12 Smoke Test v1.0
set "HERE=%~dp0"
rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\D3D12_Smoke_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\D3D12_Smoke_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
set "RPT=%HERE%D3D12_Smoke_report.txt"
if not exist "%PS1%" goto nops1

set "PS64=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS64=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "PS32=%SystemRoot%\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"

echo [1/2] 64-bit test ...
"%PS64%" -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Report "%RPT%"
echo.
if not exist "%PS32%" goto done
echo [2/2] 32-bit test ...
"%PS32%" -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Report "%RPT%" -Append

:done
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
echo.
echo Done. Report: %RPT%
echo (If that folder was read-only, the report is on the Desktop.)
pause
exit /b 0

:nops1
echo [X] Failed to extract the PowerShell part: %PS1%
pause
exit /b 1

#:PS1_FILE D3D12_Smoke_v1.0.ps1
# =========================================================
#  D3D12_Smoke_v1.0.ps1  (唯讀診斷,不改任何系統設定)
#
#  用途:VM 內遊戲跳 GLFW #65544「Failed to set pixel format for dummy context」
#  時,判斷是不是 GPU-PV 驅動層壞掉(D3D12CreateDevice 失敗)。
#  Mesa d3d12 模式 = OpenGL 翻成 D3D12,D3D12 建不了裝置 Mesa 就一定失敗。
#
#  測什麼:
#    1. VM 看到的顯示卡(WMI)+ HostDriverStore 裡的顯示驅動套件版本
#    2. Mesa 相關系統環境變數
#    3. DXGI 列舉每張卡,逐張 D3D12CreateDevice(FL 12_0 / 11_0)+ 預設卡
#    4. 自動判讀
#
#  由 D3D12_Smoke_v1.0.bat 呼叫,64 位與 32 位各跑一次,寫進同一份報告。
# =========================================================
param(
    [string]$Report = (Join-Path $PSScriptRoot 'D3D12_Smoke_report.txt'),
    [switch]$Append
)

$ErrorActionPreference = 'Continue'
$bits = if ([IntPtr]::Size -eq 8) { '64' } else { '32' }
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

# 報告寫不進去(例如唯讀共享)就改寫到桌面
try {
    if (-not $Append -and (Test-Path $Report)) { Remove-Item $Report -Force -ErrorAction Stop }
    [IO.File]::AppendAllText($Report, '', $utf8Bom)
} catch {
    $Report = Join-Path ([Environment]::GetFolderPath('Desktop')) 'D3D12_Smoke_report.txt'
    if (-not $Append -and (Test-Path $Report)) { Remove-Item $Report -Force -ErrorAction SilentlyContinue }
}

function Write-Rep {
    param([string]$Text = '', [string]$Color = 'Gray')
    Write-Host $Text -ForegroundColor $Color
    # 逐行落地:就算驅動在 D3D12CreateDevice 裡把行程弄當,前面的結果也保得住
    [IO.File]::AppendAllText($Report, $Text + "`r`n", $utf8Bom)
}

$hrNames = @{
    '0x00000000' = 'S_OK'
    '0x00000001' = 'S_FALSE'
    '0x80004005' = 'E_FAIL(驅動層初始化失敗,GPU-PV 常見)'
    '0x887A0004' = 'DXGI_ERROR_UNSUPPORTED(這張卡/這個位元數不支援 D3D12)'
    '0x80070057' = 'E_INVALIDARG'
    '0x80004002' = 'E_NOINTERFACE'
    '0x8007000E' = 'E_OUTOFMEMORY'
    '0x887A0005' = 'DXGI_ERROR_DEVICE_REMOVED'
    '0x887A0006' = 'DXGI_ERROR_DEVICE_HUNG'
    '0x887A0007' = 'DXGI_ERROR_DEVICE_RESET'
    '0x887A0020' = 'DXGI_ERROR_DRIVER_INTERNAL_ERROR'
}
function Format-HR([int]$hr) {
    # PowerShell 的 0xFFFFFFFF 字面值是 int -1,不能用 -band 轉無號;走位元組轉換
    $s = '0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$hr), 0)
    if ($hrNames.ContainsKey($s)) { return "$s $($hrNames[$s])" }
    return $s
}

$src = @'
using System;
using System.Runtime.InteropServices;

public static class D3DSmoke {
    [DllImport("dxgi.dll")]
    static extern int CreateDXGIFactory1(ref Guid riid, out IntPtr ppFactory);
    [DllImport("d3d12.dll")]
    static extern int D3D12CreateDevice(IntPtr pAdapter, int minFeatureLevel, ref Guid riid, out IntPtr ppDevice);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DXGI_ADAPTER_DESC1 {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
        public uint VendorId, DeviceId, SubSysId, Revision;
        public UIntPtr DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
        public uint LuidLow; public int LuidHigh;
        public uint Flags;
    }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate int EnumAdapters1Fn(IntPtr self, uint index, out IntPtr adapter);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate int GetDesc1Fn(IntPtr self, out DXGI_ADAPTER_DESC1 desc);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate uint ReleaseFn(IntPtr self);

    static T Slot<T>(IntPtr obj, int slot) where T : class {
        IntPtr vtbl = Marshal.ReadIntPtr(obj);
        IntPtr fn = Marshal.ReadIntPtr(vtbl, slot * IntPtr.Size);
        return (T)(object)Marshal.GetDelegateForFunctionPointer(fn, typeof(T));
    }
    static void Release(IntPtr obj) {
        if (obj != IntPtr.Zero) Slot<ReleaseFn>(obj, 2)(obj);
    }

    static IntPtr factory = IntPtr.Zero;
    public static IntPtr[] Adapters = new IntPtr[0];
    public static DXGI_ADAPTER_DESC1[] Descs = new DXGI_ADAPTER_DESC1[0];

    // 回傳 CreateDXGIFactory1 的 HRESULT;成功後 Adapters/Descs 填好
    public static int Enumerate() {
        Guid iidFactory1 = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
        int hr = CreateDXGIFactory1(ref iidFactory1, out factory);
        if (hr < 0) return hr;
        var ads = new System.Collections.Generic.List<IntPtr>();
        var ds = new System.Collections.Generic.List<DXGI_ADAPTER_DESC1>();
        // IDXGIFactory1 vtable: IUnknown 0-2, IDXGIObject 3-6, IDXGIFactory 7-11, EnumAdapters1 = 12
        var enumFn = Slot<EnumAdapters1Fn>(factory, 12);
        for (uint i = 0; i < 16; i++) {
            IntPtr a;
            if (enumFn(factory, i, out a) < 0) break;   // DXGI_ERROR_NOT_FOUND = 列完了
            // IDXGIAdapter1 vtable: IUnknown 0-2, IDXGIObject 3-6, IDXGIAdapter 7-9, GetDesc1 = 10
            DXGI_ADAPTER_DESC1 d;
            Slot<GetDesc1Fn>(a, 10)(a, out d);
            ads.Add(a); ds.Add(d);
        }
        Adapters = ads.ToArray(); Descs = ds.ToArray();
        return hr;
    }

    // 真的建一次裝置(Mesa 也是真建),建好立刻釋放
    public static int TryCreate(IntPtr adapter, int featureLevel) {
        Guid iidDevice = new Guid("189819f1-1db6-4b57-be54-1821339b85f7");
        IntPtr dev;
        int hr = D3D12CreateDevice(adapter, featureLevel, ref iidDevice, out dev);
        if (hr >= 0) Release(dev);
        return hr;
    }

    public static void Cleanup() {
        foreach (var a in Adapters) Release(a);
        Release(factory);
        Adapters = new IntPtr[0]; factory = IntPtr.Zero;
    }
}
'@

# ---------------- 1. 環境 ----------------
Write-Rep ''
Write-Rep ('=' * 64) 'Cyan'
Write-Rep ("  D3D12 Smoke Test v1.0  [{0} 位元]  {1}" -f $bits, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) 'Cyan'
Write-Rep ('=' * 64) 'Cyan'
$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
Write-Rep ("電腦: {0}   系統: {1} (build {2})" -f $env:COMPUTERNAME, $os.Caption, $os.BuildNumber)

if (-not $Append) {
    Write-Rep ''
    Write-Rep '[顯示卡 (WMI)]' 'Yellow'
    $vcs = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
    foreach ($vc in $vcs) {
        $err = $vc.ConfigManagerErrorCode
        $c = if ($err -eq 0) { 'Gray' } else { 'Red' }
        Write-Rep ("  - {0} | 驅動 {1} | 狀態 {2} | 錯誤碼 {3}" -f $vc.Name, $vc.DriverVersion, $vc.Status, $err) $c
    }
    if ($vcs.Count -eq 0) { Write-Rep '  (WMI 查不到任何顯示卡)' 'Red' }

    Write-Rep ''
    Write-Rep '[HostDriverStore 內的顯示驅動套件]  (主機搬進來的;版本要等於主機現用版本)' 'Yellow'
    $hds = Join-Path $env:SystemRoot 'System32\HostDriverStore\FileRepository'
    if (Test-Path $hds) {
        # NVIDIA 認 nvoglv64.dll;AMD 認 amdkmdag.sys (放在套件的子資料夾裡,要遞迴找)
        $pkCount = 0
        foreach ($p in @(Get-ChildItem $hds -Directory -ErrorAction SilentlyContinue)) {
            $mark = Get-Item (Join-Path $p.FullName 'nvoglv64.dll') -ErrorAction SilentlyContinue
            if (-not $mark) { $mark = Get-ChildItem $p.FullName -Filter 'amdkmdag.sys' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1 }
            if (-not $mark) { continue }
            $pkCount++
            Write-Rep ("  - {0}  ({1} {2}, 資料夾時間 {3:yyyy-MM-dd})" -f $p.Name, $mark.Name, $mark.VersionInfo.FileVersion, $p.LastWriteTime)
        }
        if ($pkCount -eq 0) { Write-Rep '  (有 HostDriverStore 但找不到含 nvoglv64.dll (NVIDIA) 或 amdkmdag.sys (AMD) 的套件)' 'Red' }
    } else {
        Write-Rep "  (沒有 $hds → 主機驅動從沒搬進這台 VM)" 'Red'
    }

    Write-Rep ''
    Write-Rep '[Mesa 相關系統環境變數 (Machine)]' 'Yellow'
    foreach ($k in 'GALLIUM_DRIVER','MESA_LOADER_DRIVER_OVERRIDE','MESA_GL_VERSION_OVERRIDE','MESA_GLSL_VERSION_OVERRIDE','LIBGL_ALWAYS_SOFTWARE') {
        $v = [Environment]::GetEnvironmentVariable($k, 'Machine')
        if ($null -eq $v) { $v = '(未設)' }
        Write-Rep ("  {0} = {1}" -f $k, $v)
    }
}

# ---------------- 2. DXGI + D3D12 ----------------
Write-Rep ''
Write-Rep "[DXGI 列舉 + D3D12CreateDevice]  ($bits 位元行程)" 'Yellow'
try {
    Add-Type -TypeDefinition $src -Language CSharp -ErrorAction Stop
} catch {
    Write-Rep "  [X] 測試程式編譯失敗: $($_.Exception.Message)" 'Red'
    exit 3
}

$hwOK = 0; $hwFail = 0; $hwCount = 0; $names = @()
try {
    $hr = [D3DSmoke]::Enumerate()
    if ($hr -lt 0) {
        Write-Rep "  [X] CreateDXGIFactory1 失敗: $(Format-HR $hr)" 'Red'
    } else {
        for ($i = 0; $i -lt [D3DSmoke]::Adapters.Length; $i++) {
            $d = [D3DSmoke]::Descs[$i]
            # 顯示驅動沒起來時,主要介面卡會退回 Microsoft Basic Render Driver (VEN_1414 DEV_008C),
            # 而且不帶 SOFTWARE 旗標,要另外認出來,不然會被當成硬體卡而誤判正常
            $soft = (($d.Flags -band 2) -ne 0) -or ($d.VendorId -eq 0x1414 -and $d.DeviceId -eq 0x8C)
            $vram = [math]::Round($d.DedicatedVideoMemory.ToUInt64() / 1MB)
            $tag = if ($soft) { '軟體(WARP)' } else { '硬體' }
            $luid = '{0:X8}:{1:X8}' -f $d.LuidHigh, $d.LuidLow
            Write-Rep ("  #{0} {1}  [{2}]  VEN_{3:X4} DEV_{4:X4}  VRAM {5} MB  LUID {6}" -f $i, $d.Description, $tag, $d.VendorId, $d.DeviceId, $vram, $luid)
            if (-not $soft) { $hwCount++; $names += [pscustomobject]@{ Name = $d.Description; Luid = $luid } }
            $ok11 = $false
            foreach ($fl in @(@{N='12_0';V=0xC000}, @{N='11_0';V=0xB000})) {
                $r = [D3DSmoke]::TryCreate([D3DSmoke]::Adapters[$i], $fl.V)
                $c = if ($r -ge 0) { 'Green' } else { 'Red' }
                $mark = if ($r -ge 0) { 'OK  ' } else { 'FAIL' }
                Write-Rep ("       FL{0}: {1} {2}" -f $fl.N, $mark, (Format-HR $r)) $c
                if ($fl.N -eq '11_0' -and $r -ge 0) { $ok11 = $true }
            }
            if (-not $soft) { if ($ok11) { $hwOK++ } else { $hwFail++ } }
        }
        if ([D3DSmoke]::Adapters.Length -eq 0) { Write-Rep '  (DXGI 一張卡都列不出來)' 'Red' }

        $r = [D3DSmoke]::TryCreate([IntPtr]::Zero, 0xB000)
        $c = if ($r -ge 0) { 'Green' } else { 'Red' }
        Write-Rep ("  預設卡 (adapter=null) FL11_0: {0}" -f (Format-HR $r)) $c
    }
} catch {
    Write-Rep "  [X] 測試途中例外: $($_.Exception.Message)" 'Red'
} finally {
    try { [D3DSmoke]::Cleanup() } catch {}
}

# ---------------- 3. 判讀 ----------------
Write-Rep ''
Write-Rep "[判讀 - $bits 位元]" 'Yellow'
if ($hwCount -eq 0) {
    Write-Rep '  VM 沒有看到任何硬體顯示卡 → GPU 分區介面卡沒掛上,或驅動沒搬進來。' 'Red'
    Write-Rep '  主機端: Get-VMGpuPartitionAdapter -VMName <VM名> 確認有掛,再跑 Host_Master_DriverOnly。' 'Red'
} elseif ($hwOK -gt 0) {
    Write-Rep "  D3D12 正常($hwOK 張硬體卡建得出裝置)→ GPU-PV 驅動層沒壞。" 'Green'
    Write-Rep '  遊戲仍失敗就要往 Mesa / 遊戲端查(版本覆寫變數、遊戲資料夾 DLL)。' 'Green'
} else {
    Write-Rep "  看得到 $hwCount 張硬體卡,但全部 D3D12CreateDevice 失敗 → GPU-PV 驅動層壞了。" 'Red'
    Write-Rep '  Mesa d3d12 模式在這台一定開不起來。修法: 關 VM → 主機跑 Host_Master_DriverOnly_v1.2' 'Red'
    Write-Rep '  重搬驅動(VM 內驅動版本要 = 主機現用版本),主機更新/換過顯卡後都要重跑。' 'Red'
}
# DXGI 同名卡列多次不一定是重複掛載:虛擬顯示器(Oray / GameViewer 等 IDD)會讓
# 同一張實體卡以不同 LUID 再列一次(主機實測 RTX 5080 x3)。以裝置管理員(WMI)
# 的同名顯示卡數為準:WMI 也 >1 才是真的多張 → VM 內代表分區介面卡重複掛載。
$wmiNames = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
foreach ($g in ($names | Group-Object Name | Where-Object { $_.Count -gt 1 })) {
    $wmiSame = @($wmiNames | Where-Object { $_ -eq $g.Name }).Count
    if ($wmiSame -gt 1) {
        Write-Rep ("  ⚠ 裝置管理員有 {0} 張「{1}」→ VM 內代表分區介面卡重複掛載,主機端只該留 1 個。" -f $wmiSame, $g.Name) 'Yellow'
    } else {
        Write-Rep ("  (DXGI 列出 {0} 次「{1}」但裝置管理員只有 {2} 張 = 虛擬顯示器造成,無害)" -f $g.Count, $g.Name, $wmiSame)
    }
}
if ($bits -eq '32') {
    Write-Rep '  註: 32 位元結果只對 32 位元遊戲 exe 有意義;64 位元遊戲看上面 64 位元那段。'
}
Write-Rep ''
Write-Rep "報告: $Report"
exit 0
