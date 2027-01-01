<p align="center">
  <img src="docs/icon.png" width="112" height="112" alt="KinoDrop icon" />
</p>

<h1 align="center">KinoDrop</h1>

<p align="center">
  Нативное приложение для macOS: поиск фильмов и сериалов на торрентах,<br />
  выборочное скачивание серий и онлайн-просмотр через встроенный TorrServer.
</p>

<p align="center">
  <a href="https://github.com/danuhaha/KinoDrop/releases/latest"><strong>Скачать DMG (Apple Silicon, macOS 14+)</strong></a>
</p>

<p align="center">
  <img src="docs/screenshots/detail.png" alt="Карточка сериала и выбор раздач" width="900" />
</p>

## Зачем оно нужно

Обычный поиск на трекерах неудобный, а стриминговые клиенты вроде Lampa перегружены лентами, рекомендациями и сделаны под телевизор. KinoDrop — лёгкая утилита для Mac, которая открывается сразу на поиске, показывает нормальные карточки из TMDB и даёт либо быстро скачать нужную серию, либо сразу включить её онлайн в плеере.

<p align="center">
  <img src="docs/screenshots/search.png" alt="Поиск фильмов и сериалов" width="900" />
</p>

<p align="center">
  <img src="docs/screenshots/home.png" alt="Стартовый экран" width="900" />
</p>

## Что умеет

- **Поиск без лент и рекомендаций** — фильмы и сериалы по TMDB (`⌘K`), плюс прямой поиск в парсере, если нужного нет в каталоге.
- **Парсер раздач** — из коробки подключён JacRed (`jac.red`), в настройках можно указать любой свой Jackett, JacRed или Prowlarr (включая запасной).
- **Фильтры** — сезоны, множественный выбор качества (`4K`, `1080p`, `720p`, `SD`), озвучек (включая автоматическое определение `Оригинал (ENG)`), трекеров, HDR / Dolby Vision, субтитров и режим «Только 1 озвучка».
- **Выбор конкретных серий** — читает дерево файлов внутри торрента, сортирует серии по порядку и подставляет их названия из TMDB. Можно скачать или посмотреть ровно одну серию, а не весь сезон целиком.
- **Онлайн-просмотр** — `TorrServer` уже вшит в приложение, запускается сам по нажатию `▶` и закрывается после завершения просмотра или загрузки. При желании можно подключить свой домашний TorrServer.
- **Локальная история и закладки** — всё хранится на диске в `~/Library/Application Support/KinoDrop`, без аккаунтов и синхронизации.
- **Интерфейс** — нативный SwiftUI с Liquid Glass на macOS 26+ (и аккуратным фоллбэком на macOS 14–15).

## Установка

1. Скачайте свежий `.dmg` из раздела [Releases](https://github.com/danuhaha/KinoDrop/releases/latest).
2. Откройте образ и перетащите **KinoDrop.app** в папку **Программы (Applications)**.
3. Поскольку приложение не подписано платным сертификатом Apple Developer, macOS после загрузки из интернета может показать предупреждение о повреждённом файле. Снимите карантин одной командой в Терминале:

```bash
xattr -cr /Applications/KinoDrop.app
```

После этого приложение запускается обычным способом и индексируется в Spotlight и Raycast.

## Что нужно для работы

- **Mac на Apple Silicon** (M1 / M2 / M3 / M4) с **macOS 14** или новее.
- **Для просмотра онлайн (`▶`):** видеоплеер с поддержкой MKV — [IINA](https://iina.io) или [VLC](https://www.videolan.org) (определяются автоматически, `TorrServer` уже встроен в приложение).
- **Для скачивания (`↓`):** любой торрент-клиент или менеджер загрузок — [qBittorrent](https://www.qbittorrent.org), [Free Download Manager](https://www.freedownloadmanager.org) или [Transmission](https://transmissionbt.com).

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
