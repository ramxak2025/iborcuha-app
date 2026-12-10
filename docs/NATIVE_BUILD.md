# Сборка iOS

Matori работает на iPhone с iOS 18 и новее. Используйте Xcode со Swift 6 и установленным iOS SDK. Проект генерируется XcodeGen. Для установки XcodeGen через Homebrew выполните `brew install xcodegen`.

~~~sh
xcodegen generate --spec ios/project.yml
~~~

Debug подключается к локальному API на порту 3100. Release использует `https://62.217.182.252/api/v1`. При необходимости переопределите адрес в игнорируемом файле `ios/Configuration/Local.xcconfig`. Синтаксис URL в xcconfig показан в [документации нативного API](NATIVE_API.md).

## Подпись симулятора

Для работы с Keychain у приложения должен быть `application-identifier`. Команда ниже собирает симуляторный пакет с локальной ad-hoc подписью. Префикс `CI00000000` используется только для этой сборки и не требует учётной записи Apple. Оба описания проекта подключают для симулятора `Configuration/HealthKit.entitlements`, поэтому для чтения Apple Health на симуляторе достаточно этой подписи.

~~~sh
xcodebuild -project ios/iBorcuha.xcodeproj -scheme iBorcuha \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/DerivedData/ci CODE_SIGN_STYLE=Manual \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=CI00000000 build
~~~

Проверки CI подтверждают наличие ad-hoc подписи, симуляторного `application-identifier` и упакованного `PrivacyInfo.xcprivacy`. Для интерактивного запуска выберите iPhone Simulator в Xcode. Используйте отдельный симулятор для разных префиксов подписи: Keychain разделяет данные по идентификатору приложения.

## Архив для разработки на устройстве

Для автоматического провижининга войдите в Xcode под аккаунтом команды, которой принадлежит явный App ID `ru.iborcuha.app`. Включите для этого App ID Push Notifications и HealthKit, затем обновите профиль разработки. Проект подключает `Configuration/Push.entitlements` для физического устройства. Файл содержит `aps-environment` и базовое разрешение `com.apple.developer.healthkit = true`. Задайте `APPLE_TEAM_ID` для команды ниже. Если `DEVELOPMENT_TEAM` уже указан в игнорируемом `Local.xcconfig`, опустите одноимённый аргумент. [Возможности App ID](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/)

~~~sh
xcodebuild -project ios/iBorcuha.xcodeproj -scheme iBorcuha \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$PWD/ios/DerivedData/iBorcuha.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic \
  -allowProvisioningUpdates archive
~~~

Debug и Release используют entitlement `development` и передают серверу окружение `sandbox`. Для распространения используйте конфигурацию `Distribution` и профиль `iBorcuha App Store HealthKit` с `aps-environment = production` и `com.apple.developer.healthkit = true`. После экспорта проверьте наличие HealthKit в подписи и совпадение `aps-environment` с `BorcuhaAPNSEnvironment` в `Info.plist`. Оба значения окружения берутся из `BORCUHA_APS_ENTITLEMENT` при сборке. Повторная подпись при экспорте меняет entitlements подписи. Используйте архив соответствующей конфигурации, чтобы сохранить согласованность. [Настройка TestFlight](TESTFLIGHT.md) · [Apple APS Environment Entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment)

При проверке загрузки App Store Connect потребовал `NSHealthUpdateUsageDescription` даже для чтения с пустым `toShare` (`ITMS-90683`). Поэтому в `Info.plist` есть оба текста для HealthKit, а системный запрос разрешений по-прежнему содержит только типы для чтения.

Для разработки с wildcard-профилем сгенерируйте проект командой `xcodegen generate --spec ios/project-no-push.yml`, затем выполните команду архива Release выше. Если профиль уже доступен локально, опустите `-allowProvisioningUpdates`. На физическом iPhone эта сборка показывает, что push и чтение Apple Health недоступны. Чтобы снова собрать для устройства с этими возможностями, сгенерируйте проект из `ios/project.yml` и используйте профиль для явного App ID. Установка на физическое устройство или распространение требуют подходящего профиля и отдельного процесса экспорта.

## Внутренний TestFlight

6 декабря 2026 года сборка 1.0 (2) с push была собрана в конфигурации Distribution, подписана и опубликована во внутренней группе TestFlight. Использовались сертификат Apple Distribution, профиль `iBorcuha App Store` и API-ключ App Store Connect. Этот путь работает без входа в аккаунт через Xcode. Параметры архива, экспорта и результаты проверки описаны в [инструкции TestFlight](TESTFLIGHT.md).

## Исторические пакеты NoPush

Пакеты предыдущей проверочной сборки от 6 декабря 2026 года собраны Xcode 26.6 (17F113) из одного снимка исходников с профилем проекта `project-no-push.yml`. Они находятся в локальном каталоге `artifacts/`, который исключён из Git.

- `iBorcuha-Release-NoPush.xcarchive.zip` содержит Release-архив для arm64 с подписью Apple Development и сохранённым профилем `iOS Team Provisioning Profile: *`. Проверены подпись, идентификатор `ru.iborcuha.app`, минимальная версия iOS 18.0, HTTPS-адрес API, встроенный манифест и совпадение UUID бинарного файла с dSYM. Архив собран без `aps-environment`.
- `iBorcuha-SignedSimulator.app` содержит Debug для iOS Simulator с ad-hoc подписью и идентификатором приложения для Keychain. Использует локальный API `http://localhost:3100/api/v1`.

SHA-256 архива `d88cea0b1f550a2839a95ee46510c89d93447529a4f0bfd84179960ec6e8fff5`. После изменения обработки календарных дат 12 тестов Core прошли в Debug с часовым поясом Лос-Анджелеса и 12 в Release с часовым поясом Москвы.

## Privacy manifest

Приложение хранит выбор роли в своём `UserDefaults` и декларирует причину `CA92.1`. Манифест указывает отсутствие рекламного трекинга. Он не заменяет проверку категорий данных приложения, политики конфиденциальности и сведений App Store Connect перед распространением. [Причины использования API](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) · [Ключи трекинга](https://developer.apple.com/documentation/technotes/tn3182-adding-privacy-tracking-keys-to-your-privacy-manifest)
