# Lifeless VPN — Arch-пакет клиента

Здесь лежит упаковка **клиента** `lifeless` для Arch Linux (x86_64).
Пакет называется `lifeless-vpn`, ставит бинарник, systemd user units,
примеры конфигов и manpage.

## Что входит и чего нет

Входит:

- `/usr/bin/lifeless` — один бинарник со всеми подкомандами (`connect`,
  `check`, `status`, `gen`, `serve`, `revoke`);
- `/usr/lib/systemd/user/lifeless-vpn.service` — user unit для QUIC;
- `/usr/lib/systemd/user/lifeless-vpn-tcp.service` — user unit для TCP;
- `/etc/lifeless/server.conf.example`, `client.conf.example`,
  `client-quic.conf.example` — шаблоны без реальных ключей;
- `/usr/share/man/man1/lifeless.1.gz`.

Не входит:

- Quickshell-UI `ui/lifeless` и интеграция `ui/serpantinum` — это отдельные
  локальные проекты, пакет их не устанавливает и не настраивает;
- серверный systemd unit — сервер запускается вручную или своим unit'ом;
- TUN/VPN-режим. Клиент поднимает **SOCKS5-прокси**, приложения нужно
  настроить на него отдельно.

## Почему обычная сборка, а не `-git` или `-bin`

Выбран вариант **`lifeless-vpn` (сборка из исходников)**:

- `-git`-пакет имеет смысл, когда есть публичный VCS и нужно автоматически
  отслеживать коммиты. У прототипа пока нет опубликованного upstream, а
  невоспроизводимая сборка «с текущего коммита» для VPN-клиента с
  самоподписанным QUIC-сертификатом только усложняет проверку.
- `-bin` требует опубликованных и подписанных релизных артефактов. Их нет;
  перепаковывать локальный `target/release` в пакет — значит тащить бинарник,
  собранный на чужой glibc/ржавой цепочке, без выигрыша.
- Обычная сборка использует системный `rust`/`cargo`, проверяет
  `Cargo.lock`, собирается из исходников и не требует доверия к готовому
  бинарнику. Когда появится публичный релиз, достаточно заменить `source=`
  на URL tar.gz и обновить `sha256sums`.

Так как upstream-архива пока нет, `mksrc.sh` собирает детерминированный
`lifeless-vpn-0.2.0.tar.gz` из этого дерева и сам прописывает его sha256 в
`PKGBUILD`. В архив не попадают `target/`, `test/` (там тестовые секреты),
логи и UI.

## Сборка и установка

Нужны `base-devel` и `rust` (makepkg поставит `makedepends` сам с `-s`):

```bash
cd packaging/arch
./mksrc.sh                       # создать tar.gz и обновить sha256sums
makepkg --printsrcinfo > .SRCINFO
makepkg -si                      # собрать и установить (нужен sudo)
```

Только собрать, без установки:

```bash
makepkg -s
sudo pacman -U lifeless-vpn-0.2.0-1-x86_64.pkg.tar.zst
```

`mksrc.sh` нужно запускать заново после изменений в `src/` или в файлах
`packaging/arch/`: архив и контрольная сумма меняются. Сборка `cargo`
скачивает крейты из crates.io (используется `Cargo.lock`), поэтому нужен
сеть. Тесты запускаются в `check()` через `cargo test --release --locked`;
при необходимости их можно пропустить: `makepkg --nocheck -s`.

## Куда класть профиль

Примеры лежат в `/etc/lifeless/` и принадлежат root. Это **шаблоны без
секретов**, их не нужно запускать как есть.

Рабочий профиль содержит клиентский ключ (`auth`), поэтому он живёт у
пользователя:

```bash
install -d -m700 ~/.config/lifeless-proto
install -m600 client.conf ~/.config/lifeless-proto/client.conf
# или для QUIC-профиля:
install -m600 client.conf ~/.config/lifeless-proto/client-quic.conf
```

Почему не `/etc/lifeless/client.conf`: user unit работает от имени
пользователя и не должен читать root-only секрет из `/etc`; кроме того,
общий на машину профиль с одним ключом — плохая идея. Путь
`~/.config/lifeless-proto/` совпадает с существующими
`deploy/systemd/*.service` и ожиданиями UI, поэтому units можно включать
из UI или вручную.

Профиль — это файл, который выдаёт сервер:

- на сервере (VPS) выполните `lifeless gen --domain <IP-сервера> --dir <каталог>`
  для TCP-профиля или добавьте `--quic` для QUIC;
- перенесите на клиент **только** `client.conf` (и ничего больше);
- `client.master`, `server.key`, `server.conf`, `quic-key.pem` остаются на
  сервере. `client.master` — это мастер-секрет, его нельзя отправлять клиенту;
- `gen` резолвит домен сразу и записывает в профиль IP. Если IP сервера
  изменился, профиль нужно перегенерировать.

`client.conf` из `gen` — base64url-строка; файл кладётся как есть.
Примеры в `/etc/lifeless/client*.conf.example` показывают поля открытой
строки (`lifeless://v2?...`) и содержат только плейсхолдеры. Комментарии
внутри клиентского профиля не поддерживаются: файл должен содержать одну
строку профиля (base64url или `lifeless://...`).

## Запуск через systemd (user)

```bash
systemctl --user daemon-reload

# QUIC-профиль:
systemctl --user enable --now lifeless-vpn.service

# либо TCP-fallback (не одновременно с QUIC):
systemctl --user disable --now lifeless-vpn.service
systemctl --user enable --now lifeless-vpn-tcp.service
```

Оба unit'а слушают одни и те же `127.0.0.1:1080` (SOCKS5) и
`127.0.0.1:9999` (HTTP API), поэтому одновременно они не работают; в юнитах
стоит `Conflicts=`. Включайте ровно один.

Проверить состояние и логи:

```bash
systemctl --user status lifeless-vpn.service
journalctl --user -u lifeless-vpn.service -b -f
```

Если клиент должен работать без входа в графическую сессию, разрешите
linger (потребуется root):

```bash
sudo loginctl enable-linger "$USER"
```

## Проверка

До включения unit'а проверьте профиль (это делает реальное рукопожатие и
подтверждение ключа, без открытия upstream-соединения):

```bash
lifeless check -c ~/.config/lifeless-proto/client-quic.conf
# для TCP:
lifeless check -c ~/.config/lifeless-proto/client.conf
```

Успех выглядит как `✅ ... подтверждение ключа OK`; при неверном ключе,
адресе, `certfp` или недоступном порте команда завершится ненулевым кодом.

После запуска:

```bash
lifeless status
```

`status` читает `http://127.0.0.1:9999/` и печатает JSON. Часть счётчиков в
0.2.0 неполная (например, байты в QUIC и `up` в TCP могут быть нулевыми) —
это ограничение реализации, а не признак того, что туннель не работает.

Проверка трафика именно через SOCKS5:

```bash
curl --noproxy '' --socks5-hostname 127.0.0.1:1080 https://example.com/
```

`--noproxy ''` обязателен. Если написать `--noproxy '*'`, curl пойдёт
напрямую и вы получите ложный успех. Для проверки целостности лучше скачать
файл 5+ МБ и сравнить `sha256sum`.

Приложения (браузер, Telegram и т.п.) настраиваются на SOCKS5
`127.0.0.1:1080` с удалённым DNS. Системный трафик сам по себе через туннель
не пойдёт.

## Обновление и откат

Обновление из нового дерева:

```bash
cd packaging/arch
./mksrc.sh
makepkg -si
```

Откат на предыдущую версию из кэша pacman:

```bash
sudo pacman -U /var/cache/pacman/pkg/lifeless-vpn-<версия>-<rel>-x86_64.pkg.tar.zst
```

Полное удаление:

```bash
systemctl --user disable --now lifeless-vpn.service lifeless-vpn-tcp.service
sudo pacman -Rns lifeless-vpn
rm -rf ~/.config/lifeless-proto      # здесь лежит клиентский ключ
# если остались примеры/бэкапы:
ls -la /etc/lifeless
sudo rm -rf /etc/lifeless
```

Пакет не трогает `~/.config/lifeless-proto`: конфиги с секретами нужно
удалять вручную. Изменённые файлы из `/etc/lifeless` pacman может сохранить
как `.pacsave`/`.pacnew` — проверьте каталог перед удалением.

## Если что-то не работает

- **Unit сразу падает.** Проверьте, что профиль лежит по пути из
  `ExecStart` и читается пользователем:
  `ls -l ~/.config/lifeless-proto/`. Запустите клиент вручную с тем же
  профилем, чтобы увидеть ошибку.
- **`check` не проходит.** Сверьте адрес/порт, `auth` и (для QUIC)
  `certfp` с тем, что выдал сервер. Для QUIC нужен открытый UDP-порт; TCP и
  UDP обычно слушают один и тот же номер порта.
- **SOCKS5 не отвечает.** Клиент не запущен или упал:
  `systemctl --user status lifeless-vpn.service`.
- **Нужны подробные логи.** Создайте drop-in и перезапустите:
  ```bash
  systemctl --user edit lifeless-vpn.service
  # [Service]
  # Environment=RUST_LOG=debug
  systemctl --user restart lifeless-vpn.service
  ```
  Не публикуйте логи с ключами и содержимым трафика.
- **Оба unit'а включены.** Отключите один:
  `systemctl --user disable --now lifeless-vpn-tcp.service`.
- **Раньше ставили unit'ы из `deploy/systemd` вручную.** Файлы в
  `~/.config/systemd/user/` имеют приоритет над пакетными из
  `/usr/lib/systemd/user/`. Уберите старые копии или обновите в них
  `ExecStart`, иначе будет запускаться `~/.local/bin/lifeless` со старыми
  путями.

## Ограничения версии 0.2.0

Это прототип, а не готовый VPN:

- `connect` поднимает SOCKS5 (TCP CONNECT и UDP ASSOCIATE); `--vpn` не
  создаёт TUN и не перехватывает системный трафик — для system-wide нужен
  `deploy/tun/` из репозитория (sing-box);
- UDP-релей (игры/VoIP) работает только в QUIC-профиле через SOCKS5 UDP
  ASSOCIATE + QUIC DATAGRAM; TCP-fallback UDP не умеет, IPv6 в TUN отключён;
- TCP-профиль умеет Reality-like fallback (`fallback:` в server.conf):
  неопознанный TLS уходит на cover-сайт, зонд видит его сертификат; QUIC
  по-прежнему с самоподписанным сертификатом;
- `revoke` не выполняет реальную ротацию ключа;
- лимиты скорости, `blacklist`, мультиузловой failover и `nodes.db` в
  текущем коде не работают;
- в TCP-fallback известна проблема мультиплексирования при нескольких
  каналах; для плохих сетей предпочтителен QUIC-профиль;
- UI (Quickshell/Serpantinum) в этот пакет не входит.

## Перед публикацией в AUR

- заполните `# Maintainer` в `PKGBUILD`;
- опубликуйте исходники как релизный tar.gz и замените локальный
  `source=("$pkgname-$pkgver.tar.gz")` на URL; затем выполните
  `updpkgsums`;
- проверьте `namcap PKGBUILD` и `namcap <собранный пакет>`;
- перегенерируйте `.SRCINFO`:
  `makepkg --printsrcinfo > .SRCINFO`;
- не загружайте в AUR `test/`, `client.master`, сгенерированные конфиги и
  UI-файлы. В репозитории проекта пока нет `LICENSE`, поэтому в `PKGBUILD`
  стоит `license=('unknown')`; не заменяйте её на выдуманную.
