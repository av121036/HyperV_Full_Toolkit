@echo off
rem Mesa_DLL_Check v1.0 - put this .bat in the game folder, then double-click.
cd /d "%~dp0"
rem --- single-file edition: the PowerShell part is stored at the end of this file.
rem --- Save this file as UTF-8 WITHOUT BOM. Do not remove the "#:PS1_FILE" lines.
set "PS1_SELF=%~f0"
set "PS1_DIR=%TEMP%\Mesa_DLL_Check_v1.0_%RANDOM%%RANDOM%"
set "PS1=%PS1_DIR%\Mesa_DLL_Check_v1.0.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p=[regex]::Split([IO.File]::ReadAllText($env:PS1_SELF,[Text.Encoding]::UTF8),'(?m)^#:PS1_FILE (.+?)\r?\n'); [void][IO.Directory]::CreateDirectory($env:PS1_DIR); for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $env:PS1_DIR $p[$i]),$p[$i+1],(New-Object Text.UTF8Encoding($true)))}"
if not exist "%PS1%" goto noextract
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -GameFolder "%~dp0."
set "RC=%errorlevel%"
del /f /q "%PS1_DIR%\*.ps1" >nul 2>&1
rd "%PS1_DIR%" >nul 2>&1
pause
exit /b %RC%

:noextract
echo [X] Failed to extract the PowerShell part: %PS1%
pause
exit /b 1

#:PS1_FILE Mesa_DLL_Check_v1.0.ps1
# Mesa_DLL_Check v1.0
# Diagnose GLFW "WGL: Failed to load opengl32.dll" (err 126/127/193) in a game folder.
# Usage: copy Mesa_DLL_Check_v1.0.bat into the game folder, double-click the .bat.
# Output: MesaCheck_report.txt in the same folder. Read-only: changes nothing.
[CmdletBinding(PositionalBinding=$false)]
param(
    [string]$GameFolder = $PSScriptRoot,
    [switch]$LoadTest   # internal: run import/LoadLibrary test in a matching-bitness child
)

$Dlls = @('opengl32.dll','libgallium_wgl.dll','dxil.dll','libglapi.dll','d3d10sw.dll','graw.dll')

function Get-PeInfo([string]$Path) {
    # Returns @{ Arch='x86'|'x64'|'?'; Imports=@{ dllName = @(funcNames) } }
    $b = [IO.File]::ReadAllBytes($Path)
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    $machine = [BitConverter]::ToUInt16($b, $pe + 4)
    $nSec = [BitConverter]::ToUInt16($b, $pe + 6)
    $optSize = [BitConverter]::ToUInt16($b, $pe + 20)
    $opt = $pe + 24
    $is64 = ([BitConverter]::ToUInt16($b, $opt) -eq 0x20B)
    $arch = switch ($machine) { 0x14C {'x86'} 0x8664 {'x64'} default {'?'} }
    $ddOff = if ($is64) { $opt + 112 } else { $opt + 96 }
    $impRva = [BitConverter]::ToUInt32($b, $ddOff + 8)
    $secs = @()
    $s0 = $opt + $optSize
    for ($i = 0; $i -lt $nSec; $i++) {
        $o = $s0 + 40 * $i
        $secs += [pscustomobject]@{
            VA = [BitConverter]::ToUInt32($b, $o + 12); VSize = [BitConverter]::ToUInt32($b, $o + 8)
            Raw = [BitConverter]::ToUInt32($b, $o + 20); RawSize = [BitConverter]::ToUInt32($b, $o + 16) }
    }
    $toOff = {
        param($rva)
        foreach ($s in $secs) {
            $span = [Math]::Max($s.VSize, $s.RawSize)
            if ($rva -ge $s.VA -and $rva -lt $s.VA + $span) { return [long]($rva - $s.VA + $s.Raw) }
        }
        return -1
    }
    $readStr = {
        param($off)
        $e = $off; while ($b[$e] -ne 0) { $e++ }
        return [Text.Encoding]::ASCII.GetString($b, $off, $e - $off)
    }
    $imports = [ordered]@{}
    if ($impRva -ne 0) {
        $d = & $toOff $impRva
        while ($d -ge 0) {
            $oft = [BitConverter]::ToUInt32($b, $d); $nameRva = [BitConverter]::ToUInt32($b, $d + 12)
            $ft = [BitConverter]::ToUInt32($b, $d + 16)
            if ($nameRva -eq 0) { break }
            $dll = & $readStr (& $toOff $nameRva)
            $t = & $toOff ($(if ($oft -ne 0) { $oft } else { $ft }))
            $funcs = @()
            while ($true) {
                if ($is64) { $v = [BitConverter]::ToUInt64($b, $t); $ord = ($v -shr 63) -eq 1; $t += 8 }
                else { $v = [BitConverter]::ToUInt32($b, $t); $ord = ($v -shr 31) -eq 1; $t += 4 }
                if ($v -eq 0) { break }
                if ($ord) { $funcs += ('#' + ($v -band 0xFFFF)) }
                else { $funcs += (& $readStr ((& $toOff ([uint32]($v -band 0x7FFFFFFF))) + 2)) }
            }
            $imports[$dll] = $funcs
            $d += 20
        }
    }
    return @{ Arch = $arch; Imports = $imports }
}

# ---------------- child mode: LoadLibrary + GetProcAddress, same bitness as DLLs ----------------
if ($LoadTest) {
    Add-Type -Name K -Namespace MesaChk -MemberDefinition @'
[DllImport("kernel32", SetLastError=true, CharSet=CharSet.Unicode)] public static extern IntPtr LoadLibraryW(string p);
[DllImport("kernel32", SetLastError=true, CharSet=CharSet.Ansi)] public static extern IntPtr GetProcAddress(IntPtr h, string n);
[DllImport("kernel32", SetLastError=true)] public static extern IntPtr GetProcAddress(IntPtr h, IntPtr ord);
[DllImport("kernel32", SetLastError=true)] public static extern uint SetErrorMode(uint m);
'@
    [void][MesaChk.K]::SetErrorMode(0x8003)   # no popup dialogs
    "  test process: " + $(if ([IntPtr]::Size -eq 8) {'64-bit'} else {'32-bit'})
    foreach ($name in 'libgallium_wgl.dll','opengl32.dll') {
        $p = Join-Path $GameFolder $name
        if (-not (Test-Path $p)) { "  [$name] not in folder, skipped"; continue }
        "  [$name] import check:"
        $info = Get-PeInfo $p
        $bad = 0
        foreach ($dll in $info.Imports.Keys) {
            $local = Join-Path $GameFolder $dll
            $target = if (Test-Path $local) { $local } else { $dll }
            $h = [MesaChk.K]::LoadLibraryW($target)
            if ($h -eq [IntPtr]::Zero) {
                $bad++; "    MISSING DLL: $dll  (LoadLibrary err=$([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
                continue
            }
            $miss = @()
            foreach ($f in $info.Imports[$dll]) {
                if ($f.StartsWith('#')) { $r = [MesaChk.K]::GetProcAddress($h, [IntPtr][int]$f.Substring(1)) }
                else { $r = [MesaChk.K]::GetProcAddress($h, $f) }
                if ($r -eq [IntPtr]::Zero) { $miss += $f }
            }
            $where = if (Test-Path $local) { 'game folder' } else { 'system' }
            if ($miss.Count) { $bad++; "    $dll ($where): MISSING $($miss.Count) of $($info.Imports[$dll].Count): $($miss -join ', ')" }
            else { "    $dll ($where): OK ($($info.Imports[$dll].Count) funcs)" }
        }
        if ($bad -eq 0) { "    all imports resolve" }
        $h = [MesaChk.K]::LoadLibraryW($p)
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if ($h -eq [IntPtr]::Zero) { "  [$name] LoadLibrary FAILED err=$err" } else { "  [$name] LoadLibrary OK" }
    }
    exit 0
}

# ---------------- main mode: collect info, spawn matching-bitness child, write report ----------------
$out = New-Object Collections.Generic.List[string]
function Add-Line([string]$s) { $out.Add($s); Write-Host $s }

$GameFolder = (Resolve-Path $GameFolder).Path
Add-Line "Mesa_DLL_Check v1.0   $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Add-Line "Folder : $GameFolder"
$os = Get-CimInstance Win32_OperatingSystem
Add-Line "OS     : $($os.Caption) build $($os.BuildNumber) ($($os.OSArchitecture))"
Add-Line ""

Add-Line "== EXE files (arch) =="
Get-ChildItem -Path $GameFolder -Filter *.exe -File -ErrorAction SilentlyContinue | ForEach-Object {
    $a = try { (Get-PeInfo $_.FullName).Arch } catch { 'read error' }
    $loc = if (Test-Path ($_.FullName + '.local')) { '  (.local present)' } else { '' }
    Add-Line ("  {0,-30} {1}{2}" -f $_.Name, $a, $loc)
}
Add-Line ""

Add-Line "== Mesa DLLs in folder =="
$glArch = $null
foreach ($d in $Dlls) {
    $p = Join-Path $GameFolder $d
    if (-not (Test-Path $p)) { Add-Line ("  {0,-20} (absent)" -f $d); continue }
    $f = Get-Item $p
    $a = try { (Get-PeInfo $p).Arch } catch { 'read error' }
    if ($d -eq 'opengl32.dll') { $glArch = $a }
    Add-Line ("  {0,-20} {1,-4} {2,10:N0} bytes  {3}  ver={4}" -f $d, $a, $f.Length, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $f.VersionInfo.FileVersion)
}
Add-Line ""

Add-Line "== Mesa env vars (machine / user) =="
foreach ($v in 'GALLIUM_DRIVER','MESA_LOADER_DRIVER_OVERRIDE','MESA_GL_VERSION_OVERRIDE','MESA_GLSL_VERSION_OVERRIDE','LIBGL_ALWAYS_SOFTWARE') {
    $m = [Environment]::GetEnvironmentVariable($v, 'Machine'); $u = [Environment]::GetEnvironmentVariable($v, 'User')
    if ($m -or $u) { Add-Line "  $v = machine:'$m' user:'$u'" }
}
Add-Line ""

Add-Line "== Load test =="
if (-not $glArch) {
    Add-Line "  opengl32.dll not in folder -> game uses System32 opengl32 (Mesa not deployed here)"
} elseif ($glArch -notin 'x86','x64') {
    Add-Line "  opengl32.dll arch unknown ($glArch), skipped"
} else {
    $ps = if ($glArch -eq 'x86') { "$env:WINDIR\SysWOW64\WindowsPowerShell\v1.0\powershell.exe" }
          elseif ([IntPtr]::Size -eq 4) { "$env:WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" }
          else { "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" }
    $res = & $ps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -GameFolder $GameFolder -LoadTest 2>&1
    foreach ($r in $res) { Add-Line ([string]$r) }
}
Add-Line ""
Add-Line "Err codes: 126=a DLL file missing, 127=function missing (version mismatch / OS too old), 193=wrong bitness."

$report = Join-Path $GameFolder 'MesaCheck_report.txt'
try { [IO.File]::WriteAllLines($report, $out, (New-Object Text.UTF8Encoding($true))) }
catch {
    Write-Host ""
    Write-Host "[X] Report NOT saved: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "    Copy the text above, or right-click the .bat and choose Run as administrator."
    exit 1
}
Write-Host ""
Write-Host "Report saved: $report"
