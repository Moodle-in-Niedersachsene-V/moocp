#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEST_ROOT="$(mktemp -d /tmp/moocp-mac-start-test.XXXXXX)"
trap 'rm -rf "$TEST_ROOT"' EXIT
MOCKS="$TEST_ROOT/bin"
export HOME="$TEST_ROOT/home"
TEST_LOG="$HOME/Library/Application Support/moocp/protokoll.log"
mkdir -p "$MOCKS" "$HOME/Library/Application Support/moocp"
: > "$TEST_LOG"
BAU="$TEST_ROOT/repo/build/macos/Build/Products/Debug"
mkdir -p "$BAU"
sed -e "s|^REPO=.*|REPO=\"$TEST_ROOT/repo\"|" "$SCRIPT_DIR/mac_start.sh" > "$TEST_ROOT/mac_start.sh"
mkdir -p "$TEST_ROOT/repo/tool"
cp "$SCRIPT_DIR/testinstanz_einstellungen.py" "$TEST_ROOT/repo/tool/"
: > "$BAU/instanzfaehig"

cat > "$MOCKS/open" <<'MOCK'
#!/usr/bin/env bash
ordner=moocp
while (($#)); do
  if [[ "$1" == --env ]]; then
    printf '%s\n' "$2" >> "$MOOCP_OPEN_ARGS_FILE"
    [[ "$2" != MOOCP_INSTANZ=* ]] || ordner="moocp-${2#*=}"
    shift 2
  else
    shift
  fi
done
MOOCP_TEST_LOG="$HOME/Library/Application Support/$ordner/protokoll.log"
mkdir -p "$(dirname "$MOOCP_TEST_LOG")"
printf 'MCP-Server läuft auf 127.0.0.1\n' >> "$MOOCP_TEST_LOG"
if [[ -n "${MOOCP_TESTZUGANG_PROFILE:-}" ]]; then
  python3 -c 'import json,os; print("\n".join("MCP-Server bereit ["+k+"]" for k in json.loads(os.environ["MOOCP_TESTZUGANG_PROFILE"]) if k != os.environ.get("MOOCP_FEHLEND")))' >> "$MOOCP_TEST_LOG"
fi
MOCK
# pgrep und ps: die „laufenden“ Prozesse stehen in $MOOCP_PROZESSE, je Zeile
# „<pid> <Befehl samt Umgebung>“.
cat > "$MOCKS/pgrep" <<'MOCK'
#!/usr/bin/env bash
cut -d' ' -f1 "$MOOCP_PROZESSE"
MOCK
cat > "$MOCKS/ps" <<'MOCK'
#!/usr/bin/env bash
grep "^${@: -1} " "$MOOCP_PROZESSE" | cut -d' ' -f2-
MOCK
cat > "$MOCKS/sleep" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$MOCKS/open" "$MOCKS/pgrep" "$MOCKS/ps" "$MOCKS/sleep"
export MOOCP_PROZESSE="$TEST_ROOT/prozesse"
: > "$MOOCP_PROZESSE"

export PATH="$MOCKS:$PATH"
unset MOOCP_INSTANZ
export MOOCP_TEST_LOG="$TEST_LOG"
export MOOCP_OPEN_ARGS_FILE="$TEST_ROOT/open-args"
: > "$MOOCP_OPEN_ARGS_FILE"

assert_env_args() {
  local expected="$1"
  : > "$MOOCP_OPEN_ARGS_FILE"
  bash "$TEST_ROOT/mac_start.sh" > "$TEST_ROOT/start.log"
  grep -Fq -- "$expected" "$MOOCP_OPEN_ARGS_FILE"
  grep -q '^START-OK$' "$TEST_ROOT/start.log"
}

assert_no_test_args() {
  : > "$MOOCP_OPEN_ARGS_FILE"
  bash "$TEST_ROOT/mac_start.sh" > "$TEST_ROOT/start.log"
  if grep -Eq 'MOOCP_TESTZUGANG(_PROFILE|_ADRESSE)?=' "$MOOCP_OPEN_ARGS_FILE"; then
    echo 'Unexpected test-login option passed to open' >&2
    exit 1
  fi
  grep -q '^START-OK$' "$TEST_ROOT/start.log"
}

unset MOOCP_TESTZUGANG_PROFILE MOOCP_TESTZUGANG MOOCP_TESTZUGANG_ADRESSE
assert_no_test_args

# Testzugangs-Variablen wirken nur in einem Bau mit Testbetrieb (Marke von
# tool/mac_bau.sh): Ohne sie bricht der Start ab, bevor etwas beendet wird.
export MOOCP_TESTZUGANG_PROFILE='{"standard":{"file":"/tmp/testzugang.env","address":"https://moodle.schule.example"}}'
rm -f "$BAU/testbetrieb"
: > "$MOOCP_OPEN_ARGS_FILE"
if bash "$TEST_ROOT/mac_start.sh" > "$TEST_ROOT/start.log"; then
  echo 'Start ohne Testbetrieb im Bau unerwartet gelungen' >&2
  exit 1
fi
grep -q 'START-FEHLT' "$TEST_ROOT/start.log"
[[ ! -s "$MOOCP_OPEN_ARGS_FILE" ]]
: > "$BAU/testbetrieb"

export MOOCP_TESTZUGANG_PROFILE='{"standard":{"file":"/tmp/testzugang.env","address":"https://moodle.schule.example"}}'
assert_env_args 'MOOCP_TESTZUGANG_PROFILE={"standard":{"file":"/tmp/testzugang.env","address":"https://moodle.schule.example"}}'
export MOOCP_TESTZUGANG_PROFILE='{"standard":{"file":"/tmp/testzugang.env","address":"https://moodle.schule.example"},"zweites":{"file":"/tmp/zweites.env","address":"https://zweite.schule.example"}}'
assert_env_args 'MOOCP_TESTZUGANG_PROFILE='
export MOOCP_FEHLEND=zweites
if bash "$TEST_ROOT/mac_start.sh" > "$TEST_ROOT/start.log"; then
  echo 'Ein fehlender zweiter Server wurde als bereit gemeldet' >&2
  exit 1
fi
grep -q 'START-FEHLT' "$TEST_ROOT/start.log"
unset MOOCP_FEHLEND
unset MOOCP_TESTZUGANG_PROFILE

export MOOCP_TESTZUGANG='/tmp/legacy-testzugang.env'
export MOOCP_TESTZUGANG_ADRESSE='https://moodle.schule.example'
assert_env_args 'MOOCP_TESTZUGANG=/tmp/legacy-testzugang.env'
grep -Fq -- 'MOOCP_TESTZUGANG_ADRESSE=https://moodle.schule.example' "$MOOCP_OPEN_ARGS_FILE"

# Beendet wird nur die eigene Instanz: mit Testbetrieb „test“, ohne ihn nie
# eine zweite Instanz. Als Prozesse dienen echte, selbst gestartete sleep.
beendet_pruefen() {
  local erwartet="$1" normal zweite
  /bin/sleep 30 & normal=$!
  /bin/sleep 30 & zweite=$!
  printf '%s /x/moocp HOME=/h\n%s /x/moocp MOOCP_INSTANZ=test HOME=/h\n' "$normal" "$zweite" > "$MOOCP_PROZESSE"
  bash "$TEST_ROOT/mac_start.sh" > "$TEST_ROOT/start.log"
  /bin/sleep 0.2
  local beendet="$normal" bleibt="$zweite"
  [[ "$erwartet" != zweite ]] || { beendet="$zweite"; bleibt="$normal"; }
  if ! kill -0 "$bleibt" 2>/dev/null || kill -0 "$beendet" 2>/dev/null; then
    echo "Falsche Instanz beendet (erwartet: $erwartet)" >&2
    exit 1
  fi
  kill "$normal" "$zweite" 2>/dev/null || true
  : > "$MOOCP_PROZESSE"
}
assert_env_args 'MOOCP_INSTANZ=test'
beendet_pruefen zweite
unset MOOCP_TESTZUGANG MOOCP_TESTZUGANG_ADRESSE
beendet_pruefen normale

echo 'mac_start smoke test passed'
