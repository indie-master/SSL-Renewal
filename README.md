<p align="center">
  <img src="assets/logo.ru.svg" alt="SSL Renewal Toolkit" width="850">
</p>
<p align="center">
  <a href="https://github.com/indie-master/SSL-Renewal/actions/workflows/ssl-renewal-checks.yml"><img src="https://github.com/indie-master/SSL-Renewal/actions/workflows/ssl-renewal-checks.yml/badge.svg?branch=main" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-36b89a" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/shell-Bash-293e52" alt="Bash">
  <img src="https://img.shields.io/badge/platform-Linux-293e52" alt="Linux">
  <a href="https://github.com/indie-master/SSL-Renewal/stargazers"><img src="https://img.shields.io/github/stars/indie-master/SSL-Renewal?style=flat" alt="GitHub stars"></a>
</p>
<p align="center">
  <strong>Русский</strong> · <a href="README.en.md">English</a>
  · <a href="https://github.com/indie-master/SSL-Renewal/issues">Обсуждения и ошибки</a>
  · <a href="https://github.com/indie-master/SSL-Renewal/fork">Форк</a>
</p>

# SSL Renewal Toolkit

**Один центр выпуска сертификатов. Один управляющий сервер. Несколько серверов Nginx.**

SSL Renewal — компактный инструмент на Bash для автоматизации жизненного цикла TLS-сертификатов. Certbot выпускает и продлевает сертификат через Cloudflare DNS-01, а SSL Renewal отвечает за доставку, активацию, контроль состояния и восстановление после сбоев.

Проект предназначен для администраторов, использующих один управляемый сертификат на нескольких доверенных серверах. Без отдельной панели управления, базы данных и постоянно работающего агента на каждой ноде.

[Быстрый старт](#быстрый-старт) · [Настройки](#настройки) · [Обновление](#обновление-до-актуальной-версии) · [Мониторинг](#мониторинг-и-синхронизация) · [Документация](#документация) · [Разработка](#разработка-и-лицензия)

## Возможности

| Возможность | Практическая польза |
| --- | --- |
| Централизованное продление | Токен Cloudflare и Certbot находятся на main-сервере. |
| Несколько доменов и wildcard SAN | Базовые домены, wildcard и дополнительные региональные маски в одном сертификате. |
| Стабильный lineage | Сохранение путей Certbot при изменении основного имени. |
| Безопасная доставка | Проверка сертификата, ключа и SAN, закрытый временный каталог, проверка и reload Nginx, откат при ошибке активации. |
| Восстановление транзакций | Журнал и резервные копии для восстановления прерванной установки. |
| Повторная синхронизация | Доставка только на нуждающиеся ноды без нового ACME-запроса. |
| Контроль реального TLS | Срок действия, цепочка и ключ, состояние продления, проверка настроенных TLS/SNI-точек. |
| Telegram | Итоги деплоя, предупреждения, сообщения о сбоях и восстановлении, поддержка топиков. |
| Обновление на месте | Резервирование программы без перезаписи настроек, токенов и сертификатов. |

## Архитектура

```mermaid
flowchart TD
    DNS["Cloudflare DNS-01"] <--> CB["Certbot / Let's Encrypt"]
    subgraph MAIN["Управляющий сервер · main"]
      CB --> HOOK["Хук продления"]
      HOOK --> DEP["Проверка и снимок"]
      RETRY["Синхронизация · 15 мин"] --> DEP
      MON["Мониторинг · 6 ч"]
      DEP --> LOCAL["Локальный Nginx · опционально"]
    end
    DEP -->|SSH / SCP| N1["Нода A · Nginx"]
    DEP -->|SSH / SCP| N2["Нода B · Nginx"]
    DEP -->|SSH / SCP| NN["Нода N · Nginx"]
    MON -->|SSH + TLS/SNI| N1
    MON -->|SSH + TLS/SNI| N2
    MON -->|SSH + TLS/SNI| NN
    MON -->|TLS/SNI| LOCAL
    MON --> TG["Telegram Bot API"]
    DEP --> TG
```

Main единолично продлевает управляемый сертификат. Ноды получают цепочку **и приватный ключ**, поэтому все серверы должны находиться в одном доверенном контуре. Мониторинг не изменяет сертификаты и не перезапускает Nginx; синхронизация может изменять файлы и выполнять reload. Два дополнительных таймера включаются явно.

## Требования

| Компонент | Требование |
| --- | --- |
| ОС | Linux с apt и systemd; CI на Ubuntu 22.04 и 24.04 LTS |
| Main | Root, Certbot с плагином Cloudflare, исходящий HTTPS и SSH до нод |
| Ноды | Работающий Nginx под systemd, Bash, OpenSSL, OpenSSH, GNU-утилиты, привилегированный SSH-доступ |
| DNS | Доступ через API Cloudflare ко всем нужным зонам |
| Опционально | Telegram-бот, чат/топик, перечень прямых TLS-точек |

Debian предусмотрен как apt-система, но отдельной матрицы CI для него пока нет. Для установки Certbot требуется работающий snapd. Контейнеры без systemd/snap и другие DNS-провайдеры не входят в проверенную конфигурацию.

## Быстрый старт

> [!IMPORTANT]
> Первичная установка меняет пакеты и службы, может выпускать реальный сертификат и предлагает операции с Nginx и продлением на нодах. Изучи [руководство по установке](docs/ru/INSTALLATION.md). Для существующей установки используй режим upgrade.

### 1. Main-сервер

```bash
git clone https://github.com/indie-master/SSL-Renewal.git
cd SSL-Renewal
# Изучи код и при необходимости выбери проверенный коммит.
sudo bash install.sh main
```

Установщик запросит основной домен, имя lineage Certbot, дополнительные зоны, региональные wildcard, путь на нодах, токен Cloudflare, SSH-адреса и опциональные настройки Telegram. Может предложить выпуск и деплой сертификата.

Токен Cloudflare: **Zone → DNS → Edit** и **Zone → Zone → Read** только для нужных зон. Подробно: [настройка токена](docs/ru/CLOUDFLARE.md).

### 2. Ноды

Если на ноде нужен локальный CLI:

```bash
git clone https://github.com/indie-master/SSL-Renewal.git
cd SSL-Renewal
sudo bash install.sh node
```

Укажи тот же целевой путь, что на main. Установщик ноды отключает известные службы продления Certbot: не применяй его на сервере, который должен самостоятельно продлевать другие сертификаты. Уже работающие Nginx-ноды можно подготовить вручную: зависимости, SSH, каталог назначения и конфигурация Nginx. Для доставки постоянный агент не требуется.

### 3. Проверка и доставка

На main под root после настройки DNS и SSH:

```bash
ssl-renewal paths
ssl-renewal status
ssl-renewal doctor
# Только если сертификат отсутствует или требуется изменить состав SAN:
ssl-renewal issue
ssl-renewal dry-run
ssl-renewal deploy
ssl-renewal check --fleet
```

До первого выпуска doctor может сообщить об отсутствии сертификата, это ожидаемо. Команда `issue` выполняет реальный запрос Certbot и может запустить хук доставки. Проверь его результат перед повторным деплоем. Не выполняй reload Nginx до появления необходимых файлов.

### Альтернативная установка через bootstrap

Скачай помощник, проверь его содержимое и запусти из интерактивного терминала:

```bash
curl -fsSLo ssl-renewal-bootstrap.sh \
  https://raw.githubusercontent.com/indie-master/SSL-Renewal/main/bootstrap.sh
less ssl-renewal-bootstrap.sh
sudo bash ssl-renewal-bootstrap.sh https://github.com/indie-master/SSL-Renewal.git main
```

Для ноды последний аргумент — `node`. Bootstrap клонирует ветку по умолчанию, а не фиксированный релиз. Для воспроизводимой установки лучше использовать clone и проверенный коммит.

## Настройки

Конфигурация хранится в `/etc/ssl-renewal/config.env` и должна принадлежать root. Пример ключевых параметров (не полная замена файла установщика):

```bash
PRIMARY_DOMAIN="example.com"
CERT_NAME="example.com"
EXTRA_DOMAINS_CSV="example.net"
REGION_WILDCARDS_CSV="eu,us"
CERT_DIR="/etc/letsencrypt/live/example.com"
TARGET_DIR="/etc/letsencrypt/live/example.com"
DNS_PROPAGATION_SECONDS="120"
CERT_WARN_DAYS="21"
CERT_CRITICAL_DAYS="7"
```

Каждая базовая зона получает SAN для самого домена, прямого wildcard и масок вида `*.eu.<domain>` / `*.us.<domain>`. Wildcard покрывает один уровень имени. `CERT_NAME` определяет lineage Certbot, а не гарантированное значение CN в сертификате. При миграции сохраняй lineage и действующие пути.

Список серверов: `/etc/ssl-renewal/nodes.txt`.

```text
root@node1.example.com
root@node2.example.net
```

Все параметры, Telegram, локальная активация Nginx и TLS-точки подробно описаны в [справочнике конфигурации](docs/ru/CONFIGURATION.md).

## Мониторинг и синхронизация

После успешного контрольного деплоя и проверки Telegram:

```bash
ssl-renewal monitor
ssl-renewal monitor-enable
ssl-renewal reconcile
ssl-renewal reconcile-enable
systemctl list-timers --all | grep -E 'certbot|ssl-renewal'
```

Мониторинг запускается каждые шесть часов, синхронизация — каждые 15 минут. Таймеры systemd учитывают пропущенные запуски и случайную задержку. Ни один из этих механизмов не выпускает новый сертификат.

Пример отчёта (демонстрационные данные):

```text
Certificate status: HEALTHY
SAN coverage: OK
Expires (UTC): 2027-04-01 12:00:00
Days remaining (whole days): 75
Fleet: 2/2 verified, 0 failed
TLS endpoints: 3/3 verified, 0 failed
```

Настрой `endpoints.txt`, чтобы проверять сертификат, реально отдаваемый клиентам. Если файлы на удалённой ноде актуальны, а TLS продолжает отдавать старый сертификат, мониторинг обнаружит проблему. Автоматический принудительный reload такой удалённой ноды пока не реализован.

## Повседневные операции

| Команда | Назначение |
| --- | --- |
| `ssl-renewal status` | Статус и срок действия |
| `ssl-renewal check --fleet` | Проверка main, нод и настроенных TLS-точек |
| `ssl-renewal notify-test` | Проверка доставки Telegram |
| `ssl-renewal dry-run` | Тест продления Certbot |
| `ssl-renewal reconcile` | Восстановление и доставка там, где нужна |
| `ssl-renewal deploy` | Принудительная доставка действующего сертификата и reload |
| `ssl-renewal recover` | Восстановление прерванных транзакций |
| `ssl-renewal help` | Полный список команд |

Обновление существующей установки: проверенный checkout и `sudo bash install.sh upgrade`, **не** `install.sh main`. См. [эксплуатацию и откат](docs/ru/OPERATIONS.md).

## Обновление до актуальной версии

Уже установлен SSL Renewal? Не запускай первичную установку повторно. В окне обслуживания, после проверки отсутствия активных операций, используй чистую копию ветки main:

```bash
git clone --branch main --single-branch https://github.com/indie-master/SSL-Renewal.git SSL-Renewal-update
cd SSL-Renewal-update
git rev-parse HEAD
sudo bash install.sh upgrade
sudo ssl-renewal about
sudo ssl-renewal check --fleet  # на main
```

Команда upgrade сохраняет настройки, ключи, сертификаты и таймеры. Не требуется перевыпуск, деплой или reload Nginx. На нодах, где локальный CLI не установлен, обновлять нечего. Подробный порядок подготовки, проверки и отката описан в [руководстве по обновлению](docs/ru/OPERATIONS.md#обновление-программы).

## Технологии

| Технология | Назначение |
| --- | --- |
| [GNU Bash](https://www.gnu.org/software/bash/), coreutils, util-linux | Установщик, CLI, блокировки и транзакции |
| [Certbot](https://certbot.eff.org/) / [Let's Encrypt](https://letsencrypt.org/) | Выпуск и продление по ACME |
| [Cloudflare DNS plugin](https://certbot-dns-cloudflare.readthedocs.io/) | DNS-01 для wildcard |
| [OpenSSH](https://www.openssh.com/) | SSH и SCP с аутентификацией |
| [OpenSSL](https://www.openssl.org/) | Проверки X.509, ключей и TLS |
| [Nginx](https://nginx.org/) | TLS и плавный reload |
| [systemd](https://systemd.io/) | Таймеры, службы, журналы |
| [curl](https://curl.se/), [jq](https://jqlang.org/), [Telegram Bot API](https://core.telegram.org/bots/api) | Уведомления и обработка ответов |
| [GitHub Actions](https://github.com/indie-master/SSL-Renewal/actions) | Автоматические тесты |

## Документация

| Русский | English |
| --- | --- |
| [Установка](docs/ru/INSTALLATION.md) | [Installation](docs/INSTALLATION.md) |
| [Настройки и CLI](docs/ru/CONFIGURATION.md) | [Configuration & CLI](docs/CONFIGURATION.md) |
| [Токен Cloudflare](docs/ru/CLOUDFLARE.md) | [Cloudflare credentials](docs/CLOUDFLARE.md) |
| [Настройка SSH](docs/ru/SSH-ONBOARDING.md) | [SSH onboarding](docs/SSH-ONBOARDING.md) |
| [Эксплуатация, обновление и откат](docs/ru/OPERATIONS.md) | [Operations](docs/OPERATIONS.md) |
| [Диагностика](docs/ru/TROUBLESHOOTING.md) | [Troubleshooting](docs/TROUBLESHOOTING.md) |

## Безопасность и зрелость проекта

Изучи [политику безопасности](SECURITY.md). Не помещай токены и приватные ключи в Git или логи; проверяй SSH-отпечатки независимо. Распространяй общий ключ только по доверенным серверам. Не отключай продление на нодах с независимыми сертификатами.

Автотесты проверяют здоровье сертификата, Telegram, передачу SSH-аргументов, прерывание установки и отката, расписание и локальную активацию. Используются изолированные тестовые данные, а не реальный ACME-аккаунт. Также пройден контрольный деплой на main и десять нод. Это не нагрузочный тест и не гарантия отсутствия простоев или восстановления после любого отключения питания. Следующее реальное автоматическое продление ACME не входило в эту приёмку.

Замена двух файлов не является единой атомарной операцией. Для восстановления нужен сохранившийся журнал и файловая система. Управление несколькими независимыми lineage и автоматическое исправление устаревшего TLS на удалённой ноде пока не реализованы.

## Разработка и лицензия

Автор и сопровождающий проекта — **[indie-master](https://github.com/indie-master)**. Спасибо всем, кто сообщает об ошибках, проверяет изменения и вносит вклад в код и документацию. [Граф участников GitHub](https://github.com/indie-master/SSL-Renewal/graphs/contributors) отражает реальную историю репозитория.

Приветствуются форки и PR: [правила участия](CONTRIBUTING.md) · [история изменений](CHANGELOG.md) · [сообщить об ошибке](https://github.com/indie-master/SSL-Renewal/issues/new).

Лицензия [MIT](LICENSE), copyright © 2026 indie-master. Сторонние компоненты распространяются на собственных условиях: [лицензии зависимостей](THIRD_PARTY.md). Проект не является официальным продуктом Let's Encrypt, Cloudflare или Telegram.

<p align="center"><a href="https://github.com/indie-master/SSL-Renewal"><img src="assets/icon.svg" width="54" alt="SSL Renewal"></a><br>Меньше ручной рутины. Больше контроля над сертификатами.</p>
