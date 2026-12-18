param([string]$Vivado='vivado.bat')
$ErrorActionPreference='Stop'
New-Item -ItemType Directory -Force -Path (Join-Path $PSScriptRoot 'evidence') | Out-Null
Push-Location $PSScriptRoot
try {
    foreach($step in @('create_project','verify_v3')) {
        & $Vivado -mode batch -source "scripts/$step.tcl" -log "evidence/$step.log" -journal "evidence/$step.jou"
        if($LASTEXITCODE -ne 0){throw "$step failed; inspect evidence/$step.log"}
    }
    Get-Content -LiteralPath 'evidence/codec_summary.txt','evidence/controller_summary.txt','evidence/uart_summary.txt','evidence/feedback_summary.txt','evidence/guarded_feedback_summary.txt','evidence/reference_scrub_benchmark_summary.txt','evidence/guarded_scrub_benchmark_summary.txt'
} finally {Pop-Location}
