# Quillbase

Устанавливаемый редактор Markdown для Android и Linux (x86-64) на Flutter. Одно приложение работает с несколькими базами на GitHub. Оно обращается к GitHub напрямую. Отдельный сервер редактора не требуется.

## Установка

Скачайте один из файлов [последнего выпуска](https://github.com/Ureshipan/quillbase/releases/latest). Для Linux нужен процессор x86-64. Команды установки выполняйте в папке загрузки.

| Система | Как установить |
|---|---|
| Astra Linux с glibc 2.36, Debian 12 и совместимые системы | Скачайте [пакет .deb](https://github.com/Ureshipan/quillbase/releases/latest/download/Quillbase-linux-amd64.deb) и выполните `sudo apt install ./Quillbase-linux-amd64.deb`. Пакет добавляет подписанный источник APT для Quillbase. |
| CachyOS и Arch Linux | Скачайте пакет `.pkg.tar.zst` из выпуска, выполните `sudo pacman -U ./quillbase-0.2.0-1-x86_64.pkg.tar.zst`. Подставьте имя скачанного файла, если версия изменилась. |
| Linux без прав администратора | Распакуйте [архив](https://github.com/Ureshipan/quillbase/releases/latest/download/Quillbase-linux-x64.tar.gz) в отдельную папку, запустите `./quillbase`, нажмите значок установки и выберите «Установить для меня». Можно также выполнить `bash install.sh`. |
| Android | Установите [подписанный APK](https://github.com/Ureshipan/quillbase/releases/latest/download/Quillbase-android.apk). При обновлении установите поверх предыдущей версии. |

В Linux нужны GTK 3 и libsecret. Для установки в домашний каталог нужны Bash и Python 3, для обновления также curl и gpgv. Чтобы запомнить вход, нужен Secret Service и `/usr/bin/secret-tool` (пакет `libsecret-tools` в Debian и `libsecret` в Arch). При недоступной связке ключей остаётся вход на один сеанс.

## Вход и работа с проектом

1. Выберите «Войти через GitHub» и нажмите «Скопировать код и открыть GitHub». Вставьте одноразовый код на `github.com/login/device`. Проверьте название приложения и запрошенные разрешения. Подтвердите вход в браузере и вернитесь в Quillbase.
2. По умолчанию OAuth запрашивает `public_repo` для публичных репозиториев. Для доступа к закрытым репозиториям включите соответствующую опцию до входа (`repo`). Эти [разрешения GitHub](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/scopes-for-oauth-apps) шире одного проекта. Чтобы разрешить доступ только к выбранным базам, можно использовать [персональный токен](https://github.com/settings/personal-access-tokens/new?name=Quillbase&contents=write) с правом Contents → Read and write.
3. Нажмите «Подключить проект». Выберите репозиторий или вставьте `owner/repo`. Если в корне основной ветки есть `quillbase.json`, профиль загрузится автоматически. Для других репозиториев укажите ветку и папку с Markdown вручную.
4. Выберите статью, измените её и нажмите «Сохранить» или Ctrl+S. Для новой папки введите путь вроде `Каталог/Страница`. Чтобы сменить базу, вернитесь к списку проектов.

## Обновление

Откройте список баз и нажмите значок обновления сверху. Quillbase проверяет версию через публичный API GitHub. Для Android кнопка скачивает APK. В Linux кнопка «Обновить» запускает проверку подписи и контрольной суммы. После установки перезапустите Quillbase из меню. Системные пакеты требуют подтверждения через polkit (программа `pkexec`). Если его нет, установите новый пакет той же командой, что и при первом запуске.

- Вариант без sudo хранится в `~/.local/opt/quillbase/`. Обновление переключает ссылку `current` после проверки архива. Каталоги предыдущих версий сохраняются. Чтобы удалить приложение, уберите эту папку, ссылку `~/.local/bin/quillbase` и файлы `app.quillbase.quillbase.desktop` и `app.quillbase.quillbase.svg` из `applications/` и `icons/hicolor/scalable/apps/` в каталоге данных XDG (обычно `~/.local/share`).
- Пакет Debian можно обновлять через `sudo apt update && sudo apt install --only-upgrade quillbase`. Ключ привязан к источнику в `/etc/apt/sources.list.d/quillbase.sources`. При удалении через `sudo apt remove quillbase` источник и ключ удаляются вместе с пакетом.
- В Arch локальный пакет обновляется из приложения или через `pacman -U`. Удаление выполняется через `sudo pacman -R quillbase`. Дополнительные репозитории в `pacman.conf` не добавляются.
- В каждом выпуске доступны `SHA256SUMS`, `SHA256SUMS.asc` и `quillbase.gpg`. Проверить ключ можно по отпечатку `783E F3A0 97F6 501D ED7F 15AF D7EE 2243 B389 B51A`. В папке загрузки выполните `gpgv --keyring ./quillbase.gpg SHA256SUMS.asc SHA256SUMS` и `sha256sum --check --ignore-missing SHA256SUMS`.

## Профиль проекта

Пример `quillbase.json` в основной ветке

```json
{
  "version": 1,
  "name": "Моя база",
  "repository": "owner/repo",
  "branch": "notes",
  "root": "content",
  "attachments": "attachments",
  "site": "https://wiki.example.com"
}
```

Папка вложений задаётся относительно root. При пустом site отслеживается только запись в GitHub. Для автоматической публикации есть [шаблон проекта Quartz](https://github.com/Ureshipan/dris_tecky/blob/v5/publisher/new-wiki.py). Клиент читает статус с `/_release.json` по HTTPS, без GitHub-токена. Автоматическую публикацию обеспечивает сам выбранный проект.

## Версии и данные

- При открытии, возврате в приложение и раз в минуту клиент проверяет снимок ветки. Страница с правками сохраняет свою исходную версию. Если параллельно изменился тот же файл, перед подтверждением покажутся обе версии.
- Сохранение статьи и вложений использует один [createCommitOnBranch](https://docs.github.com/en/graphql/reference/commits#createcommitonbranch) с проверкой SHA. Повтор после обрыва сверяет содержимое с GitHub. Для записи нужна ветка, которая разрешает прямые коммиты.
- Последние открытые статьи, вложения и черновики хранятся в каталоге данных приложения. При недоступной сети сохранение повторяется при следующей синхронизации открытого черновика. Для продолжения на другом устройстве дождитесь записи в GitHub.
- Переименование обновляет распознанные Markdown-ссылки и wikilinks. Сложные ссылки и внешние адреса проверьте отдельно. История открывает до 30 коммитов по текущему пути. Восстановление сначала попадает в редактор.
- Предпросмотр показывает Markdown и локальные вложения, включая SVG. Плагины конкретной вики могут отображать содержимое иначе. Новые изображения до 8 МБ отправляются без очистки метаданных. Все коммиты открытого репозитория общедоступны.
- Выход удаляет сохранённый токен. Кэш статей и черновики остаются в профиле ОС. При передаче устройства удалите данные приложения.

## Разработка

Требуется Flutter 3.50.3. Команды для проверки и сборки

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build linux --release
flutter build apk --release
```

[GitHub Actions](.github/workflows/build.yml) собирает Linux и неподписанный Android APK. Подпись выполняется отдельно с помощью Android apksigner. Ключ релиза хранится вне репозитория и нужен для обновления ранее установленного приложения.

## Выпуск

Для своей сборки зарегистрируйте OAuth App с включённым [Device Flow](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps#device-flow) и укажите публичный Client ID в `lib/oauth.dart`. Секрет приложения не требуется. Обновите номер версии в `pubspec.yaml` и `lib/updates.dart`. Для независимого выпуска замените публичный ключ в `packaging/linux/release.asc`, отпечаток в скрипте подписи и адреса репозитория.

1. После успешных проверок скачайте три артефакта одного коммита main и сверьте их SHA-256 с GitHub Actions. Подпишите APK локально и проверьте его через `apksigner verify`.
2. В каталоге с подписанным `Quillbase-android.apk` и тремя Linux-пакетами запустите [скрипт подписи](tool/sign-linux-release.sh). Нужны GnuPG, apt-utils и доступ к локальному ключу. Скрипт создаёт подписанные контрольные суммы и индекс APT.
3. Подготовьте временную ветку `release-files/vX.Y.Z` с четырьмя файлами выпуска, `SHA256SUMS`, `SHA256SUMS.asc`, `InRelease`, `Packages`, `Packages.gz`, `source.txt` с полным SHA исходников и `release.md` с описанием. Закрытые ключи и пароли храните отдельно.
4. На коммит исходников поставьте лёгкий тег `vX.Y.Z` и отправьте его. [Публикация](.github/workflows/release.yml) проверяет подписи и номер версии, выпускает обновление и запускает APK на эмуляторе. После проверки файлов в GitHub Releases временную ветку можно удалить.
