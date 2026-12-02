[CmdletBinding()]
param(
    [string]$DcsRoot = 'D:\Program Files\DCS World',
    [ValidateSet('bin', 'bin-mt')][string]$DcsBin = 'bin-mt',
    [string]$NormalProfile = (Join-Path $env:USERPROFILE 'Saved Games\DCS'),
    [ValidateSet('Damage', 'Takeoff', 'Landing', 'Fans', 'Wings', 'Missile', 'Glass')][string]$Scenario = 'Damage',
    [ValidateSet('Tor', 'Strela10')][string]$MissileSystem = 'Tor',
    [ValidateSet('Left', 'Right')][string]$WingSide = 'Left',
    [string]$Livery = '',
    [switch]$AllowParallelDcs,
    [switch]$Render,
    [ValidateRange(120, 600)][int]$TimeoutSeconds = 360
)

$ErrorActionPreference = 'Stop'
$useRendering = $Render -or $Scenario -in @('Fans', 'Wings', 'Missile', 'Glass')
$root = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$lua = Join-Path $DcsRoot 'bin\luae.exe'
& $lua (Join-Path $PSScriptRoot 'check_ai.lua') $root
if ($LASTEXITCODE -ne 0) { throw 'Local AI configuration validation failed.' }
$existing = @(Get-Process | Where-Object { $_.ProcessName -in @('DCS', 'DCS_updater') })
if ($existing.Count -and -not $AllowParallelDcs) { throw 'DCS is already running. Close it first or explicitly use -AllowParallelDcs for an independent test.' }
$identifier = 'KC390-AI-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
$work = Join-Path ([System.IO.Path]::GetTempPath()) $identifier
$profileName = 'DCS.' + $identifier
$testProfile = Join-Path (Split-Path -Parent $NormalProfile) $profileName
$modLink = Join-Path $testProfile 'Mods\aircraft\KC-390'
$normalConfig = Join-Path $NormalProfile 'Config'
$optionsPath = Join-Path $normalConfig 'options.lua'
$optionsHash = (Get-FileHash -LiteralPath $optionsPath -Algorithm SHA256).Hash
$tracked = @('Entry\KC-390.lua', 'Entry\KC-390_SFM.lua', 'Shapes\KC-390.lods', 'Shapes\KC-390.edm', 'Shapes\KC-390_lod01.edm', 'Shapes\KC-390_lod02.edm', 'Shapes\KC-390_lod03.edm', 'Shapes\KC-390_collision.edm')
$tracked += @('Shapes\KC-390_NoseCone.edm', 'Shapes\KC-390_WingLeft.edm', 'Shapes\KC-390_WingRight.edm', 'Shapes\KC-390_CargoDoor.edm')
$missionName = if ($Scenario -in @('Takeoff', 'Fans', 'Glass')) { 'KC-390 Takeoff Test.miz' } else { 'KC-390 AI Test.miz' }
$tracked += @('tools\check_ai.lua', 'tools\prepare_ai_test.lua', 'tools\validate_ai.ps1', ('Missions\QuickStart\' + $missionName))
if ($Scenario -eq 'Missile') { $tracked += 'tools\missile_damage_test.lua' }
$sourceHashes = @{}
foreach ($relative in $tracked) { $sourceHashes[$relative] = (Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256).Hash }
$process = $null
$createdProfile = $false
$timedOut = $false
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
    New-Item -ItemType Junction -Path $modLink -Target $root | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $root ('Missions\QuickStart\' + $missionName)), (Join-Path $work 'staged'))
    $renderMode = if ($useRendering) { 'Render' } else { 'Headless' }
    & $lua (Join-Path $PSScriptRoot 'prepare_ai_test.lua') $work $testProfile $Scenario $renderMode $WingSide $MissileSystem $Livery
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
    if ($Scenario -in @('Wings', 'Missile', 'Glass')) {
        $captureDirectory = Join-Path $testProfile 'ScreenShots'
        [IO.Directory]::CreateDirectory($captureDirectory) | Out-Null
        $requestPath = Join-Path $testProfile 'wing-capture.txt'
        $lastCapture = ''
        $elapsed = [Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(250)) {
            if ($elapsed.Elapsed.TotalSeconds -ge $TimeoutSeconds) { $timedOut = $true; break }
            if (-not (Test-Path -LiteralPath $requestPath)) { continue }
            $request = (Get-Content -LiteralPath $requestPath -Raw).Trim()
            if ($request -eq $lastCapture -or $request -notmatch '^(wing|missile|glass)-[0-9]+$') { continue }
            & (Join-Path $PSScriptRoot 'livery_viewer.ps1') -Action Capture -ProcessId $process.Id -OutputPath (Join-Path $captureDirectory ($request + '.png'))
            $lastCapture = $request
        }
    } else {
        $timedOut = -not $process.WaitForExit($TimeoutSeconds * 1000)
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
    $optionsUnchanged = (Get-FileHash -LiteralPath $optionsPath -Algorithm SHA256).Hash -eq $optionsHash
    $sourceUnchanged = $true
    foreach ($relative in $tracked) {
        if ((Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256).Hash -ne $sourceHashes[$relative]) { $sourceUnchanged = $false }
    }
    $profileRemoved = -not (Test-Path -LiteralPath $testProfile)
    $preservation = @{ NormalOptionsUnchanged = $optionsUnchanged; SourceUnchanged = $sourceUnchanged; TemporaryProfileAndAuthRemoved = $profileRemoved }
    @{ Preservation = $preservation; SourceHashes = $sourceHashes; Profile = $testProfile; TimedOut = $timedOut; ExitCode = $exitCode; ExecutableDirectory = $DcsBin; Scenario = $Scenario; WingSide = $WingSide; MissileSystem = $MissileSystem } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $work 'manifest.json') -Encoding UTF8
    $preservation | ConvertTo-Json
    Write-Output ('Evidence: {0}' -f $work)
    if (-not ($optionsUnchanged -and $sourceUnchanged -and $profileRemoved)) { throw 'Preservation check failed. Inspect the evidence; no unrelated files were restored.' }
}
$resultLog = Join-Path $work 'dcs.log'
if (-not (Test-Path -LiteralPath $resultLog)) { throw 'No DCS log: the native test did not run.' }
$markers = @(Select-String -LiteralPath $resultLog -Pattern 'KC390_AI_' | ForEach-Object { $_.Line })
$markers | Write-Output
$expectedResult = if ($Scenario -in @('Wings', 'Glass')) { 'KC390_AI_RESULT OBSERVED$' } else { 'KC390_AI_RESULT PASS$' }
$nativeExceptions = @(Select-String -LiteralPath $resultLog -Pattern '# C[0-9A-F]{7} (ACCESS_VIOLATION|EXCEPTION)|Minidump created')
if ($timedOut -or $exitCode -ne 0 -or $nativeExceptions.Count -or -not ($markers -match $expectedResult) -or ($markers -match 'KC390_AI_RESULT (ERROR|FAIL)')) { throw 'Native AI validation did not pass. See the saved log.' }