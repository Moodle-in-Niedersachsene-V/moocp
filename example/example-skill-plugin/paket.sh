#!/usr/bin/env bash
# Baut die Dateien für ein Release eines Plugins ohne Programm: das Archiv
# <kurzname>_alle_<version>.moocp (eines für alle Systeme), seine Prüfsumme
# (.sha256) und plugin.json einzeln. Unter Windows tut paket.ps1 dasselbe.
#
#   bash example/example-skill-plugin/paket.sh [Zielordner]
#
# Vorgabe für den Zielordner ist release/ in diesem Projekt. Braucht `zip`.
set -euo pipefail

ORDNER="$(cd "$(dirname "$0")" && pwd)"
ZIEL="${1:-$ORDNER/release}"

feld() { sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$ORDNER/plugin.json" | head -n 1; }
KURZNAME="$(feld kurzname)"
VERSION="$(feld version)"
NAME="${KURZNAME:?}_alle_${VERSION:?}.moocp"

mkdir -p "$ZIEL"
ZIEL="$(cd "$ZIEL" && pwd)"
# zip ergänzt ein vorhandenes Archiv; deshalb zuerst das alte weg.
rm -f "${ZIEL:?}/${NAME:?}"
# Nur diese beiden gehören ins Plugin, an die Wurzel des Archivs.
(cd "$ORDNER" && zip -q -r "$ZIEL/$NAME" plugin.json skills)
cd "$ZIEL"
if command -v sha256sum >/dev/null; then
  sha256sum "$NAME" >"$NAME.sha256"
else
  shasum -a 256 "$NAME" >"$NAME.sha256"
fi
cp "$ORDNER/plugin.json" plugin.json
echo "Fürs Release liegen in $ZIEL: $NAME, $NAME.sha256 und plugin.json"
