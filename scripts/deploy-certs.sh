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

mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/deploy-certs.log"
OK_NODES=()
FAIL_NODES=()

log() {
  printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG_FILE"
}

notify() {
  notify_tg "$1" plain || log "WARNING: Telegram notification failed"
}

abort_deploy() {
  log "ERROR: $1"
  notify "$(printf 'SSL Renewal: deploy aborted\nHost: %s\n%s' "$(hostname -f 2>/dev/null || hostname)" "$1")"
  exit 1
}

exec 9>/run/lock/ssl-renewal-deploy.lock
flock -n 9 || { log "ERROR: another deployment is running"; exit 1; }
[[ -r "${NODES_FILE}" ]] || abort_deploy "Nodes file not found"
[[ "${TARGET_DIR}" =~ ^/[a-zA-Z0-9._/-]+$ && "${TARGET_DIR}" != / &&
   "${TARGET_DIR}" != */../* && "${TARGET_DIR}" != */.. ]] || abort_deploy "Unsupported target directory"
TARGET_DIR="${TARGET_DIR%/}"
umask 077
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
[[ "$fingerprint" =~ ^[0-9A-Fa-f:]+$ ]] || abort_deploy "Invalid certificate fingerprint"

ssh_opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2)

deploy_node() {
  local node="$1" stage
  # The stage is private, unique and on the same filesystem as the target.
  stage="$(timeout 35s ssh -n "${ssh_opts[@]}" "$node" \
    "umask 077; mkdir -p -- '${TARGET_DIR}' && mktemp -d '${TARGET_DIR}/.ssl-renewal-stage.XXXXXXXX'")" || return 1
  [[ "$stage" == "$TARGET_DIR"/.ssl-renewal-stage.* && "${stage##*.}" =~ ^[a-zA-Z0-9]{8}$ &&
     "$stage" =~ ^/[a-zA-Z0-9._/-]+$ ]] || { log "ERROR: unexpected remote staging path"; return 1; }
  if ! timeout 90s scp -q "${ssh_opts[@]}" "$snapshot/fullchain.pem" "$snapshot/privkey.pem" "$node:$stage/" </dev/null; then
    timeout 35s ssh -n "${ssh_opts[@]}" "$node" "rm -rf -- '$stage'" || true
    log "ERROR: certificate transfer failed"
    return 1
  fi
  # Pass only validated shell-safe paths and a hex fingerprint.
  timeout 120s ssh "${ssh_opts[@]}" "$node" bash -s -- "$TARGET_DIR" "$stage" "$fingerprint" <<'REMOTE'
set -euo pipefail
umask 077
target="$1"; stage="$2"; expected="$3"
exec 9>"$target/.ssl-renewal.lock"
flock -w 15 9 || { echo "Remote deployment lock is busy" >&2; rm -rf -- "$stage"; exit 1; }
changed=0
cleanup() {
  local rc=$? rollback_ok=1 name
  trap - EXIT HUP INT TERM
  if (( rc != 0 && changed == 1 )); then
    echo "Activation failed; restoring previous certificate files" >&2
    for name in fullchain.pem privkey.pem; do
      if [[ -e "$stage/previous-$name" || -L "$stage/previous-$name" ]]; then
        mv -fT -- "$stage/previous-$name" "$target/$name" || rollback_ok=0
      else
        rm -f -- "$target/$name" || rollback_ok=0
      fi
    done
    if (( rollback_ok == 1 )); then
      if ! nginx -t || ! systemctl reload nginx; then
        echo "Previous files restored, but Nginx reload failed; manual check required" >&2
        rollback_ok=0
      fi
    fi
    if (( rollback_ok == 0 )); then
      echo "Recovery incomplete; inspect retained staging directory: $stage" >&2
      exit 1
    fi
  fi
  rm -rf -- "$stage" || true
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

actual="$(openssl x509 -in "$stage/fullchain.pem" -noout -fingerprint -sha256)"
[[ "${actual#*=}" == "$expected" ]]
openssl x509 -in "$stage/fullchain.pem" -checkend 0 -noout
cert_pub="$(openssl x509 -in "$stage/fullchain.pem" -pubkey -noout | openssl pkey -pubin -outform DER | sha256sum)"
key_pub="$(openssl pkey -in "$stage/privkey.pem" -passin pass: -pubout -outform DER | sha256sum)"
[[ "$cert_pub" == "$key_pub" ]]
chmod 644 "$stage/fullchain.pem"
chmod 600 "$stage/privkey.pem"
for name in fullchain.pem privkey.pem; do
  if [[ -e "$target/$name" || -L "$target/$name" ]]; then
    [[ -f "$target/$name" || -L "$target/$name" ]]
    cp -a -- "$target/$name" "$stage/previous-$name"
  fi
done
changed=1
mv -fT -- "$stage/fullchain.pem" "$target/fullchain.pem"
mv -fT -- "$stage/privkey.pem" "$target/privkey.pem"
nginx -t
systemctl reload nginx
systemctl is-active --quiet nginx
actual="$(openssl x509 -in "$target/fullchain.pem" -noout -fingerprint -sha256)"
[[ "${actual#*=}" == "$expected" ]]
changed=0
REMOTE
}

log "=== DEPLOY START on $(hostname -f 2>/dev/null || hostname) ==="
while IFS= read -r NODE || [[ -n "$NODE" ]]; do
  NODE="$(trim_csv_value "$NODE")"
  [[ -z "$NODE" || "$NODE" == \#* ]] && continue
  if [[ ! "$NODE" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*$ ]]; then
    log "ERROR: invalid node entry"; FAIL_NODES+=("invalid node entry"); continue
  fi
  log "==> $NODE"
  if deploy_node "$NODE"; then
    log "OK: $NODE"
    OK_NODES+=("$NODE")
  else
    log "ERROR: deploy failed on $NODE"
    FAIL_NODES+=("$NODE")
  fi
done < "${NODES_FILE}"

log "--- SUMMARY ---"
log "OK nodes: ${#OK_NODES[@]}"
for n in "${OK_NODES[@]}"; do log "  OK   $n"; done
log "FAIL nodes: ${#FAIL_NODES[@]}"
for n in "${FAIL_NODES[@]}"; do log "  FAIL $n"; done
if (( ${#OK_NODES[@]} + ${#FAIL_NODES[@]} == 0 )); then
  abort_deploy "No nodes configured"
fi

# Disable local renewal only after all nodes have accepted the certificate.
if [[ ${#FAIL_NODES[@]} -eq 0 && -f "${APP_DIR}/.disable_nodes_after_first_deploy" ]]; then
  if "${APP_DIR}/disable-renew-on-nodes.sh"; then
    rm -f "${APP_DIR}/.disable_nodes_after_first_deploy"
  else
    log "WARNING: node renewal disable failed; marker retained"
  fi
fi

result="SUCCESS"
(( ${#FAIL_NODES[@]} == 0 )) || result="PARTIAL FAILURE"
details="$(printf 'SSL Renewal deploy: %s\nHost: %s\nNodes updated: %s\nNodes failed: %s\n\n%s' \
  "$result" "$(hostname -f 2>/dev/null || hostname)" "${#OK_NODES[@]}" "${#FAIL_NODES[@]}" "$cert_details")"
if (( ${#FAIL_NODES[@]} > 0 )); then
  printf -v failed_list '%s\n' "${FAIL_NODES[@]}"
  details+=$'\n\nFailed nodes:\n'"$failed_list"
fi
notify "${details:0:3500}"
log "=== DEPLOY END: ${result} ==="
(( ${#FAIL_NODES[@]} == 0 ))
