param(
    [string]$Vivado='vivado.bat',
    [string]$OutputDirectory=''
)
$ErrorActionPreference='Stop'
if(!$OutputDirectory){$OutputDirectory=Join-Path $PSScriptRoot ('board_release\v3_rebuild_'+(Get-Date -Format 'yyyyMMdd_HHmmss'))}
$OutputDirectory=[IO.Path]::GetFullPath($OutputDirectory)
if(!(Get-Command $Vivado -ErrorAction SilentlyContinue)){throw "Vivado not found: $Vivado"}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
Push-Location $PSScriptRoot
try {
    & $Vivado -mode batch -source (Join-Path $PSScriptRoot 'scripts\build_board_v3.tcl') -log (Join-Path $OutputDirectory 'build.log') -journal (Join-Path $OutputDirectory 'build.jou') -tclargs $OutputDirectory
    if($LASTEXITCODE -ne 0){throw "V3 build failed. See $OutputDirectory\build.log"}
} finally {Pop-Location}
