# ChikiBam

Нативный macOS-порт EasySobes: оверлей поверх звонка, невидимый при шаринге экрана, с захватом системного звука, транскрибацией и подсказками.

- Bundle ID: `com.chikibam.app`
- Минимальная ОС: macOS 14.2+
- Архитектуры: `arm64 + x86_64`
- Данные: `~/Library/Application Support/ChikiBam/`

## Требования

- macOS 14.2+ и Command Line Tools (`xcode-select --install`)
- Тулчейн Swift 6.0.3: `./scripts/install-swift.sh` (качает официальный pkg с swift.org в `~/Library/Developer/Toolchains`, без Xcode и sudo).
  Он нужен для `swift test` (Swift Testing) и `swift-format` — в Command Line Tools их нет.
- При первом запуске ChikiBam попросит разрешение Screen Recording и предложит перезапуститься
  (включить: System Settings → Privacy & Security → Screen Recording → ChikiBam).

## Команды

```bash
./scripts/install-swift.sh                 # один раз: поставить тулчейн Swift 6.0.3
swift build --product ChikiBam             # собрать бинарник
./scripts/build.sh                         # собрать build/ChikiBam.app (debug, текущая архитектура)
./scripts/build.sh --release --universal   # universal arm64+x86_64
open build/ChikiBam.app                    # запустить
swift test                                 # тесты (Swift Testing)
python3 scripts/make-icon.py               # перегенерировать иконку (нужен Pillow)

# Служебный режим: прототип захвата системного звука (шаг 11)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --tap-test 30 --out /tmp/tap.wav
# Реплей WAV (16 kHz mono) через VAD (шаг 12)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --vad-test /tmp/sample.wav
# Live-пайплайн (audio capture → VAD) на N секунд (шаг 13)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --live-test 20
```

`swift`/`swift test`/`swift build` нужно запускать тулчейном из `~/Library/Developer/Toolchains` — добавь его в PATH:

```bash
export PATH="$HOME/Library/Developer/Toolchains/swift-6.0.3-RELEASE.xctoolchain/usr/bin:$PATH"
```

`scripts/build.sh` находит тулчейн сам (или берёт путь из переменной `SWIFT`).

## Горячие клавиши (глобальные, ⌃⌥⌘…)

| Комбинация | Действие |
|---|---|
| `⌃⌥⌘Space` | показать/скрыть оверлей |
| `⌃⌥⌘L` | Live (шаг 18) |
| `⌃⌥⌘R` | запись/ответ сейчас (шаг 18/22) |
| `⌃⌥⌘S` | скриншот (шаг 10) |
| `⌃⌥⌘I` | фокус ввода |
| `⌃⌥⌘K` | очистить (шаг 19/26) |
| `⌃⌥⌘T` | click-through |
| `⌃⌥⌘[` / `⌃⌥⌘]` | прозрачность −/+ 0.1 |
| `⌃⌥⌘↑ ↓ ← →` | сдвиг окна на 40 px |
| `⌃⌥⌘Q` | выход |

Все действия пишутся в `~/Library/Application Support/ChikiBam/chikibam.log`; если комбинацию
не удалось зарегистрировать — там будет строка `SHORTCUT NOT AVAILABLE`.

## Структура

```
Package.swift                  SwiftPM-пакет: ChikiBam (executable) + ChikiBamCore (библиотека)
Sources/ChikiBam/              AppKit-приложение: main.swift, AppDelegate.swift, SingleInstance.swift,
                               OverlayPanel.swift (неактивирующая панель-оверлей), DragAreaView.swift,
                               OverlayWindowState.swift (восстановление/сохранение фрейма окна),
                               StealthController.swift (click-through и прозрачность),
                               HotkeyCenter.swift (глобальные хоткеи на Carbon),
                               ScreenPermission.swift, ScreenPermissionController.swift, OnboardingWindow.swift,
                               ScreenshotService.swift, StealthCheckController.swift, PreviewWindow.swift,
                               TapTestCommand.swift, VadTestCommand.swift, LiveTestCommand.swift,
                               Audio/TapAudioCapture.swift, Audio/TapAudioSource.swift,
                               Audio/SCStreamAudioSource.swift, Audio/AudioCaptureController.swift
Sources/ChikiBamCore/          Чистые модули без UI: AppInfo, AppNotifications, InstanceLock, OverlayGeometry,
                               WindowState, WindowStateStore, StealthSettings, HotkeySpec, AppLog,
                               ScreenPermissionState, ScreenshotRules, Wav, AudioMath, AudioRingBuffer,
                               AudioResampler, AudioSource, FileAudioSource, VadSegmenter, AudioCapturePolicy
Tests/ChikiBamCoreTests/       Тесты Swift Testing (AppInfo, Info.plist, InstanceLock, OverlayGeometry,
                               WindowState, StealthSettings, HotkeySpec, AppLog, ScreenPermissionLogic,
                               ScreenshotRules, Wav, AudioMath, AudioRingBuffer, AudioResampler,
                               VadSegmenter, FileAudioSource, AudioCapturePolicy)
Resources/Info.plist           Info.plist бандла: LSUIElement, LSMinimumSystemVersion 14.2,
                               NSScreenCaptureUsageDescription, NSAudioCaptureUsageDescription
Resources/AppIcon.icns         Иконка бандла (генерируется scripts/make-icon.py)
Resources/icon/icon-1024.png   Исходник иконки 1024×1024
scripts/build.sh               Сборка .app: бандл + Info.plist + иконка + ad-hoc codesign (hardened runtime)
scripts/install-swift.sh       Установка тулчейна Swift 6.0.3
scripts/make-icon.py           Генерация AppIcon.icns (Pillow + iconutil)
```
