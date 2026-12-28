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
  Разрешение выдаётся один раз и переживает пересборки: бандл подписан локальным сертификатом
  «ChikiBam Dev» (`scripts/make-signing-cert.sh`, создаётся автоматически при первой сборке),
  поэтому designated requirement стабилен (`identifier + certificate root`, а не cdhash).
  С ad-hoc подписью (`./scripts/build.sh --adhoc`) macOS сбрасывает разрешение после каждой сборки.

## Команды

```bash
./scripts/install-swift.sh                 # один раз: поставить тулчейн Swift 6.0.3
swift build --product ChikiBam             # собрать бинарник
./scripts/build.sh                         # собрать build/ChikiBam.app (debug, текущая архитектура)
./scripts/build.sh --release --universal   # universal arm64+x86_64
./scripts/make-signing-cert.sh             # один раз: локальный сертификат подписи «ChikiBam Dev» (сам вызовется из build.sh)
open build/ChikiBam.app                    # запустить
swift test                                 # тесты (Swift Testing)
python3 scripts/make-icon.py               # перегенерировать иконку (нужен Pillow)

# Служебный режим: прототип захвата системного звука (шаг 11)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --tap-test 30 --out /tmp/tap.wav
# Реплей WAV (16 kHz mono) через VAD (шаг 12)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --vad-test /tmp/sample.wav
# Live-пайплайн (audio capture → VAD) на N секунд (шаг 13)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --live-test 20

# Сетевые клиенты без UI (шаг 17)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --keys-check
./build/ChikiBam.app/Contents/MacOS/ChikiBam --transcribe-test /tmp/sample.wav
./build/ChikiBam.app/Contents/MacOS/ChikiBam --chat-test "What is TCP?" [--dialog]
./build/ChikiBam.app/Contents/MacOS/ChikiBam --gate-test "Walk me through a time you"
# Движок Live на готовом WAV (шаг 18)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --live-engine-test /tmp/sample.wav
# Полный путь без UI: AppController → ответ → chats.json (шаг 21)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --ask-test "What is TCP?"
# Каркас оверлея без запуска приложения: шапка + InputBar, проверки и PNG (шаг 22)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --panel-test [--size 780x460] [--png /tmp/panel]
# Отладка UI: показать оверлей без онбординга разрешения на запись экрана
./build/ChikiBam.app/Contents/MacOS/ChikiBam --show-panel
# Лента транскрипта на TextKit 2: стрим, ошибки, skipped/held, PNG (шаг 23)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --conversation-test [--png /tmp/conv]
# Вкладки Talk/Solution и панель решения (шаг 24)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --stage-test [--png /tmp/stage]
# Список чатов: выбор, создание, переименование, удаление, сворачивание (шаг 25)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --sidebar-test [--png /tmp/sidebar]
# Настройки: тема, шрифт, язык, три сервера, contextLimit, Check keys / Check hidden (шаг 26)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --settings-test [--png /tmp/settings]
# Подсказка на пустом экране, окна контекста и вопросов, тост (шаг 27)
./build/ChikiBam.app/Contents/MacOS/ChikiBam --sheet-test [--png /tmp/sheet]
```

`swift`/`swift test`/`swift build` нужно запускать тулчейном из `~/Library/Developer/Toolchains` — добавь его в PATH:

```bash
export PATH="$HOME/Library/Developer/Toolchains/swift-6.0.3-RELEASE.xctoolchain/usr/bin:$PATH"
```

`scripts/build.sh` находит тулчейн сам (или берёт путь из переменной `SWIFT`).

## Горячие клавиши (глобальные, ⌃⌥…)

| Комбинация | Действие |
|---|---|
| `⌃⌥Space` | показать/скрыть оверлей |
| `⌃⌥L` | Live вкл/выкл |
| `⌃⌥R` | в Live — дорезать реплику; вне Live — ручная запись/стоп |
| `⌃⌥S` | вопрос по скриншоту |
| `⌃⌥I` | фокус ввода (показать оверлей и поставить курсор в поле) |
| `⌃⌥K` | очистить активный чат и транскрипт |
| `⌃⌥T` | click-through |
| `⌃⌥[` / `⌃⌥]` | прозрачность −/+ 0.1 |
| `⌃⌥↑ ↓ ← →` | сдвиг окна на 40 px |
| `⌃⌥Q` | выход |

Переопределить комбинации можно в `settings.json` (ключ `hotkeys`, строки вроде «⌃⌥L» или «⌘⇧L»):

```json
{ "hotkeys": { "live": "⌘⇧L", "recordNow": "⌘⇧R" } }
```

Названия действий — как у `HotkeyAction`: `toggleOverlay`, `live`, `recordNow`, `screenshot`, `focusInput`, `clear`, `clickThrough`, `opacityDown`, `opacityUp`, `moveUp`, `moveDown`, `moveLeft`, `moveRight`, `quit`. Неизвестные/занятые комбинации логгируются в `chikibam.log` (`hotkeys: …`), остальные действия остаются на дефолтах.

Все действия пишутся в `~/Library/Application Support/ChikiBam/chikibam.log`; если комбинацию
не удалось зарегистрировать — там будет строка `SHORTCUT NOT AVAILABLE`.

> Замечание для разработки: в `main.swift` нельзя использовать top-level `await`.
> Тогда main становится async-main, и после `NSApplication.run()` главная очередь
> перестаёт разгружаться: молча перестают работать `Task { @MainActor … }` и
> `DispatchQueue.main.async` (глобальные хоткеи доходят до Carbon-обработчика,
> но действие не выполняется; так же молча ломаются стрим ответов и таймеры
> уведомлений). Асинхронные `--…-test` режимы запускаются через `runAsyncCLI(_:)`,
> который крутит главный run loop до завершения команды.

## Структура

```
Package.swift                  SwiftPM-пакет: ChikiBam (executable) + ChikiBamCore (библиотека)
Sources/ChikiBam/              AppKit-приложение: main.swift, AppDelegate.swift, SingleInstance.swift,
                               OverlayPanel.swift (неактивирующая панель-оверлей),
                               UI/PanelRootView.swift (каркас: сайдбар | шапка + контент + InputBar),
                               UI/HeaderView.swift (точка/подпись/метр/таймер/stealth/Settings/Hide, drag-зона),
                               UI/InputBarView.swift (Live / Send screen / Add context / Questions / поле / Send),
                               UI/ConversationView.swift (лента на TextKit 2: `NSTextView(usingTextLayoutManager:)`,
                               аппенд только хвоста, AutoscrollPolicy, чипы-ссылки chikibam://),
                               UI/StageView.swift (вкладки Talk/Solution, 58/42 в широком окне, одна часть в узком),
                               UI/SolutionPanel.swift (`Solution` + `×`, свой текст-вью на TextKit 2),
                               UI/ChatsSidebarView.swift (сайдбар 196 px: `+ New chat`, строки 34 px,
                               hover-иконки ✎/×, подтверждение удаления, поле переименования в строке),
                               UI/SettingsView.swift (окно настроек: тема Black/White, A−/A+ 10…26,
                               язык, три блока серверов, contextLimit, Check keys / Check hidden, Save),
                               UI/ContextSheetView.swift (окно контекста: Write/Preview, лимит и счётчик,
                               Tab-отступы, Cancel/Save), UI/QuestionsSheetView.swift (вопросы интервьюера: список, Copy, пустой state),
                               UI/HintView.swift (подсказка по хоткеям на пустом экране), UI/ToastView.swift (тост),
                               UI/MarkdownStyler.swift (Markdown + токены кода → NSAttributedString),
                               UI/PanelButton.swift, UI/MeterView.swift, UI/StatusDotView.swift, UI/PanelTheme.swift,
                               OverlayWindowState.swift (восстановление/сохранение фрейма окна),
                               StealthController.swift (click-through и прозрачность),
                               HotkeyCenter.swift (глобальные хоткеи на Carbon),
                               ScreenPermission.swift, ScreenPermissionController.swift, OnboardingWindow.swift,
                               ScreenshotService.swift, StealthCheckController.swift, PreviewWindow.swift,
                               TapTestCommand.swift, VadTestCommand.swift, LiveTestCommand.swift,
                               Audio/TapAudioCapture.swift, Audio/TapAudioSource.swift,
                               Audio/SCStreamAudioSource.swift, Audio/AudioCaptureController.swift,
                               NetTestCommand.swift, LiveEngineTestCommand.swift, AskTestCommand.swift,
                               PanelTestCommand.swift (--panel-test), ConversationTestCommand.swift (--conversation-test),
                               StageTestCommand.swift (--stage-test), SidebarTestCommand.swift (--sidebar-test),
                               SettingsTestCommand.swift (--settings-test), SheetTestCommand.swift (--sheet-test),
                               LiveAudioSession.swift (мост Live/ручной записи), AppWiring.swift
Sources/ChikiBamCore/          Чистые модули без UI: AppInfo, AppNotifications, InstanceLock, OverlayGeometry,
                               WindowState, WindowStateStore, StealthSettings, HotkeySpec, AppLog,
                               ScreenPermissionState, ScreenshotRules, Wav, AudioMath, AudioRingBuffer,
                               AudioResampler, AudioSource, FileAudioSource, VadSegmenter, AudioCapturePolicy,
                               Language, Prompts, AppSettings, Endpoints, LiveGate, AnswerSplit, Chats,
                               ChatRequest, SettingsStore, ChatsStore, APIKeyStore, FileAPIKeyStore,
                               JSONTextRepair, EasySobesImporter, HTTPTransport, SSEParser, MultipartForm,
                               SpeechForm, WhisperClient, ChatClient, KeyProbe, DialogueText, LiveEngine,
                               MarkdownParser, CodeTokenizer, TranscriptModel, StreamBatcher, AutoscrollPolicy,
                               ChatsController, AppController, MicStatus, InputBar, ConversationBlock, SolutionState,
                               ChatsSidebar (строки/сортировка/состояние списка чатов),
                               SettingsForm (форма настроек, тема/шрифт, клампы, язык),
                               Sheets (контекст: лимит/счётчик/отступы; вопросы; строки подсказки)
Tests/ChikiBamCoreTests/       Тесты Swift Testing (AppInfo, Info.plist, InstanceLock, OverlayGeometry,
                               WindowState, StealthSettings, HotkeySpec, AppLog, ScreenPermissionLogic,
                               ScreenshotRules, Wav, AudioMath, AudioRingBuffer, AudioResampler,
                               VadSegmenter, FileAudioSource, AudioCapturePolicy, Prompts, Endpoints,
                               LiveGate, AnswerSplit, Chats, ChatRequest, Wav helpers, SettingsStore,
                               ChatsStore, APIKeyStore, FileAPIKeyStore, JSONTextRepair, EasySobesImporter,
                               SSEParser, MultipartForm, SpeechForm, WhisperClient, ChatClient, KeyProbe,
                               DialogueText, LiveEngine, MarkdownParser, CodeTokenizer, TranscriptModel,
                               StreamBatcher, AutoscrollPolicy, ChatsController, AppController, MicStatus,
                               InputBarState, Conversation, SolutionState)
Resources/Info.plist           Info.plist бандла: LSUIElement, LSMinimumSystemVersion 14.2,
                               NSScreenCaptureUsageDescription, NSAudioCaptureUsageDescription
Resources/AppIcon.icns         Иконка бандла (генерируется scripts/make-icon.py)
Resources/icon/icon-1024.png   Исходник иконки 1024×1024
scripts/build.sh               Сборка .app: бандл + Info.plist + иконка + codesign (hardened runtime; по умолчанию локальный сертификат «ChikiBam Dev», иначе ad-hoc)
scripts/install-swift.sh       Установка тулчейна Swift 6.0.3
scripts/make-icon.py           Генерация AppIcon.icns (Pillow + iconutil)
```
