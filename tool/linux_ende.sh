#!/usr/bin/env bash
# Gegenstück zu tool/linux_start.sh für die zweite Instanz: beendet die
# Testinstanz (MOOCP_INSTANZ, Vorgabe „test“) und räumt ihren Arbeitsordner auf.
# Beendet wird nur ein eigener Prozess, dessen Programm der dort eingetragene
# Bau, dessen Arbeitsordner der Testordner und dessen MOOCP_INSTANZ diese ist,
# nie nach Namen. Die normale App bleibt unberührt.
REPO="$(cd "$(dirname "$0")/.." && pwd)"
INSTANZ="${MOOCP_INSTANZ:-test}"
[[ "$INSTANZ" =~ ^[a-z0-9][a-z0-9-]{0,15}$ ]] || { echo 'ENDE-FEHLT: MOOCP_INSTANZ ist kein gültiger Name.'; exit 2; }
ORDNER="$(readlink -m "${MOOCP_TESTORDNER:-${XDG_CACHE_HOME:-$HOME/.cache}/moocp-testlauf/$INSTANZ}")"
BUNDLE=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["bundle"])' "$ORDNER/moocp-testlauf.json" 2>/dev/null)
if [[ -z "$BUNDLE" ]]; then
  echo "ENDE-OK: In $ORDNER ist nichts eingerichtet."
  exit 0
fi
eigene() {
  local d exe
  for d in /proc/[0-9]*; do
    [[ -O "$d" ]] || continue
    exe=$(readlink "$d/exe" 2>/dev/null)
    [[ "${exe% (deleted)}" == "$BUNDLE/moocp" && "$(readlink "$d/cwd" 2>/dev/null)" == "$ORDNER" ]] &&
      grep -zxqF "MOOCP_INSTANZ=$INSTANZ" "$d/environ" 2>/dev/null && echo "${d#/proc/}"
  done
}
pids=$(eigene)
if [[ -n "$pids" ]]; then
  kill $pids 2>/dev/null
  for i in $(seq 1 20); do [[ -z "$(eigene)" ]] && break; sleep 0.5; done
  [[ -z "$(eigene)" ]] || { echo "ENDE-FEHLT: Die Testinstanz läuft noch (PID $(eigene))."; exit 1; }
fi
python3 "$REPO/tool/testlauf.py" aufraeumen "$ORDNER" || exit 1
echo ENDE-OK
