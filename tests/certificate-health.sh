#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/scripts/lib.sh"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
umask 077
mkdir "$tmp/old" "$tmp/new" "$tmp/bin" "$tmp/target"

make_pair() {
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -subj "/CN=example.com" -addext "subjectAltName=DNS:example.com,DNS:*.example.com,DNS:*.eu.example.com" -days "$2" -keyout "$1/privkey.pem" -out "$1/fullchain.pem" 2>/dev/null
}
make_pair "$tmp/old" 60
make_pair "$tmp/new" 10
CERT_DIR="$tmp/old"
CERT_WARN_DAYS=21
CERT_CRITICAL_DAYS=7
expect_rc() {
  local expected="$1" actual=0
  shift
  "$@" >"$tmp/result" 2>&1 || actual=$?
  if [[ "$actual" != "$expected" ]]; then
    cat "$tmp/result" >&2
    printf 'Expected rc=%s, got %s\n' "$expected" "$actual" >&2
    exit 1
  fi
}
expect_rc 0 certificate_report
grep -q 'Certificate status: HEALTHY' "$tmp/result"
grep -q 'Expires (UTC):' "$tmp/result"
grep -q 'Days remaining' "$tmp/result"
expect_rc 1 certificate_report "$tmp/new/fullchain.pem" "$tmp/new/privkey.pem"
grep -q 'Certificate status: WARNING' "$tmp/result"
CERT_CRITICAL_DAYS=14
expect_rc 2 certificate_report "$tmp/new/fullchain.pem" "$tmp/new/privkey.pem"
grep -q 'Certificate status: CRITICAL' "$tmp/result"
CERT_CRITICAL_DAYS=7
expect_rc 3 certificate_report "$tmp/old/fullchain.pem" "$tmp/new/privkey.pem"
grep -q 'mismatched private key' "$tmp/result"
expect_rc 3 certificate_report "$tmp/missing.pem" "$tmp/new/privkey.pem"
CERT_WARN_DAYS=invalid
expect_rc 3 certificate_report
CERT_WARN_DAYS=21
ROLE=main
PRIMARY_DOMAIN=example.com
EXTRA_DOMAINS_CSV=""
REGION_WILDCARDS_CSV=eu
expect_rc 0 certificate_report
grep -q 'SAN coverage: OK' "$tmp/result"
EXTRA_DOMAINS_CSV=example.net
expect_rc 3 certificate_report
grep -Fq 'Missing configured SAN: *.example.net' "$tmp/result"
EXTRA_DOMAINS_CSV=""
echo "PASS: expiry thresholds, missing certificate, mismatched key, configured SANs"

# Exercise the real command builder without contacting an ACME server.
certbot() { printf '%s\n' "$@" > "$tmp/certbot-args"; }
CERT_NAME=legacy.example.net
CLOUDFLARE_CREDENTIALS="$tmp/cloudflare.ini"
run_issue
[[ "$(sed -n '3p' "$tmp/certbot-args")" == legacy.example.net ]]
grep -Fxq 'example.com' "$tmp/certbot-args"
grep -Fxq '*.eu.example.com' "$tmp/certbot-args"
unset CERT_NAME
run_issue
[[ "$(sed -n '3p' "$tmp/certbot-args")" == example.com ]]
unset -f certbot
echo "PASS: independent certificate lineage and backward-compatible default"

# Run the actual remote transaction locally, with no production Nginx or SSH.
sed -n "/<<'REMOTE'$/,/^REMOTE$/p" "$ROOT/scripts/deploy-certs.sh" | sed '1d;$d' > "$tmp/transaction.sh"
[[ -s "$tmp/transaction.sh" ]]
bash -n "$tmp/transaction.sh"
old_fp="$(certificate_fingerprint "$tmp/old/fullchain.pem")"
new_fp="$(certificate_fingerprint "$tmp/new/fullchain.pem")"
export TEST_TARGET="$tmp/target" TEST_NEW_FP="$new_fp" TEST_STARTED="$tmp/nginx-started"
cat > "$tmp/bin/nginx" <<'MOCK'
#!/usr/bin/env bash
if [[ "${KILL_TEST:-0}" == 1 ]]; then
  kill -KILL "$PPID"
  exit 1
fi
if [[ "${FAIL_TEST:-0}" == 1 ]]; then
  fp="$(openssl x509 -in "$TEST_TARGET/fullchain.pem" -noout -fingerprint -sha256)"
  [[ "$fp" != "$TEST_NEW_FP" ]] || exit 1
fi
exit 0
MOCK
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
if [[ "$1" == is-active && "${SIMULATE_STOPPED:-0}" == 1 ]]; then
  [[ -f "$TEST_STARTED" ]]
  exit $?
fi
if [[ "$1" == start ]]; then
  touch "$TEST_STARTED"
  exit 0
fi
if [[ "$1" == reload && "${FAIL_RELOAD:-0}" == 1 ]]; then
  fp="$(openssl x509 -in "$TEST_TARGET/fullchain.pem" -noout -fingerprint -sha256)"
  [[ "$fp" != "$TEST_NEW_FP" ]] || exit 1
fi
exit 0
MOCK
chmod +x "$tmp/bin/nginx" "$tmp/bin/systemctl"
export PATH="$tmp/bin:$PATH"

reset_target() {
  rm -f "$TEST_TARGET/fullchain.pem" "$TEST_TARGET/privkey.pem"
  ln -s "$tmp/old/fullchain.pem" "$TEST_TARGET/fullchain.pem"
  ln -s "$tmp/old/privkey.pem" "$TEST_TARGET/privkey.pem"
}
make_stage() {
  stage="$(mktemp -d "$TEST_TARGET/.ssl-renewal-stage.XXXXXXXX")"
  cp "$tmp/new/fullchain.pem" "$tmp/new/privkey.pem" "$stage/"
}
assert_restored() {
  [[ -L "$TEST_TARGET/fullchain.pem" && -L "$TEST_TARGET/privkey.pem" ]]
  [[ "$(certificate_fingerprint "$TEST_TARGET/fullchain.pem")" == "$old_fp" ]]
  [[ ! -e "$stage" ]]
}

reset_target
make_stage
FAIL_TEST=1 expect_rc 1 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
assert_restored
reset_target
make_stage
FAIL_RELOAD=1 expect_rc 1 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
assert_restored
reset_target
make_stage
cp "$tmp/old/privkey.pem" "$stage/privkey.pem"
expect_rc 1 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
assert_restored
reset_target
make_stage
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
[[ "$(certificate_fingerprint "$TEST_TARGET/fullchain.pem")" == "$new_fp" ]]
[[ "$(stat -c '%a' "$TEST_TARGET/privkey.pem")" == 600 ]]
[[ ! -e "$stage" ]]
echo "PASS: deployment activation, key mismatch, Nginx test/reload rollback"

# Hard-kill the remote shell after it has replaced both files but before
# Nginx validation. The next recovery must restore the exact prior pair.
reset_target
make_stage
KILL_TEST=1 expect_rc 137 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
[[ -f "$stage/pending" ]]
[[ "$(certificate_fingerprint "$TEST_TARGET/fullchain.pem")" == "$new_fp" ]]
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
assert_restored
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
assert_restored
echo "PASS: durable journal and idempotent recovery after SIGKILL"

# A crash after just one file replacement must also be recoverable.
reset_target
make_stage
cat > "$tmp/bin/mv" <<'MOCK'
#!/usr/bin/env bash
/usr/bin/mv "$@" || exit
if [[ "${KILL_AFTER_CERT:-0}" == 1 && "${*: -1}" == "$TEST_TARGET/fullchain.pem" ]]; then
  kill -KILL "$PPID"
fi
MOCK
chmod +x "$tmp/bin/mv"
KILL_AFTER_CERT=1 expect_rc 137 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
[[ -f "$stage/pending" ]]
[[ "$(certificate_fingerprint "$TEST_TARGET/fullchain.pem")" == "$new_fp" ]]
[[ -L "$TEST_TARGET/privkey.pem" ]]
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
assert_restored
echo "PASS: recovery of mixed certificate/key pair after interrupted rename"

# A second crash during rollback must not consume the backup files.
reset_target
make_stage
KILL_TEST=1 expect_rc 137 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
KILL_AFTER_CERT=1 expect_rc 137 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
[[ -f "$stage/pending" && -L "$stage/previous-fullchain.pem" && -L "$stage/previous-privkey.pem" ]]
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
assert_restored
echo "PASS: recovery can be interrupted and repeated safely"
rm "$tmp/bin/mv"

reset_target
make_stage
SIMULATE_STOPPED=1 expect_rc 1 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
assert_restored
[[ ! -e "$TEST_STARTED" ]]
make_stage
KILL_TEST=1 expect_rc 137 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
SIMULATE_STOPPED=1 expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
assert_restored
[[ -f "$TEST_STARTED" ]]
rm "$TEST_STARTED"
echo "PASS: restore previously active nginx after simulated reboot; no start on inactive preflight"

make_stage
stale="$stage"
touch -d '2 days ago' "$stale"
make_stage
recent="$stage"
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
[[ ! -e "$stale" && -d "$recent" ]]
rm -rf -- "$recent"
make_stage
first="$stage"
printf 'v1\n' > "$first/pending"
make_stage
second="$stage"
printf 'v1\n' > "$second/pending"
expect_rc 1 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "" recover ""
[[ -f "$first/pending" && -f "$second/pending" ]]
rm -rf -- "$first" "$second"
echo "PASS: stale stage cleanup and fail-closed handling of ambiguous journals"

old_chain="$(sha256sum "$tmp/old/fullchain.pem")"
new_chain="$(sha256sum "$tmp/new/fullchain.pem")"
expect_rc 10 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "${old_fp#*=}" probe "${old_chain%% *}"
expect_rc 11 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "${new_fp#*=}" probe "${new_chain%% *}"
make_stage
expect_rc 0 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}" reconcile "${new_chain%% *}"
expect_rc 10 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "${new_fp#*=}" probe "${new_chain%% *}"
make_stage
expect_rc 10 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}" reconcile "${new_chain%% *}"
[[ ! -e "$stage" ]]
FAIL_TEST=1 expect_rc 12 bash "$tmp/transaction.sh" "$TEST_TARGET" "" "${new_fp#*=}" probe "${new_chain%% *}"
[[ "$(certificate_fingerprint "$TEST_TARGET/fullchain.pem")" == "$new_fp" ]]
echo "PASS: reconciliation skips matching nodes and refuses unnecessary replacement"

# Exercise the real transport wrapper with OpenSSH command-joining semantics.
# Direct bash invocation alone cannot detect empty positional arguments lost
# when the client concatenates its argv into a remote shell command.
awk '/^remote_transaction\(\) \{/ { emit=1 } /^deploy_node\(\) \{/ { emit=0 } emit' \
  "$ROOT/scripts/deploy-certs.sh" > "$tmp/remote-wrapper.sh"
source "$tmp/remote-wrapper.sh"
cat > "$tmp/bin/ssh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
while [[ "${1:-}" == -o ]]; do shift 2; done
shift # destination
exec bash -c "$*"
MOCK
chmod +x "$tmp/bin/ssh"
TARGET_DIR="$TEST_TARGET"
ssh_opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes)
expect_rc 10 remote_transaction root@node.example.com probe '' "${new_fp#*=}" "${new_chain%% *}"
expect_rc 11 remote_transaction root@node.example.com probe '' "${old_fp#*=}" "${old_chain%% *}"
reset_target
make_stage
KILL_TEST=1 expect_rc 137 bash "$tmp/transaction.sh" "$TEST_TARGET" "$stage" "${new_fp#*=}"
expect_rc 0 remote_transaction root@node.example.com recover '' '' ''
assert_restored
make_stage
expect_rc 0 remote_transaction root@node.example.com reconcile "$stage" "${new_fp#*=}" "${new_chain%% *}"
expect_rc 10 remote_transaction root@node.example.com probe '' "${new_fp#*=}" "${new_chain%% *}"
echo "PASS: SSH command serialization preserves empty recovery and probe arguments"


# Test the real sender against a fake curl, never contact Telegram.
sed "s|^CONFIG=.*|CONFIG=\"$tmp/telegram.env\"|" "$ROOT/scripts/telegram-notify.sh" > "$tmp/telegram.sh"
cat > "$tmp/telegram.env" <<'CFG'
TELEGRAM_ENABLED=1
TELEGRAM_BOT_TOKEN="123:TEST_TOKEN"
TELEGRAM_CHAT_ID="-1001234567890"
TELEGRAM_MESSAGE_THREAD_ID="42"
CFG
export TG_ARGS="$tmp/telegram-args"
cat > "$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
cat >/dev/null
printf '%s\n' "$@" > "$TG_ARGS"
printf '%s\n' "${TG_RESPONSE:-{\"ok\":true\}}"
MOCK
chmod +x "$tmp/bin/curl"
# Supply explicit JSON to avoid Bash default-value expansion ambiguities.
TG_RESPONSE='{"ok":true}' expect_rc 0 bash "$tmp/telegram.sh" "test" plain
grep -Fxq 'message_thread_id=42' "$TG_ARGS"
grep -Fxq 'chat_id=-1001234567890' "$TG_ARGS"
! grep -q 'TEST_TOKEN' "$TG_ARGS"
! grep -q 'parse_mode=' "$TG_ARGS"
sed -i 's/^TELEGRAM_MESSAGE_THREAD_ID=.*/TELEGRAM_MESSAGE_THREAD_ID=""/' "$tmp/telegram.env"
TG_RESPONSE='{"ok":true}' expect_rc 0 bash "$tmp/telegram.sh" "test"
! grep -q 'message_thread_id=' "$TG_ARGS"
grep -Fxq 'parse_mode=HTML' "$TG_ARGS"
TG_RESPONSE='{"ok":false,"description":"Bad Request: chat not found"}' expect_rc 1 bash "$tmp/telegram.sh" "test"
grep -q 'chat not found' "$tmp/result"
echo "PASS: Telegram topic, normal chat, API error and token not in argv"

# Test fleet comparison and monitoring without network or real systemd.
export TEST_OLD_FP="$old_fp" TEST_OLD_CHAIN="${old_chain%% *}" TEST_NEW_CHAIN="${new_chain%% *}"
cat > "$tmp/bin/ssh" <<'MOCK'
#!/usr/bin/env bash
case "${SSH_RESULT:-match}" in
  match) printf '%s\n' "$TEST_OLD_CHAIN" ;;
  mismatch) printf '%s\n' "$TEST_NEW_CHAIN" ;;
  *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  list-unit-files) printf '%s\n' "certbot.timer enabled" "certbot.service static" ;;
  is-active) [[ "${TIMER_ACTIVE:-1}" == 1 ]] ;;
  is-enabled) echo enabled ;;
  show) echo "${RENEWAL_RESULT:-success}" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/ssh" "$tmp/bin/systemctl"
ROLE=main
CERT_DIR="$tmp/old"
TARGET_DIR="$tmp/target"
NODES_FILE="$tmp/nodes.txt"
ENDPOINTS_FILE="$tmp/nonexistent-endpoints"
printf 'root@node.example.com\n' > "$NODES_FILE"
expect_rc 0 check_health --fleet
grep -Fq 'Fleet: 1/1 verified' "$tmp/result"
grep -Fq 'TLS endpoints: SKIPPED' "$tmp/result"
SSH_RESULT=mismatch expect_rc 2 check_health --fleet
grep -Fq 'certificate differs' "$tmp/result"
SSH_RESULT=unreachable expect_rc 2 check_health --fleet
TELEGRAM_ENABLED=1
STATE_DIR="$tmp/state"
notify_tg() { printf '%s\n' "$1" > "$tmp/alert"; printf 'sent\n' >> "$tmp/alert-count"; }
expect_rc 0 monitor_health
[[ ! -e "$tmp/alert" ]]
TIMER_ACTIVE=0 expect_rc 2 monitor_health
grep -Fq 'Renewal timer: INACTIVE or missing' "$tmp/alert"
TIMER_ACTIVE=0 expect_rc 2 monitor_health
[[ "$(wc -l < "$tmp/alert-count")" == 1 ]]
expect_rc 0 monitor_health
grep -Fq 'health restored' "$tmp/alert"
[[ "$(wc -l < "$tmp/alert-count")" == 2 ]]
expect_rc 0 monitor_health
[[ "$(wc -l < "$tmp/alert-count")" == 2 ]]
RENEWAL_RESULT=exit-code expect_rc 2 monitor_health
grep -Fq 'Last renewal service result: exit-code' "$tmp/alert"
[[ "$(wc -l < "$tmp/alert-count")" == 3 ]]
expect_rc 0 monitor_health
grep -Fq 'health restored' "$tmp/alert"
[[ "$(wc -l < "$tmp/alert-count")" == 4 ]]
echo "PASS: fleet mismatch, SSH failure, timer and renewal failure alerts, deduplication and recovery notification"

# Test the real read-only remote fleet check independently of SSH.
sed -n "/<<'FLEET_CHECK'$/,/^FLEET_CHECK$/p" "$ROOT/scripts/lib.sh" | sed '1d;$d' > "$tmp/fleet-check.sh"
[[ -s "$tmp/fleet-check.sh" ]]
reset_target
expect_rc 0 bash "$tmp/fleet-check.sh" "$TEST_TARGET"
grep -Fxq "${old_chain%% *}" "$tmp/result"
make_stage
printf 'v1\n' > "$stage/pending"
expect_rc 1 bash "$tmp/fleet-check.sh" "$TEST_TARGET"
rm -rf -- "$stage"
rm "$TEST_TARGET/privkey.pem"
cp "$tmp/new/privkey.pem" "$TEST_TARGET/privkey.pem"
expect_rc 1 bash "$tmp/fleet-check.sh" "$TEST_TARGET"
echo "PASS: fleet checker rejects pending transaction and mismatched private key"

# Validate the actual calendar expressions without starting any unit.
if command -v systemd-analyze >/dev/null 2>&1; then
  while IFS= read -r calendar; do
    systemd-analyze calendar "$calendar" >/dev/null
  done < <(sed -n 's/^OnCalendar=//p' "$ROOT/scripts/lib.sh")
  echo "PASS: systemd monitor and reconciliation calendar expressions"
fi


# Verify local TLS activation logic without touching real Nginx or systemd.
(
  CERT_DIR="$tmp/old"
  unset LOCAL_NGINX_TLS_SNI LOCAL_NGINX_TLS_PORT
  export MOCK_CERT_DIR="$CERT_DIR" MOCK_RELOAD_FILE="$tmp/local-reload"
  export MOCK_OLD_FP="$old_fp" MOCK_NEW_FP="$new_fp"
  cat > "$tmp/bin/nginx" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  -T)
    if [[ "${MOCK_PATHS:-yes}" == yes ]]; then
      printf 'ssl_certificate %s/fullchain.pem;\nssl_certificate_key %s/privkey.pem;\n' "$MOCK_CERT_DIR" "$MOCK_CERT_DIR"
    else
      echo 'ssl_certificate /unmanaged/fullchain.pem;'
    fi
    ;;
  -t) [[ "${MOCK_TEST:-yes}" == yes ]] ;;
  *) exit 1 ;;
esac
MOCK
  cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  is-active) [[ "${MOCK_ACTIVE:-yes}" == yes ]] ;;
  reload)
    [[ "${MOCK_RELOAD:-yes}" == yes ]] || exit 1
    touch "$MOCK_RELOAD_FILE"
    ;;
  *) exit 1 ;;
esac
MOCK
  chmod +x "$tmp/bin/nginx" "$tmp/bin/systemctl"
  tls_leaf_fingerprint() {
    [[ "$1" == 127.0.0.1:443 && "$2" == example.com ]] || return 1
    if [[ "${MOCK_TLS:-stale}" == current || ( -f "$MOCK_RELOAD_FILE" && "${MOCK_TLS:-stale}" != broken ) ]]; then
      printf '%s\n' "$MOCK_OLD_FP"
    else
      printf '%s\n' "$MOCK_NEW_FP"
    fi
  }
  sleep() { :; }
  expect_rc 0 activate_local_nginx deploy "${old_fp#*=}" "${old_chain%% *}"
  grep -q '^SKIPPED' "$tmp/result"
  [[ ! -e "$MOCK_RELOAD_FILE" ]]
  LOCAL_NGINX_TLS_SNI=example.com
  MOCK_TLS=current expect_rc 0 activate_local_nginx --reconcile "${old_fp#*=}" "${old_chain%% *}"
  grep -q '^VERIFIED' "$tmp/result"
  [[ ! -e "$MOCK_RELOAD_FILE" ]]
  MOCK_TLS=stale expect_rc 0 activate_local_nginx --reconcile "${old_fp#*=}" "${old_chain%% *}"
  grep -q '^RELOADED' "$tmp/result"
  [[ -f "$MOCK_RELOAD_FILE" ]]
  rm "$MOCK_RELOAD_FILE"
  MOCK_TLS=current expect_rc 0 activate_local_nginx deploy "${old_fp#*=}" "${old_chain%% *}"
  [[ -f "$MOCK_RELOAD_FILE" ]]
  rm "$MOCK_RELOAD_FILE"
  MOCK_ACTIVE=no expect_rc 1 activate_local_nginx --reconcile "${old_fp#*=}" "${old_chain%% *}"
  MOCK_PATHS=no expect_rc 1 activate_local_nginx deploy "${old_fp#*=}" "${old_chain%% *}"
  MOCK_TEST=no expect_rc 1 activate_local_nginx deploy "${old_fp#*=}" "${old_chain%% *}"
  MOCK_RELOAD=no expect_rc 1 activate_local_nginx deploy "${old_fp#*=}" "${old_chain%% *}"
  expect_rc 1 activate_local_nginx deploy "${old_fp#*=}" "${new_chain%% *}"
  [[ ! -e "$MOCK_RELOAD_FILE" ]]
  MOCK_TLS=broken expect_rc 1 activate_local_nginx deploy "${old_fp#*=}" "${old_chain%% *}"
  grep -q 'TLS verification after reload' "$tmp/result"
)
echo "PASS: local Nginx activation, idempotency, stale TLS repair and failure reporting"
