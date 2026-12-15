# Changelog / История изменений

This log documents accepted changes without inventing release tags or version numbers. / Журнал отражает принятые изменения без вымышленных тегов и версий.

## Unreleased / В разработке

- Russian-first homepage, localized Russian and English banners, upgrade instructions and repository housekeeping. / Русская главная страница, локализованные баннеры, инструкция обновления и очистка репозитория.

- Bilingual project homepage and operator documentation, vector identity, terminal branding, about command and contributor/security guidance.
- Двуязычная главная страница и инструкции, векторный логотип, оформление терминала, команда about, правила участия и безопасности.

## 2026-12-15 — certificate lifecycle and recovery

[PR #7](https://github.com/indie-master/SSL-Renewal/pull/7), including [PR #6](https://github.com/indie-master/SSL-Renewal/pull/6).

- Independent Certbot lineage and Telegram forum topic support.
- Certificate expiry, SAN/key validation, fleet and optional live TLS checks.
- Staged deployment, durable recovery journal, rollback and delivery reconciliation.
- Opt-in monitoring and reconciliation timers; Telegram incident and recovery notifications.
- Optional local Nginx activation with trusted TLS verification.
- Non-destructive runtime upgrade and isolated regression tests.

Контроль lineage, Telegram-топики, проверка сроков/SAN/ключей/TLS, восстановление транзакций, повторная доставка, независимые таймеры, локальная активация Nginx и обновление программы с сохранением конфигурации.

Acceptance: CI on Ubuntu 22.04 and 24.04; controlled deployment to one main server and ten nodes. This acceptance did not include a new ACME issuance or real disk power loss.
