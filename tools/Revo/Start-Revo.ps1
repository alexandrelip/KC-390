[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('AMX_M','F-5EM','FA-18C_hornet','Su-30SM','Su-33','Su-35S','A-4E-C','JF-17','UH-60L')][string]$Receiver,
    [ValidatePattern('^[A-Za-z0-9]+$')][string]$Label = 'Revo',
    [ValidateSet('KC390','KC130')][string]$Tanker = 'KC390',
    [double[]]$Tip,
    [switch]$ObserveRamp,
    [switch]$A4Reference,
    [switch]$DryRun,
    [string]$Overrides = ''
)
$ErrorActionPreference = 'Stop'
$settings = @{
    'UH-60L' = @{ tip=@(10.586,-1.568,1.325); capacity=1362; fuel_units='fraction'; generic=$true; probe_device=23; probe_action=3410; probe_value=1; probe_arg=22 }
    'AMX_M' = @{ tip=@(5.487,0.765,0.765); capacity=2790; fuel_units='kg'; generic=$false; probe_arg=22 }
    'F-5EM' = @{ tip=@(4.980,0.890,0.805); capacity=2046; generic=$true; probe_device=42; probe_action=3147; probe_value=1; probe_arg=22 }
    'FA-18C_hornet' = @{ tip=@(6.731,0.825,0.492); capacity=4900; generic=$true; probe_device=6; probe_action=3002; probe_value=1; probe_arg=22 }
    'A-4E-C' = @{ tip=@(6.966,-0.366,0.486); capacity=(5440*0.45359237); generic=$true; probe_arg=22 }
    'Su-30SM' = @{ tip=@(9.587373734,0.848763824,-0.950694561); capacity=9500; fuel_units='kg'; generic=$true; probe_cmd=4014; probe_arg=22 }
    'Su-33' = @{ tip=@(9.83,0.99,-1.10); capacity=9500; fuel_units='kg'; generic=$true; probe_cmd=155; probe_arg=22 }
    'Su-35S' = @{ tip=@(9.878104533,1.120646934,-0.958703938); capacity=11500; fuel_units='kg'; generic=$true; probe_cmd=4014; probe_arg=22 }
    'JF-17' = @{ tip=@(5.65,0.50,1.09); capacity=2325; generic=$true; probe_arg=22 }
}
$rx = $settings[$Receiver]
if ($Tip) { if ($Tip.Count -ne 3) { throw 'Tip must contain forward, up and right coordinates.' }; $rx.tip=$Tip }
if (-not $rx.ContainsKey('tip')) { throw "No verified receptacle position for $Receiver; supply -Tip from an AI reference log." }
$opts = @{
    contact_shots=$true; receiver=$Receiver; min_alt_m=1000; preset='T1L'; player_name='P4 probe pilot'; wing_name='R3 Wing'; tanker=$Tanker; ext_shots=$false
    pilot_max_s=340; post_s=$(if ($ObserveRamp) {300} else {20}); hold_tas=150; tip=$rx.tip; generic=$rx.generic
    fuel_capacity=$rx.capacity; observe_ramp=[bool]$ObserveRamp; params=@{ capture=@{ lateral=0.12; vertical=0.12; rate_lateral=0.12; rate_vertical=0.12 }; contact_close=0.15; contact_floor=0.06; contact_timeout_s=140; roll_ki=0.06; stop_at_goal=$true; full_share=0.55; refill_tries=2; max_time_s=340 }
}
foreach ($key in @('probe_cmd','probe_device','probe_action','probe_value','probe_arg','fuel_units')) { if ($rx.ContainsKey($key)) { $opts[$key]=$rx[$key] } }
if ($Receiver -eq 'FA-18C_hornet') {
    $opts.params.pitch_trim=-0.01222; $opts.params.pitch_ki=0.00001; $opts.params.fill_pitch_ki=0.00001; $opts.params.fill_pitch_ff=0
    $opts.params.pitch_kd=0; $opts.params.pitch_kv=0.024; $opts.params.fill_pitch_kv=0.024; $opts.params.roll_kp=4; $opts.params.roll_kd=0.3
}
if ($Receiver -in @('Su-30SM','Su-33','Su-35S','JF-17')) { $opts.params.pitch_attitude_kp=4; $opts.params.pitch_rate_kd=0.85; $opts.params.pitch_vs_ki=0.0014; $opts.params.pitch_ki=0; $opts.params.fill_pitch_ki=0 }
if ($Receiver -eq 'FA-18C_hornet') { $opts.params.vert_k=0.106; $opts.params.fill_vert_k=0.106; $opts.params.lat_k=0.3; $opts.params.bank_per_heading=12; $opts.params.abort=@{ lateral=50; vertical=60; along=600; speed_min=80; speed_max=285; bank=0.9; pitch=0.6 } }
if ($Receiver -eq 'Su-33') { $opts.params.abort=@{ lateral=400; vertical=100; along=600; speed_min=80; speed_max=285; bank=0.9; pitch=0.6 } }
$def = @{
    start='air'; fuel=[int]($rx.capacity*0.35); air_alt=4000; air_speed=150; heading_deg=70
    timeout_s=600; max_model_s=520; server=$true; server_delay_s=2; opts=$opts
    server_cfg=@{ preset='T1L'; tanker=$Tanker; start_behind=60; spawn_at_s=14; speed=150; tanker_pitch_deg=3.3
        tip=$rx.tip; tanker_mhz=$(if ($Receiver -eq 'AMX_M') {127.5} else {251.0}); report_s=1; arg_scan_s=1; arg_first=0; arg_last=1300; log_all_args=[bool]$ObserveRamp }
}
if ($Receiver -eq 'UH-60L') { $def.properties=@{ FuelProbeEnabled=$true }; $def.opts.helicopter=$true; $def.opts.params.helicopter=$true; $def.player_category='helicopter'; $def.air_alt=1000; $def.air_speed=70; $def.opts.hold_tas=70; $def.opts.min_alt_m=250; $def.opts.params.abort=@{ lateral=200;vertical=200;along=1000;speed_min=25;speed_max=100;bank=0.9;pitch=0.6 }; $def.server_cfg.speed=70; $def.server_cfg.tanker_pitch_deg=10; $def.server_cfg.tanker_fuel=10000 }
if ($Receiver -in @('Su-30SM','Su-35S')) { $channels=@{}; 1..10 | ForEach-Object { $channels[[string]$_]=251.0 }; $def.radio=@{ '1'=@{ channels=$channels }; '2'=@{ channels=$channels } } }
if ($Receiver -eq 'F-5EM') { $def.payload=@{ pylons=@{ '9'=@{ CLSID='{F5EM_PROBEFUEL}' } } } }
if ($Overrides) { foreach ($kv in (ConvertFrom-Json $Overrides -AsHashtable).GetEnumerator()) { $def[$kv.Key]=$kv.Value } }
$reference = ''
if ($A4Reference) {
    if ($Receiver -ne 'A-4E-C' -or $Tanker -ne 'KC390') { throw 'A4Reference requires A-4E-C with KC390.' }
    $reference = 'C:\Users\Alexandre\Saved Games\DCS\Mods\aircraft\A-4E-C\Missions\EN\QuickStart\Caucasus A-4E-C Air Refueling.miz'
    $def.server_cfg.reference_tanker=$true
    $def.opts.hold_tas=154.2
    $def.opts.params.max_time_s=480; $def.opts.pilot_max_s=480; $def.max_model_s=520; $def.opts.params.close_max=25; $def.opts.params.lat_vmax=15
    $def.opts.params.abort=@{lateral=5000;vertical=500;along=10000;speed_min=80;speed_max=285;bank=0.9;pitch=0.6}
}
& (Join-Path $PSScriptRoot 'Run-Revo.ps1') -ReferenceMission $reference -NativeReference:$A4Reference -Suite revo -Label $Label -Receiver $Receiver -Overrides ($def | ConvertTo-Json -Depth 8 -Compress) -TimeoutS 600 -GraceCloseS 30 -DryRun:$DryRun
