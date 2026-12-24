#!/usr/bin/env bash
# Startet die gebaute App (Debug-Bau aus tool/linux_bau.sh) neu und wartet auf
# alle gebundenen Testprofile, wie tool/mac_start.sh auf dem Mac. Nötig ist eine
# grafische Sitzung (DISPLAY oder WAYLAND_DISPLAY).
#
# Mit Testbetrieb läuft die App als zweite Instanz neben der normalen
# (MOOCP_INSTANZ, Vorgabe „test“): eigene Einstellungen, Protokoll,
# Arbeitsordner und MCP-Kanal, keine KI-Werkzeuge, kein Schlüsselbund. Beendet
# wird nur, was dieses Skript selbst so gestartet hätte, nie die normale App.
# MOOCP_BUNDLE nennt einen anderen Bau, etwa den entpackten aus GitHub Actions.
#
# Für die zweite Instanz legt das Skript in einem eigenen Arbeitsordner MCP-
# Server und Skills für Claude Code und Codex an (tool/testlauf.py);
# MOOCP_TESTORDNER nennt einen anderen Ordner. bash tool/linux_ende.sh beendet
# die Instanz und räumt ihn auf, Reste eines Absturzes räumt der nächste Start.
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="${MOOCP_BUNDLE:-$REPO/build/linux/x64/debug/bundle}"
L="${XDG_CONFIG_HOME:-$HOME/.config}/moocp/protokoll.log"
testbetrieb=nein
for name in MOOCP_TESTZUGANG_PROFILE MOOCP_TESTZUGANG MOOCP_TESTZUGANG_ADRESSE; do
  # Wie in tool/mac_bau.sh: Eine leere Variable zählt nicht.
  [[ -z "${!name:-}" ]] || testbetrieb=ja
done
# Die Variablen wirken nur in einem Bau mit Testbetrieb (lib/testschalter.dart);
# tool/linux_bau.sh legt dafür neben dem Bau die Marke „testbetrieb" ab.
if [[ "$testbetrieb" == ja && ! -e "$BUNDLE/testbetrieb" ]]; then
  echo 'START-FEHLT: Der Bau hat keinen Testbetrieb. Erst mit denselben Variablen bash tool/linux_bau.sh ausführen.'
  exit 2
fi
INSTANZ="${MOOCP_INSTANZ:-}"
[[ -n "$INSTANZ" || "$testbetrieb" == nein ]] || INSTANZ=test
C="${XDG_CONFIG_HOME:-$HOME/.config}"
if [[ -n "$INSTANZ" ]]; then
  [[ "$INSTANZ" =~ ^[a-z0-9][a-z0-9-]{0,15}$ ]] || { echo 'START-FEHLT: MOOCP_INSTANZ ist kein gültiger Name.'; exit 2; }
  if [[ ! -e "$BUNDLE/instanzfaehig" ]]; then
    echo 'START-FEHLT: Der Bau kennt keine zweite Instanz; erst neu bauen.'
    exit 2
  fi
  export MOOCP_INSTANZ="$INSTANZ"
  L="$C/moocp-$INSTANZ/protokoll.log"
  BUNDLE="$(readlink -f "$BUNDLE")"
  ORDNER="${MOOCP_TESTORDNER:-${XDG_CACHE_HOME:-$HOME/.cache}/moocp-testlauf/$INSTANZ}"
  # Vor jeder Änderung: Namen wie in der normalen App, fremde Dateien im Ordner.
  python3 "$REPO/tool/testlauf.py" pruefen "$ORDNER" "$INSTANZ" "$C/moocp/einstellungen.json" || exit 2
  python3 "$REPO/tool/testinstanz_einstellungen.py" "$C/moocp/einstellungen.json" "$C/moocp-$INSTANZ/einstellungen.json" || exit 2
fi
# Nur die eigene Instanz beenden: ein eigener Prozess „moocp“ mit genau dieser
# MOOCP_INSTANZ; ohne Instanz nur dieser Bau selbst.
eigene() {
  local d pid
  for d in /proc/[0-9]*; do
    pid=${d#/proc/}
    [[ -O "$d" && "$(cat "$d/comm" 2>/dev/null)" == moocp ]] || continue
    if [[ -n "$INSTANZ" ]]; then
      grep -zxqF "MOOCP_INSTANZ=$INSTANZ" "$d/environ" 2>/dev/null && echo "$pid"
    else
      local exe
      exe=$(readlink "$d/exe" 2>/dev/null)
      [[ "${exe% (deleted)}" == "$(readlink -f "$BUNDLE")/moocp" ]] &&
        ! grep -zq '^MOOCP_INSTANZ=.' "$d/environ" 2>/dev/null && echo "$pid"
    fi
  done
}
alte=$(eigene)
if [[ -n "$alte" ]]; then
  kill $alte 2>/dev/null
  for i in $(seq 1 20); do [[ -z "$(eigene)" ]] && break; sleep 0.5; done
fi
if [[ -n "$INSTANZ" ]]; then
  python3 "$REPO/tool/testlauf.py" aufraeumen "$ORDNER" &&
    python3 "$REPO/tool/testlauf.py" einrichten "$ORDNER" "$INSTANZ" "$BUNDLE" "$C/moocp-$INSTANZ/einstellungen.json" || exit 2
  # Der Arbeitsordner der App ist für tool/linux_ende.sh ein Erkennungszeichen.
  cd "$ORDNER" || exit 2
fi
bereit_melden() {
  echo START-OK
  [[ -z "$INSTANZ" ]] || printf 'Neue Sitzung für die Testserver:\n  Claude Code: cd %q && claude\n  Codex:       bash %q\nBeenden und aufräumen: bash %q\n' \
    "$ORDNER" "$ORDNER/codex.sh" "$REPO/tool/linux_ende.sh"
  exit 0
}
N=0
[[ ! -f "$L" ]] || N=$(wc -l < "$L")
erwartet=$(python3 -c 'import json,os; p=json.loads(os.environ.get("MOOCP_TESTZUGANG_PROFILE") or "{}"); print("\n".join(p))') || exit 2
nohup "$BUNDLE/moocp" --kein-update >/dev/null 2>&1 &
for i in $(seq 1 40); do
  sleep 3
  neu=$(tail -n +$((N+1)) "$L" 2>/dev/null)
  if [[ -z "$erwartet" ]]; then
    grep -q "MCP-Server läuft" <<< "$neu" && bereit_melden
  else
    bereit=true
    while IFS= read -r kennung; do
      grep -Fq "MCP-Server bereit [$kennung]" <<< "$neu" || bereit=false
    done <<< "$erwartet"
    $bereit && bereit_melden
  fi
done
echo 'START-FEHLT: Nicht alle erwarteten MCP-Server sind bereit.'; exit 1
