# Fails unless the Visual C++ runtime lies next to the built executable.
param([Parameter(Mandatory)][string]$Directory)
$ErrorActionPreference = 'Stop'
$missing = 'DailyCalendar.exe', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll' |
  Where-Object { -not (Test-Path -LiteralPath (Join-Path $Directory $_) -PathType Leaf) }
if ($missing) { throw "Missing from ${Directory}: $($missing -join ', ')" }
Write-Output "The Visual C++ runtime is bundled in $Directory."
