# Security / Безопасность

## English

**Report vulnerabilities privately.** Use the repository's GitHub Security → Report a vulnerability feature if enabled. If it is unavailable, contact the maintainer through a private channel listed on [indie-master's profile](https://github.com/indie-master), or request a private contact method without exposing the vulnerability in a public issue. Do not publish working exploits or credentials.

The maintained branch is main. This policy does not promise a response SLA or ongoing support for arbitrary old commits.

SSL Renewal operates with privileged access and distributes a private key. Use it only within one trusted administrative boundary. Restrict Cloudflare tokens to the necessary zones, protect config.env, SSH keys, staging folders, backups and private keys, and independently verify host keys. Review installers before execution. Never use untrusted configuration: config.env is sourced as shell code. Rotate compromised credentials and assess every recipient of a compromised shared key.

Recovery requires intact storage and journals; it is not a substitute for backups. The project is supplied under the [MIT license](LICENSE) without warranty. See [installation](docs/INSTALLATION.md) and [operations](docs/OPERATIONS.md) for deployment boundaries.

## Русский

**Сообщай об уязвимостях приватно.** Используй Security → Report a vulnerability в репозитории, если эта функция включена. Если она недоступна, свяжись с сопровождающим через приватный канал, указанный в [профиле indie-master](https://github.com/indie-master), либо запроси приватный способ связи без описания уязвимости в публичном issue. Не публикуй рабочие эксплойты и секреты.

Сопровождаемая ветка — main. Политика не обещает фиксированный срок ответа или поддержку произвольных старых коммитов.

SSL Renewal работает с привилегиями и распространяет приватный ключ. Используй только в одном доверенном административном контуре. Ограничивай токен Cloudflare нужными зонами, защищай конфигурацию, SSH-ключи, staging-каталоги, резервные копии и приватные ключи. Независимо проверяй SSH-отпечатки. Изучай установщик до запуска. Не загружай непроверенный config.env: это исполняемый shell-код. При компрометации отзови секреты и проверь всех получателей общего ключа.

Восстановление требует целого хранилища и журналов, оно не заменяет бэкапы. Проект предоставляется по [MIT](LICENSE) без гарантий. См. [установку](docs/ru/INSTALLATION.md) и [эксплуатацию](docs/ru/OPERATIONS.md).
