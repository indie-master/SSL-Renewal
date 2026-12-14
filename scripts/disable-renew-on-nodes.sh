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

[[ "${ROLE}" == "main" ]] || { echo "disable-renew-on-nodes.sh runs only on main." >&2; exit 1; }
[[ -f "${NODES_FILE}" ]] || { echo "Nodes file not found: ${NODES_FILE}" >&2; exit 1; }

failed=0
while IFS= read -r NODE || [[ -n "$NODE" ]]; do
  NODE="$(trim_csv_value "$NODE")"
  [[ -z "$NODE" || "$NODE" == \#* ]] && continue
  if [[ ! "$NODE" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*$ ]]; then
    echo "ERROR: invalid node entry" >&2; failed=1; continue
  fi
  echo "==> $NODE"
  if ! timeout 90s ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 \
      -o ServerAliveInterval=5 -o ServerAliveCountMax=2 "$NODE" bash -s -- --disable-renew-only \
      < "${SELF_DIR}/node-prep.sh"; then
    echo "ERROR: could not disable renewal on $NODE" >&2
    failed=1
  fi
done < "${NODES_FILE}"
exit "$failed"
