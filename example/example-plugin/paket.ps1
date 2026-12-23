# Baut die Dateien für ein Release des Beispiel-Plugins: das Archiv
# <kurzname>_windows_<arch>_<version>.moocp, seine Prüfsumme (.sha256) und
# plugin.json einzeln. Baut mit bauen.ps1; unter Linux und macOS tut paket.sh
# dasselbe.
#
#   powershell -ExecutionPolicy Bypass -File example\example-plugin\paket.ps1 [-Ziel <Zielordner>]
#
# Vorgabe für den Zielordner ist release\ in diesem Projekt.
#
# Gespeichert als UTF-8 mit BOM, wie bauen.ps1.

param(
    [string]$Ziel = (Join-Path $PSScriptRoot 'release'),
    [string]$Dart = 'dart'
)

$ErrorActionPreference = 'Stop'

$beschreibung = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'plugin.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
$name = '{0}_windows_{1}_{2}.moocp' -f $beschreibung.shortName, $arch, $beschreibung.version

$Ziel = (New-Item -ItemType Directory -Force -Path $Ziel).FullName
$bau = Join-Path ([IO.Path]::GetTempPath()) ('moocp-paket-' + [guid]::NewGuid())
try {
    & (Join-Path $PSScriptRoot 'bauen.ps1') -Ziel (Join-Path $bau $beschreibung.shortName) -Dart $Dart
    # Compress-Archive kennt nur die Endung .zip.
    $zip = Join-Path $bau 'archiv.zip'
    Compress-Archive -Path (Join-Path $bau "$($beschreibung.shortName)\*") -DestinationPath $zip
    Move-Item -LiteralPath $zip -Destination (Join-Path $Ziel $name) -Force
}
finally {
    if (Test-Path -LiteralPath $bau) {
        Remove-Item -LiteralPath $bau -Recurse -Force
    }
}
$summe = (Get-FileHash -LiteralPath (Join-Path $Ziel $name) -Algorithm SHA256).Hash.ToLowerInvariant()
# Ohne BOM und mit LF, so liest moocp die Datei.
[IO.File]::WriteAllText((Join-Path $Ziel "$name.sha256"), "$summe  $name`n")
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'plugin.json') -Destination (Join-Path $Ziel 'plugin.json') -Force
Write-Host "Fürs Release liegen in ${Ziel}: $name, $name.sha256 und plugin.json"
