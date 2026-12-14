#!/usr/bin/env bash
set -euo pipefail

CONFIG="/etc/ssl-renewal/config.env"
[[ -f "$CONFIG" ]] || { echo "Telegram config missing" >&2; exit 1; }
# shellcheck disable=SC1090
source "$CONFIG"

MESSAGE="${1:-}"
MODE="${2:-HTML}"
[[ "${TELEGRAM_ENABLED:-0}" == 1 ]] || exit 0
[[ -n "$MESSAGE" && "${TELEGRAM_BOT_TOKEN:-}" =~ ^[0-9]+:[a-zA-Z0-9_-]+$ && -n "${TELEGRAM_CHAT_ID:-}" ]] ||
  { echo "Telegram: missing message or invalid credentials" >&2; exit 1; }

args=(--silent --show-error --connect-timeout 10 --max-time 25 -X POST
  --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" --data-urlencode "text=${MESSAGE}")
case "$MODE" in
  HTML) args+=(-d "parse_mode=HTML") ;;
  plain) ;;
  *) echo "Telegram: unsupported message mode" >&2; exit 1 ;;
esac
if [[ -n "${TELEGRAM_MESSAGE_THREAD_ID:-}" ]]; then
  [[ "$TELEGRAM_MESSAGE_THREAD_ID" =~ ^[1-9][0-9]*$ ]] || { echo "Telegram: invalid thread ID" >&2; exit 1; }
  args+=(-d "message_thread_id=${TELEGRAM_MESSAGE_THREAD_ID}")
fi

# Feed the URL via curl config so the bot token is not in curl's argv.
if ! response="$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TELEGRAM_BOT_TOKEN" |
  curl --disable --config - "${args[@]}" 2>/dev/null)"; then
  echo "Telegram: HTTP transport failed" >&2
  exit 1
fi
if ! jq -e '.ok == true' >/dev/null 2>&1 <<< "$response"; then
  description="$(jq -r '.description // "invalid API response"' 2>/dev/null <<< "$response")" || description="invalid API response"
  description="${description//"$TELEGRAM_BOT_TOKEN"/[REDACTED]}"
  printf 'Telegram: %s\n' "${description:0:500}" >&2
  exit 1
fi
