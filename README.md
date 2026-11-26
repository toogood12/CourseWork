# База даних обліку будівельних матеріалів

Курсова робота з дисципліни «Бази даних», варіант 166.
Матеріали, постачальники, партії, надходження, використання та залишки.

Основна реалізація — PostgreSQL (схема `bm`): таблиці, обмеження, функції, процедури, тригери,
представлення, ролі. Python-застосунок (psycopg 3, Flask) розгортає базу, виконує перевірки
та надає веб-інтерфейс.

## Вимоги

| Компонент | Версія |
|---|---|
| PostgreSQL (сервер, `pg_dump`, `pg_restore`) | 14 і новіше (перевірено на 17.12) |
| Python | 3.10 і новіше |
| Бібліотеки Python | `requirements.txt` |
| Розширення PostgreSQL | не потрібні |

## Запуск (Windows, PowerShell)

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
copy .env.example .env
```

У файлі `.env` вказати пароль користувача `postgres` (`PGPASSWORD`) і каталог `bin` PostgreSQL (`PG_BIN`).

```powershell
python manage.py deploy
python manage.py tests
python manage.py web
```

Веб-інтерфейс: http://127.0.0.1:5000

## Команди

| Команда | Призначення |
|---|---|
| `python manage.py deploy [--recreate]` | створення БД і виконання `sql/01`–`06` |
| `python manage.py tests` | перевірки `sql/09_tests.sql` |
| `python manage.py queries [Q01 …]` | запити `sql/07_queries.sql` |
| `python manage.py dml` | операції зміни даних `sql/08_dml.sql` (з ROLLBACK) |
| `python manage.py perf [--plans]` | EXPLAIN ANALYZE до і після індексів, `sql/10_performance.sql` |
| `python manage.py concurrency` | два одночасні сеанси, блокування рядка партії |
| `python manage.py backup` | `pg_dump` → `pg_restore` в окрему БД і звірка |
| `python manage.py web` | веб-інтерфейс |
| `python manage.py all` | усе по черзі |

Без Python: виконати `sql/01_schema.sql` … `sql/06_data.sql` по черзі в psql або pgAdmin
у базі `building_materials`, далі `sql/09_tests.sql`.

## Структура

```
sql/        SQL-скрипти: структура, логіка, дані, запити, зміни, тести, продуктивність
bm/         Python-пакет: розгортання, перевірки, дослідження, веб-інтерфейс
manage.py   точка входу
```

## Очікувані результати

* `deploy`: 12 таблиць, 4 представлення, 4 функції, 2 процедури, 7 тригерів;
  22 матеріали, 19 накладних, 40 партій, 101 запис використання.
* `tests`: «Пройдено: 23 з 23» (на початкових даних, одразу після `deploy`).
* `backup`: усі показники «збігається», перевірки на відновленій базі 23 з 23.

Параметри підключення зберігаються лише у файлі `.env`, який не входить до репозиторію.
