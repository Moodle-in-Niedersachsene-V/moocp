#!/usr/bin/env bash
# Startet die gebaute App neu und wartet auf alle gebundenen Testprofile.
#
# Mit Testbetrieb läuft die App als zweite Instanz neben der normalen
# (MOOCP_INSTANZ, Vorgabe „test“), wie unter Linux (tool/linux_start.sh):
# eigene Einstellungen, Protokoll, Arbeitsordner und MCP-Kanal, keine
# KI-Werkzeuge. Beendet wird dann nur diese Instanz, nie die normale App; ohne
# Instanz nie eine zweite Instanz.
REPO="$(cd "$(dirname "$0")/.." && pwd)"
D="$HOME/Library/Application Support"
L="$D/moocp/protokoll.log"
env_args=()
testbetrieb=nein
for name in MOOCP_TESTZUGANG_PROFILE MOOCP_TESTZUGANG MOOCP_TESTZUGANG_ADRESSE; do
  if [[ "${!name+x}" == x ]]; then
    env_args+=(--env "$name=${!name}")
  fi
  # Wie in tool/mac_bau.sh: Eine leere Variable zählt nicht.
  [[ -z "${!name:-}" ]] || testbetrieb=ja
done
# Die Variablen wirken nur in einem Bau mit Testbetrieb (lib/testschalter.dart).
# tool/mac_bau.sh legt dafür neben dem Bau die Marke „testbetrieb" ab; ohne sie
# bliebe das Warten unten erfolglos, und die laufende App wäre schon beendet.
if [[ "$testbetrieb" == ja && ! -e "$REPO/build/macos/Build/Products/Debug/testbetrieb" ]]; then
  echo 'START-FEHLT: Der Bau hat keinen Testbetrieb. Erst mit denselben Variablen bash tool/mac_bau.sh ausführen.'
  exit 2
fi
INSTANZ="${MOOCP_INSTANZ:-}"
[[ -n "$INSTANZ" || "$testbetrieb" == nein ]] || INSTANZ=test
if [[ -n "$INSTANZ" ]]; then
  [[ "$INSTANZ" =~ ^[a-z0-9][a-z0-9-]{0,15}$ ]] || { echo 'START-FEHLT: MOOCP_INSTANZ ist kein gültiger Name.'; exit 2; }
  if [[ ! -e "$REPO/build/macos/Build/Products/Debug/instanzfaehig" ]]; then
    echo 'START-FEHLT: Der Bau kennt keine zweite Instanz; erst neu bauen.'
    exit 2
  fi
  env_args+=(--env "MOOCP_INSTANZ=$INSTANZ")
  L="$D/moocp-$INSTANZ/protokoll.log"
  python3 "$REPO/tool/testinstanz_einstellungen.py" "$D/moocp/einstellungen.json" "$D/moocp-$INSTANZ/einstellungen.json" || exit 2
fi
# Prozesse „moocp“ genau dieser Instanz, ohne Instanz die ohne MOOCP_INSTANZ.
# `ps eww` zeigt die Umgebung eigener Prozesse hinter dem Befehl.
eigene() {
  local pid zeile
  for pid in $(pgrep -x moocp); do
    zeile=" $(ps eww -o command= -p "$pid" 2>/dev/null) "
    if [[ -n "$INSTANZ" ]]; then
      [[ "$zeile" == *" MOOCP_INSTANZ=$INSTANZ "* ]] && echo "$pid"
    else
      [[ "$zeile" != *" MOOCP_INSTANZ="[a-z0-9]* ]] && echo "$pid"
    fi
  done
}
alte=$(eigene)
if [[ -n "$alte" ]]; then
  kill $alte 2>/dev/null
  sleep 1
fi
N=0
[[ ! -f "$L" ]] || N=$(wc -l < "$L")
erwartet=$(python3 -c 'import json,os; p=json.loads(os.environ.get("MOOCP_TESTZUGANG_PROFILE") or "{}"); print("\n".join(p))') || exit 2
# ${env_args[@]+...}: Das Mac-bash 3.2 meldet ein leeres Feld sonst unter `set -u` als nicht gesetzt.
open -n "$REPO/build/macos/Build/Products/Debug/moocp.app" ${env_args[@]+"${env_args[@]}"}
for i in $(seq 1 40); do
  sleep 3
  neu=$(tail -n +$((N+1)) "$L" 2>/dev/null)
  if [[ -z "$erwartet" ]]; then
    grep -q "MCP-Server läuft" <<< "$neu" && { echo START-OK; exit 0; }
  else
    bereit=true
    while IFS= read -r kennung; do
      grep -Fq "MCP-Server bereit [$kennung]" <<< "$neu" || bereit=false
    done <<< "$erwartet"
    $bereit && { echo START-OK; exit 0; }
  fi
done
echo 'START-FEHLT: Nicht alle erwarteten MCP-Server sind bereit.'; exit 1
