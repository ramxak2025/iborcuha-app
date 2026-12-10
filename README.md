# Matori

Matori — нативное приложение для iPhone с iOS 18 и новее. Тренеры ведут группы, расписание, посещаемость и ручной учёт оплат. Спортсмены подключаются к тренерам по приглашению, отмечаются на занятии по QR, просматривают материалы и ведут историю веса, поясов и достижений. Объявления адресуются группам. Раздел турниров пока служит заглушкой.

Таймер раундов открывается с главной спортсмена и тренера. На экране входа доступен «Таймер без входа». Подготовка, работа, отдых и число раундов настраиваются на iPhone. Сохранённые программы и активный отсчёт работают локально. Сигналы при блокировке включаются в настройках таймера с разрешения пользователя.

В «Прогрессе» спортсмен может подключить Apple «Здоровье», чтобы видеть шаги и дистанцию ходьбы и бега за сегодня и шесть предыдущих дней. Показатели обрабатываются на iPhone. В «Материалах» обе роли могут искать видео и переходить от раздела к конкретной технике. Аудиторию каждого видео определяет тренер.

До ребрендинга приложение называлось iBorcuha. Схема сборки Xcode, идентификатор `ru.iborcuha.app` и ссылки `iborcuha://` относятся к той же установке. Действующие аккаунты подходят для входа в Matori.

Сервер использует Node.js 22, Fastify и PostgreSQL. Веб-панель владельца поддерживает управление клубами. Сервер и панель новой версии размещаются на Beget; автоматические сборки устаревшей интеграции Vercel отключены. Мобильное приложение написано на Swift, без React Native и Flutter.

## Запуск локально

1. Установите Xcode с iOS Simulator, XcodeGen, Node.js 22+ и PostgreSQL 16+.
2. Создайте отдельную локальную базу для разработки. Пример с Docker:

   ~~~sh
   docker run --rm --name iborcuha-dev-db -p 127.0.0.1:5432:5432 \
     -e POSTGRES_USER=iborcuha -e POSTGRES_PASSWORD=local-dev \
     -e POSTGRES_DB=iborcuha_dev -d postgres:16
   ~~~

3. Из каталога `server/` установите зависимости, примените миграции и запустите API.

   ~~~sh
   export NODE_ENV=development HOST=127.0.0.1 PORT=3100
   export DATABASE_URL=postgresql://iborcuha:local-dev@127.0.0.1:5432/iborcuha_dev
   export PUBLIC_ORIGIN=http://localhost:3100
   export APP_SECRET="$(openssl rand -hex 32)"
   export DEV_MAIL_DIRECTORY="$(mktemp -d)"
   npm ci
   npm run build
   npm run migrate
   npm run worker &
   npm start
   ~~~

   Локальный обработчик сохраняет тестовые письма в `DEV_MAIL_DIRECTORY`. Откройте ссылку из такого письма в браузере симулятора или передайте её приложению через `iborcuha://`. Для подтверждения на другом устройстве понадобится пароль, введённый при регистрации.

4. Из корня репозитория сгенерируйте проект и откройте его в Xcode.

   ~~~sh
   xcodegen generate --spec ios/project.yml
   open ios/iBorcuha.xcodeproj
   ~~~

   Схема `iBorcuha` в Debug обращается к `http://localhost:3100/api/v1`. Для командной сборки с рабочим Keychain следуйте [инструкции подписи](docs/NATIVE_BUILD.md).

## Проверки

- `swift test --package-path ios/Packages/BorcuhaCore` проверяет клиент API, восстановление сессии, фазы таймера, календарные дни активности и каталог материалов.
- `npm test` из `server/` запускает серверные проверки на PostgreSQL. Задайте `TEST_DATABASE_URL` с именем отдельной базы, оканчивающимся на `_test`. Проверки создают и удаляют собственную временную схему. Для релиза Matori успешно прошли все 12 проверок TAP.
- [GitHub Actions](.github/workflows/ci.yml) запускает проверки API на PostgreSQL, тесты Swift Core и сборку приложения для iOS Simulator.

## Развёртывание

На VDS работают API, панель владельца и публичная справка Matori. Сборка 1.0 (6) доступна во внутренней группе TestFlight. Для первой публичной версии в App Store Connect выбрана сборка 1.0 (3). [TestFlight](docs/TESTFLIGHT.md) · [Поддержка](https://62.217.182.252/support) · [Конфиденциальность](https://62.217.182.252/privacy) · [Состояние сервиса](https://62.217.182.252/healthz)

Письма отправляются через `hello@iborcuha.ru`. Профиль сборки TestFlight включает Push Notifications и HealthKit. На VDS настроен ключ APNs Production. Проверка доставки уведомления на физический iPhone ещё предстоит. [Настройка почты](docs/MAIL_SETUP.md) · [Результаты проверок](docs/VERIFICATION.md)

- [Развёртывание, PostgreSQL и резервные копии](deploy/README.md)
- [Настройка и тестирование API](server/README.md)
- [Временный HTTPS на VDS](docs/INFRASTRUCTURE.md)
- [Сборка и подпись iOS](docs/NATIVE_BUILD.md)
- [Архитектура и API](docs/ARCHITECTURE.md)
