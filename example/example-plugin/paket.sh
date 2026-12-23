#!/usr/bin/env bash
# Baut die Dateien für ein Release des Beispiel-Plugins: das Archiv
# <kurzname>_<system>_<arch>_<version>.moocp, seine Prüfsumme (.sha256) und
# plugin.json einzeln. Baut mit bauen.sh für das System, auf dem das Skript
# läuft (Linux oder macOS); für Windows tut paket.ps1 dasselbe.
#
#   bash example/example-plugin/paket.sh [Zielordner]
#
# Vorgabe für den Zielordner ist release/ in diesem Projekt. Braucht `zip` und,
# für bauen.sh, das Dart-SDK.
set -euo pipefail

ORDNER="$(cd "$(dirname "$0")" && pwd)"
ZIEL="${1:-$ORDNER/release}"

feld() { sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$ORDNER/plugin.json" | head -n 1; }
KURZNAME="$(feld shortName)"
VERSION="$(feld version)"
case "$(uname -s)" in
  Linux) SYSTEM=linux ;;
  Darwin) SYSTEM=macos ;;
  *) echo 'Unter Windows: paket.ps1.' >&2; exit 2 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) ARCH=x64 ;;
  arm64 | aarch64) ARCH=arm64 ;;
  *) echo "Nicht unterstützte Architektur: $(uname -m)" >&2; exit 2 ;;
esac
NAME="${KURZNAME:?}_${SYSTEM}_${ARCH}_${VERSION:?}.moocp"

mkdir -p "$ZIEL"
ZIEL="$(cd "$ZIEL" && pwd)"
BAU="$(mktemp -d)"
trap 'rm -rf "${BAU:?}"' EXIT
bash "$ORDNER/bauen.sh" "$BAU/$KURZNAME"

# zip ergänzt ein vorhandenes Archiv; deshalb zuerst das alte weg.
rm -f "${ZIEL:?}/${NAME:?}"
# Der Inhalt des Plugin-Ordners liegt an der Wurzel des Archivs; -y behält
# Verknüpfungen.
(cd "$BAU/$KURZNAME" && zip -q -r -y "$ZIEL/$NAME" .)
cd "$ZIEL"
if command -v sha256sum >/dev/null; then
  sha256sum "$NAME" >"$NAME.sha256"
else
  shasum -a 256 "$NAME" >"$NAME.sha256"
fi
cp "$ORDNER/plugin.json" plugin.json
echo "Fürs Release liegen in $ZIEL: $NAME, $NAME.sha256 und plugin.json"
