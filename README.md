# Домашнее задание «Репликация и масштабирование. Часть 2»
Автор: Соснин Александр

## Задание 1. Преимущества масштабирования

### Активный master + пассивный репликационный slave
- **Отказоустойчивость / HA.** Пассивная реплика хранит полную копию данных. При отказе мастера её можно повысить до master (failover) — простой минимален.
- **Обслуживание без нагрузки на мастер.** Бэкапы, тяжёлая аналитика, проверки целостности выполняются на реплике, не затрагивая продуктивный мастер.
- **Простота и предсказуемость.** Одна точка записи, нет конфликтов репликации; пассивный slave не обслуживает клиентские запросы, поэтому его нагрузка предсказуема.
- **Быстрое восстановление.** Реплика «прогрета» (hot standby): переключение быстрее, чем восстановление из холодного бэкапа.

### Master + несколько slave
- **Масштабирование чтения.** SELECT распределяются по многим репликам → почти линейный рост пропускной способности чтения.
- **Отказоустойчивость.** Несколько полных копий; любая реплика может стать мастером.
- **Географическое распределение.** Реплики ближе к пользователям → ниже задержки чтения.
- **Изоляция нагрузок.** Отдельная реплика под отчёты/аналитику/бэкапы не мешает продуктиву.
- **Экономика (scaling out).** Несколько недорогих серверов вместо одного непропорционально дорогого мощного.
- **Ограничения.** Запись остаётся на одном мастере; асинхронная репликация допускает временный лаг между узлами.

## Задание 2. План горизонтального и вертикального шардинга

### Исходная схема (3 таблицы)
- users(id, username, email, password_hash, bio, settings)
- books(id, title, author, category_id, year, store_id)
- stores(id, name, city, address)

### Вертикальный шардинг — users (деление по столбцам)
- **USERS_PROFILE:** users_profile(id, username, email) — часто читаемые «лёгкие» поля.
- **USERS_PRIVATE:** users_private(id, password_hash, bio, settings) — редкие, объёмные и чувствительные поля.
- Связь по id; сборка полного профиля — на уровне приложения/координатора.
- Выигрыш: уже строки и индексы, изоляция чувствительных данных, разные политики доступа и бэкапов для «публичной» и «приватной» частей.

### Горизонтальный шардинг — books (деление по строкам)
- Ключ шардирования: **category_id**.
- **SHARD1:** category_id 1–3; **SHARD2:** 4–6; **SHARD3:** 7+.
- На каждом шарде: CHECK-ограничение своего диапазона + индекс по category_id; маршрутизация INSERT — правилами на координаторе.
- Выигрыш: меньше строк и индекс на узел, параллельная обработка запросов, точечный доступ сразу к нужному шарду по ключу.

### stores — не шардим
- Маленькая справочная таблица → целиком на **MASTER**; при необходимости реплицируется на шарды для локальных JOIN. Шардинг справочников не даёт выигрыша, но усложняет JOIN.

### Режимы работы серверов
- **MASTER (coordinator):** read-write; владеет stores; содержит FDW foreign-tables + view books + rules маршрутизации INSERT; единая точка входа для записи.
- **SHARD1..3:** read-write локально, но принимают только свой диапазон (CHECK); запись приходит через master; могут иметь собственные read-only реплики для масштабирования чтения.
- **USERS_PROFILE / USERS_PRIVATE:** read-write для своей части столбцов; объединение по id на приложении.
- **PASSIVE SLAVE мастера:** read-only hot standby для failover (схема из ч.1); опционально read-only реплики шардов.

### Блок-схема
```mermaid
flowchart TD
  App[Приложение] --> M[MASTER coordinator<br/>RW: stores, view books, rules]
  M --> S1[SHARD1<br/>books cat 1-3]
  M --> S2[SHARD2<br/>books cat 4-6]
  M --> S3[SHARD3<br/>books cat 7+]
  M --> UP[USERS_PROFILE<br/>users_profile]
  M --> UV[USERS_PRIVATE<br/>users_private]
  M -.-> PS[PASSIVE SLAVE<br/>RO hot standby / failover]
  S1 -.-> R1[RO replica shard1]
  S2 -.-> R2[RO replica shard2]
  S3 -.-> R3[RO replica shard3]
```

Текстовый вариант:
```
                 ┌────────────┐
                 │ Приложение │
                 └─────┬──────┘
                       ▼
        ┌──────────────────────────────┐
        │ MASTER (coordinator, RW)     │
        │ stores; view books; rules    │
        └──┬───────┬───────┬───────┬───┘
           ▼       ▼       ▼       ▼
        SHARD1  SHARD2  SHARD3  USERS_PROFILE / USERS_PRIVATE
        cat1-3  cat4-6  cat7+   (вертикальный шардинг users)
           │       │       │
           ▼       ▼       ▼
        RO-repl RO-repl RO-repl      MASTER -.-> PASSIVE SLAVE (RO, failover)
```

## Задание 3* (выполнено): шардинг в Docker (PostgreSQL + postgres_fdw)
Реализованы выбранные в задании 2 методы: горизонтальный шардинг books (3 шарда по category_id) и вертикальный шардинг users (profile/private на отдельных узлах); stores — целиком на master.
Конфигурация: sharding/docker-compose.yml (6 сервисов: pg_master, pg_shard1..3, pg_users_profile, pg_users_private; сеть sharding) и sharding/conf/*/*.sql (master: FDW+foreign tables+view books+rules+stores+users foreign+view users_full; шарды: CHECK+индекс; users: свои столбцы).
Запуск: cd sharding && docker-compose up -d.
### Доказательства (транскрипт)
```
===== 1. docker-compose ps =====
NAME               IMAGE         COMMAND                  SERVICE            CREATED         STATUS         PORTS
pg_master          postgres:16   "docker-entrypoint.s…"   pg_master          9 minutes ago   Up 9 minutes   0.0.0.0:55432->5432/tcp, [::]:55432->5432/tcp
pg_shard1          postgres:16   "docker-entrypoint.s…"   pg_shard1          9 minutes ago   Up 9 minutes   0.0.0.0:55433->5432/tcp, [::]:55433->5432/tcp
pg_shard2          postgres:16   "docker-entrypoint.s…"   pg_shard2          9 minutes ago   Up 9 minutes   0.0.0.0:55434->5432/tcp, [::]:55434->5432/tcp
pg_shard3          postgres:16   "docker-entrypoint.s…"   pg_shard3          9 minutes ago   Up 9 minutes   0.0.0.0:55435->5432/tcp, [::]:55435->5432/tcp
pg_users_private   postgres:16   "docker-entrypoint.s…"   pg_users_private   9 minutes ago   Up 9 minutes   0.0.0.0:55437->5432/tcp, [::]:55437->5432/tcp
pg_users_profile   postgres:16   "docker-entrypoint.s…"   pg_users_profile   9 minutes ago   Up 9 minutes   0.0.0.0:55436->5432/tcp, [::]:55436->5432/tcp

===== 2. horizontal: books per shard =====
 id | category_id | title 
----+-------------+-------
  1 |           1 | book1
  2 |           2 | book2
  4 |           2 | book4
  8 |           2 | book8
  9 |           1 | book9
(5 rows)

 id | category_id | title 
----+-------------+-------
  3 |           5 | book3
  6 |           5 | book6
(2 rows)

 id | category_id | title  
----+-------------+--------
  5 |           7 | book5
  7 |           9 | book7
 10 |           8 | book10
(3 rows)


===== 3. vertical: users_full join across nodes =====
 id | username |       email       | password_hash | bio  | settings 
----+----------+-------------------+---------------+------+----------
  1 | igor     | igor@example.com  | hash1         | bio1 | set1
  2 | masha    | masha@example.com | hash2         | bio2 | set2
(2 rows)


===== 4. users_profile node =====
 id | username |       email       
----+----------+-------------------
  1 | igor     | igor@example.com
  2 | masha    | masha@example.com
(2 rows)


===== 5. users_private node =====
 id | password_hash 
----+---------------
  1 | hash1
  2 | hash2
(2 rows)


===== 6. stores on master =====
 id |  name  |  city  |   address   
----+--------+--------+-------------
  1 | Store1 | Tyumen | Lenina 1
  2 | Store2 | Moscow | Tverskaya 2
(2 rows)


===== 7. CHECK enforcement (expect error) =====
ERROR:  new row for relation "books" violates check constraint "category_id_check"
DETAIL:  Failing row contains (99, 7, X, wrong, 2000).
```
### Выводы
Горизонтальный шардинг: 10 книг распределились 5/2/3 по диапазонам category_id. Вертикальный: users_full собирает данные с двух узлов по id. Stores на master. CHECK на шарде отклоняет чужой диапазон (ERROR). Маршрутизация INSERT — правилами на master-координаторе.
