# Развёртывание Matori

Поддерживаемая конфигурация включает Ubuntu 26.04, Node.js 22, PostgreSQL 16+ и nginx. Нативный API и административная панель используют один HTTPS-домен. База и Node слушают только loopback. Нужны DNS-записи домена, действующий TLS-сертификат и SMTP с TLS и разрешённым адресом отправителя для регистрации и сброса паролей. До настройки SMTP эти операции возвращают 503. APNs можно подключить позднее.

## Первичная настройка

Установите пакеты `nodejs npm postgresql postgresql-client nginx`. Закройте публичный доступ к стандартному сайту nginx, пока не установлен сертификат и не подготовлен конфиг. Создайте системного пользователя `iborcuha` без входа в систему, каталоги `/opt/iborcuha/releases`, `/etc/iborcuha` и `/var/backups/iborcuha`. Последний должен принадлежать сервисному пользователю и иметь права 0700.

Откройте `sudo -u postgres psql` и создайте базу с выделенной несуперпользовательской ролью. В конфигурации по умолчанию системный пользователь `iborcuha` подключается через Unix socket и аутентификацию peer. Подключение по TCP требует отдельного пароля PostgreSQL и соответствующего URL.

```sql
CREATE ROLE iborcuha LOGIN;
CREATE DATABASE iborcuha OWNER iborcuha;
REVOKE ALL ON DATABASE iborcuha FROM PUBLIC;
```

Скопируйте `server.env.example` в `/etc/iborcuha/server.env`. Файл должен принадлежать root и иметь права 0600. Замените примеры действующими значениями. Сгенерируйте ключ командой `openssl rand -hex 32` и храните его в резервной копии конфигурации. Специальные символы в паролях URL кодируйте percent-encoding. Если ключ APNs готов, разместите его в `/etc/iborcuha/AuthKey.p8` с правами 0640 и группой `iborcuha`.

## Выпуск

В новой директории релиза скопируйте содержимое `server/` без локальных настроек и зависимостей.

```sh
cd /opt/iborcuha/releases/RELEASE
npm ci
npm run build
npm prune --omit=dev
```

Установите systemd-файлы в `/etc/systemd/system`, а `backup.sh` установите с правами 0755 в `/opt/iborcuha/backup.sh`. Переключите симлинк `/opt/iborcuha/current` на релиз и примените миграции от сервисного пользователя. Systemd прочитает закрытый env-файл от имени root.

```sh
sudo systemctl daemon-reload
sudo systemd-run --wait --collect --pipe \
  -p User=iborcuha -p Group=iborcuha -p EnvironmentFile=/etc/iborcuha/server.env \
  -p WorkingDirectory=/opt/iborcuha/current \
  /usr/bin/node dist/src/cli.js migrate
sudo systemctl enable --now iborcuha-api.service iborcuha-worker.service iborcuha-backup.timer
sudo systemctl restart iborcuha-api.service iborcuha-worker.service
curl --fail http://127.0.0.1:3100/healthz
```

Получите сертификат для домена. Адаптируйте `iborcuha.nginx.conf` и установите его в `sites-enabled` после удаления стандартного сайта. Проверьте конфиг командой `nginx -t`, перезагрузите nginx и проверьте `https://<domain>/healthz`. Убедитесь в автоматическом продлении сертификата. До публикации проверьте доставку на реальный адрес, которым распоряжается владелец, и вход через приложение.

Обычный аккаунт получает доступ после подтверждения почты. Зарегистрируйте и подтвердите аккаунт владельца тем же способом, затем выдайте ему права командой ниже.

```sh
sudo systemd-run --wait --collect --pipe \
  -p User=iborcuha -p Group=iborcuha -p EnvironmentFile=/etc/iborcuha/server.env \
  -p WorkingDirectory=/opt/iborcuha/current \
  /usr/bin/node dist/src/cli.js grant-admin owner@example.org
```

Панель по адресу `https://<domain>/admin` показывает очередь доставки и журнал действий. Владелец может управлять пользователями, клубами и привязками тренеров. Логи сервисов доступны через `journalctl -u iborcuha-api -u iborcuha-worker`.

Страницы поддержки и конфиденциальности для карточки App Store доступны без входа. [Поддержка Matori](https://62.217.182.252/support) · [Конфиденциальность в Matori](https://62.217.182.252/privacy).

## Резервные копии и восстановление

Резервные копии в custom-формате создаются ежедневно в `/var/backups/iborcuha` и хранятся 14 дней. Скопируйте их в шифрованное внешнее хранилище вместе с защищённой резервной копией конфигурации. При подключении по TCP задайте `PGSERVICE` и `PGSERVICEFILE` в env-файле. Храните параметры libpq в отдельном защищённом файле, доступном системному пользователю. Проверьте таймер через `systemctl list-timers iborcuha-backup.timer`, выполните пробное резервное копирование через `systemctl start iborcuha-backup.service`.

Проверяйте восстановление в отдельную базу с выделенной ролью. Перед восстановлением остановите API и обработчик. Используйте `pg_restore --exit-on-error --no-owner --no-acl --dbname=iborcuha_restore <backup.dump>`, используя защищённые параметры подключения. Сверьте таблицу `schema_migrations`, число аккаунтов и итоговый баланс посещений с исходной системой. После восстановления боевой базы отзовите ранее выданные сеансы и одноразовые токены и не доставляйте старую очередь.

При обновлении сделайте копию базы, затем выполните миграции. Откат переключением симлинка подходит, когда старый код совместим со схемой. Если схема несовместима, используйте согласованную резервную копию и учитывайте записи, появившиеся после неё.
