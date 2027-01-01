<p align="center">
  <img src="docs/icon.png" width="112" height="112" alt="KinoDrop icon" />
</p>

<h1 align="center">KinoDrop</h1>

<p align="center">
  Нативное приложение для macOS: поиск фильмов и сериалов на торрентах,<br />
 скачивание и онлайн-просмотр через встроенный TorrServer.
</p>

<p align="center">
  <a href="https://github.com/danuhaha/KinoDrop/releases/latest"><strong>Скачать DMG (Apple Silicon, macOS 14+)</strong></a>
</p>

<p align="center">
  <img src="docs/screenshots/detail.png" alt="Карточка сериала и выбор раздач" width="900" />
</p>

## Зачем оно нужно

Обычный поиск на трекерах неудобный, а стриминговые клиенты вроде Lampa перегружены рекомендациями и сделаны под телевизор. KinoDrop — лёгкая утилита для Mac, которая открывается сразу на поиске, показывает карточки фильмов с постерами из TMDB и даёт либо быстро скачать нужную серию, либо сразу включить её онлайн в плеере.

<p align="center">
  <img src="docs/screenshots/home.png" alt="Стартовый экран" width="900" />
</p>

<p align="center">
  <img src="docs/screenshots/search.png" alt="Поиск фильмов и сериалов" width="900" />
</p>

## Что умеет

- **Поиск без лент и рекомендаций** — фильмы и сериалы по TMDB.
- **Парсер раздач** — из коробки подключён JacRed (`jac.red`), в настройках можно указать любой свой Jackett, JacRed или Prowlarr (включая запасной).
- **Фильтры** — сезоны, множественный выбор качества (`4K`, `1080p`, `720p`, `SD`), озвучек, трекеров, HDR / Dolby Vision и субтитров.
- **Выбор конкретных серий** — можно скачать ровно одну серию, а не весь сезон целиком.
- **Онлайн-просмотр** — `TorrServer` уже вшит в приложение, запускается сам по нажатию `▶` и закрывается после завершения просмотра или загрузки. При желании можно подключить свой домашний TorrServer.
- **Локальная история и закладки** — всё хранится на диске в `~/Library/Application Support/KinoDrop`, без аккаунтов и синхронизации.
- **Интерфейс** — нативный SwiftUI с Liquid Glass на macOS 26+.

## Установка

1. Скачайте свежий `.dmg` из раздела [Releases](https://github.com/danuhaha/KinoDrop/releases/latest).
2. Откройте образ и перетащите **KinoDrop.app** в папку **Программы (Applications)**.
3. Поскольку приложение не подписано платным сертификатом Apple Developer, macOS после загрузки из интернета может показать предупреждение о повреждённом файле. Снимите карантин одной командой в Терминале:

```bash
xattr -cr /Applications/KinoDrop.app
```

## Что нужно для работы

- **Mac на Apple Silicon** с **macOS 14** или новее.
- **Для просмотра онлайн:** любойвидеоплеер с поддержкой MKV — [IINA](https://iina.io) или [VLC](https://www.videolan.org) (определяются автоматически).
- **Для скачивания (`↓`):** любой торрент-клиент или менеджер загрузок — [qBittorrent](https://www.qbittorrent.org), [Free Download Manager](https://www.freedownloadmanager.org) или [Transmission](https://transmissionbt.com).

## VPN и торренты

Торренты лучше не качать и не стримить через VPN: скорость обычно заметно ниже, а многие VPN-серверы и VPS блокируют за торрент-трафик. Поиск фильмов, постеры и раздачи в KinoDrop работают без VPN.

Два варианта:

- **Выключать VPN** на время просмотра или скачивания — ничего настраивать не нужно.
- **Добавить исключения в вашем VPN** (обход VPN / split tunneling / маршрутизация):
  - внесите в исключения (напрямую, мимо VPN) само приложение **KinoDrop** целиком (внутри него работает встроенный `TorrServer`, который стримит видео и качает отдельные серии);
  - внесите туда же ваш **торрент-клиент или загрузчик** (qBittorrent, Free Download Manager, Transmission и т.д.);
  - если VPN умеет правила по протоколам — направьте `bittorrent` напрямую (`Direct`).

## Сборка из исходников

Нужен установленный Xcode (или Swift 5.10+).

```bash
git clone https://github.com/danuhaha/KinoDrop.git
cd KinoDrop

# Собрать и установить в /Applications
./build-app.sh --install --open

# Собрать готовый DMG-образ
./build-dmg.sh
```

## Лицензия

[MIT](LICENSE)
