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
  &nbsp;·&nbsp;
  <a href="https://github.com/danuhaha/KinoDrop/releases/tag/ios-v2.0.22"><strong>Скачать IPA (iPhone и iPad, iOS 18+)</strong></a>
</p>

<p align="center">
  <img src="docs/screenshots/detail.png" alt="Карточка сериала и выбор раздач" width="900" />
</p>

## Зачем оно нужно

Обычный поиск на трекерах неудобный, а стриминговые клиенты вроде Lampa перегружены рекомендациями и сделаны под телевизор. KinoDrop — лёгкая утилита для Mac, которая даёт либо быстро скачать нужную серию, либо сразу включить её онлайн.

<p align="center">
  <img src="docs/screenshots/home.png" alt="Стартовый экран" width="900" />
</p>

## Функции

- **Поиск без рекламы и рекомендаций** — фильмы и сериалы по TMDB.
- **Парсер раздач** — по умолчанию подключён JacRed (`jac.red`), в настройках можно указать любой свой парсер Jackett, JacRed или Prowlarr.
- **Фильтры** — сезоны, выбор качества, озвучек, трекеров, HDR и субтитров.
- **Выбор конкретных серий** — можно скачать ровно одну серию, а не весь сезон целиком.
- **Онлайн-просмотр** — `TorrServer` уже вшит в приложение, запускается сам по нажатию `▶` и закрывается после завершения просмотра или загрузки. При желании можно подключить свой домашний TorrServer.
- **Закладки** — всё хранится на диске в `~/Library/Application Support/KinoDrop`, без аккаунтов и синхронизации.
  
## Установка

1. Скачайте свежий `.dmg` из раздела [Releases](https://github.com/danuhaha/KinoDrop/releases/latest).
2. Откройте образ и перетащите **KinoDrop.app** в папку **Программы (Applications)**.
3. Поскольку приложение не подписано платным сертификатом Apple Developer, macOS после загрузки из интернета может показать предупреждение о повреждённом файле. Снимите карантин одной командой в Терминале:

```bash
xattr -cr /Applications/KinoDrop.app
```

## Что нужно для работы

- **Mac на Apple Silicon** с **macOS 14** или новее.
- **Для просмотра онлайн:** любой видеоплеер с поддержкой MKV — [IINA](https://iina.io) или [VLC](https://www.videolan.org).
- **Для скачивания:** любой торрент-клиент или менеджер загрузок — [qBittorrent](https://www.qbittorrent.org), [Free Download Manager](https://www.freedownloadmanager.org) или [Transmission](https://transmissionbt.com).

## VPN и торренты

Поиск фильмов, постеры и раздачи работают без VPN. А вот качать и смотреть торренты через VPN не стоит — скорость падает, а сам VPN-сервер могут заблокировать за торрент-трафик.

Есть два способа:

- **Просто выключать VPN**, пока вы смотрите или качаете.
- **Добавить исключения в вашем VPN** (маршрутизация / split tunneling), чтобы торрент-трафик шёл напрямую:
  - добавьте в исключения само приложение **KinoDrop** (внутри него работает встроенный `TorrServer` для просмотра онлайн и скачивания серий)
  - добавьте ваш **торрент-клиент или загрузчик** (qBittorrent, Free Download Manager, Transmission и т.д.)
  - если VPN поддерживает правила по протоколам, добавьте также правило `bittorrent → Direct`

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

## Версия для iPhone и iPad (iOS / iPadOS)

В папке [`ios/`](ios) находится универсальная версия KinoDrop для **iPhone и iPad**. Внутрь приложения вшит собственный `TorrServer` и нативный плеер на базе `libmpv` (Metal), поэтому фильмы и сериалы можно смотреть прямо на устройстве без Mac и сторонних плееров.

<p align="center">
  <img src="docs/screenshots/ios-search.png" alt="Поиск фильмов и сериалов на iPhone" width="320" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/ios-detail.png" alt="Карточка фильма и выбор раздач на iPhone" width="320" />
</p>

<p align="center">
  <img src="docs/screenshots/ios-player.png" alt="Встроенный Liquid Glass плеер на iPhone" width="840" />
</p>

<p align="center">
  <img src="docs/screenshots/ios-player-audio.png" alt="Выбор аудиодорожки во встроенном плеере" width="840" />
</p>

### Возможности iOS-версии

- **Встроенный `TorrServer`** — работает локально внутри приложения; при желании в настройках можно переключиться на свой внешний TorrServer.
- **Нативный плеер (`libmpv` + Metal)** — поддержка MKV, HDR и многодорожечных релизов прямо внутри приложения.
- **Интерфейс Liquid Glass** — выбор аудиодорожек и субтитров (с запоминанием выбранных настроек), «Картинка в картинке» (PiP), AirPlay, скорость воспроизведения, соотношение сторон, настройки яркости/контраста/насыщенности/гаммы и синхронизация дорожек.
- **Универсальный интерфейс для iPhone и iPad** — поиск по TMDB и напрямую через парсер, фильтры раздач, выбор серий, закладки и навигация свайпом от края экрана.

### Требования

- **iPhone или iPad** с **iOS / iPadOS 18.0** или новее (эффекты Liquid Glass доступны на **iOS / iPadOS 26+**).
- Утилита для установки `.ipa` — например, **[Sideloadly](https://sideloadly.io)**, AltStore, SideStore, TrollStore или Xcode.

### Установка на iPhone / iPad

1. Скачайте файл `KinoDrop-iOS-2.0.22.ipa` из [отдельного iOS-релиза](https://github.com/danuhaha/KinoDrop/releases/tag/ios-v2.0.22) (или в общем списке [Releases](https://github.com/danuhaha/KinoDrop/releases)).
2. Установите `.ipa` на устройство, например через **[Sideloadly](https://sideloadly.io)** (перетащите `.ipa` в окно Sideloadly, выберите подключённый iPhone/iPad и нажмите **Start**).
3. При первом запуске после установки с обычным Apple ID подтвердите профиль разработчика в **Настройки → Основные → VPN и управление устройством** (при необходимости также включите **Режим разработчика** в **Настройки → Конфиденциальность и безопасность**).

### Сборка iOS-версии из исходников

Нужен Mac с установленным Xcode (iOS SDK 18.0+).

```bash
git clone https://github.com/danuhaha/KinoDrop.git
cd KinoDrop/ios

# Скачать бинарные зависимости (TorrServerKit + MPVKit / FFmpeg / MoltenVK)
./fetch-deps.sh

# Собрать универсальный IPA для iPhone и iPad
./build-ipa.sh
```

## Лицензия

[MIT](LICENSE)
