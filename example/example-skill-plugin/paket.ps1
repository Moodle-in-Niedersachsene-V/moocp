# Baut die Dateien für ein Release eines Plugins ohne Programm: das Archiv
# <kurzname>_alle_<version>.moocp (eines für alle Systeme), seine Prüfsumme
# (.sha256) und plugin.json einzeln. Unter Linux und macOS tut paket.sh
# dasselbe.
#
#   powershell -ExecutionPolicy Bypass -File example\example-skill-plugin\paket.ps1 [-Ziel <Zielordner>]
#
# Vorgabe für den Zielordner ist release\ in diesem Projekt.
#
# Gespeichert als UTF-8 mit BOM: Windows PowerShell 5.1 liest eine Datei ohne
# BOM in der Codepage des Systems.

param(
    [string]$Ziel = (Join-Path $PSScriptRoot 'release')
)

$ErrorActionPreference = 'Stop'

$beschreibung = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'plugin.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$name = '{0}_alle_{1}.moocp' -f $beschreibung.kurzname, $beschreibung.version

$Ziel = (New-Item -ItemType Directory -Force -Path $Ziel).FullName
# Compress-Archive kennt nur die Endung .zip.
$zip = Join-Path $Ziel "$name.zip"
Compress-Archive -Path (Join-Path $PSScriptRoot 'plugin.json'), (Join-Path $PSScriptRoot 'skills') -DestinationPath $zip -Force
Move-Item -LiteralPath $zip -Destination (Join-Path $Ziel $name) -Force
$summe = (Get-FileHash -LiteralPath (Join-Path $Ziel $name) -Algorithm SHA256).Hash.ToLowerInvariant()
# Ohne BOM und mit LF, so liest moocp die Datei.
[IO.File]::WriteAllText((Join-Path $Ziel "$name.sha256"), "$summe  $name`n")
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'plugin.json') -Destination (Join-Path $Ziel 'plugin.json') -Force
Write-Host "Fürs Release liegen in ${Ziel}: $name, $name.sha256 und plugin.json"
