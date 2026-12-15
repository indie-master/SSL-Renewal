# Third-party software / Стороннее ПО

SSL Renewal itself is distributed under [MIT](LICENSE). It calls system-installed programs and external APIs; it does not relicense those projects or bundle their binaries. The list below identifies principal dependencies, not a complete SBOM. The licenses and copyright notices of the exact installed versions and their transitive dependencies take precedence.

Сам SSL Renewal распространяется по [MIT](LICENSE). Он использует установленные в системе программы и внешние API, не переиздавая их под собственной лицензией. Таблица содержит основные компоненты, а не полный SBOM. При распространении конкретной сборки необходимо учитывать лицензии и уведомления именно её пакетов и зависимостей.

| Component / Компонент | License information / Лицензия и первоисточник |
| --- | --- |
| GNU Bash, GNU core utilities | GNU GPL family; see the [Bash](https://www.gnu.org/software/bash/) and [coreutils](https://www.gnu.org/software/coreutils/) projects and their distributed COPYING files |
| util-linux | Multiple licenses; [upstream repository and notices](https://github.com/util-linux/util-linux) |
| Certbot and DNS plugin | Apache-2.0; [Certbot license](https://github.com/certbot/certbot/blob/main/LICENSE.txt) |
| OpenSSH | Multiple permissive notices; [upstream project](https://www.openssh.com/) |
| OpenSSL | Apache-2.0 for OpenSSL 3.x; check older versions separately; [license](https://github.com/openssl/openssl/blob/master/LICENSE.txt) |
| Nginx Open Source | BSD-style two-clause license; [license](https://github.com/nginx/nginx/blob/master/LICENSE) |
| systemd | Mainly LGPL-2.1-or-later, with exceptions; [license notes](https://github.com/systemd/systemd/blob/main/LICENSES/README.md) |
| curl | curl license; [copyright and license](https://curl.se/docs/copyright.html) |
| jq | MIT, with separate notices for bundled components and documentation; [upstream](https://github.com/jqlang/jq) |
| snapd, Git and other distribution packages | See the respective upstream projects and installed package copyright notices |

Let's Encrypt, Cloudflare and Telegram are independent services with their own terms and policies. Their names describe compatibility, not sponsorship or endorsement. GitHub Actions and Shields.io are used for project automation and live badges, respectively.

Let's Encrypt, Cloudflare и Telegram — независимые сервисы со своими условиями использования. Их названия обозначают совместимость, а не партнёрство или одобрение. GitHub Actions используется для тестов, Shields.io — для динамических бейджей.
