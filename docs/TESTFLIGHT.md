# Внутренний TestFlight

Для Matori используйте [существующую запись в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight), созданную под именем iBorcuha. Bundle ID приложения `ru.iborcuha.app`, команда Apple Developer `98SHYK65HQ`.

Для сборок с Apple Health используйте профиль App Store Connect `iBorcuha App Store HealthKit`. В нём подтверждены базовый entitlement HealthKit, `aps-environment = production` и прежние идентификаторы приложения, команды и групп Keychain. Профиль подписан тем же сертификатом Apple Distribution. После включения HealthKit Apple пометила прежний профиль `iBorcuha App Store` как `INVALID`. Номер сборки должен быть новым для версии приложения.

## Архив и распространение

Установите сертификат Apple Distribution и профиль App Store Connect. Затем сгенерируйте проект с push и соберите архив в конфигурации Distribution.

```sh
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/iBorcuha.xcodeproj -scheme iBorcuha \
  -configuration Distribution -destination 'generic/platform=iOS' \
  -archivePath "$PWD/ios/DerivedData/iBorcuha-Distribution.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Apple Distribution" \
  PROVISIONING_PROFILE_SPECIFIER="iBorcuha App Store HealthKit" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive
```

Для операций через Apple используйте закреплённую в Xcode учётную запись или передайте `xcodebuild` параметры `-authenticationKeyPath`, `-authenticationKeyID` и `-authenticationKeyIssuerID`. Храните ключ вне репозитория.

Для сборки, которую нужно назначить внутренней группе и прикрепить к версии App Store, задайте в ExportOptions.plist `method = app-store-connect`, `testFlightInternalTestingOnly = false` и `manageAppVersionAndBuildNumber = false`. Для прямой отправки через `xcodebuild -exportArchive` используйте `destination = upload`. После обработки сборки проверьте `APP_STORE_ELIGIBLE` и назначьте сборку группе «Внутреннее тестирование». Для исключительно внутренней сборки используется отдельный вариант TestFlight Internal Only с `testFlightInternalTestingOnly = true`. [Загрузка сборки в App Store Connect](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)

В экспортированном пакете проверьте bundle ID, версию, номер сборки, URL производственного API, подпись Apple Distribution и совпадение `aps-environment` с `BorcuhaAPNSEnvironment` в упакованном Info.plist. После обработки сборки Apple проверьте её статус в TestFlight и наличие в выбранной внутренней группе. Участники группы получают доступ через TestFlight. [Внутренние тестировщики](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)

Приложение использует системную реализацию TLS через URLSession и системный Keychain. В Info.plist указано `ITSAppUsesNonExemptEncryption = false`. [Декларация шифрования Apple](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations)

## Проверка подписи 6 декабря 2026 года

Через API App Store Connect зарегистрирован явный App ID `ru.iborcuha.app` команды `98SHYK65HQ`, включена возможность Push Notifications и установлен профиль распространения `iBorcuha App Store`. В профиле проверены идентификатор приложения, сертификат Apple Distribution и `aps-environment = production`.

В App Store Connect создана запись iBorcuha с основным русским языком и ограниченным пользовательским доступом. Создана группа «Внутреннее тестирование» с ручным назначением сборок. [Запись iBorcuha в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

В группу добавлен владелец аккаунта. На локальной контрольной сборке проверены экспорт TestFlight Internal Only, подпись IPA, профиль, минимальная iOS 18.0, совпадение UUID бинарного файла arm64 и dSYM, манифест конфиденциальности и включение шрифта с лицензией.

## Сборка 1.0 (2)

Архив и IPA собраны из проверенного состояния каталога `ios/App` с отпечатком `b5971f5d7b0adf745e7d1c532b6c7cb045275bf3135d54a95e5ba606ed03907b`. Локальный IPA находится в `artifacts/testflight/1.0-2-astra-purple/export/iBorcuha.ipa`. SHA-256 файла `c23be8c9866d7671d478f39dd6648c6e48444ffb53beef27ddcd453566d6ad6b`. Apple приняла загрузку TestFlight Internal Only, идентификатор доставки `24523fde-b5b2-411d-aaf9-7297907331c2`.

App Store Connect завершил обработку с результатами `COMPLETE` и `VALID`. Сборка с аудиторией `INTERNAL_ONLY` назначена группе «Внутреннее тестирование». Статус TestFlight `IN_BETA_TESTING`. У единственного тестировщика, владельца аккаунта, статус `INVITED`. Apple выдала одно предупреждение о переходе на iOS 27 SDK с апреля 2027 года. [Группа и сборки в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

## Matori 1.0 (3)

Сборка подготовлена для карточки App Store и внутреннего TestFlight. Подписанный архив и локальный IPA лежат в игнорируемом каталоге `artifacts/app-store/1.0-3/`. Отпечаток каталога `ios/App` после визуальной проверки — `1000bef7d65d73f1bd3d993b05ee0085f0a35c5532ea6f2f3b43435d8aa4c25b`. Отпечаток исходников архива с конфигурацией XcodeGen и BorcuhaCore — `ca234aabfabd8de68537335ab639d6a9c956819876f1c33c8a4de9e863d33dee`. SHA-256 локального IPA — `5f46094931216fc971460ab0359b98e954d4add450517f8f7a3db603d1990323`.

В архиве подтверждены подпись Apple Distribution, production push, сохранённый bundle ID и прежняя схема входа, имя Matori, три варианта иконки, шрифт Golos Text с лицензией, манифест конфиденциальности и совпадение UUID бинарника arm64 с dSYM. Во время загрузки Apple приняла iOS 26.5 SDK и предупредила о требовании iOS 27 SDK с апреля 2027 года.

### Карточка App Store

У версии iOS 1.0 одна локаль `ru`. Название — Matori, подзаголовок — «Для клубов единоборств», основная категория — «Спорт». Ключевые слова сохранены как `борьба,грэпплинг,самбо,bjj,тренер,клуб`. Указаны рабочие [страница поддержки](https://62.217.182.252/support) и [политика конфиденциальности](https://62.217.182.252/privacy).

Промотекст в карточке

> Тренерам — расписание, посещаемость и учёт оплат. Спортсменам — тренировки, абонементы и история занятий.

Описание в карточке

> Matori — приложение для тренеров и спортсменов клубов BJJ, грэпплинга, самбо и борьбы.
>
> Тренер ведёт группы и расписание, отмечает посещения вручную или открывает отметку по QR-коду. Можно выдавать абонементы на период и на определённое число посещений и записывать полученные оплаты.
>
> Спортсмен пользуется своим аккаунтом, может подключить нескольких тренеров, смотрит расписание и историю занятий, отмечается по QR-коду и видит срок действия абонемента или остаток посещений.
>
> В группах доступны объявления и учебные видео. В разделе «Прогресс» спортсмен ведёт личные записи о весе, поясах, разрядах и достижениях.

В русской карточке сохранены два набора по пять скриншотов из приложения. Для каждого файла App Store Connect подтвердил статус `COMPLETE`, разрешение и совпадение MD5.

| Устройство | Разрешение | Тип в App Store Connect | ID набора |
| --- | --- | --- | --- |
| iPhone 17 Pro | 1206 × 2622 | `APP_IPHONE_61` | `229286f5-7e7f-4ac6-85d3-2bf9bdc92b9f` |
| iPhone 17 Pro Max | 1320 × 2868 | `APP_IPHONE_67` | `7ca3fcee-0aa7-456e-b97e-3db17817c290` |

Кадры в обоих наборах расположены в следующем порядке.

1. Главная тренера — `01-coach-home.png`.
2. Посещаемость тренировки — `02-coach-attendance-current.png` для iPhone 17 Pro, `02-coach-attendance.png` для iPhone 17 Pro Max.
3. Расписание спортсмена — `03-athlete-schedule.png`.
4. Прогресс спортсмена — `04-athlete-progress.png`.
5. Финансы тренера — `05-coach-finance.png`.

Версия iOS 1.0 в [App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/distribution) имеет статус `PREPARE_FOR_SUBMISSION`. У неё выбрана сборка 1.0 (3). По данным App Store Connect, этой версии ещё не было в публичной витрине. На App Review она не отправлялась. До первого публичного релиза нужно заполнить сведения о правообладателе, возрастной рейтинг, декларации прав и конфиденциальности, данные для проверки входа и параметры распространения.

### Внутренний TestFlight

Apple завершила обработку пакета `6aaeaf25-5929-4901-aa06-5acd809d3f90` со статусом `COMPLETE`. Сборка `VALID` и `APP_STORE_ELIGIBLE`. Она назначена существующей группе «Внутреннее тестирование», а App Store Connect подтвердил статус `IN_BETA_TESTING`. Проверена новая иконка сборки в App Store Connect. [Группа и сборки в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

В русской локали TestFlight сохранено описание

> Matori помогает тренерам клубов единоборств вести группы, расписание, посещаемость и учёт оплат за абонементы. Спортсмены смотрят тренировки, объявления и учебные видео своих групп, следят за абонементами и ведут личные записи о прогрессе.

Текст «Что тестировать» для сборки 1.0 (3)

> Проверьте вход и восстановление сессии, расписание, отметку посещения вручную и по QR-коду, отображение абонементов и записанных оплат. Проверьте новое имя и иконку Matori.

## Matori 1.0 (4)

В сборку вошёл таймер раундов. Локальный IPA находится в игнорируемом каталоге `artifacts/app-store/1.0-4/export/Matori.ipa`. SHA-256 IPA — `a122f279d7c8f054e494dd09c856ff90b2e76e02a586e9c239c90310b29fc3ba`. Отпечаток исходников архива из `ios/App`, `ios/Configuration`, `ios/Packages/BorcuhaCore/Sources` и `ios/project.yml` — `051662ac5a90257bea3d5dee33d79a02d06c0d09e2e84cb41bd616082e2937e3`. В архиве проверены подпись Apple Distribution, прежние права подписи, production APNs, iOS 18.0, соответствие UUID dSYM и четыре звуковых файла таймера. [Проверки таймера](VERIFICATION.md#таймер-раундов-matori-10-4-декабрь-2026-года)

Apple приняла загрузку `1a0457f5-c65d-43f3-8fda-4602724acbfa`. App Store Connect подтвердил обработку `COMPLETE`, статус сборки `VALID` и аудиторию `APP_STORE_ELIGIBLE`. Сборка доступна единственному участнику группы «Внутреннее тестирование» со статусом `IN_BETA_TESTING`. В черновике публичной версии 1.0 со статусом `PREPARE_FOR_SUBMISSION` выбрана сборка 1.0 (3). Apple предупредила о требовании iOS 27 SDK с апреля 2027 года. [Группа и сборки в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

В русской локали TestFlight сохранён текст «Что тестировать».

> Откройте «Таймер без входа» на экране входа или «Таймер раундов» на главной тренера и спортсмена. Выберите готовую программу или задайте время подготовки, работы и отдыха, затем сохраните свою программу. Проверьте запуск, паузу, продолжение и завершение, в том числе тренировку без отдыха.
>
> На iPhone проверьте звук и вибрацию при смене интервалов. Сверните приложение или заблокируйте экран, затем вернитесь к таймеру и проверьте оставшееся время и уведомления. В фоне сигналы приходят как локальные уведомления. Разрешите уведомления Matori в настройках iOS.

## Matori 1.0 (5)

В сборку вошли «Активность» с данными Apple Health и каталог «Материалы». В архиве проверены подпись Apple Distribution, прежние права подписи, базовый HealthKit, оба русских описания назначения HealthKit, production APNs, iOS 18.0, соответствие UUID arm64 и dSYM и четыре звука таймера. Код запрашивает у Apple Health чтение шагов и дистанции ходьбы и бега.

Архив и IPA находятся в игнорируемом каталоге `artifacts/app-store/1.0-5/`. SHA-256 IPA — `fc2e8af3d857a9fb230c5018ee6e8ce922e300984cf82c0a74c3485948198cc0`. Отпечаток исходников архива из коммита `86953c4` — `0195f30a761418e3c424fb4b97c4f8f54421e7fb73df60b3384983e70a674659`. В него входят `ios/App`, `ios/Configuration`, `ios/Packages/BorcuhaCore/Sources`, `ios/Packages/BorcuhaCore/Package.swift` и `ios/project.yml`.

Apple приняла исправленный пакет 10 декабря 2026 года в 23:23:12 МСК. Идентификатор загрузки и сборки — `a2db0fb2-6bb7-4144-b24e-54692d78ee85`. App Store Connect подтвердил `COMPLETE`, `VALID` и `APP_STORE_ELIGIBLE`. Сборка доступна единственному участнику группы «Внутреннее тестирование» со статусом `IN_BETA_TESTING`. Обработка завершилась с предупреждением о требовании iOS 27 SDK с апреля 2027 года. Публичный черновик 1.0 имеет статус `PREPARE_FOR_SUBMISSION` и связан со сборкой 1.0 (3). [Группа и сборки в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

В русской локали TestFlight сохранён текст «Что тестировать».

> В режиме спортсмена откройте вкладку «Прогресс», нажмите «Шаги и дистанция» и подключите Apple «Здоровье». Разрешите чтение шагов и дистанции ходьбы и бега. Сверьте данные за сегодня и последние семь дней. Проверьте день с одним показателем, отсутствие измерений и отключение связи для профиля.
>
> В «Материалах» проверьте категории и подкатегории, поиск по названию, категории и тренеру, открытие ссылок на YouTube и VK Видео. Под аккаунтом тренера добавьте видео, укажите категорию и выберите доступ для всей команды или отдельных групп. Под аккаунтом спортсмена проверьте, что видео появилось только у выбранной аудитории.

## Matori 1.0 (6)

Исправлен запуск приложения. На симуляторе iPhone 17 Pro с iOS 26.5 при холодном запуске без сохранённой сессии проверены фирменный стартовый экран и переход сразу к форме входа. При действующей сессии после её восстановления открывается главная профиля. При задержке ответа доступен локальный таймер. В отдельной проверке вход и обновление сессии тестового спортсмена через рабочий HTTPS API вернули HTTP 200. Прошли 30 тестов BorcuhaCore и девять проверок маршрутов входа и восстановления.

Архив и IPA находятся в игнорируемом каталоге `artifacts/app-store/1.0-6/`. SHA-256 IPA — `22f525630b024e6f4967bc40ad9bf819dd42545c18e5a9a88a16802f8fa85d40`. Отпечаток исходников архива из коммита `7a29e1a` — `932e79aef447e90f8ca9d132b9fb05029b796145a048019b7505051b373c55b0`. Проверены подпись Apple Distribution, прежние права подписи, production APNs, HealthKit с обоими описаниями назначения, iOS 18.0, соответствие UUID arm64 и dSYM, Golos Text и четыре звука таймера. В приложении присутствуют `UILaunchStoryboardName = LaunchScreen`, скомпилированный `LaunchScreen.storyboardc` и стартовые ресурсы `BrandLockup`, `BrandRibbon` и `LaunchCanvas`.

Apple приняла пакет 11 декабря 2026 года в 00:07:30 МСК. Идентификатор загрузки и сборки — `2d0f2000-34b8-43da-8cab-b6e5cf54a061`. App Store Connect подтвердил `COMPLETE`, `VALID` и `APP_STORE_ELIGIBLE`. Сборка доступна единственному участнику группы «Внутреннее тестирование» со статусом `IN_BETA_TESTING`. Обработка завершилась с предупреждением о требовании iOS 27 SDK с апреля 2027 года. Публичный черновик 1.0 имеет статус `PREPARE_FOR_SUBMISSION` и связан со сборкой 1.0 (3). [Группа и сборки в App Store Connect](https://appstoreconnect.apple.com/apps/6843556311/testflight)

В русской локали TestFlight сохранён текст «Что тестировать».

> Откройте Matori без сохранённой сессии. После фирменного стартового экрана сразу должна появиться форма входа. Войдите в аккаунт, закройте приложение и запустите снова. При действующей сессии должна открыться главная вашего профиля без повторного ввода пароля.
>
> При слабой сети проверьте, что при восстановлении сессии доступен «Таймер без входа». Если Matori не смогла открыть профиль, восстановите сеть и нажмите «Повторить».
>
> В режиме спортсмена проверьте «Прогресс» → «Шаги и дистанция» и открытие доступных видео в «Материалах».

## Push в TestFlight

Для `ru.iborcuha.app` используется отдельный APNs-ключ с доступом только к этому topic в окружении Production. Закрытый ключ установлен на VDS в `/etc/iborcuha/apns/` с владельцем `root:iborcuha` и правами `0640`. Параметры `APNS_KEY_PATH`, `APNS_KEY_ID`, `APNS_TEAM_ID` и `APNS_TOPIC` подключены через `/etc/iborcuha/server.env`.

После обновления конфигурации API и обработчик активны. Проверены чтение ключа и подпись ES256 от имени обработчика, а также TLS и HTTP/2 от VDS до `api.push.apple.com`. Проверка уведомления на iPhone требует токена от установленной сборки TestFlight. Для отправки в Sandbox потребуется отдельный ключ. [Аутентификация APNs](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns)
