# Диагностика

[English](../TROUBLESHOOTING.md) · [Главная](../../README.ru.md)

Начинай с ssl-renewal status, ssl-renewal check --fleet и журналов, не с повторного выпуска сертификата.

| Симптом | Что проверить |
| --- | --- |
| Doctor не проходит | Наличие Certbot, dns-cloudflare, token-файла, сертификата и таймера. До первого выпуска сертификат может отсутствовать. |
| Cloudflare auth error | Значение токена, DNS Edit, Zone Read и область всех зон. |
| DNS-01 NXDOMAIN / SERVFAIL | Авторитетную делегацию, TXT, DNSSEC, статус домена; задержка ожидания не исправит сломанную делегацию. |
| SSH недоступен | Маршрут, порт, authorized_keys, доверенный known_hosts, BatchMode. Не отключай StrictHostKeyChecking. |
| Ошибка nginx -t | Ошибку конфигурации, доступность файлов и каталогов, соответствие ключа. |
| Pending journal | Сохрани staging-каталог, выполни recover в окно обслуживания; при неоднозначном журнале остановись. |
| TLS fingerprint mismatch | SNI, адрес origin, CDN, используемый виртуальный хост, фактическую активацию. |
| Telegram API error | Токен, права бота, chat ID, отдельный thread ID, исходящий HTTPS. |
| Нет TLS-проверок | Проверь endpoints.txt / ENDPOINTS_FILE; без файла они пропускаются. |
| Таймер не работает | systemctl list-timers --all, is-enabled и журналы службы. |

## Полезные команды

```bash
ssl-renewal check --fleet
ssl-renewal notify-test
journalctl -u ssl-renewal-monitor.service -n 50 --no-pager
journalctl -u ssl-renewal-reconcile.service -n 50 --no-pager
systemctl list-timers --all
```

На ноде под привилегированной учётной записью: nginx -t, systemctl is-active nginx. После исправления проблемы доставки на main запусти reconcile. Если файлы уже совпадают, а TLS устарел, проверь Nginx и выполни согласованный reload только проблемного сервера. Для main с настроенным LOCAL_NGINX_TLS_SNI reconcile умеет проверять и повторять локальную активацию.

Перед публикацией журнала удали IP и реальные домены, токены, содержимое config.env и приватные ключи. Никогда не публикуй bash -x с секретами. Для обращения укажи ОС, версию/коммит проекта, роль, команду, ожидаемый и наблюдаемый результат.
