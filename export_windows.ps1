# Exports Admiral for Windows with Godot 4.7. Set $env:GODOT to the Godot editor executable if "godot" is not on PATH.
# Needs the Godot export templates (Editor > Manage Export Templates).
$ErrorActionPreference = "Stop"

$projekt = Join-Path $PSScriptRoot "godot"
$godot = if ($env:GODOT) { $env:GODOT } else { "godot" }
$ziel = Join-Path $PSScriptRoot "export\windows\Admiral.exe"

# Godot does not create the target folder itself.
New-Item -ItemType Directory -Force (Split-Path $ziel) | Out-Null

& $godot --headless --path $projekt --export-release "Windows Desktop" $ziel | Out-Host
if (Test-Path $ziel) { "Done: $ziel" } else { "Export failed." }
