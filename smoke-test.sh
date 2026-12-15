#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

echo "Running bash syntax checks..."
bash -n install.sh
bash -n bootstrap.sh
bash -n smoke-test.sh
for f in scripts/*.sh scripts/ssl-renewal tests/*.sh; do
  bash -n "$f"
done

echo "Running pre-install CLI checks..."
help_output="$(bash scripts/ssl-renewal help)"
cloudflare_output="$(bash scripts/ssl-renewal cloudflare-help)"
about_output="$(bash scripts/ssl-renewal about)"
[[ "$about_output" == *"SSL Renewal Toolkit"* && "$about_output" == *"by indie-master"* && "$about_output" == *"MIT License"* && "$about_output" == *"https://github.com/indie-master/SSL-Renewal"* ]] || { echo "Project identity missing" >&2; exit 1; }
[[ "$help_output" == *"$about_output"* ]] || { echo "Help identity differs" >&2; exit 1; }
installer_banner="$(REPO_SCRIPTS_DIR="$ROOT_DIR/scripts" bash -c 'source <(sed -n "/^banner() (/,/^)/p" install.sh); banner')"
[[ "$installer_banner" == "$about_output" ]] || { echo "Installer identity differs" >&2; exit 1; }
echo "PASS: installer, help and about share project identity"
[[ "$help_output" == *"Usage:"* ]] || { echo "help output validation failed" >&2; exit 1; }
[[ "$cloudflare_output" == *"Cloudflare API Token quick guide:"* ]] || { echo "cloudflare-help output validation failed" >&2; exit 1; }
[[ "$help_output" != *"lib.sh not found"* ]] || { echo "help hit lib.sh load error" >&2; exit 1; }
[[ "$cloudflare_output" != *"lib.sh not found"* ]] || { echo "cloudflare-help hit lib.sh load error" >&2; exit 1; }


echo "Checking forbidden runtime Telegram URL-encoded newlines..."
if grep -R -n '%0A' scripts install.sh bootstrap.sh; then
  echo "Found forbidden %0A in runtime scripts" >&2
  exit 1
fi

echo "Checking multi-domain configuration support..."
[[ "$(< install.sh)" == *"EXTRA_DOMAINS_CSV"* ]] || { echo "install.sh missing EXTRA_DOMAINS_CSV" >&2; exit 1; }
[[ "$(< scripts/lib.sh)" == *"EXTRA_DOMAINS_CSV"* ]] || { echo "scripts/lib.sh missing EXTRA_DOMAINS_CSV" >&2; exit 1; }
[[ "$(< install.sh)" == *"CERT_NAME"* ]] || { echo "install.sh missing CERT_NAME" >&2; exit 1; }
[[ "$(< scripts/lib.sh)" == *"CERT_NAME"* ]] || { echo "scripts/lib.sh missing CERT_NAME" >&2; exit 1; }

echo "Checking Telegram forum topic support..."
[[ "$(< install.sh)" == *"TELEGRAM_MESSAGE_THREAD_ID"* ]] || { echo "install.sh missing TELEGRAM_MESSAGE_THREAD_ID" >&2; exit 1; }
[[ "$(< scripts/telegram-notify.sh)" == *"message_thread_id"* ]] || { echo "telegram-notify.sh missing message_thread_id support" >&2; exit 1; }

echo "Checking executable bits..."
for f in install.sh smoke-test.sh scripts/*.sh scripts/ssl-renewal bootstrap.sh; do
  [[ -x "$f" ]] || echo "  WARN: not executable: $f"
done

echo "Checking repository sanitization markers..."
MARKER_REGEX='DEVELOPER_[A-Z_]+|[[:alnum:]._-]+\.ru([^[:alnum:]._-]|$)'
if grep -R -n -E "$MARKER_REGEX" README.md README.en.md README.ru.md docs assets CONTRIBUTING.md SECURITY.md CHANGELOG.md THIRD_PARTY.md install.sh scripts bootstrap.sh; then
  echo "Found disallowed/private markers" >&2
  exit 1
fi

echo "Checking documentation and brand assets..."
python3 tests/check-docs.py

echo "Running certificate and deployment regression tests..."
bash tests/certificate-health.sh

echo "Smoke test finished."
