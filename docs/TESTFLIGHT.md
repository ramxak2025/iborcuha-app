# Внутренний TestFlight

Для iBorcuha используйте запись App Store Connect с bundle ID `ru.iborcuha.app` и явный App ID в команде Apple Developer. Если записи приложения ещё нет, создайте её в App Store Connect с платформой iOS. [Создание записи приложения](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)

У профиля App Store Connect для этого App ID должны быть включены Push Notifications и entitlement `aps-environment = production`. Номер сборки должен быть новым для версии приложения.

## Архив и распространение

Установите сертификат Apple Distribution и профиль App Store Connect. Затем сгенерируйте проект с push и соберите архив в конфигурации Distribution.

```sh
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/iBorcuha.xcodeproj -scheme iBorcuha \
  -configuration Distribution -destination 'generic/platform=iOS' \
  -archivePath "$PWD/ios/DerivedData/iBorcuha-Distribution.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Apple Distribution" \
  PROVISIONING_PROFILE_SPECIFIER="iBorcuha App Store" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive
```

Для операций через Apple используйте закреплённую в Xcode учётную запись или передайте `xcodebuild` параметры `-authenticationKeyPath`, `-authenticationKeyID` и `-authenticationKeyIssuerID`. Храните ключ вне репозитория.

Для экспорта задайте в ExportOptions.plist `method = app-store-connect` и `testFlightInternalTestingOnly = true`. Для прямой отправки через `xcodebuild -exportArchive` используйте `destination = upload` и `manageAppVersionAndBuildNumber = false`. В Xcode Organizer соответствующий вариант называется TestFlight Internal Only. [Загрузка сборки в App Store Connect](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)

В экспортированном пакете проверьте bundle ID, версию, номер сборки, URL производственного API, подпись Apple Distribution и совпадение `aps-environment` с `BorcuhaAPNSEnvironment` в упакованном Info.plist. После обработки сборки Apple проверьте её статус в TestFlight и наличие в выбранной внутренней группе. Участники группы получают доступ через TestFlight. [Внутренние тестировщики](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)

Приложение использует системную реализацию TLS через URLSession и системный Keychain. В Info.plist указано `ITSAppUsesNonExemptEncryption = false`. [Декларация шифрования Apple](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations)

## Проверка подписи 6 декабря 2026 года

Через API App Store Connect зарегистрирован явный App ID `ru.iborcuha.app` команды `98SHYK65HQ`, включена возможность Push Notifications и установлен профиль распространения `iBorcuha App Store`. В профиле проверены идентификатор приложения, сертификат Apple Distribution и `aps-environment = production`.

В App Store Connect создана запись iBorcuha с основным русским языком и ограниченным пользовательским доступом. Создана группа «Внутреннее тестирование» с ручным назначением сборок. [Запись iBorcuha в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

В группу добавлен владелец аккаунта. На локальной контрольной сборке проверены экспорт TestFlight Internal Only, подпись IPA, профиль, минимальная iOS 18.0, совпадение UUID бинарного файла arm64 и dSYM, манифест конфиденциальности и включение шрифта с лицензией.

## Сборка 1.0 (2)

Архив и IPA собраны из проверенного состояния каталога `ios/App` с отпечатком `b5971f5d7b0adf745e7d1c532b6c7cb045275bf3135d54a95e5ba606ed03907b`. Локальный IPA находится в `artifacts/testflight/1.0-2-astra-purple/export/iBorcuha.ipa`. SHA-256 файла `c23be8c9866d7671d478f39dd6648c6e48444ffb53beef27ddcd453566d6ad6b`. Apple приняла загрузку TestFlight Internal Only, идентификатор доставки `24523fde-b5b2-411d-aaf9-7297907331c2`.

App Store Connect завершил обработку с результатами `COMPLETE` и `VALID`. Сборка с аудиторией `INTERNAL_ONLY` назначена группе «Внутреннее тестирование». Статус TestFlight `IN_BETA_TESTING`. У единственного тестировщика, владельца аккаунта, статус `INVITED`. Apple выдала одно предупреждение о переходе на iOS 27 SDK с апреля 2027 года. [Группа и сборки в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

## Push в TestFlight

Для `ru.iborcuha.app` используется отдельный APNs-ключ с доступом только к этому topic в окружении Production. Закрытый ключ установлен на VDS в `/etc/iborcuha/apns/` с владельцем `root:iborcuha` и правами `0640`. Параметры `APNS_KEY_PATH`, `APNS_KEY_ID`, `APNS_TEAM_ID` и `APNS_TOPIC` подключены через `/etc/iborcuha/server.env`.

После обновления конфигурации API и обработчик активны. Проверены чтение ключа и подпись ES256 от имени обработчика, а также TLS и HTTP/2 от VDS до `api.push.apple.com`. Проверка уведомления на iPhone требует токена от установленной сборки TestFlight. Для отправки в Sandbox потребуется отдельный ключ. [Аутентификация APNs](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns)
