#!/usr/bin/env bash
set -euo pipefail

disable_renew() {
  local units unit failed=0
  units="$(systemctl list-unit-files --no-legend --no-pager)" || return 1
  for unit in certbot.timer snap.certbot.renew.timer certbot.service snap.certbot.renew.service; do
    if ! awk -v unit="$unit" '$1 == unit { found=1 } END { exit !found }' <<< "$units"; then
      continue
    fi
    if [[ "$unit" == *.timer ]]; then
      systemctl stop "$unit" || { failed=1; continue; }
      systemctl disable "$unit" >/dev/null 2>&1 || true
    elif systemctl is-active --quiet "$unit"; then
      echo "ERROR: $unit is running; retry after it finishes" >&2
      failed=1
      continue
    fi
    if ! systemctl mask "$unit" || [[ "$(systemctl is-enabled "$unit" 2>/dev/null || true)" != masked ]]; then
      echo "ERROR: could not mask $unit" >&2
      failed=1
    fi
  done
  # Preserve renewal definitions, archives and hooks for recovery.
  (( failed == 0 ))
}

[[ $EUID -eq 0 ]] || { echo "Root required." >&2; exit 1; }
if [[ "${1:-}" == --disable-renew-only ]]; then
  disable_renew
  exit
fi
CONFIG="/etc/ssl-renewal/config.env"
[[ -f "$CONFIG" ]] || { echo "Missing config: $CONFIG" >&2; exit 1; }
# shellcheck disable=SC1090
source "$CONFIG"

mkdir -p "${TARGET_DIR}"
disable_renew
echo "Node prepared. Directory: ${TARGET_DIR}"
