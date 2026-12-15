# Настройка токена Cloudflare

[English](../CLOUDFLARE.md) · [Главная](../../README.ru.md)

Certbot создаёт временные TXT-записи для проверки DNS-01. Это позволяет выпускать wildcard-сертификаты без открытия HTTP-порта для проверки ACME.

1. В Cloudflare открой профиль пользователя → API Tokens → Create Token.
2. Выбери шаблон Edit zone DNS или создай ограниченный токен.
3. Разреши Zone → DNS → Edit и Zone → Zone → Read.
4. Ограничь Zone Resources только доменными зонами, используемыми в PRIMARY_DOMAIN и EXTRA_DOMAINS_CSV. Для региональных wildcard отдельная зона не требуется, если соответствующий поддомен не делегирован отдельно.
5. Сохрани токен в /root/.secrets/certbot/cloudflare.ini на main:

```ini
dns_cloudflare_api_token = <YOUR_TOKEN>
```

```bash
chmod 600 /root/.secrets/certbot/cloudflare.ini
```

Не используй Global API Key вместо ограниченного токена. Не передавай этот файл на ноды. При отложенной настройке замени placeholder в файле перед выпуском. Действующие credentials установщик может сохранить.

Проверка ssl-renewal doctor проверяет наличие зависимостей и файлов, но не доказывает авторизацию API. Если сертификат уже выпущен, начни с ssl-renewal dry-run. Для нового сертификата используй ssl-renewal issue после подготовки нод. Это реальный запрос, а не тест авторизации.

При ошибке DNS проверь делегацию, состояние зоны, CAA и DNSSEC, если применяются. Увеличение DNS_PROPAGATION_SECONDS может помочь при задержке распространения TXT, но не исправляет неверный токен, NXDOMAIN из-за делегации или заблокированный домен. Для существующего lineage проверь сохранённые параметры renewal Certbot. См. [диагностику](TROUBLESHOOTING.md).

[Документация плагина](https://certbot-dns-cloudflare.readthedocs.io/) · [Токены Cloudflare](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/)
