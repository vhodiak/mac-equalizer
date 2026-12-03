# Equalizer for macOS

Системний еквалайзер для macOS у menu bar. Обробляє звук усіх програм через Core Audio process taps, без віртуальних драйверів.

- 10 смуг (31 Гц–16 кГц, ±12 дБ) з параметричним режимом для кожної смуги
- Preamp з кнопкою Auto проти кліпінгу
- Вбудовані й власні пресети
- Автоматичні профілі для різних виходів (AirPods, динаміки, ЦАП)
- Профілі корекції навушників з бази AutoEQ (пошук за моделлю)
- Експорт та імпорт пресетів (`.eqpreset`, а також AutoEQ `ParametricEQ.txt`)
- Undo/redo (⌘Z), A/B-порівняння (⌘B), вмикання/вимикання з будь-якого застосунку (⌥⌘E)

Деталі: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Вимоги

- macOS 14.4 Sonoma або новіша
- Xcode 15.3+ (Swift 5.10)

## Збірка та запуск

```bash
scripts/build-app.sh          # збирає build/Equalizer.app
open build/Equalizer.app
```

При першому запуску macOS попросить дозвіл на запис системного аудіо: **System Settings › Privacy & Security › Screen & System Audio Recording**. Звук обробляється локально і нікуди не записується.

Тести ядра DSP (Swift Testing):

```bash
scripts/test.sh               # з повним Xcode це просто `swift test`
```

Скрипт потрібен, коли встановлені лише Command Line Tools: XCTest там немає, а SwiftPM не додає шлях до `Testing.framework`, тож скрипт передає його явно.

Щоб macOS не питала дозвіл на аудіо після кожної перезбірки, один раз створіть локальний сертифікат підпису (build-app.sh підхопить його сам):

```bash
scripts/create-signing-cert.sh
```

Встановити або оновити до останньої версії з `main` (у /Applications, з перезапуском):

```bash
scripts/install.sh
```

DMG-інсталятор:

```bash
scripts/make-dmg.sh           # build/Equalizer-<версія>.dmg
```

Для публічного розповсюдження задайте `SIGN_IDENTITY` (Developer ID) і `NOTARY_PROFILE` (профіль `xcrun notarytool`).

Відкрити в Xcode: `open Package.swift`.
