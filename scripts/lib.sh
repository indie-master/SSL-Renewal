#!/usr/bin/env bash

load_config() {
  local cfg="/etc/ssl-renewal/config.env"
  [[ -f "$cfg" ]] || { echo "Config not found: $cfg" >&2; return 1; }
  # shellcheck disable=SC1090
  source "$cfg"
  export ROLE APP_DIR ETC_DIR PRIMARY_DOMAIN EXTRA_DOMAINS_CSV CERT_NAME TARGET_DIR CERT_DIR LOG_DIR TELEGRAM_ENABLED TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID TELEGRAM_MESSAGE_THREAD_ID NODES_FILE DNS_PROPAGATION_SECONDS CLOUDFLARE_CREDENTIALS REGION_WILDCARDS_CSV
}

banner() {
  cat <<'BANNER'
    .-----.
    | TLS |   SSL Renewal Toolkit
    | [v] |   Renew / Deploy / Verify
    '-----'
       |
    +--+--+   by indie-master
   [=][=][=]  MIT License

  https://github.com/indie-master/SSL-Renewal

BANNER
}

log() {
  mkdir -p "${LOG_DIR:-/opt/ssl-renewal/logs}"
  echo "[$(date '+%F %T')] $*" | tee -a "${LOG_DIR:-/opt/ssl-renewal/logs}/ssl-renewal.log"
}

notify_tg() {
  local message="${1:-}"
  [[ "${TELEGRAM_ENABLED:-0}" == "1" ]] || return 0
  [[ -x "${APP_DIR}/telegram-notify.sh" ]] || { echo "Telegram sender is missing" >&2; return 1; }
  "${APP_DIR}/telegram-notify.sh" "$message" "${2:-HTML}"
}

detect_certbot_timer_unit() {
  local units
  units="$(systemctl list-unit-files --no-legend)" || return 1
  if grep -q '^snap\.certbot\.renew\.timer' <<< "$units"; then
    echo "snap.certbot.renew.timer"
  elif grep -q '^certbot\.timer' <<< "$units"; then
    echo "certbot.timer"
  else
    echo ""
  fi
}

detect_certbot_service_unit() {
  local units
  units="$(systemctl list-unit-files --no-legend --no-pager)" || return 1
  if grep -q '^snap\.certbot\.renew\.service[[:space:]]' <<< "$units"; then
    echo "snap.certbot.renew.service"
  elif grep -q '^certbot\.service[[:space:]]' <<< "$units"; then
    echo "certbot.service"
  else
    echo ""
  fi
}

show_paths() {
  cat <<EOF2
ROLE=${ROLE:-unknown}
APP_DIR=${APP_DIR:-}
ETC_DIR=${ETC_DIR:-}
PRIMARY_DOMAIN=${PRIMARY_DOMAIN:-}
CERT_NAME=${CERT_NAME:-${PRIMARY_DOMAIN:-}}
EXTRA_DOMAINS_CSV=${EXTRA_DOMAINS_CSV:-}
TARGET_DIR=${TARGET_DIR:-}
CERT_DIR=${CERT_DIR:-}
NODES_FILE=${NODES_FILE:-}
LOG_DIR=${LOG_DIR:-}
CLOUDFLARE_CREDENTIALS=${CLOUDFLARE_CREDENTIALS:-}
EOF2
}

doctor_main() {
  local ok=1
  command -v certbot >/dev/null 2>&1 || { log "certbot not found"; ok=0; }
  certbot plugins 2>/dev/null | grep -q dns-cloudflare || { log "dns-cloudflare plugin not found"; ok=0; }
  [[ -f "${CERT_DIR}/fullchain.pem" ]] || { log "Missing ${CERT_DIR}/fullchain.pem"; ok=0; }
  [[ -f "${CERT_DIR}/privkey.pem" ]] || { log "Missing ${CERT_DIR}/privkey.pem"; ok=0; }
  [[ -f "${NODES_FILE}" ]] || { log "Missing ${NODES_FILE}"; ok=0; }
  [[ -f "${CLOUDFLARE_CREDENTIALS}" ]] || { log "Missing ${CLOUDFLARE_CREDENTIALS}"; ok=0; }
  if [[ -f "${CLOUDFLARE_CREDENTIALS}" ]] && grep -Eq "PUT_YOUR_TOKEN_HERE|YOUR_TOKEN" "${CLOUDFLARE_CREDENTIALS}"; then
    log "Cloudflare token file still contains placeholder value"
    ok=0
  fi
  local timer
  timer="$(detect_certbot_timer_unit)"
  [[ -n "$timer" ]] || { log "No certbot timer found"; ok=0; }
  [[ "$ok" -eq 1 ]]
}

doctor_node() {
  local ok=1
  command -v nginx >/dev/null 2>&1 || { log "nginx not found"; ok=0; }
  [[ -d "${TARGET_DIR}" ]] || { log "Missing target dir ${TARGET_DIR}"; ok=0; }
  [[ "$ok" -eq 1 ]]
}

trim_csv_value() {
  local value="${1:-}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

build_domain_list() {
  local -n _out="$1"
  local -A seen=()
  local domain
  _out=()

  domain="$(trim_csv_value "${PRIMARY_DOMAIN:-}")"
  if [[ -n "$domain" ]]; then
    _out+=("$domain")
    seen["$domain"]=1
  fi

  local IFS=','
  local -a extra_domains=()
  read -r -a extra_domains <<< "${EXTRA_DOMAINS_CSV:-}"
  for domain in "${extra_domains[@]}"; do
    domain="$(trim_csv_value "$domain")"
    [[ -z "$domain" ]] && continue
    [[ -n "${seen[$domain]:-}" ]] && continue
    _out+=("$domain")
    seen["$domain"]=1
  done
}

add_certbot_domains() {
  local -n _cmd="$1"
  local domain="$2"
  local -A added=()
  local san

  for san in "$domain" "*.$domain"; do
    [[ -n "${added[$san]:-}" ]] && continue
    _cmd+=(-d "$san")
    added["$san"]=1
  done

  local IFS=','
  local -a regions=()
  local region
  read -r -a regions <<< "${REGION_WILDCARDS_CSV:-}"
  for region in "${regions[@]}"; do
    region="$(trim_csv_value "$region")"
    [[ -z "$region" ]] && continue
    san="*.${region}.${domain}"
    [[ -n "${added[$san]:-}" ]] && continue
    _cmd+=(-d "$san")
    added["$san"]=1
  done
}

run_issue() {
  local -a cmd domains
  local cert_name="${CERT_NAME:-${PRIMARY_DOMAIN}}"

  cmd=(
    certbot certonly
    --cert-name "${cert_name}"
    --dns-cloudflare
    --dns-cloudflare-credentials "${CLOUDFLARE_CREDENTIALS}"
    --dns-cloudflare-propagation-seconds "${DNS_PROPAGATION_SECONDS:-60}"
  )

  build_domain_list domains

  local domain
  for domain in "${domains[@]}"; do
    add_certbot_domains cmd "$domain"
  done

  "${cmd[@]}"
}

cleanup_legacy_hooks() {
  local timestamp backup_root backup_dir legacy_dir hook_root hook
  timestamp="$(date '+%Y%m%d-%H%M%S')"
  backup_root="/root/old-certs-sync-backup"
  backup_dir="${backup_root}/certs-sync.${timestamp}"
  legacy_dir="/opt/certs-sync"
  hook_root="/etc/letsencrypt/renewal-hooks"

  mkdir -p "$backup_dir/hooks"

  if [[ -e "$legacy_dir" ]]; then
    cp -a "$legacy_dir" "$backup_dir/"
    mv "$legacy_dir" "/opt/certs-sync.disabled.${timestamp}"
    echo "Backed up and disabled ${legacy_dir}: ${backup_dir}/certs-sync"
  else
    echo "No ${legacy_dir} directory found."
  fi

  if [[ -d "$hook_root" ]]; then
    while IFS= read -r -d '' hook; do
      [[ "$hook" == "/etc/letsencrypt/renewal-hooks/deploy/ssl-renewal-deploy.sh" ]] && continue
      mkdir -p "${backup_dir}/hooks/$(dirname "${hook#${hook_root}/}")"
      mv "$hook" "${backup_dir}/hooks/${hook#${hook_root}/}"
      echo "Moved legacy hook to backup: $hook"
    done < <(find "$hook_root" -type f ! -path '/etc/letsencrypt/renewal-hooks/deploy/ssl-renewal-deploy.sh' -print0 | xargs -0 -r grep -ElZ '/opt/certs-sync|certs-sync' || true)
  fi

  echo "Legacy cleanup complete. Backup directory: ${backup_dir}"
}

# Return codes: 0 healthy, 1 warning, 2 critical, 3 invalid.
certificate_fingerprint() {
  openssl x509 -in "$1" -noout -fingerprint -sha256
}

# Require the configured DNS names on main, not a particular CA-selected CN.
# Extra SANs are allowed; missing configured SANs prevent deployment.
check_certificate_sans() {
  local cert="$1" output domain name entry missing=0
  local -a domains args=()
  local -A present=()
  if ! output="$(openssl x509 -in "$cert" -noout -ext subjectAltName 2>/dev/null)"; then
    echo "SAN coverage: unable to read certificate DNS names"
    return 1
  fi
  while IFS= read -r entry; do
    entry="$(trim_csv_value "$entry")"
    [[ "$entry" == DNS:* ]] || continue
    name="${entry#DNS:}"
    name="${name,,}"
    [[ -n "$name" ]] && present["$name"]=1
  done < <(printf '%s\n' "$output" | tr ',' '\n')
  build_domain_list domains
  if (( ${#domains[@]} == 0 )); then
    echo "SAN coverage: no configured domains"
    return 1
  fi
  for domain in "${domains[@]}"; do
    add_certbot_domains args "$domain"
  done
  local i
  for ((i=1; i<${#args[@]}; i+=2)); do
    name="${args[i],,}"
    if [[ -z "${present[$name]:-}" ]]; then
      printf 'Missing configured SAN: %s\n' "${args[i]}"
      missing=$((missing+1))
    fi
  done
  if (( missing > 0 )); then
    printf 'SAN coverage: FAIL (%s missing)\n' "$missing"
    return 1
  fi
  echo "SAN coverage: OK"
}

certificate_report() {
  local cert="${1:-${CERT_DIR}/fullchain.pem}" key="${2:-${CERT_DIR}/privkey.pem}"
  local warn="${CERT_WARN_DAYS:-21}" critical="${CERT_CRITICAL_DAYS:-7}"
  local dates start end start_epoch end_epoch now seconds days state rc cert_pub key_pub fingerprint san_report=""
  if [[ ! "$warn" =~ ^(0|[1-9][0-9]{0,3})$ || ! "$critical" =~ ^(0|[1-9][0-9]{0,3})$ ]] || (( critical > warn || warn > 3650 )); then
    echo "Certificate status: INVALID (invalid warning/critical thresholds)"
    return 3
  fi
  if ! dates="$(openssl x509 -in "$cert" -noout -startdate -enddate 2>/dev/null)"; then
    echo "Certificate status: INVALID (missing or unreadable certificate)"
    return 3
  fi
  start="$(printf '%s\n' "$dates" | sed -n 's/^notBefore=//p')"
  end="$(printf '%s\n' "$dates" | sed -n 's/^notAfter=//p')"
  if [[ -z "$start" || -z "$end" ]] ||
     ! start_epoch="$(date -u -d "$start" +%s 2>/dev/null)" ||
     ! end_epoch="$(date -u -d "$end" +%s 2>/dev/null)" ||
     ! now="$(date -u +%s)"; then
    echo "Certificate status: INVALID (cannot parse validity dates)"
    return 3
  fi
  seconds=$((end_epoch - now))
  days=$((seconds / 86400))
  state=HEALTHY; rc=0
  if (( now < start_epoch || seconds <= 0 )); then
    state=INVALID; rc=3
  elif (( seconds <= critical * 86400 )); then
    state=CRITICAL; rc=2
  elif (( seconds <= warn * 86400 )); then
    state=WARNING; rc=1
  fi
  if ! cert_pub="$(set -o pipefail; openssl x509 -in "$cert" -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum)" ||
     ! key_pub="$(set -o pipefail; openssl pkey -in "$key" -passin pass: -pubout -outform DER 2>/dev/null | sha256sum)" ||
     [[ "$cert_pub" != "$key_pub" ]]; then
    state="INVALID (missing or mismatched private key)"; rc=3
  fi
  if [[ "${ROLE:-}" == main ]]; then
    if ! san_report="$(check_certificate_sans "$cert")"; then
      state="INVALID (configured SANs missing or unreadable)"; rc=3
    fi
  fi
  printf 'Certificate status: %s\n' "$state"
  [[ -z "$san_report" ]] || printf '%s\n' "$san_report"
  printf 'Valid from (UTC): %s\nExpires (UTC): %s\nDays remaining (whole days): %s\n' \
    "$(date -u -d "@$start_epoch" '+%Y-%m-%d %H:%M:%S')" "$(date -u -d "@$end_epoch" '+%Y-%m-%d %H:%M:%S')" "$days"
  openssl x509 -in "$cert" -noout -subject -issuer 2>/dev/null || return 3
  fingerprint="$(certificate_fingerprint "$cert")" || return 3
  printf '%s\n' "$fingerprint"
  return "$rc"
}

# Read-only disk check: validate the entire chain, key and pending journal.
# A matching leaf alone is not sufficient after an interrupted deployment.
check_fleet() {
  local expected node actual count=0 failed=0
  [[ "${ROLE:-}" == main ]] || { echo "Fleet check is available only on main."; return 3; }
  [[ -r "${NODES_FILE:-}" ]] || { echo "Fleet: nodes file unavailable"; return 3; }
  [[ "${TARGET_DIR:-}" =~ ^/[a-zA-Z0-9._/-]+$ && "$TARGET_DIR" != / ]] || { echo "Fleet: unsupported target path"; return 3; }
  expected="$(sha256sum "${CERT_DIR}/fullchain.pem")" || return 3
  expected="${expected%% *}"
  while IFS= read -r node || [[ -n "$node" ]]; do
    node="$(trim_csv_value "$node")"
    [[ -z "$node" || "$node" == \#* ]] && continue
    count=$((count+1))
    if [[ ! "$node" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*$ ]]; then
      printf 'FAIL: invalid node entry\n'; failed=$((failed+1)); continue
    fi
    if actual="$(timeout 35s ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 "$node" \
        bash -s -- "$TARGET_DIR" <<'FLEET_CHECK'
set -euo pipefail
target="$1"
shopt -s nullglob
for pending in "$target"/.ssl-renewal-stage.*/pending; do
  [[ ! -e "$pending" && ! -L "$pending" ]] || exit 1
done
systemctl is-active --quiet nginx
cert_pub="$(openssl x509 -in "$target/fullchain.pem" -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum)"
key_pub="$(openssl pkey -in "$target/privkey.pem" -passin pass: -pubout -outform DER 2>/dev/null | sha256sum)"
[[ "$cert_pub" == "$key_pub" ]]
chain="$(sha256sum "$target/fullchain.pem")"
printf '%s\n' "${chain%% *}"
FLEET_CHECK
)"; then
      if [[ "$actual" == "$expected" ]]; then
        printf 'OK: %s (matching chain and key, nginx active)\n' "$node"
      else
        printf 'FAIL: %s (certificate differs)\n' "$node"; failed=$((failed+1))
      fi
    else
      printf 'FAIL: %s (SSH, certificate/key, nginx or pending transaction check failed)\n' "$node"; failed=$((failed+1))
    fi
  done < "$NODES_FILE"
  printf 'Fleet: %s/%s verified, %s failed\n' "$((count-failed))" "$count" "$failed"
  (( count > 0 )) || { echo "Fleet: no nodes configured"; return 1; }
  (( failed == 0 )) || return 2
}

# Verify the actual trusted leaf at an explicit origin/SNI.
tls_leaf_fingerprint() {
  local address="$1" sni="$2"
  (set -o pipefail; timeout 12s openssl s_client -connect "$address" -servername "$sni" \
    -verify_hostname "$sni" -verify_return_error -CApath /etc/ssl/certs -showcerts </dev/null 2>/dev/null |
    openssl x509 -noout -fingerprint -sha256 2>/dev/null)
}

# Opt-in local activation. Certbot owns the live files, so never overwrite
# its lineage or restore its symlinks here. Retry failed reloads independently.
activate_local_nginx() {
  local mode="$1" expected="$2" expected_chain="$3"
  local sni="${LOCAL_NGINX_TLS_SNI:-}" port="${LOCAL_NGINX_TLS_PORT:-443}"
  local address actual disk_chain config attempt
  if [[ -z "$sni" ]]; then
    echo "SKIPPED (LOCAL_NGINX_TLS_SNI not configured)"
    return 0
  fi
  if [[ ! "$sni" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ || ! "$port" =~ ^[0-9]{1,5}$ ]] ||
     (( 10#$port < 1 || 10#$port > 65535 )); then
    echo "FAILED (invalid local TLS configuration)"
    return 1
  fi
  address="127.0.0.1:$port"
  if ! disk_chain="$(sha256sum "${CERT_DIR}/fullchain.pem")" ||
     [[ "${disk_chain%% *}" != "$expected_chain" ]]; then
    echo "FAILED (source certificate changed during deployment)"
    return 1
  fi
  if ! systemctl is-active --quiet nginx; then
    echo "FAILED (local Nginx inactive; not starting it)"
    return 1
  fi
  if [[ "$mode" == --reconcile ]] &&
     actual="$(tls_leaf_fingerprint "$address" "$sni")" &&
     [[ "${actual#*=}" == "$expected" ]]; then
    echo "VERIFIED (already serving the managed certificate)"
    return 0
  fi
  if ! config="$(timeout 30s nginx -T 2>/dev/null)" ||
     ! awk -v cert="${CERT_DIR}/fullchain.pem" -v key="${CERT_DIR}/privkey.pem" '
       $1 == "ssl_certificate" { sub(/;$/, "", $2); if ($2 == cert) c=1 }
       $1 == "ssl_certificate_key" { sub(/;$/, "", $2); if ($2 == key) k=1 }
       END { exit !(c && k) }' <<< "$config"; then
    echo "FAILED (managed certificate paths not confirmed in local Nginx)"
    return 1
  fi
  if ! timeout 30s nginx -t >/dev/null 2>&1 ||
     ! timeout 30s systemctl reload nginx >/dev/null 2>&1; then
    echo "FAILED (local Nginx configuration test or reload failed)"
    return 1
  fi
  for attempt in 1 2 3 4 5; do
    if actual="$(tls_leaf_fingerprint "$address" "$sni")" &&
       [[ "${actual#*=}" == "$expected" ]] &&
       systemctl is-active --quiet nginx; then
      echo "RELOADED (trusted local TLS fingerprint verified)"
      return 0
    fi
    sleep 1
  done
  echo "FAILED (local TLS verification after reload)"
  return 1
}

# Optional direct origin checks. CDN endpoints can legitimately serve a
# different certificate, so never infer endpoint names from wildcard SANs.
check_endpoints() {
  local file="${ENDPOINTS_FILE:-${ETC_DIR:-/etc/ssl-renewal}/endpoints.txt}"
  local address sni extra actual expected count=0 failed=0 port
  if [[ ! -e "$file" ]]; then
    echo "TLS endpoints: SKIPPED (no endpoints file)"
    return 0
  fi
  [[ -r "$file" ]] || { echo "TLS endpoints: unreadable file"; return 3; }
  expected="$(certificate_fingerprint "${CERT_DIR}/fullchain.pem")" || return 3
  while read -r address sni extra || [[ -n "$address" ]]; do
    [[ -z "$address" || "$address" == \#* ]] && continue
    count=$((count+1))
    if [[ ! "$address" =~ ^([a-zA-Z0-9._-]+|\[[0-9a-fA-F:]+\]):[0-9]{1,5}$ ||
          "$address" == -* || ! "$sni" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ || -n "$extra" ]]; then
      echo "FAIL: invalid endpoint entry"; failed=$((failed+1)); continue
    fi
    port="${address##*:}"
    if (( 10#$port < 1 || 10#$port > 65535 )); then
      echo "FAIL: invalid endpoint port"; failed=$((failed+1)); continue
    fi
    if actual="$(set -o pipefail; timeout 20s openssl s_client -connect "$address" -servername "$sni" \
        -verify_hostname "$sni" -verify_return_error -CApath /etc/ssl/certs -showcerts </dev/null 2>/dev/null |
        openssl x509 -noout -fingerprint -sha256 2>/dev/null)" && [[ "${actual#*=}" == "${expected#*=}" ]]; then
      printf 'OK: TLS %s (SNI %s, matching trusted leaf)\n' "$address" "$sni"
    else
      printf 'FAIL: TLS %s (SNI %s, connection, trust, name or fingerprint mismatch)\n' "$address" "$sni"
      failed=$((failed+1))
    fi
  done < "$file"
  printf 'TLS endpoints: %s/%s verified, %s failed\n' "$((count-failed))" "$count" "$failed"
  (( failed == 0 )) || return 2
}

check_health() {
  local rc=0 fleet_rc=0 endpoint_rc=0
  certificate_report || rc=$?
  if [[ "${1:-}" == --fleet ]]; then
    check_fleet || fleet_rc=$?
    (( fleet_rc <= rc )) || rc=$fleet_rc
    check_endpoints || endpoint_rc=$?
    (( endpoint_rc <= rc )) || rc=$endpoint_rc
  fi
  return "$rc"
}

# Record only delivery state and a digest; never write credentials or report
# contents to the state file. Failed notifications do not advance the state.
notify_stateful() (
  local channel="$1" condition="$2" signature="$3" message="$4" force="${5:-0}"
  local dir="${STATE_DIR:-${APP_DIR:-/opt/ssl-renewal}/state}"
  local previous="" old_hash="" old_time=0 now hash state_temp
  [[ "${TELEGRAM_ENABLED:-0}" == 1 ]] || return 0
  [[ "$channel" =~ ^[a-z][a-z-]+$ && "$condition" =~ ^(healthy|unhealthy)$ ]] || return 1
  umask 077
  mkdir -p -- "$dir" || return 1
  [[ -d "$dir" && ! -L "$dir" && -O "$dir" ]] || return 1
  chmod 700 "$dir" || return 1
  exec 8>"$dir/$channel.lock"
  flock -w 5 8 || return 1
  if [[ -f "$dir/$channel.state" ]]; then
    read -r previous old_hash old_time < "$dir/$channel.state" || true
  fi
  [[ "$old_time" =~ ^[0-9]{1,12}$ ]] || old_time=0
  now="$(date +%s)" || return 1
  hash="$(printf '%s' "$signature" | sha256sum)" || return 1
  hash="${hash%% *}"
  if [[ "$condition" == healthy ]]; then
    [[ "$previous" == unhealthy || "$force" == 1 ]] || return 0
  elif [[ "$previous" == unhealthy && "$old_hash" == "$hash" ]] &&
       (( now >= old_time && now - old_time < 21600 )); then
    return 0
  fi
  notify_tg "$message" plain || return 1
  state_temp="$(mktemp "$dir/.$channel.XXXXXXXX")" || return 1
  printf '%s %s %s\n' "$condition" "$hash" "$now" > "$state_temp" &&
    mv -fT -- "$state_temp" "$dir/$channel.state" || { rm -f -- "$state_temp"; return 1; }
)

monitor_health() {
  local report rc=0 timer
  report="$(check_health --fleet)" || rc=$?
  timer="$(detect_certbot_timer_unit)" || timer=""
  if [[ -z "$timer" ]] || ! systemctl is-active --quiet "$timer"; then
    report+=$'\nRenewal timer: INACTIVE or missing'
    (( rc >= 2 )) || rc=2
  elif [[ "$(systemctl is-enabled "$timer" 2>/dev/null || true)" != enabled ]]; then
    report+=$'\nRenewal timer: active but not persistently enabled ('"$timer"')'
    (( rc >= 1 )) || rc=1
  else
    report+=$'\nRenewal timer: active and enabled ('"$timer"')'
  fi
  local renewal_unit renewal_result
  renewal_unit="$(detect_certbot_service_unit)" || renewal_unit=""
  if [[ -n "$renewal_unit" ]]; then
    renewal_result="$(systemctl show -p Result --value "$renewal_unit" 2>/dev/null)" || renewal_result=""
    if [[ -n "$renewal_result" && "$renewal_result" != success ]]; then
      report+=$'\nLast renewal service result: '"$renewal_result"
      (( rc >= 2 )) || rc=2
    fi
  fi
  printf '%s\n' "$report"
  local condition=healthy signature message
  if (( rc != 0 )); then
    condition=unhealthy
    # Remaining days change without changing the incident.
    signature="$(printf '%s\n' "$report" | sed '/^Days remaining (whole days):/d')"
    message="$(printf 'SSL Renewal: certificate health alert\nHost: %s\n\n%s' "$(hostname -f 2>/dev/null || hostname)" "${report:0:3000}")"
  else
    signature=healthy
    message="$(printf 'SSL Renewal: health restored\nHost: %s\n\n%s' "$(hostname -f 2>/dev/null || hostname)" "${report:0:3000}")"
  fi
  if [[ "${TELEGRAM_ENABLED:-0}" == 1 ]]; then
    notify_stateful monitor "$condition" "$signature" "$message" ||
      echo "WARNING: Telegram alert or delivery-state update failed; see system journal." >&2
  elif (( rc != 0 )); then
    echo "WARNING: Telegram disabled; health alert is available in the system journal." >&2
  fi
  return "$rc"
}

enable_monitor() {
  [[ $EUID -eq 0 ]] || { echo "Root required." >&2; return 1; }
  [[ -x /usr/local/bin/ssl-renewal ]] || { echo "Installed CLI not found." >&2; return 1; }
  cat > /etc/systemd/system/ssl-renewal-monitor.service <<'UNIT'
[Unit]
Description=SSL Renewal certificate health and fleet check
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ssl-renewal monitor
TimeoutStartSec=2h
UNIT
  cat > /etc/systemd/system/ssl-renewal-monitor.timer <<'UNIT'
[Unit]
Description=Check SSL Renewal certificates every six hours

[Timer]
OnCalendar=*-*-* 00,06,12,18:00:00
Persistent=true
RandomizedDelaySec=300

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload && systemctl enable --now ssl-renewal-monitor.timer
}

enable_reconcile() {
  [[ $EUID -eq 0 ]] || { echo "Root required." >&2; return 1; }
  [[ -x /usr/local/bin/ssl-renewal ]] || { echo "Installed CLI not found." >&2; return 1; }
  cat > /etc/systemd/system/ssl-renewal-reconcile.service <<'UNIT'
[Unit]
Description=SSL Renewal certificate reconciliation
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ssl-renewal reconcile
TimeoutStartSec=2h
UNIT
  cat > /etc/systemd/system/ssl-renewal-reconcile.timer <<'UNIT'
[Unit]
Description=Retry certificate delivery every fifteen minutes

[Timer]
OnCalendar=*-*-* *:00,15,30,45:00
Persistent=true
RandomizedDelaySec=60

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload && systemctl enable --now ssl-renewal-reconcile.timer
}
