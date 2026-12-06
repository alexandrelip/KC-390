#requires -Version 7.5
<# KC-390 REVO flight runner: ONE isolated DCS flight in which the receiver under test (-Receiver) is the PLAYER and the AI tanker is the KC-390.
   Derived from the AMX project's QA9 R4 runner (copied, the originals are not edited): same protections - no DCS already running, protected-files snapshot before/after, private
   DCS.KC390-RefSuite-* profile without junctions, network.vault/authdata.bin copied in and deleted afterwards, only the DCS process this script started is ever stopped.
   The installed receiver mod is copied into the private profile and checked unchanged afterwards. Use Start-Revo.ps1 for the per-receiver settings.
   Older headers of the forks it derives from follow, kept for reference. #>
<# R4 (REVO fase 4) FORK of tools\Harness-F\R3\Run-FuncFlight-R3.ps1 (the original is not edited). It keeps every protection of the R3 fork (Assert-NoDcs, protected-files snapshot
   before/after, private DCS.AMX-RefSuite-* profile without junctions, network.vault/authdata.bin copied in and deleted afterwards, only the DCS process this script
   started is ever stopped (Rule 0), every launch through tools\Invoke-SimLock.ps1) and adds ONE thing: keyboard requests. The suite's Export script appends lines
   "<seq>|<KEY>[,<KEY>...]|<hold ms>|<gap ms>" to Logs\r4-key-req.txt (KEY = BACKSLASH or F1..F10); this runner presses them with Windows SendInput scan codes (the way the
   owner's native Tools\Native\Test-RadioMenu.ps1 does: \ opens the radio menu, F6 = Tanker, F1 = intent / ready pre-contact) and answers in Logs\r4-key-ack.txt.
   GUARD (coordinator, 22/11 19:38; the owner uses this PC at the same time): a key is sent ONLY while the window of the DCS this script started is exactly the foreground window,
   checked right before every single key; the window is NEVER brought to the front (no Activate), nothing is ever sent to another window or application, and the first key that
   cannot be sent ends the request ("NO_FOREGROUND") so that the suite falls back to its own menu relay. -AllowActivate is kept only so that old command lines still run: it does nothing.
   usage: pwsh -NoProfile -File Invoke-SimLock.ps1 -LockOwner QA9-R4 Run-FuncFlight-R4.ps1 -Suite revo4 -Label R4F3 -ModuleRoot <AMX folder> #>
<# Header of the R3 fork, kept for reference:
   R3 (REVO) FORK of tools\Harness-F\Run-FuncFlight.ps1 (the original is not edited). It keeps every protection of the original - Assert-NoDcs, protected-files snapshot
   before/after, private DCS.AMX-RefSuite-* profile without junctions, network.vault/authdata.bin copied in and deleted afterwards, only the DCS process this script
   started is ever stopped (Rule 0), every launch through tools\Invoke-SimLock.ps1 - and differs in ONE thing: the GUI hook copied to Scripts\Hooks is
   R3\qa9_hook_r3.lua (the shared hook plus a request/answer file channel to the radio command menu, a log of the radio subtitles and of the refuelling events),
   because a Player can only ask a tanker for the drogue through that menu and the shared hook cannot be extended. Shared files (qa9_common.lua, make_mission.lua,
   suites\) are read from the parent folder. #>
<# Header of the original runner, kept for reference:
   QA9 functional in-game runner: ONE isolated DCS flight (bin-mt\DCS.exe, --no-launcher, private DCS.AMX-RefSuite-* profile, no junctions, joysticks disabled)
   that runs one SUITE (tools\Harness-F\suites\<Suite>\{suite.json,export.lua,server.lua}) against a module copy. Fork of Harness-Air\Run-P4Flight.ps1 (not edited):
   same protections - Assert-NoDcs, protected-files snapshot before/after (F-5EM source + installation, shared Export.lua, F5EM scripts, SFM data),
   network.vault/authdata.bin copied into the private profile and deleted afterwards, only the process this script started is ever stopped (Rule 0).
   Extras: mission options from suite.json (start, position, payload, weather, date), a mission-scripting (server) script injected by the hook, the server's log rows
   relayed into qa9-server.log, and window screenshots on request (Logs\qa9-shot-req.txt -> <run>\shots\<n>-<name>.png).
   Every launch MUST go through tools\Invoke-SimLock.ps1 -LockOwner QA9 .  usage: pwsh -NoProfile -File Invoke-SimLock.ps1 -LockOwner QA9 Run-FuncFlight.ps1 -Suite instruments -Label Fi1 -ModuleRoot <AMX folder> #>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9]+$')][string]$Suite,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9]+$')][string]$Label,
    [ValidateSet('AMX_M', 'F-5EM', 'FA-18C_hornet', 'Su-30SM', 'Su-33', 'Su-35S', 'A-4E-C', 'JF-17', 'UH-60L')][string]$Receiver = 'AMX_M',
    [string]$ReferenceMission = '',
    [switch]$NativeReference,
    [string]$Overrides = '',                 # JSON merged over suite.json (top level keys)
    [int]$TimeoutS = 0,                      # 0 = suite.timeout_s (default 600)
    [int]$GraceCloseS = 120,
    [switch]$DryRun,
    [switch]$KeepProfile,
    [string]$DcsRoot = 'D:\Program Files\DCS World',
    [string]$Repo = 'D:\Desenvolvimento\AMX-A1M-Dev-main\AMX-A1M-Dev-main'   # read only: reference mission, frozen options helper and the protected-files guard
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$fork = $PSScriptRoot                         # tools\Revo (this script, the hook, the shared Lua and the suites)
$tool = $PSScriptRoot
$kcRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$suiteDir = Join-Path $tool "suites\$Suite"
$frozen = Join-Path $Repo 'Calibration\AoA\Harness\Frozen-SpeedFeel-R1'
$referenceMission = if ($ReferenceMission) { [IO.Path]::GetFullPath($ReferenceMission) } else { Join-Path $Repo 'Tools\Native\Reference\AMX_Free_Flight.miz' }
$guard = Join-Path $Repo 'Calibration\PilotFeedback\P3-CockpitPresentation\harness\Test-ProtectedFiles.ps1'
$savedGames = Join-Path $env:USERPROFILE 'Saved Games'
$normal = Join-Path $savedGames 'DCS'
$exe = Join-Path $DcsRoot 'bin-mt\DCS.exe'
$lua = Join-Path $DcsRoot 'bin\luae.exe'
$stamp = Get-Date -Format 'yyyyMMddTHHmmss'
$profileName = if ($Receiver -eq 'AMX_M') { "DCS.AMX-KC390Revo-$stamp" } else { "DCS.KC390-RefSuite-$Label-$stamp" }
$profilePattern = if ($Receiver -eq 'AMX_M') { '^DCS\.AMX-KC390Revo-[A-Za-z0-9_-]+$' } else { '^DCS\.KC390-RefSuite-[A-Za-z0-9_-]+$' }
$profilePath = Join-Path $savedGames $profileName
$run = Join-Path $kcRoot "TestEvidence\Revo\$Label-$stamp"
# Installed receiver mods are only read: the private profile gets its own copy. Native modules (Su-33, JF-17, F/A-18C) need no copy.
$receiverMods = @{ 'AMX_M' = 'AMX'; 'F-5EM' = 'F5EM_beta'; 'Su-30SM' = 'Su-30_EFM_V2.8.07b'; 'Su-35S' = 'Su-35_EFM_V2.0.46b'; 'A-4E-C' = 'A-4E-C'; 'UH-60L' = 'uh60l' }
$receiverSource = if ($receiverMods.ContainsKey($Receiver)) { Join-Path $normal ('Mods\aircraft\' + $receiverMods[$Receiver]) } else { $null }
function Get-TreeSignature([string]$Path) {
    if (-not $Path) { return $null }
    $lines = Get-ChildItem -LiteralPath $Path -Recurse -File -Force | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName.Substring($Path.Length), $_.Length, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    return [BitConverter]::ToString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))))
}
if ($receiverSource -and -not (Test-Path -LiteralPath $receiverSource -PathType Container)) { throw "Receiver mod not installed: $receiverSource" }
$receiverSignature = Get-TreeSignature $receiverSource

function Get-DcsProcesses {
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object { (([string]$_.ProcessName) -replace '\.exe$', '') -iin @('DCS', 'DCS_updater', 'ModelViewer2') })
}
function Assert-NoDcs([string]$Where) {
    $found = @(Get-DcsProcesses)
    if ($found.Count -gt 0) { throw "DCS is running ($($found.Id -join ',')) $Where - refused; nobody's DCS is ever touched." }
}
function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
function Snapshot([string]$Name) {
    $path = Join-Path $run $Name
    $null = & $guard -Action Snapshot -Path $path
    return $path
}
# PowerShell data -> Lua literal. Keys that look like integers become numeric keys (pylon / station numbers).
function ConvertTo-LuaLiteral($Value) {
    if ($null -eq $Value) { return 'nil' }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [string]) { return '"' + ($Value -replace '\\', '\\' -replace '"', '\"' -replace "`r", '\r' -replace "`n", '\n') + '"' }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single]) {
        return ([double]$Value).ToString('R', [Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $parts = foreach ($k in $Value.Keys) {
            $key = if ([string]$k -match '^-?\d+$') { "[$k]" } else { '[' + (ConvertTo-LuaLiteral ([string]$k)) + ']' }
            "$key=$(ConvertTo-LuaLiteral $Value[$k])"
        }
        return '{' + ($parts -join ',') + '}'
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return '{' + ((@($Value) | ForEach-Object { ConvertTo-LuaLiteral $_ }) -join ',') + '}'
    }
    throw "Unsupported value type $($Value.GetType().FullName)"
}

# ---- suite definition -----------------------------------------------------------------------------------------------------------
foreach ($p in @((Join-Path $suiteDir 'suite.json'), (Join-Path $suiteDir 'export.lua'), (Join-Path $tool 'qa9_common.lua'), (Join-Path $fork 'qa9_hook_r3.lua'),
        (Join-Path $tool 'make_mission.lua'), (Join-Path $tool 'make_options.lua'), $referenceMission, $guard, $exe, $lua, (Join-Path $normal 'Config\options.lua'))) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Missing prerequisite $p" }
}
$def = Get-Content -LiteralPath (Join-Path $suiteDir 'suite.json') -Raw | ConvertFrom-Json -AsHashtable
if ($Overrides) { foreach ($kv in (ConvertFrom-Json $Overrides -AsHashtable).GetEnumerator()) { $def[$kv.Key] = $kv.Value } }
$startKind = [string]$def['start']
if ($startKind -notin @('hot', 'cold', 'air')) { throw "suite.start must be hot, cold or air" }
$serverFile = Join-Path $suiteDir 'server.lua'
$hasServer = (Test-Path -LiteralPath $serverFile -PathType Leaf) -and ($def.ContainsKey('server') -and [bool]$def['server'])
if ($TimeoutS -le 0) { $TimeoutS = if ($def.ContainsKey('timeout_s')) { [int]$def['timeout_s'] } else { 600 } }
$maxModel = if ($def.ContainsKey('max_model_s')) { [int]$def['max_model_s'] } else { 480 }

$def['player_type'] = $Receiver
$moduleRootFull = $kcRoot
if (-not (Test-Path -LiteralPath (Join-Path $moduleRootFull 'Entry\KC-390.lua') -PathType Leaf)) { throw 'Missing KC-390 entry' }
if (Test-Path -LiteralPath $profilePath) { throw 'Private profile must be new.' }
if (-not $DryRun) { Assert-NoDcs 'before the run' }
foreach ($path in @($savedGames, $normal)) {
    if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked path refused: $path" }
}
New-Item -ItemType Directory -Path $run | Out-Null
$before = Snapshot 'protected-before.json'

# ---- mission -------------------------------------------------------------------------------------------------------------------
$miz = Join-Path $run "f-$Suite.miz"
$stage = Join-Path $run 'mission-stage'
New-Item -ItemType Directory -Path $stage | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($referenceMission)
try {
    foreach ($entry in $zip.Entries) {
        if ($entry.FullName -notin @('mission', 'options', 'warehouses', 'theatre', 'l10n/DEFAULT/dictionary', 'l10n/DEFAULT/mapResource')) { continue }
        $dest = Join-Path $stage $entry.FullName
        New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $false)
    }
} finally { $zip.Dispose() }
# The reference mission carries immortal=true in its own options (it overrides the player's profile). Suites that need a mortal player (damage) say so.
if ($def.ContainsKey('mortal') -and [bool]$def['mortal']) {
    $optPath = Join-Path $stage 'options'
    $optText = [IO.File]::ReadAllText($optPath)
    if ($optText -notmatch '\["immortal"\] = true') { throw 'Reference mission options carry no immortal flag to clear' }
    [IO.File]::WriteAllText($optPath, ($optText -replace '\["immortal"\] = true', '["immortal"] = false'), [Text.UTF8Encoding]::new($false))
}
$missionKeys = @('start', 'fuel', 'air_alt', 'air_speed', 'heading_deg', 'x', 'y', 'payload', 'weather', 'start_time', 'date', 'livery', 'radio', 'properties', 'player_category', 'player_type')
$missionOpts = [ordered]@{}
foreach ($k in $missionKeys) { if ($def.ContainsKey($k) -and $null -ne $def[$k]) { $missionOpts[$k] = $def[$k] } }
if (-not $missionOpts.Contains('fuel')) { $missionOpts['fuel'] = 1500 }
$optsPath = Join-Path $run 'mission-options.lua'
[IO.File]::WriteAllText($optsPath, "return $(ConvertTo-LuaLiteral $missionOpts)`n", [Text.UTF8Encoding]::new($false))
$builder = if ($NativeReference) { 'prepare_a4_reference.lua' } else { 'make_mission.lua' }
$build = @(& $lua (Join-Path $tool $builder) $stage.Replace('\', '/') $optsPath.Replace('\', '/') 2>&1)
if ($LASTEXITCODE -ne 0 -or ($build -join "`n") -notmatch 'P4_START_MISSION_OK') { throw "Mission build failed: $($build -join ' ')" }
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $miz)

function Get-KnownJoystickNames {
    $names = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    $root = Join-Path $normal 'Config\Input'
    foreach ($file in @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.diff.lua' -ErrorAction SilentlyContinue)) {
        if ($file.Directory.Name -ine 'joystick') { continue }
        $name = $file.Name -replace '\.diff\.lua$', ''
        if ($name -match '\{[0-9A-Fa-f-]{36}\}$') { [void]$names.Add($name) }
    }
    return @($names)
}
function Write-DisabledDevices([string]$Path, [string[]]$Names) {
    $lines = @('local disabled = {', "`t[""devices""] = {")
    foreach ($name in $Names) { $lines += ("`t`t[{0}] = true," -f ('"' + ($name -replace '\\', '\\\\' -replace '"', '\"') + '"')) }
    $lines += @("`t},", "`t[""pnp""] = false,", '}', 'return disabled')
    [IO.File]::WriteAllText($Path, (($lines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
}

# ---- window capture (PrintWindow, as the project's Window-M1.ps1) ------------------------------------------------------------------
Add-Type -AssemblyName System.Drawing
if (-not ('QA9WindowShot' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class QA9WindowShot {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rectangle);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr window, out Rect rectangle);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr device, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    private delegate bool WindowCallback(IntPtr window, IntPtr argument);
    [DllImport("user32.dll")] private static extern bool EnumWindows(WindowCallback callback, IntPtr argument);
    [DllImport("user32.dll", EntryPoint="GetWindowThreadProcessId")] private static extern uint WindowProcessId(IntPtr window, out uint process);
    public static IntPtr FindViewport(uint process) {
        IntPtr selected = IntPtr.Zero; long largest = 0;
        EnumWindows(delegate(IntPtr window, IntPtr argument) {
            uint owner; WindowProcessId(window, out owner);
            Rect client;
            if (owner != process || !IsWindowVisible(window) || IsIconic(window) || !GetClientRect(window, out client)) return true;
            int width = client.Right - client.Left, height = client.Bottom - client.Top;
            long area = (long)width * height;
            if (width >= 480 && height >= 360 && area > largest) { selected = window; largest = area; }
            return true;
        }, IntPtr.Zero);
        return selected;
    }
}
'@
}
[void][QA9WindowShot]::SetProcessDPIAware()
function Save-DcsShot([int]$ProcessId, [string]$Path) {
    $window = [QA9WindowShot]::FindViewport([uint32]$ProcessId)
    if ($window -eq [IntPtr]::Zero) { return 'NO_WINDOW' }
    $bounds = [QA9WindowShot+Rect]::new()
    if (-not [QA9WindowShot]::GetWindowRect($window, [ref]$bounds)) { return 'NO_BOUNDS' }
    $width = $bounds.Right - $bounds.Left; $height = $bounds.Bottom - $bounds.Top
    if ($width -lt 100 -or $height -lt 100) { return 'TINY_WINDOW' }
    $bitmap = [Drawing.Bitmap]::new($width, $height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $device = $graphics.GetHdc()
        try { $ok = [QA9WindowShot]::PrintWindow($window, $device, 2) } finally { $graphics.ReleaseHdc($device) }
        if (-not $ok) { return 'PRINTWINDOW_FAILED' }
        $bitmap.Save($Path, [Drawing.Imaging.ImageFormat]::Png)
        return "OK ${width}x${height}"
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}

$process = $null
$processStarted = $null
$runFailure = $null
# ---- R4: keyboard requests (SendInput scan codes, only while this script's own DCS window is the foreground window) ------------------------------------
if (-not ('QA9Keys' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class QA9Keys {
    [StructLayout(LayoutKind.Sequential)] public struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Explicit)] public struct InputUnion { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
    [StructLayout(LayoutKind.Sequential)] public struct INPUT { public uint type; public InputUnion u; }
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder text, int max);
    [DllImport("user32.dll")] private static extern IntPtr GetKeyboardLayout(uint thread);
    [DllImport("kernel32.dll")] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool GetTokenInformation(IntPtr token, int infoClass, out int info, int length, out int returned);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr SetActiveWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr SetFocus(IntPtr window);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr window, int command);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint source, uint target, bool attach);
    [DllImport("user32.dll")] private static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    public static uint ForegroundProcess() {
        IntPtr window = GetForegroundWindow();
        if (window == IntPtr.Zero) return 0;
        uint process; GetWindowThreadProcessId(window, out process);
        return process;
    }
    public static IntPtr Foreground() { return GetForegroundWindow(); }
    public static string Describe(IntPtr window) {
        if (window == IntPtr.Zero) return "none";
        StringBuilder cls = new StringBuilder(128), title = new StringBuilder(128);
        GetClassName(window, cls, 128); GetWindowText(window, title, 128);
        uint process; uint thread = GetWindowThreadProcessId(window, out process);
        return string.Format("hwnd=0x{0:X} pid={1} class={2} title={3} layout=0x{4:X}", window.ToInt64(), process, cls, title, GetKeyboardLayout(thread).ToInt64() & 0xFFFFFFFF);
    }
    public static string Elevated(uint pid) {
        IntPtr process = OpenProcess(0x1000, false, pid);
        if (process == IntPtr.Zero) return "no-access";
        try {
            IntPtr token;
            if (!OpenProcessToken(process, 0x8, out token)) return "no-token";
            try { int value; int returned; return GetTokenInformation(token, 20, out value, 4, out returned) ? (value != 0 ? "elevated" : "normal") : "unknown"; } finally { CloseHandle(token); }
        } finally { CloseHandle(process); }
    }
    // Same technique as the owner's frozen Window-M1 helper: the input desktop must be reachable (not locked), the calling thread attaches to the foreground and target threads.
    public static bool Activate(IntPtr window) {
        IntPtr desktop = OpenInputDesktop(0, false, 1);
        if (desktop == IntPtr.Zero) return false;
        CloseDesktop(desktop);
        uint ignored;
        uint current = GetCurrentThreadId();
        uint foreground = GetWindowThreadProcessId(GetForegroundWindow(), out ignored);
        uint target = GetWindowThreadProcessId(window, out ignored);
        bool attached = foreground != 0 && foreground != current && AttachThreadInput(current, foreground, true);
        bool targetAttached = target != 0 && target != current && target != foreground && AttachThreadInput(current, target, true);
        try {
            if (IsIconic(window)) ShowWindow(window, 9);
            BringWindowToTop(window);
            SetActiveWindow(window);
            SetForegroundWindow(window);
            SetFocus(window);
            return GetForegroundWindow() == window;
        } finally {
            if (targetAttached) AttachThreadInput(current, target, false);
            if (attached) AttachThreadInput(current, foreground, false);
        }
    }
    public static bool Scan(ushort code, bool up) {
        INPUT input = new INPUT(); input.type = 1;
        input.u.ki.wVk = 0; input.u.ki.wScan = code; input.u.ki.dwFlags = (uint)(0x0008 | (up ? 0x0002 : 0));
        return SendInput(1, new INPUT[] { input }, Marshal.SizeOf(typeof(INPUT))) == 1;
    }
    // the same key as a virtual-key event (what a window message loop would see as WM_KEYDOWN), for simulators that do not take the scan-code form
    public static bool Vk(ushort vk, ushort scan, bool up) {
        INPUT input = new INPUT(); input.type = 1;
        input.u.ki.wVk = vk; input.u.ki.wScan = scan; input.u.ki.dwFlags = (uint)(up ? 0x0002 : 0);
        return SendInput(1, new INPUT[] { input }, Marshal.SizeOf(typeof(INPUT))) == 1;
    }
}
'@
}
$scanCodes = @{ BACKSLASH = 0x2B; BACKSLASH_LONG = 0x2B; OEM102 = 0x56; F1 = 0x3B; F2 = 0x3C; F3 = 0x3D; F4 = 0x3E; F5 = 0x3F; F6 = 0x40; F7 = 0x41; F8 = 0x42; F9 = 0x43; F10 = 0x44 }
# BACKSLASH = scan code 0x2B (the "\" of the radio menu); _LONG is the same key held longer (the request carries the hold time); BACKSLASH_VK = the same key as a virtual-key
# event (VK_OEM_5); OEM102 = scan code 0x56, the key that prints "\" on ABNT2 / ISO keyboards. The Export script tries them one by one until the menu opens.
function Send-KeyEvent([string]$Key, [bool]$Up) {
    if ($Key -eq 'BACKSLASH_VK') { return [QA9Keys]::Vk([uint16]0xDC, [uint16]0x2B, $Up) }
    return [QA9Keys]::Scan([uint16]$scanCodes[$Key], $Up)
}
function Send-DcsKey([int]$ProcessId, [string]$Key, [int]$HoldMs) {
    if (-not $scanCodes.ContainsKey($Key) -and $Key -ne 'BACKSLASH_VK') { return 'UNKNOWN_KEY' }
    $window = [QA9WindowShot]::FindViewport([uint32]$ProcessId)
    if ($window -eq [IntPtr]::Zero) { return 'NO_WINDOW' }
    # SAFEGUARDS (coordinator, 22/11 19:38; the owner works on this PC at the same time): a key goes out ONLY while the foreground window is exactly the window of the DCS this script
    # started, checked right before every single key; the window is never brought to the front (no Activate, -AllowActivate is ignored), and nothing is sent to any other window.
    if ([QA9Keys]::Foreground() -ne $window) { return 'NO_FOREGROUND' }
    if (-not (Send-KeyEvent $Key $false)) { return 'SENDINPUT_FAILED' }
    try { Start-Sleep -Milliseconds $HoldMs } finally { [void](Send-KeyEvent $Key $true) }     # the release always goes out, or the key would stay down system-wide
    return 'OK'
}
$amxDest = Join-Path $profilePath 'Mods\aircraft\AMX'
$disabledNames = @()
try {
    foreach ($dir in @('Config', 'Config\Input', 'Scripts\Hooks', 'Logs', 'Tracks', 'ScreenShots', 'Mods\aircraft')) {
        New-Item -ItemType Directory -Path (Join-Path $profilePath $dir) -Force | Out-Null
    }
    foreach ($name in @('authdata.bin', 'network.vault', 'pluginsEnabled.lua')) {
        $src = Join-Path $normal ('Config\' + $name)
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $profilePath ('Config\' + $name)) }
    }
    $null = & robocopy $moduleRootFull (Join-Path $profilePath 'Mods\aircraft\KC-390') /E /XJ /XD '.git' 'tools' 'Missions' 'Liveries' '__pycache__' 'TestEvidence' /XF '*.pyc' /NFL /NDL /NJH /NJS /NP /R:1 /W:1
    if ($LASTEXITCODE -ge 8) { throw "robocopy KC-390 failed ($LASTEXITCODE)" }
    if ($receiverSource) {
        $null = & robocopy $receiverSource (Join-Path $profilePath ('Mods\aircraft\' + $receiverMods[$Receiver])) /E /XJ /NFL /NDL /NJH /NJS /NP /R:1 /W:1
        if ($LASTEXITCODE -ge 8) { throw "robocopy receiver mod failed ($LASTEXITCODE)" }
    }
    $global:LASTEXITCODE = 0
    $nativeGeometry = $def['opts']['tanker'] -eq 'KC130'
    $geometryModel = if ($nativeGeometry) { Join-Path $DcsRoot 'CoreMods\aircraft\AV8BNA\Shapes\KC130\kc-130_lod0.edm' } else { Join-Path $profilePath 'Mods\aircraft\KC-390\Shapes\KC-390.edm' }
    $geometryEntry = if ($nativeGeometry) { Join-Path $DcsRoot 'CoreMods\aircraft\AV8BNA\KC130.lua' } else { Join-Path $profilePath 'Mods\aircraft\KC-390\Entry\KC-390.lua' }
    $modelHash = Sha $geometryModel
    if (-not $nativeGeometry) {
        $cache = Join-Path $kcRoot ('TestEvidence\Geometry\' + $modelHash)
        New-Item -ItemType Directory -Path $cache -Force | Out-Null
        $cachedModel = Join-Path $cache 'KC-390.edm'
        if (-not (Test-Path -LiteralPath $cachedModel)) { Copy-Item -LiteralPath $geometryModel -Destination $cachedModel }
        $cachedEntry = Join-Path $cache 'KC-390.lua'
        if (-not (Test-Path -LiteralPath $cachedEntry)) { Copy-Item -LiteralPath $geometryEntry -Destination $cachedEntry }
        $geometryModel, $geometryEntry = $cachedModel, $cachedEntry
    }
    @{ Model=$geometryModel; Entry=$geometryEntry; ModelHash=$modelHash; Native=$nativeGeometry } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'geometry.json') -Encoding UTF8
    $optionsOut = Join-Path $profilePath 'Config\options.lua'
    $text = & $lua (Join-Path $tool 'make_options.lua') (Join-Path $normal 'Config\options.lua') ($optionsOut.Replace('\', '/')) 1600 900 $Receiver
    if ($LASTEXITCODE -ne 0 -or ($text -join "`n") -notmatch 'OPTIONS_WRITTEN') { throw 'Options generation failed' }
    $disabledNames = Get-KnownJoystickNames
    Write-DisabledDevices (Join-Path $profilePath 'Config\Input\disabled.lua') $disabledNames
    Copy-Item -LiteralPath (Join-Path $suiteDir 'export.lua') -Destination (Join-Path $profilePath 'Scripts\Export.lua')
    Copy-Item -LiteralPath (Join-Path $tool 'qa9_common.lua') -Destination (Join-Path $profilePath 'Scripts\qa9_common.lua')
    Copy-Item -LiteralPath (Join-Path $fork 'qa9_hook_r3.lua') -Destination (Join-Path $profilePath 'Scripts\Hooks\qa9-hook.lua')
    if ($hasServer) { Copy-Item -LiteralPath $serverFile -Destination (Join-Path $profilePath 'Scripts\qa9_server.lua') }
    foreach ($extra in @(Get-ChildItem -LiteralPath $suiteDir -File -Filter '*.lua' | Where-Object { $_.Name -notin @('export.lua', 'server.lua') })) {
        Copy-Item -LiteralPath $extra.FullName -Destination (Join-Path $profilePath ('Scripts\' + $extra.Name))
    }
    $ExportChain = 'None'
    $combined = 'false'
    $cameraOnly = 'false'
    $serverCfg = if ($def.ContainsKey('server_cfg')) { $def['server_cfg'] } else { @{} }
    $suiteOpts = if ($def.ContainsKey('opts')) { $def['opts'] } else { @{} }
    # Opt-in (opts.scp01_bridge): the owner's SCP-01 radar Export bridge is copied, read only, into the private profile; the suite's export.lua chains it.
    if ($suiteOpts -is [System.Collections.IDictionary] -and $suiteOpts.Contains('scp01_bridge') -and [bool]$suiteOpts['scp01_bridge']) {
        $realScp = Join-Path $normal 'Scripts\AMX_SCP01_Radar_Export_bridge.lua'
        if (-not (Test-Path -LiteralPath $realScp -PathType Leaf)) { throw "The owner's SCP-01 radar bridge is missing: $realScp" }
        Copy-Item -LiteralPath $realScp -Destination (Join-Path $profilePath 'Scripts\AMX_SCP01_Radar_Export_bridge.lua')
    }
    # A control run (player_type other than AMX_M, e.g. a stock aircraft) only compares engine behaviour; it never exercises the AMX cockpit.
    $playerType = $Receiver
    $isControl = ($playerType -cne 'AMX_M').ToString().ToLowerInvariant()
    $cfgPath = Join-Path $profilePath 'Scripts\p4-config.lua'
    $cfgLines = @(
        "return {schema='AMX_P4_PROBE_1',profile='$profileName',aircraft='$playerType',control=$isControl,scenario='$Suite',suite='$Suite',label='$Label',start='$startKind',",
        "interval_s=1.0,max_model_s=$maxModel,load_laser_export=$combined,load_camera_bridge=$cameraOnly,export_chain='$ExportChain',",
        "server=$($hasServer.ToString().ToLowerInvariant()),server_delay_s=$(if ($def.ContainsKey('server_delay_s')) { [double]$def['server_delay_s'] } else { 2.0 }),",
        "server_cfg=$(ConvertTo-LuaLiteral $serverCfg),opts=$(ConvertTo-LuaLiteral $suiteOpts)}")
    [IO.File]::WriteAllText($cfgPath, (($cfgLines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
    $syntaxTargets = @('Scripts\Export.lua', 'Scripts\qa9_common.lua', 'Scripts\Hooks\qa9-hook.lua', 'Scripts\p4-config.lua',     'Config\options.lua', 'Mods\aircraft\KC-390\entry.lua')
    if ($hasServer) { $syntaxTargets += 'Scripts\qa9_server.lua' }
    foreach ($script in $syntaxTargets) {
        $path = (Join-Path $profilePath $script).Replace('\', '/')
        $check = @(& $lua -e "assert(_VERSION=='Lua 5.1');assert(loadfile([[$path]]));print('P4_SYNTAX_OK')" 2>&1)
        if ($LASTEXITCODE -ne 0 -or ($check -join "`n") -notmatch 'P4_SYNTAX_OK') { throw "Lua syntax failed: $script $($check -join ' ')" }
    }
    $manifestPath = Join-Path $moduleRootFull 'candidate-manifest.json'
    $manifest = [ordered]@{
            Schema = 'KC390_REVO_RUN_1'; Suite = $Suite; Label = $Label; Receiver = $Receiver; Profile = $profileName; ModuleRoot = $moduleRootFull; ExportChain = $ExportChain
        ModuleBuildId = $(if (Test-Path -LiteralPath $manifestPath) { [string](Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -Depth 80 -DateKind String).BuildId } else { $null })
        Definition = $def
        Files = [ordered]@{ Export = Sha (Join-Path $suiteDir 'export.lua'); Common = Sha (Join-Path $tool 'qa9_common.lua'); Hook = Sha (Join-Path $fork 'qa9_hook_r3.lua')
            Config = Sha $cfgPath; Mission = Sha $miz; Runner = Sha $PSCommandPath }
        DisabledJoysticks = $disabledNames; ProtectedStateBefore = Sha $before; StartedUtc = [DateTime]::UtcNow.ToString('o')
    }
    [IO.File]::WriteAllText((Join-Path $run 'run.json'), (($manifest | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))

    if ($DryRun) {
        Write-Output "P4_DRY_RUN|$Suite|profile built and syntax-checked; DCS not launched|$profileName"
    } else {
        $links = @(Get-ChildItem -LiteralPath $profilePath -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })
        if ($links.Count -gt 0) { throw 'Reparse point in staged private profile; launch refused' }
        Assert-NoDcs 'immediately before launch'
        $process = Start-Process -FilePath $exe -WorkingDirectory $DcsRoot -PassThru -ArgumentList @('--no-launcher', '-w', $profileName, '--force_disable_VR', '--mission', ('"' + $miz + '"'))
        $processStarted = $process.StartTime.ToUniversalTime()
        [IO.File]::WriteAllText((Join-Path $run 'owned-process.json'),
            (([ordered]@{ProcessId = $process.Id; StartedUtc = $processStarted.ToString('o'); Executable = $exe; Profile = $profileName} | ConvertTo-Json) + "`n"))
        Write-Output "P4_STARTED|pid=$($process.Id)|$Suite|$profileName"
        $logs = Join-Path $profilePath 'Logs'
        $done = Join-Path $logs 'p4-done.txt'
        $jsonl = Join-Path $logs 'p4-probe.jsonl'
        $shotReq = Join-Path $logs 'qa9-shot-req.txt'
        $shotDir = Join-Path $run 'shots'
        $shotsDone = 0
        $keyReq = Join-Path $logs 'r4-key-req.txt'
        $keyAck = Join-Path $logs 'r4-key-ack.txt'
        $keysDone = 0
        $keyDiag = $false
        $keyShots = 0
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $lastReport = -30
        while ($true) {
            if (Test-Path -LiteralPath $done) { Write-Output 'P4_DONE_MARKER'; break }
            $process.Refresh()
            if ($process.HasExited) { Write-Output "P4_PROCESS_EXITED|code=$($process.ExitCode)"; break }
            $nativeLog = Join-Path $logs 'dcs.log'
            if ((Test-Path -LiteralPath $nativeLog) -and (Select-String -LiteralPath $nativeLog -Pattern '# C[0-9A-F]{7} (ACCESS_VIOLATION|EXCEPTION)|Minidump created' -Quiet)) {
                Write-Output 'P4_NATIVE_EXCEPTION|acquisition stopped; original modules untouched'
                break
            }
            if ($watch.Elapsed.TotalSeconds -gt $TimeoutS) { Write-Output "P4_TIMEOUT|${TimeoutS}s"; break }
            if (Test-Path -LiteralPath $shotReq) {
                $lines = @()
                try { $lines = @(Get-Content -LiteralPath $shotReq -ErrorAction Stop) } catch [IO.IOException] { }
                while ($shotsDone -lt $lines.Count) {
                    $parts = $lines[$shotsDone] -split '\|', 2
                    if ($parts.Count -eq 2 -and $parts[1] -match '^[A-Za-z0-9_-]+$') {
                        New-Item -ItemType Directory -Path $shotDir -Force | Out-Null
                        $file = Join-Path $shotDir ('{0:D2}-{1}.png' -f [int]$parts[0], $parts[1])
                        $r = Save-DcsShot $process.Id $file
                        Write-Output "P4_SHOT|$($parts[0])|$($parts[1])|$r"
                    }
                    $shotsDone++
                }
            }
            if (Test-Path -LiteralPath $keyReq) {
                $keyLines = @()
                try { $keyLines = @(Get-Content -LiteralPath $keyReq -ErrorAction Stop) } catch [IO.IOException] { }
                while ($keysDone -lt $keyLines.Count) {
                    $parts = $keyLines[$keysDone] -split '\|'
                    $keysDone++
                    if ($parts.Count -lt 2 -or $parts[0] -notmatch '^\d+$') { continue }
                    $seq = $parts[0]
                    $hold = if ($parts.Count -ge 3 -and $parts[2] -match '^\d+$') { [Math]::Min([int]$parts[2], 1000) } else { 150 }
                    $gap = if ($parts.Count -ge 4 -and $parts[3] -match '^\d+$') { [Math]::Min([int]$parts[3], 3000) } else { 1000 }
                    $all = 'OK'
                    if (-not $keyDiag) {
                        $keyDiag = $true
                        $vp = [QA9WindowShot]::FindViewport([uint32]$process.Id)
                        # no title / class of any other window is written down: only whether the foreground window is the DCS one
                        $fg = [QA9Keys]::Foreground()
                        Add-Content -LiteralPath $keyAck -Value ('0|DIAG|viewport=0x{0:X}|foreground_is_dcs={1}|dcs={2}|runner={3}' -f $vp.ToInt64(), ($fg -eq $vp), [QA9Keys]::Elevated([uint32]$process.Id), [QA9Keys]::Elevated([uint32]$PID))
                    }
                    foreach ($key in ($parts[1] -split ',')) {
                        $r = Send-DcsKey $process.Id $key.Trim() $hold
                        Add-Content -LiteralPath $keyAck -Value "$seq|KEY|$($key.Trim())|$r"
                        Write-Output "P4_KEY|$seq|$($key.Trim())|$r"
                        if ($r -eq 'OK' -and $keyShots -lt 6) {
                            # what the key did, for the report: the first six keys of the flight get a picture of the screen half a second later
                            $keyShots++
                            Start-Sleep -Milliseconds 500
                            New-Item -ItemType Directory -Path $shotDir -Force | Out-Null
                            $rs = Save-DcsShot $process.Id (Join-Path $shotDir ('K{0}-after-{1}.png' -f $seq, $key.Trim()))
                            Write-Output "P4_SHOT|K$seq|after-$($key.Trim())|$rs"
                        }
                        if ($r -ne 'OK') { $all = $r; break }
                        Start-Sleep -Milliseconds $gap
                    }
                    Add-Content -LiteralPath $keyAck -Value "$seq|DONE|$all"
                }
            }
            if ($watch.Elapsed.TotalSeconds - $lastReport -ge 20) {
                $lastReport = $watch.Elapsed.TotalSeconds
                $size = if (Test-Path -LiteralPath $jsonl) { (Get-Item -LiteralPath $jsonl).Length } else { 0 }
                $lastStep = ''
                if ($size -gt 0) {
                    try {
                        $stream = [IO.File]::Open($jsonl, 'Open', 'Read', 'ReadWrite')
                        try {
                            $take = [Math]::Min($stream.Length, 6000)
                            $null = $stream.Seek($stream.Length - $take, 'Begin')
                            $buffer = New-Object byte[] $take
                            $null = $stream.Read($buffer, 0, $take)
                            $tail = [Text.Encoding]::UTF8.GetString($buffer)
                            $m = [regex]::Matches($tail, '"step":"([A-Za-z_0-9]+)"')
                            if ($m.Count) { $lastStep = $m[$m.Count - 1].Groups[1].Value }
                        } finally { $stream.Dispose() }
                    } catch [IO.IOException] { }
                }
                Write-Output ('P4_WAIT|{0:N0}s|log={1}B|step={2}' -f $watch.Elapsed.TotalSeconds, $size, $lastStep)
            }
            Start-Sleep -Milliseconds 250
        }
        Start-Sleep -Seconds 3
    }
}
catch {
    $runFailure = $_
    Write-Output ('P4_EXECUTION_ERROR|' + $_.Exception.Message)
}
finally {
    if ($process) {
        # RULE 0 (owner): this script never touches a process it did not start. The ONLY process it may stop is the DCS it launched itself
        # (PID + start time + path captured at launch). Normal end of the probe = graceful CloseMainWindow() and a long wait; a forced stop of that one PID
        # happens only if the graceful close is still pending after -GraceCloseS; nothing is ever looked up by name or found by scanning.
        try {
            $process.Refresh()
            if (-not $process.HasExited) {
                $live = Get-Process -Id $process.Id -ErrorAction Stop
                if ($live.StartTime.ToUniversalTime() -ne $processStarted -or $live.Path -cne $exe) { throw 'Process identity changed; refusing to touch it' }
                [void]$process.CloseMainWindow()
                if (-not $process.WaitForExit($GraceCloseS * 1000)) {
                    Write-Output "P4_OWN_PROCESS_HUNG|pid=$($process.Id)|graceful close still pending after ${GraceCloseS}s"
                    $live = Get-Process -Id $process.Id -ErrorAction Stop
                    if ($live.StartTime.ToUniversalTime() -ne $processStarted -or $live.Path -cne $exe) { throw 'Process identity changed; refusing to stop it' }
                    Stop-Process -Id $process.Id
                    if (-not $process.WaitForExit(30000)) { Write-Output 'P4_DCS_FAILED_TO_STOP' }
                }
            }
        } catch [Microsoft.PowerShell.Commands.ProcessCommandException] {
            Write-Output 'P4_OWN_PROCESS_ALREADY_GONE'
        } catch {
            Write-Output ('P4_STOP_ERROR|' + $_.Exception.Message)
            if (-not $runFailure) { $runFailure = $_ }
        }
    }
    foreach ($name in @('p4-probe.jsonl', 'p4-done.txt', 'p4-hook.log', 'qa9-server.log', 'qa9-shot-req.txt', 'p4-laser-export-error.txt', 'dcs.log', 'r3-radio.log', 'r3-menu.log', 'r3-events.txt', 'r3-menu-req.txt', 'r4-key-req.txt', 'r4-key-ack.txt', 'AMX_SCP01_radar_export.txt')) {
        $src = Join-Path $profilePath ('Logs\' + $name)
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $run $name) }
    }
    if (-not $DryRun -and -not (Test-Path -LiteralPath (Join-Path $profilePath 'Logs\p4-done.txt'))) {
        $keep = Join-Path $run 'incomplete-logs'
        if (Test-Path -LiteralPath (Join-Path $profilePath 'Logs')) {
            $null = & robocopy (Join-Path $profilePath 'Logs') $keep /E /XJ /NFL /NDL /NJH /NJS /NP /R:1 /W:1
            $global:LASTEXITCODE = 0
        }
    }
    foreach ($name in @('Scripts\p4-config.lua', 'Config\options.lua')) {
        $src = Join-Path $profilePath $name
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $run (Split-Path -Leaf $name)) }
    }
}

$remaining = @(Get-DcsProcesses)
if ($remaining.Count -gt 0 -and -not $DryRun) { throw "DCS is still running ($($remaining.Id -join ',')); profile kept." }
if (-not $KeepProfile) {
    $full = [IO.Path]::GetFullPath($profilePath)
    if (-not $full.StartsWith([IO.Path]::GetFullPath($savedGames) + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $full) -cnotmatch $profilePattern) {
        throw 'Refusing to remove non-RefSuite path'
    }
    if (Test-Path -LiteralPath $full) {
        if ((Get-Item -LiteralPath $full -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked private root; kept' }
        $links = @(Get-ChildItem -LiteralPath $full -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })
        if ($links.Count -gt 0) { throw 'Unexpected reparse point inside private profile; kept.' }
        foreach ($secret in @('authdata.bin', 'network.vault')) {
            $copy = Join-Path $full ('Config\' + $secret)
            if (Test-Path -LiteralPath $copy) { Remove-Item -LiteralPath $copy -Force }
        }
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}
$afterPath = Join-Path $run 'protected-compare.txt'
$compareOutput = & pwsh -NoProfile -File $guard -Action Compare -Path $before 2>&1
$identical = ($LASTEXITCODE -eq 0)
[IO.File]::WriteAllText($afterPath, (($compareOutput -join "`n") + "`n"))
$jsonlCopy = Join-Path $run 'p4-probe.jsonl'
$rows = if (Test-Path -LiteralPath $jsonlCopy) { @(Get-Content -LiteralPath $jsonlCopy).Count } else { 0 }
$doneCopy = Join-Path $run 'p4-done.txt'
$doneText = if (Test-Path -LiteralPath $doneCopy) { (Get-Content -LiteralPath $doneCopy -Raw).Trim() } else { 'NO_DONE_MARKER' }
$errorRows = if (Test-Path -LiteralPath $jsonlCopy) { @(Select-String -LiteralPath $jsonlCopy -Pattern '"kind":"ERROR"' -SimpleMatch).Count } else { 0 }
$shotCount = if (Test-Path -LiteralPath (Join-Path $run 'shots')) { @(Get-ChildItem -LiteralPath (Join-Path $run 'shots') -Filter *.png).Count } else { 0 }
$summary = [ordered]@{
    Suite = $Suite; Label = $Label; Run = $run; Rows = $rows; Done = $doneText; ProtectedStateIdentical = $identical
    ProfileRemoved = (-not $KeepProfile); ErrorRows = $errorRows; Shots = $shotCount; DryRun = [bool]$DryRun
    AcquisitionComplete = ((-not $DryRun) -and (Test-Path -LiteralPath $doneCopy) -and $errorRows -eq 0 -and $doneText -match 'FINISHED')
}
[IO.File]::WriteAllText((Join-Path $run 'result.json'), (($summary | ConvertTo-Json -Depth 5) + "`n"), [Text.UTF8Encoding]::new($false))
Write-Output ('P4_RESULT|{0}|{1}|rows={2}|done={3}|protected_identical={4}|{5}' -f $Suite, $Label, $rows, $doneText, $identical, $run)
if (-not $identical) { throw 'Protected state changed!' }
$receiverUnchanged = (Get-TreeSignature $receiverSource) -eq $receiverSignature
Write-Output ('REVO_RECEIVER_MOD_UNCHANGED|{0}|{1}' -f $Receiver, $receiverUnchanged)
if (-not $receiverUnchanged) { throw "The installed $Receiver mod changed during the run!" }
if ($runFailure) { throw $runFailure }
if (-not $DryRun -and -not $summary.AcquisitionComplete) { throw 'Acquisition did not complete; retained logs contain the failure evidence' }
