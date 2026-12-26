# Как помочь Skyfall RU

Нужны проверки на Mac с разными микрофонами и примеры естественных русских команд. Проект развивается в ветке `ru`. При создании pull request выберите целевой репозиторий `eg5or/skyfall-ru` и ветку `ru`. GitHub может предложить исходный проект по умолчанию.

## Если команда распознана неверно

Укажите чип, версию macOS, движок, режим активации и приложение. Приведите короткий вымышленный пример в трёх строках.

- Сказал «Прокрути вверх».
- Skyfall услышал «Прокрутим вверх».
- Ожидал прокрутку вверх. Уточните, что Skyfall предложил на самом деле.

По этим трём строкам можно понять, где возникла ошибка — при распознавании звука или при выборе действия. Не прикладывайте исходные записи с чужими голосами, личные данные, токены и полные журналы. См. [безопасность](SECURITY.md).

## Как проверить изменение

Соберите приложение по [README](README.md) или выполните [воспроизводимый тест речи](docs/RU-SPEECH.md). Для нового оборота речи добавьте фразы в `swift/Tests/SkyfallCoreTests/RussianCommandTests.swift`. Проверьте и отрицание команды, если она может изменить данные.

```sh
swift test --package-path swift --filter RussianCommandTests
CI=1 SKYFALL_LIVE_TESTS=0 SKYFALL_REAL_MODEL=0 swift test --package-path swift --no-parallel
```

Во второй команде отключены проверки, требующие установленной системной модели распознавания Apple, живого рабочего стола и запущенной Gemma. Тесты с отдельными весами по умолчанию пропускаются. Не добавляйте в Git локальные модели, программы, файлы WAV и логи.

## Соглашения оригинального Skyfall

## Conventions

- Swift 6 strict concurrency; the engine lives on one dedicated thread owned
  by a run loop, addressed through channels (the LiteRT handles are not
  `Send`).
- Prompt templates, the id alphabet and the softmax live in one place
  (`SkyfallCore/Model.swift`) — every stage that reaches the model shares
  them.
- Bench numbers are real clocks, preview only; nothing is simulated or
  injected. `bench tasks` is the exception: the model and the live loop are
  real, the apps are simulated, so it counts finished tasks and is not a
  latency number. Tune on its `dev` tasks, only report the `test`,
  `heldout` and `fresh` ones. A benchmark result commits as JSON under `bench/results/` and is
  rendered by `scripts/bench_compare.py`.
- Model processes: run them one at a time under `scripts/memguard.sh`
  (tree-aware peak RSS limit) when measuring or verifying.
- Committed files are linted by `scripts/lint_names.sh`: competitor/legacy
  product names (patterns from `config/denylist.local`, gitignored, or the
  `NAME_DENYLIST` CI secret) and scrub patterns (personal absolute paths,
  emails) committed in the script itself.

## Adding a language

The words that depend on a language are data in `SkyfallCore/Languages/`, one file per
language. Copy `Korean.swift` (endings attached to words), `English.swift` (words
stand apart) or `Spanish.swift` (words stand apart, verbs change their ending),
translate it and add it to `Language.all`. `LanguageTests` then checks that
nothing is missing; add the language's own risky and ordinary labels next to
`KoreanSafetyTests`. `apps` holds how to ask for an app: verbs that come last,
and nicknames; macOS itself says what its apps are called. `commands` holds
commands with the verb first, each under the English it stands for: "abre Notas"
is read as "open Notas". The rest of the rules (`Grammar.swift`, `NextStep.swift`,
…) still knows English only.

## Layout

See the repository layout in the README. The short version: `SkyfallCore` is
the cascade and the model boundary, `SkyfallLiteRT` the dlopen bindings,
`SkyfallVoice` the speech stack, `SkyfallSession` the event contract between
drivers and UI, `SkyfallL10n` the shared UI string tables and language
negotiation, `SkyfallOnboarding` the download and first-run flow,
`SkyfallApp` the menu-bar app, `skyfall` the CLI.

## Adding a UI localization

No Swift code or build-script changes are required to add another UI language:

1. Copy `swift/Sources/SkyfallL10n/Resources/en.lproj/` to `<lang>.lproj/`
   (using a BCP-47 identifier such as `ja`, `ko`, `zh-Hant`, `fr`) and
   translate the five `.strings` tables (`Common`, `App`, `Settings`,
   `Onboarding`, `Session`).
2. Copy `config/Localization/en.lproj/InfoPlist.strings` to
   `config/Localization/<lang>.lproj/InfoPlist.strings` and translate the
   usage descriptions.
3. Run `swift test --no-parallel --filter "SkyfallAppTests|SkyfallOnboardingTests"`.
   `LocalizationTests` automatically discovers every bundled `.lproj`, checks
   key parity, duplicate keys, empty values, format specifiers, and verifies
   all 9 Settings toolbar tabs fit within the window width.
   `scripts/build_app.sh` automatically populates `CFBundleLocalizations` from
   the shipped `.lproj` folders, and Settings › General picks up the new
   language automatically.
