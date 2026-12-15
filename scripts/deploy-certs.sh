#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f /opt/ssl-renewal/lib.sh ]]; then
  # shellcheck disable=SC1091
  source /opt/ssl-renewal/lib.sh
elif [[ -f "${SELF_DIR}/lib.sh" ]]; then
  # shellcheck disable=SC1091
  source "${SELF_DIR}/lib.sh"
else
  echo "lib.sh not found (checked /opt/ssl-renewal/lib.sh and ${SELF_DIR}/lib.sh)" >&2
  exit 1
fi
load_config

[[ "${ROLE}" == main ]] || { echo "Deploy is available only on main." >&2; exit 1; }
# Certbot directory hooks can run for other independent lineages.
if [[ -n "${RENEWED_LINEAGE:-}" && "$(readlink -f -- "$RENEWED_LINEAGE")" != "$(readlink -f -- "$CERT_DIR")" ]]; then
  echo "Skipping deployment for unrelated certificate lineage"
  exit 0
fi

mode="${1:-deploy}"
case "$mode" in
  deploy|--reconcile|--recover) ;;
  *) echo "Usage: deploy-certs.sh [--reconcile|--recover]" >&2; exit 2 ;;
esac
(( $# <= 1 )) || exit 2

mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/deploy-certs.log"
OK_NODES=()
FAIL_NODES=()
SKIP_NODES=()

log() {
  printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG_FILE"
}

notify() {
  notify_tg "$1" plain || log "WARNING: Telegram notification failed"
}

abort_deploy() {
  log "ERROR: $1"
  local msg
  msg="$(printf 'SSL Renewal: %s aborted\nHost: %s\n%s' "${mode#--}" "$(hostname -f 2>/dev/null || hostname)" "$1")"
  if [[ "$mode" == --reconcile ]]; then
    notify_stateful reconcile unhealthy "$1" "$msg" || log "WARNING: Telegram notification failed"
  else
    notify "$msg"
  fi
  exit 1
}

exec 9>/run/lock/ssl-renewal-deploy.lock
flock -n 9 || { log "ERROR: another deployment is running"; exit 1; }
[[ -r "${NODES_FILE}" ]] || abort_deploy "Nodes file not found"
[[ "${TARGET_DIR}" =~ ^/[a-zA-Z0-9._/-]+$ && "${TARGET_DIR}" != / &&
   "${TARGET_DIR}" != */../* && "${TARGET_DIR}" != */.. ]] || abort_deploy "Unsupported target directory"
TARGET_DIR="${TARGET_DIR%/}"
[[ -n "$TARGET_DIR" && "$TARGET_DIR" != / && "$TARGET_DIR" != */. && "$TARGET_DIR" != */./* &&
   "$TARGET_DIR" != *//* ]] || abort_deploy "Unsupported target directory"
umask 077
if [[ "$mode" != --recover ]]; then
snapshot="$(mktemp -d)"
trap 'rm -rf -- "$snapshot"' EXIT
if ! cp -L -- "${CERT_DIR}/fullchain.pem" "$snapshot/fullchain.pem" ||
   ! cp -L -- "${CERT_DIR}/privkey.pem" "$snapshot/privkey.pem"; then
  abort_deploy "Cannot snapshot certificate files"
fi
health_rc=0
cert_details="$(certificate_report "$snapshot/fullchain.pem" "$snapshot/privkey.pem")" || health_rc=$?
printf '%s\n' "$cert_details" | tee -a "$LOG_FILE"
if (( health_rc >= 3 )); then
  abort_deploy "$cert_details"
fi
fingerprint="$(certificate_fingerprint "$snapshot/fullchain.pem")" || abort_deploy "Cannot fingerprint certificate"
fingerprint="${fingerprint#*=}"
[[ "$fingerprint" =~ ^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$ ]] || abort_deploy "Invalid certificate fingerprint"
chain_hash="$(sha256sum "$snapshot/fullchain.pem")" || abort_deploy "Cannot hash certificate chain"
chain_hash="${chain_hash%% *}"
else
  cert_details="Recovery only: existing certificate files will be restored if a pending transaction exists."
fi

ssh_opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2)

remote_transaction() {
  local node="$1" action="$2" stage="$3" fp="$4" chain="$5"
  # OpenSSH joins command arguments into a shell command; quote every
  # positional value so empty arguments survive probe/recover calls.
  local remote_cmd
  printf -v remote_cmd "bash -s -- '%s' '%s' '%s' '%s' '%s'" "$TARGET_DIR" "$stage" "$fp" "$action" "$chain"
  timeout 180s ssh "${ssh_opts[@]}" "$node" "$remote_cmd" <<'REMOTE'
set -euo pipefail
umask 077
target="$1"; stage="$2"; expected="$3"; action="${4:-deploy}"; expected_chain="${5:-}"
if [[ ! -d "$target" ]]; then
  case "$action" in recover) exit 0 ;; probe) exit 11 ;; *) exit 1 ;; esac
fi
[[ "$(readlink -f -- "$target")" != / ]] || exit 1
exec 9>"$target/.ssl-renewal.lock"
flock -w 15 9 || { echo "Remote deployment lock is busy" >&2; exit 1; }

valid_stage() {
  local p="$1"
  [[ "$p" == "$target"/.ssl-renewal-stage.* && "${p##*/}" =~ ^\.ssl-renewal-stage\.[a-zA-Z0-9]{8}$ &&
     -d "$p" && ! -L "$p" && -O "$p" && "$(stat -c '%a' "$p")" == 700 ]]
}

# The journal is durable before the first live-file rename. Backups are
# never consumed during rollback, making recovery itself restartable.
restore_pending() {
  local p="$1" name backup absent
  valid_stage "$p" || return 1
  [[ -f "$p/pending" && ! -L "$p/pending" && "$(< "$p/pending")" == v1 ]] || return 1
  for name in fullchain.pem privkey.pem; do
    backup="$p/previous-$name"; absent="$p/absent-$name"
    if [[ -f "$backup" || -L "$backup" ]]; then
      [[ ! -e "$absent" && ! -L "$absent" ]] || return 1
    else
      [[ -f "$absent" && ! -L "$absent" && ! -e "$backup" ]] || return 1
    fi
  done
  for name in fullchain.pem privkey.pem; do
    backup="$p/previous-$name"
    if [[ -f "$backup" || -L "$backup" ]]; then
      rm -f -- "$p/restore-$name" || return 1
      cp -aT -- "$backup" "$p/restore-$name" || return 1
      mv -fT -- "$p/restore-$name" "$target/$name" || return 1
    else
      rm -f -- "$target/$name" || return 1
    fi
  done
  sync -f "$target" || return 1
  nginx -t || return 1
  # The journal is created only while nginx is active. After an interrupted
  # rename and reboot, nginx may be stopped because it could not read the pair.
  if systemctl is-active --quiet nginx; then
    systemctl reload nginx || return 1
  else
    systemctl start nginx || return 1
  fi
  systemctl is-active --quiet nginx || return 1
  rm -f -- "$p/pending" || return 1
  sync -f "$target" || return 1
  rm -rf -- "$p" || return 1
  echo "Recovered interrupted deployment"
}

# Recover at most one pending activation. Multiple journals are ambiguous:
# never guess which backup is authoritative.
pending=()
shopt -s nullglob
for p in "$target"/.ssl-renewal-stage.*; do
  [[ -e "$p/pending" || -L "$p/pending" ]] || continue
  pending+=("$p")
done
if (( ${#pending[@]} > 1 )); then
  echo "Multiple pending deployment journals; manual recovery required" >&2
  exit 1
fi
if (( ${#pending[@]} == 1 )); then
  if ! restore_pending "${pending[0]}"; then
    echo "Recovery incomplete; retained: ${pending[0]}" >&2
    exit 1
  fi
fi
# Remove abandoned, unjournaled staging directories only after 24 hours.
# The transfer phase is bounded to 90 seconds; recent uploads are untouched.
now="$(date +%s)"
for p in "$target"/.ssl-renewal-stage.*; do
  [[ "$p" != "$stage" && ! -e "$p/pending" && ! -L "$p/pending" ]] || continue
  valid_stage "$p" || continue
  modified="$(stat -c '%Y' "$p")" || continue
  if (( now - modified > 86400 )); then
    rm -rf -- "$p" || { echo "Cannot remove abandoned stage: $p" >&2; exit 1; }
  fi
done
[[ "$action" != recover ]] || exit 0

# Probe before uploading. The transaction repeats the check under its
# own lock to handle concurrent changes between the two SSH calls.
if [[ "$action" == probe ]]; then
  if [[ -f "$target/fullchain.pem" && -f "$target/privkey.pem" ]] &&
     current_chain="$(sha256sum "$target/fullchain.pem")" &&
     [[ "${current_chain%% *}" == "$expected_chain" ]] &&
     cert_pub="$(openssl x509 -in "$target/fullchain.pem" -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum)" &&
     key_pub="$(openssl pkey -in "$target/privkey.pem" -passin pass: -pubout -outform DER 2>/dev/null | sha256sum)" &&
     [[ "$cert_pub" == "$key_pub" ]]; then
    if systemctl is-active --quiet nginx && nginx -t; then
      echo "Already synchronized"
      exit 10
    fi
    echo "Certificate matches, but Nginx is unhealthy; no certificate replacement attempted" >&2
    exit 12
  fi
  exit 11
fi
[[ "$action" == deploy || "$action" == reconcile ]] || exit 1
valid_stage "$stage" || exit 1

cleanup() {
  local rc=$?
  trap - EXIT HUP INT TERM
  if [[ -e "$stage/pending" ]]; then
    if ! restore_pending "$stage"; then
      echo "Recovery incomplete; retained: $stage" >&2
      exit 1
    fi
  else
    rm -rf -- "$stage" || true
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

actual="$(openssl x509 -in "$stage/fullchain.pem" -noout -fingerprint -sha256)"
[[ "${actual#*=}" == "$expected" ]]
actual_chain="$(sha256sum "$stage/fullchain.pem")"
[[ -z "$expected_chain" || "${actual_chain%% *}" == "$expected_chain" ]]
openssl x509 -in "$stage/fullchain.pem" -checkend 0 -noout
cert_pub="$(openssl x509 -in "$stage/fullchain.pem" -pubkey -noout | openssl pkey -pubin -outform DER | sha256sum)"
key_pub="$(openssl pkey -in "$stage/privkey.pem" -passin pass: -pubout -outform DER | sha256sum)"
[[ "$cert_pub" == "$key_pub" ]]

if [[ "$action" == reconcile && -f "$target/fullchain.pem" && -f "$target/privkey.pem" ]]; then
  if current_chain="$(sha256sum "$target/fullchain.pem")" &&
     current_key="$(openssl pkey -in "$target/privkey.pem" -passin pass: -pubout -outform DER 2>/dev/null | sha256sum)" &&
     [[ "${current_chain%% *}" == "${actual_chain%% *}" && "$current_key" == "$key_pub" ]]; then
    if systemctl is-active --quiet nginx && nginx -t; then
      echo "Already synchronized"
      exit 10
    fi
    echo "Certificate matches, but Nginx is unhealthy; no certificate replacement attempted" >&2
    exit 12
  fi
fi

# Never begin an activation against a deliberately stopped service.
systemctl is-active --quiet nginx || { echo "Nginx is inactive; refusing activation" >&2; exit 1; }
chmod 644 "$stage/fullchain.pem"
chmod 600 "$stage/privkey.pem"
for name in fullchain.pem privkey.pem; do
  if [[ -e "$target/$name" || -L "$target/$name" ]]; then
    [[ -f "$target/$name" || -L "$target/$name" ]]
    cp -a -- "$target/$name" "$stage/previous-$name"
  else
    touch "$stage/absent-$name"
  fi
done
# Persist both backups and the journal before any mutation.
sync -f "$stage"
printf 'v1\n' > "$stage/pending.new"
mv -fT -- "$stage/pending.new" "$stage/pending"
sync -f "$stage"
mv -fT -- "$stage/fullchain.pem" "$target/fullchain.pem"
mv -fT -- "$stage/privkey.pem" "$target/privkey.pem"
nginx -t
systemctl reload nginx
systemctl is-active --quiet nginx
actual="$(openssl x509 -in "$target/fullchain.pem" -noout -fingerprint -sha256)"
[[ "${actual#*=}" == "$expected" ]]
actual_chain="$(sha256sum "$target/fullchain.pem")"
[[ -z "$expected_chain" || "${actual_chain%% *}" == "$expected_chain" ]]
sync -f "$target"
rm -f -- "$stage/pending"
sync -f "$target"
REMOTE
}

deploy_node() {
  local node="$1" stage action=deploy rc=0
  if [[ "$mode" == --recover ]]; then
    remote_transaction "$node" recover '' '' ''
    return $?
  fi
  if [[ "$mode" == --reconcile ]]; then
    action=reconcile
    remote_transaction "$node" probe '' "$fingerprint" "$chain_hash" || rc=$?
    case "$rc" in
      10) return 10 ;;
      11) rc=0 ;;
      *) return 1 ;;
    esac
  fi
  stage="$(timeout 35s ssh -n "${ssh_opts[@]}" "$node" \
    "umask 077; mkdir -p -- '${TARGET_DIR}' && mktemp -d '${TARGET_DIR}/.ssl-renewal-stage.XXXXXXXX'")" || return 1
  [[ "$stage" == "$TARGET_DIR"/.ssl-renewal-stage.* && "${stage##*/}" =~ ^\.ssl-renewal-stage\.[a-zA-Z0-9]{8}$ &&
     "$stage" =~ ^/[a-zA-Z0-9._/-]+$ ]] || { log "ERROR: unexpected remote staging path"; return 1; }
  if ! timeout 90s scp -q "${ssh_opts[@]}" "$snapshot/fullchain.pem" "$snapshot/privkey.pem" "$node:$stage/" </dev/null; then
    timeout 35s ssh -n "${ssh_opts[@]}" "$node" "rm -rf -- '$stage'" || true
    log "ERROR: certificate transfer failed"
    return 1
  fi
  remote_transaction "$node" "$action" "$stage" "$fingerprint" "$chain_hash" || rc=$?
  return "$rc"
}

log "=== DEPLOY START on $(hostname -f 2>/dev/null || hostname) ==="
local_rc=0
local_status="SKIPPED (recovery only)"
if [[ "$mode" != --recover ]]; then
  local_status="$(activate_local_nginx "$mode" "$fingerprint" "$chain_hash")" || local_rc=$?
fi
log "Local Nginx: $local_status"
while IFS= read -r NODE || [[ -n "$NODE" ]]; do
  NODE="$(trim_csv_value "$NODE")"
  [[ -z "$NODE" || "$NODE" == \#* ]] && continue
  if [[ ! "$NODE" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*$ ]]; then
    log "ERROR: invalid node entry"; FAIL_NODES+=("invalid node entry"); continue
  fi
  log "==> $NODE"
  node_rc=0
  deploy_node "$NODE" || node_rc=$?
  if (( node_rc == 0 )); then
    log "OK: $NODE"
    OK_NODES+=("$NODE")
  elif (( node_rc == 10 )) && [[ "$mode" == --reconcile ]]; then
    log "SKIP: $NODE (already synchronized)"
    SKIP_NODES+=("$NODE")
  else
    log "ERROR: deploy failed on $NODE"
    FAIL_NODES+=("$NODE")
  fi
done < "${NODES_FILE}"

log "--- SUMMARY ---"
log "OK nodes: ${#OK_NODES[@]}"
for n in "${OK_NODES[@]}"; do log "  OK   $n"; done
log "SKIP nodes: ${#SKIP_NODES[@]}"
log "FAIL nodes: ${#FAIL_NODES[@]}"
for n in "${FAIL_NODES[@]}"; do log "  FAIL $n"; done
if (( ${#OK_NODES[@]} + ${#FAIL_NODES[@]} + ${#SKIP_NODES[@]} == 0 )); then
  abort_deploy "No nodes configured"
fi

# Disable local renewal only after all nodes have accepted the certificate.
if [[ "$mode" == deploy && ${#FAIL_NODES[@]} -eq 0 && -f "${APP_DIR}/.disable_nodes_after_first_deploy" ]]; then
  if "${APP_DIR}/disable-renew-on-nodes.sh"; then
    rm -f "${APP_DIR}/.disable_nodes_after_first_deploy"
  else
    log "WARNING: node renewal disable failed; marker retained"
  fi
fi

result="SUCCESS"
(( ${#FAIL_NODES[@]} == 0 && local_rc == 0 )) || result="PARTIAL FAILURE"
details="$(printf 'SSL Renewal %s: %s\nHost: %s\nNodes completed: %s\nAlready synchronized: %s\nNodes failed: %s\n\n%s' \
  "${mode#--}" "$result" "$(hostname -f 2>/dev/null || hostname)" "${#OK_NODES[@]}" "${#SKIP_NODES[@]}" "${#FAIL_NODES[@]}" "$cert_details")"
details+=$'\n\nLocal Nginx: '"$local_status"
if (( ${#FAIL_NODES[@]} > 0 )); then
  printf -v failed_list '%s\n' "${FAIL_NODES[@]}"
  details+=$'\n\nFailed nodes:\n'"$failed_list"
fi
if [[ "$mode" == --reconcile ]]; then
  if (( ${#FAIL_NODES[@]} > 0 || local_rc != 0 )); then
    signature="$(printf '%s\n' "$fingerprint" "$local_status" "${FAIL_NODES[@]}")"
    notify_stateful reconcile unhealthy "$signature" "${details:0:3500}" || log "WARNING: Telegram notification failed"
  else
    force=0
    if (( ${#OK_NODES[@]} > 0 )) || [[ "$local_status" == RELOADED* ]]; then force=1; fi
    notify_stateful reconcile healthy "$fingerprint" "${details:0:3500}" "$force" || log "WARNING: Telegram notification failed"
  fi
else
  notify "${details:0:3500}"
fi
log "=== DEPLOY END: ${result} ==="
(( ${#FAIL_NODES[@]} == 0 && local_rc == 0 ))
