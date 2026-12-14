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
    -subj "/CN=example.com" -days "$2" -keyout "$1/privkey.pem" -out "$1/fullchain.pem" 2>/dev/null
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
echo "PASS: expiry thresholds, missing certificate, mismatched key"

# Run the actual remote transaction locally, with no production Nginx or SSH.
sed -n "/<<'REMOTE'$/,/^REMOTE$/p" "$ROOT/scripts/deploy-certs.sh" | sed '1d;$d' > "$tmp/transaction.sh"
[[ -s "$tmp/transaction.sh" ]]
bash -n "$tmp/transaction.sh"
old_fp="$(certificate_fingerprint "$tmp/old/fullchain.pem")"
new_fp="$(certificate_fingerprint "$tmp/new/fullchain.pem")"
export TEST_TARGET="$tmp/target" TEST_NEW_FP="$new_fp"
cat > "$tmp/bin/nginx" <<'MOCK'
#!/usr/bin/env bash
if [[ "${FAIL_TEST:-0}" == 1 ]]; then
  fp="$(openssl x509 -in "$TEST_TARGET/fullchain.pem" -noout -fingerprint -sha256)"
  [[ "$fp" != "$TEST_NEW_FP" ]] || exit 1
fi
exit 0
MOCK
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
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
