# Contributing / Участие в разработке

[English](#english) · [Русский](#русский)

## English

SSL Renewal is maintained by [indie-master](https://github.com/indie-master). Bug reports, documentation fixes and code improvements are welcome. See the [contributors graph](https://github.com/indie-master/SSL-Renewal/graphs/contributors) for repository history.

1. For a bug, describe the OS, toolkit commit, role, expected behavior and redacted output. For a larger change, open an issue before implementation.
2. Fork the repository, create a focused branch from main, and keep unrelated changes separate.
3. Keep the Bash implementation compatible with Ubuntu 22.04 and 24.04. Preserve configuration and existing certificate lineages. Prefer minimal dependencies and explicit failure handling.
4. Test with disposable certificates and isolated fixtures. Do not use production hosts, real tokens or ACME issuance in automated tests.
5. Run the checks and update the English and Russian documentation when user-visible behavior changes.

```bash
bash smoke-test.sh
```

Open a pull request describing the problem, changes, tests, compatibility risks and rollback implications. Passing CI is required for review, not proof of production suitability. Security-sensitive reports belong in the private channel described in [SECURITY.md](SECURITY.md).

By submitting a contribution, you agree to distribute it under the repository's [MIT license](LICENSE). Only submit material you have the right to contribute. No separate contributor agreement is required by this guide.

## Русский

Проект сопровождает [indie-master](https://github.com/indie-master). Приветствуются исправления ошибок, улучшения документации и кода. Реальная история участников доступна в [графе GitHub](https://github.com/indie-master/SSL-Renewal/graphs/contributors).

1. Для ошибки укажи ОС, коммит проекта, роль, ожидаемое поведение и обезличенный вывод. Крупную доработку сначала обсуди в issue.
2. Создай форк и отдельную ветку от main. Не объединяй несвязанные изменения.
3. Сохраняй совместимость Bash с Ubuntu 22.04 и 24.04, действующую конфигурацию и lineage. Минимизируй зависимости, явно обрабатывай ошибки.
4. Используй тестовые сертификаты и изолированные окружения. Не используй production, реальные токены или выпуск ACME в автотестах.
5. Запусти bash smoke-test.sh. При изменении пользовательского поведения обнови документацию на обоих языках.

В PR опиши проблему, реализацию, тесты, риски совместимости и откат. Зелёный CI необходим для ревью, но не гарантирует готовность к production. Уязвимости сообщай по правилам [SECURITY.md](SECURITY.md).

Отправляя вклад, ты соглашаешься распространять его по [MIT](LICENSE). Добавляй только материалы, на которые у тебя есть соответствующие права.
