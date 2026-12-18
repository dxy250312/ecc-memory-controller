# Run only after programming the style3 .bit and pressing S4 once.
# This explicit acceptance test overwrites address 9, then ALL 256 words via MBIST.
param(
    [Parameter(Mandatory=$true)][ValidatePattern('^COM[0-9]+$')][string]$Port,
    [string]$Python='python'
)
$ErrorActionPreference='Stop'
$projectRoot=$PSScriptRoot
$resultDir=Join-Path $projectRoot ('board_results\'+(Get-Date -Format 'yyyyMMdd_HHmmss'))
New-Item -ItemType Directory -Path $resultDir -ErrorAction Stop | Out-Null
$client=Join-Path $projectRoot 'host\ecc_console.py'
if(Test-Path -LiteralPath (Join-Path $projectRoot 'host\vendor\serial')){
    $client=Join-Path $projectRoot 'host\ecc_console_local.py'
}
function Invoke-BoardStep([string]$Step,[string[]]$ClientArgs) {
    Write-Host "Running $Step ..."
    $outputLines=& $Python $client --port $Port @ClientArgs 2>&1
    $exitCode=$LASTEXITCODE
    $outputLines | Set-Content -LiteralPath (Join-Path $resultDir ($Step+'.json')) -Encoding UTF8
    $outputLines | ForEach-Object {Write-Host $_}
    if($exitCode -ne 0){throw "Step $Step failed; retained logs: $resultDir"}
    return (($outputLines -join "`n") | ConvertFrom-Json)
}
$initial=Invoke-BoardStep '01_initial_stats' @('stats')
if(!$initial.initialized -or $initial.progress_style -ne 3){throw 'Expected initialized style3 bitstream'}
$demo=Invoke-BoardStep '02_demo' @('demo')
if($demo.result -ne 'DEMO_PASS'){throw 'Functional demo did not pass'}
$bist=Invoke-BoardStep '03_bist' @('bist')
if(!$bist.bist_done -or $bist.bist_fail -or $bist.bist_operations -ne 2560){throw 'March C- check failed'}
$disabled=Invoke-BoardStep '04_disable_scrub' @('scrub','0')
$budget=Invoke-BoardStep '05_progress_budget' @('progress','--budget','4096')
$enabled=Invoke-BoardStep '06_enable_progress_scrub' @('scrub','1','--mode','3','--interval','0','--limit','128')
$bench=Invoke-BoardStep '07_benchmark' @('bench','--count','4096')
if($bench.status -ne 0 -or $bench.read_operations -ne 4096 -or $bench.scrubs_during_benchmark -le 0){throw 'Board benchmark check failed'}
$final=Invoke-BoardStep '08_final_stats' @('stats')
if(!$final.scrub_enabled -or $final.scan_budget -ne 4096 -or $final.scan_rounds -le 0){throw 'Progress scrub statistics failed'}
$summary=[ordered]@{result='BOARD_CHECK_PASS';port=$Port;time=(Get-Date -Format 'o');progress_style=3;demo_pass=$true;bist_operations=$bist.bist_operations;read_operations=$bench.read_operations;benchmark_cycles=$bench.cycles;scrubs_during_benchmark=$bench.scrubs_during_benchmark;scan_rounds=$final.scan_rounds;flash_written=$false;logs=$resultDir}
$summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $resultDir 'summary.json') -Encoding UTF8
$summary | ConvertTo-Json | Write-Output
