[CmdletBinding()]
param(
    [string]$DcsRoot = 'D:\Program Files\DCS World',
    [ValidateSet('bin', 'bin-mt')][string]$DcsBin = 'bin-mt',
    [string]$NormalProfile = (Join-Path $env:USERPROFILE 'Saved Games\DCS'),
    [ValidateSet('Damage', 'Takeoff', 'Landing', 'Fans', 'Wings', 'Missile', 'Glass', 'Doors', 'Views', 'ViewsAir', 'Revo', 'Turns')][string]$Scenario = 'Damage',
    [ValidateSet('Tor', 'Strela10')][string]$MissileSystem = 'Tor',
    [ValidateSet('FA-18C_hornet', 'AMX_M', 'F-5EM', 'Su-30SM', 'Su-33', 'Su-35S', 'A-4E-C', 'JF-17')][string]$Receiver = 'FA-18C_hornet',
    [ValidateSet('KC-390', 'KC130', 'KC135MPRS')][string]$Tanker = 'KC-390',
    [ValidateSet('Left', 'Right')][string]$WingSide = 'Left',
    [string]$Livery = '',
    [ValidateRange(0, 500)][int]$ObserveSeconds = 0,
    [switch]$CaptureTanker,
    [switch]$CaptureReceiver,
    [switch]$OriginalMission,
    [string]$ModelRoot = '',
        [switch]$Render,
    [ValidateRange(120, 600)][int]$TimeoutSeconds = 360
)

$ErrorActionPreference = 'Stop'
$useRendering = $Render -or $Scenario -in @('Fans', 'Wings', 'Missile', 'Glass', 'Doors', 'Views', 'ViewsAir', 'Revo')
$root = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$lua = Join-Path $DcsRoot 'bin\luae.exe'
& $lua (Join-Path $PSScriptRoot 'check_ai.lua') $root
if ($LASTEXITCODE -ne 0) { throw 'Local AI configuration validation failed.' }
$existing = @(Get-Process | Where-Object { $_.ProcessName -in @('DCS', 'DCS_updater') })
if ($existing.Count) { throw 'DCS is already running; no other process will be touched.' }
$identifier = 'KC390-AI-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
$work = Join-Path $root ('TestEvidence\' + $identifier)
$profileName = 'DCS.' + $identifier
$testProfile = Join-Path (Split-Path -Parent $NormalProfile) $profileName
$modLink = Join-Path $testProfile 'Mods\aircraft\KC-390'
$testedRoot = if ($ModelRoot) { [IO.Path]::GetFullPath($ModelRoot) } else { $root }
$normalConfig = Join-Path $NormalProfile 'Config'
$optionsPath = Join-Path $normalConfig 'options.lua'
$optionsHash = (Get-FileHash -LiteralPath $optionsPath -Algorithm SHA256).Hash
$tracked = @('Entry\KC-390.lua', 'Entry\KC-390_SFM.lua', 'Shapes\KC-390.lods', 'Shapes\KC-390.edm', 'Shapes\KC-390_lod01.edm', 'Shapes\KC-390_lod02.edm', 'Shapes\KC-390_lod03.edm', 'Shapes\KC-390_collision.edm')
$tracked += @('Shapes\KC-390_NoseCone.edm', 'Shapes\KC-390_WingLeft.edm', 'Shapes\KC-390_WingRight.edm', 'Shapes\KC-390_CargoDoor.edm')
$missionName = if ($Scenario -in @('Takeoff', 'Fans', 'Glass', 'Doors', 'Views')) { 'KC-390 Takeoff Test.miz' } elseif ($Scenario -eq 'Revo') { 'KC-390 REVO Test.miz' } else { 'KC-390 AI Test.miz' }
$tracked += @('tools\check_ai.lua', 'tools\prepare_ai_test.lua', 'tools\validate_ai.ps1', ('Missions\QuickStart\' + $missionName))
if ($Scenario -eq 'Missile') { $tracked += 'tools\missile_damage_test.lua' }
$sourceHashes = @{}
foreach ($relative in $tracked) { $sourceHashes[$relative] = (Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256).Hash }
# Installed receiver mods are only ever read: the temporary profile gets its own copy, and the original must be unchanged afterwards.
$receiverMods = @{ 'AMX_M' = 'AMX'; 'F-5EM' = 'F5EM_beta'; 'Su-30SM' = 'Su-30_EFM_V2.8.07b'; 'Su-35S' = 'Su-35_EFM_V2.0.46b'; 'A-4E-C' = 'A-4E-C' }
$receiverSource = $null
if ($Scenario -eq 'Revo' -and $receiverMods.ContainsKey($Receiver)) {
    $receiverSource = Join-Path $NormalProfile ('Mods\aircraft\' + $receiverMods[$Receiver])
    if (-not (Test-Path -LiteralPath $receiverSource -PathType Container)) { throw "Receiver mod not installed: $receiverSource" }
}
function Get-TreeSignature([string]$Path) {
    if (-not $Path) { return $null }
    $lines = Get-ChildItem -LiteralPath $Path -Recurse -File -Force | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName.Substring($Path.Length), $_.Length, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))
    return [BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($bytes))
}
$receiverSignature = Get-TreeSignature $receiverSource
function Test-NativeCompletion {
    if (Test-Path -LiteralPath (Join-Path $testProfile 'kc390-complete.txt')) { return $true }
    $log = Join-Path $testProfile 'Logs\dcs.log'
    if (Test-Path -LiteralPath $log) {
        return [bool](Select-String -LiteralPath $log -Pattern 'KC390_AI_RESULT (OBSERVED|PASS|FAIL|ERROR)' -Quiet)
    }
    return $false
}
$process = $null
$createdProfile = $false
$timedOut = $false
$controlledStop = $false
$exitCode = $null
if ((Test-Path -LiteralPath $testProfile) -or (Test-Path -LiteralPath $work)) { throw 'Refusing to reuse an existing test directory.' }
[System.IO.Directory]::CreateDirectory($work) | Out-Null
Copy-Item -LiteralPath $optionsPath -Destination (Join-Path $work 'options.before.lua')
try {
    [System.IO.Directory]::CreateDirectory((Join-Path $testProfile 'Config')) | Out-Null
    $createdProfile = $true
    foreach ($directory in @('Scripts\Hooks', 'Mods\aircraft', 'Tracks')) { [System.IO.Directory]::CreateDirectory((Join-Path $testProfile $directory)) | Out-Null }
    foreach ($authFile in @('authdata.bin', 'network.vault')) {
        Copy-Item -LiteralPath (Join-Path $normalConfig $authFile) -Destination (Join-Path $testProfile ('Config\' + $authFile))
    }
    New-Item -ItemType Junction -Path $modLink -Target $testedRoot | Out-Null
    if ($receiverSource) {
        $null = & robocopy $receiverSource (Join-Path $testProfile ('Mods\aircraft\' + $receiverMods[$Receiver])) /E /XJ /NFL /NDL /NJH /NJS /NP /R:1 /W:1
        if ($LASTEXITCODE -ge 8) { throw "Copying the receiver mod failed ($LASTEXITCODE)" }
        $global:LASTEXITCODE = 0
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $root ('Missions\QuickStart\' + $missionName)), (Join-Path $work 'staged'))
    $renderMode = if ($useRendering) { 'Render' } else { 'Headless' }
    & $lua (Join-Path $PSScriptRoot 'prepare_ai_test.lua') $work $testProfile $Scenario $renderMode $WingSide $MissileSystem $Livery $Receiver $Tanker $ObserveSeconds ([int][bool]$CaptureTanker) ([int][bool]$OriginalMission) ([int][bool]$CaptureReceiver)
    if ($LASTEXITCODE -ne 0) { throw 'Mission generation failed.' }
    $testMission = Join-Path $work 'AI-validation.miz'
    [System.IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $work 'staged'), $testMission)
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = Join-Path $DcsRoot ($DcsBin + '\DCS.exe')
    $startInfo.WorkingDirectory = $DcsRoot
    $startInfo.UseShellExecute = $false
    $renderArgument = if ($useRendering) { '' } else { ' --norender' }
    $startInfo.Arguments = '-w ' + $profileName + $renderArgument + ' --no-launcher --force_disable_VR --mission "' + $testMission + '"'
    $process = [System.Diagnostics.Process]::Start($startInfo)
    Write-Output ('Isolated DCS PID={0}; mode={1}; existing sessions untouched={2}' -f $process.Id, $renderMode, ($existing.Id -join ','))
    if ($CaptureTanker -or $Scenario -in @('Wings', 'Missile', 'Glass', 'Views', 'ViewsAir')) {
        $captureDirectory = Join-Path $testProfile 'ScreenShots'
        [IO.Directory]::CreateDirectory($captureDirectory) | Out-Null
        $requestPath = Join-Path $testProfile 'wing-capture.txt'
        $lastCapture = ''
        $elapsed = [Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(250)) {
            if (Test-NativeCompletion) { $controlledStop = $true; break }
            if ($elapsed.Elapsed.TotalSeconds -ge $TimeoutSeconds) { $timedOut = $true; break }
            if (-not (Test-Path -LiteralPath $requestPath)) { continue }
            $request = (Get-Content -LiteralPath $requestPath -Raw).Trim()
            if ($request -eq $lastCapture -or $request -notmatch '^(wing|missile|glass)-[0-9]+$') { continue }
            & (Join-Path $PSScriptRoot 'livery_viewer.ps1') -Action Capture -ProcessId $process.Id -OutputPath (Join-Path $captureDirectory ($request + '.png'))
            $lastCapture = $request
        }
    } else {
        $elapsed = [Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(250)) {
            if (Test-NativeCompletion) { $controlledStop = $true; break }
            if ($elapsed.Elapsed.TotalSeconds -ge $TimeoutSeconds) { $timedOut = $true; break }
        }
    }
    if ($controlledStop -and -not $process.HasExited) {
        [void]$process.CloseMainWindow()
        if (-not $process.WaitForExit(15000)) { $process.Kill(); $process.WaitForExit() }
    }
    if ($timedOut) { $process.Kill(); $process.WaitForExit() }
    $exitCode = $process.ExitCode
    Write-Output ('DCS exit={0}; timeout={1}' -f $process.ExitCode, $timedOut)
} finally {
    if ($process) {
        if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
    $logPath = Join-Path $testProfile 'Logs\dcs.log'
    if (Test-Path -LiteralPath $logPath) { Copy-Item -LiteralPath $logPath -Destination (Join-Path $work 'dcs.log') }
    $logsDirectory = Join-Path $testProfile 'Logs'
    if (Test-Path -LiteralPath $logsDirectory) {
        Get-ChildItem -LiteralPath $logsDirectory -File | Where-Object { $_.Extension -in @('.crash', '.dmp') } | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $work }
    }
    $screenshots = Join-Path $testProfile 'ScreenShots'
    if (Test-Path -LiteralPath $screenshots) { Copy-Item -LiteralPath $screenshots -Destination (Join-Path $work 'ScreenShots') -Recurse }
    if ($createdProfile) {
        if (Test-Path -LiteralPath $modLink) { [System.IO.Directory]::Delete($modLink) }
        if (Test-Path -LiteralPath $testProfile) { Remove-Item -LiteralPath $testProfile -Recurse -Force }
    }
    $receiverUnchanged = (Get-TreeSignature $receiverSource) -eq $receiverSignature
    $optionsUnchanged = (Get-FileHash -LiteralPath $optionsPath -Algorithm SHA256).Hash -eq $optionsHash
    $sourceUnchanged = $true
    foreach ($relative in $tracked) {
        if ((Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256).Hash -ne $sourceHashes[$relative]) { $sourceUnchanged = $false }
    }
    $profileRemoved = -not (Test-Path -LiteralPath $testProfile)
    $preservation = @{ NormalOptionsUnchanged = $optionsUnchanged; SourceUnchanged = $sourceUnchanged; TemporaryProfileAndAuthRemoved = $profileRemoved; ReceiverModUnchanged = $receiverUnchanged }
    @{ Preservation = $preservation; SourceHashes = $sourceHashes; Profile = $testProfile; TimedOut = $timedOut; ControlledStop = $controlledStop; ExitCode = $exitCode; ExecutableDirectory = $DcsBin; Scenario = $Scenario; Receiver = $Receiver; WingSide = $WingSide; MissileSystem = $MissileSystem } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $work 'manifest.json') -Encoding UTF8
    $preservation | ConvertTo-Json
    Write-Output ('Evidence: {0}' -f $work)
    if (-not ($optionsUnchanged -and $sourceUnchanged -and $profileRemoved -and $receiverUnchanged)) { throw 'Preservation check failed. Inspect the evidence; no unrelated files were restored.' }
}
$resultLog = Join-Path $work 'dcs.log'
if (-not (Test-Path -LiteralPath $resultLog)) { throw 'No DCS log: the native test did not run.' }
$markers = @(Select-String -LiteralPath $resultLog -Pattern 'KC390_AI_' | ForEach-Object { $_.Line })
$markers | Write-Output
$expectedResult = if ($Scenario -in @('Wings', 'Glass', 'Doors', 'Views', 'ViewsAir', 'Revo', 'Turns')) { 'KC390_AI_RESULT OBSERVED$' } else { 'KC390_AI_RESULT PASS$' }
$nativeExceptions = @(Select-String -LiteralPath $resultLog -Pattern '# C[0-9A-F]{7} (ACCESS_VIOLATION|EXCEPTION)|Minidump created')
if ($timedOut -or ($exitCode -ne 0 -and -not $controlledStop) -or $nativeExceptions.Count -or -not ($markers -match $expectedResult) -or ($markers -match 'KC390_AI_RESULT (ERROR|FAIL)')) { throw 'Native AI validation did not pass. See the saved log.' }