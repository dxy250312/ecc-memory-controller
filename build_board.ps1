param(
    [string]$Vivado='vivado.bat',
    [ValidateSet(0,3)][int]$Style=3
)
$ErrorActionPreference='Stop'
$projectRoot=$PSScriptRoot
$releaseDir=Join-Path $projectRoot "board_release\20261121\style$Style"
if(!(Get-Command $Vivado -ErrorAction SilentlyContinue)){throw "Vivado not found: $Vivado"}
New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null
Push-Location $projectRoot
try {
    & $Vivado -mode batch -source (Join-Path $projectRoot 'scripts\build_board_bitstream.tcl') -log (Join-Path $releaseDir 'build.log') -journal (Join-Path $releaseDir 'build.jou') -tclargs $Style
    if($LASTEXITCODE -ne 0){throw "Vivado build failed; see $releaseDir\build.log"}
} finally {Pop-Location}
