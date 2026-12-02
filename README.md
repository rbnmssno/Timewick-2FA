<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/timewick-dark.png">
    <img src="images/timewick.png" width="112" height="112" alt="Timewick’s dial icon">
  </picture>
</p>

<h1 align="center">Timewick 2FA</h1>

<p align="center">Sign-in codes on your Mac. Import a QR or paste a setup key, then click the digits to copy.</p>

<p align="center">
  <a href="https://github.com/rbnmssno/Timewick-2FA/releases/latest"><img src="https://img.shields.io/github/v/release/rbnmssno/Timewick-2FA?label=release&color=419d87" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-22252a?logo=apple&logoColor=white" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-arm64-36484d" alt="Apple silicon download">
</p>

<p align="center">
  <a href="https://github.com/rbnmssno/Timewick-2FA/releases/latest/download/Timewick-2FA-macOS-arm64.zip"><b>Download for Mac ↓</b></a>
  &nbsp;·&nbsp; <a href="#по-русски">По-русски</a>
</p>

<p align="center"><img src="images/overview.webp" width="720" alt="Three sample accounts in Timewick’s dark glass window, with six-digit codes and time indicators"></p>

Timewick brings your authenticator to the computer you sign in on. Bring over several accounts from Google Authenticator in one transfer, or scan a single service’s setup QR. Once they’re saved, Timewick generates codes offline and keeps the keys in your Mac’s local Keychain.

## Install

1. Download the ZIP for an Apple silicon Mac running macOS 26 or later.
2. Unzip it, move **Timewick 2FA.app** to **Applications**, and open it.
3. The release is ad hoc signed and has not been notarized by Apple. If macOS says it cannot verify the developer, see [Apple’s first-launch instructions](https://support.apple.com/en-us/102445).

## Bring your accounts over

| From Google Authenticator | From a service or screenshot |
| --- | --- |
| On your phone, choose **Transfer accounts → Export accounts** and select the accounts. In Timewick, press **⌘N → Scan from a phone** and show the Mac each QR. For a multi-part export, the window shows how many parts it has read. | Drag the QR image onto the window or Dock icon, choose **Choose Image…**, or paste the image with **⌘V**. These options also accept screenshots of Google Authenticator exports. |

Review the list, uncheck anything you want to skip, and click **Import**. Timewick marks accounts you already have. Keep your original authenticator or recovery codes until you have tested a sign-in. [Google’s transfer guide](https://support.google.com/accounts/answer/1066447?hl=en)

| Review before importing | Light appearance and code visibility |
| --- | --- |
| ![Review showing new accounts and one already added](images/transfer.webp) | ![Settings with the Light theme selected and both code visibility options](images/settings.webp) |

## Everyday use

**Quick Code** lets you use a setup key once without saving an account. Press **⌘K** or click the key next to Settings. Paste the Base32 key and press **Return** to copy the six-digit code. Click the field to select the whole key and paste another. Leaving Quick Code clears it.

<p align="center"><img src="images/quick-code.webp" width="560" alt="Quick Code showing a fictional setup key wrapped across two lines and its six-digit code below"></p>

- **Copy a code.** Click its digits. The six marks underneath show the remaining time. At expiry, or after 30 seconds if sooner, Timewick clears its clipboard entry if you haven’t copied something else.
- **Arrange the list.** Drag a site by its name. The order stays the same when you reopen the app. The context menu also offers **Move Up**, **Move Down** and **Remove Account…**.
- **Choose what’s visible.** Open **Settings** with **⌘,** to choose **Light** or **Dark** and keep codes visible or reveal them on hover or keyboard focus.
- **Use a counter-based account.** **Next code** advances its counter. Copying the current code keeps the same counter value.

The window keeps the same size when you switch between the list, Quick Code, Settings and import. Its height follows your saved accounts, with a three-row minimum. Longer lists scroll inside the window.

## Privacy and compatibility

Timewick reads both time-based (TOTP) and counter-based (HOTP) credentials. It uses the algorithm in the credential (SHA-1, SHA-256 or SHA-512). QR decoding and code generation happen on the Mac. Camera permission is requested when you open the scanner. Importing a file or screenshot works without camera access.

## Build from source

On macOS 26 or later with Xcode 26 or later installed:

```sh
swift test
./scripts/build.sh
open "dist/Timewick 2FA.app"
```

The script builds for your Mac’s architecture. The app and ZIP are in `dist/`. Set `TIMEWICK_SIGN_IDENTITY` before building to use a consistent local signing identity across builds. The [interactive design preview](design/preview.html) and all screenshots use fictional accounts.

---

## По-русски

**Timewick 2FA — офлайн-аутентификатор для Mac.** Перенеси аккаунты из Google Authenticator, добавь сайт по QR-коду или вставь ключ настройки в Quick Code. Чтобы скопировать код входа, нажми на цифры. Ключи сохранённых аккаунтов хранятся в локальной Связке ключей macOS.

<p align="center"><img src="images/overview-light.webp" width="720" alt="Светлая тема Timewick с тремя демонстрационными аккаунтами и шкалой под каждым кодом"></p>

### Установка

1. [Скачай ZIP для Apple silicon](https://github.com/rbnmssno/Timewick-2FA/releases/latest/download/Timewick-2FA-macOS-arm64.zip). Нужен Mac с чипом серии M и macOS 26 или новее.
2. Распакуй архив, перенеси **Timewick 2FA.app** в «Программы» и открой.
3. У сборки локальная подпись, без нотарификации Apple. Если macOS сообщит, что не может проверить разработчика, воспользуйся [инструкцией Apple для первого запуска](https://support.apple.com/ru-ru/102445).

### Как добавить аккаунты

**Из Google Authenticator.** На телефоне открой меню переноса аккаунтов, выбери экспорт и отметь нужные записи. В Timewick нажми **⌘N → Scan from a phone** и покажи QR-код камере Mac. Если телефон показывает несколько QR-кодов, отсканируй каждый. В окне будет видно, сколько частей уже считано.

**Из файла или скриншота.** Перетащи изображение на окно Timewick или его значок в Dock. Ещё можно нажать **Choose Image…** или вставить картинку через **⌘V**. Подойдёт и QR-код, который сайт показывает при настройке двухфакторной аутентификации.

Перед сохранением проверь список и нажми **Import**. Пометка **Already added** означает, что эта запись уже есть. Сохрани исходный аутентификатор или резервные коды, пока не проверишь вход. [Инструкция Google по переносу](https://support.google.com/accounts/answer/1066447?hl=ru)

### Коды, порядок и внешний вид

- **Получи код без сохранения аккаунта.** Нажми **⌘K** или значок ключа рядом с настройками. Вставь ключ в формате Base32 и нажми **Return**, чтобы скопировать шестизначный код. Щелчок по полю выделяет весь ключ для замены. При выходе из Quick Code поле очищается.
- **Нажми на цифры**, чтобы скопировать код. Шесть штрихов под ним показывают, сколько времени осталось. Timewick очистит свой код из буфера, когда он истечёт или пройдут 30 секунд. Если ты успел скопировать другой текст, он останется в буфере.
- **Потяни за название сайта**, чтобы переместить его. Порядок сохраняется после перезапуска. Те же действия доступны в контекстном меню через **Move Up** и **Move Down**. Там же можно удалить аккаунт.
- **Открой настройки через ⌘,** и выбери светлую или тёмную тему. Коды можно показывать постоянно или только при наведении и выборе с клавиатуры.
- **Для записей со счётчиком** кнопка **Next code** создаёт следующий код. Простое копирование сохраняет текущее значение счётчика.

Список, Quick Code, настройки и импорт открываются в окне одного размера. Его высота зависит от числа сохранённых аккаунтов. Минимальная высота — три строки, а длинные списки прокручиваются внутри.

### Как это работает

Timewick обрабатывает QR-коды и вычисляет одноразовые пароли на самом Mac. Поддерживаются TOTP, HOTP и алгоритмы SHA-1, SHA-256 и SHA-512. Доступ к камере нужен только для сканирования с телефона. Файл или скриншот можно добавить без этого разрешения.

### Сборка из исходников

Нужны macOS 26 или новее и Xcode 26 или новее. В корневой папке проекта выполни `swift test`, затем `./scripts/build.sh`. Приложение и ZIP появятся в `dist/`. Можно указать свою постоянную подпись через `TIMEWICK_SIGN_IDENTITY`. В [интерактивном макете](design/preview.html) и на скриншотах используются вымышленные аккаунты.
