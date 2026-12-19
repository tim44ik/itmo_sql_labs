# Практическая работа 5. Транзакции и конкурентный доступ

Запуск:

```bash
cd lab4
docker compoes up -d
docker compose cp ../lab5/scripts/anomalies.sql db:/tmp/anomalies.sql
docker compose exec db psql -U app -d coworking -f /tmp/anomalies.sql
docker compose exec db psql -U app -d coworking -c "SELECT booking_id, status FROM booking WHERE booking_id IN (9001, 9002);"
docker compose exec db psql -U app -d coworking
```

---

## Часть 1. Аномалии изоляции в двух сессиях

### Подготовка

Скрипт создаёт (идемпотентно):

| Объект | Значение |
|---|---|
| `app_user` 9001 | `concurrency-test@example.com`, role `guest` |
| `room` 9001 | code `CT-A`, `capacity = 10` |
| `room` 9002 | code `CT-B`, `capacity = 10` |
| `booking` 9001 | room 9001, `[2026-12-20 10:00, 12:00)`, `status = 'active'` |
| `booking` 9002 | room 9002, `[2026-12-20 10:00, 12:00)`, `status = 'active'` |

Для повторного воспроизведения части 1 — перезапустить скрипт.

---

### 1.1 Non-repeatable read

**Уровень:** `READ COMMITTED` — аномалия **воспроизводится**.

| Шаг | Сессия A | Сессия B |
|---|---|---|
| 1 | `BEGIN;`<br>`SET TRANSACTION ISOLATION LEVEL READ COMMITTED;` | |
| 2 | `SELECT status FROM booking WHERE booking_id = 9001;` → **active** | |
| 3 | | `BEGIN;`<br>`SET TRANSACTION ISOLATION LEVEL READ COMMITTED;` |
| 4 | | `UPDATE booking SET status = 'cancelled' WHERE booking_id = 9001;` |
| 5 | | `COMMIT;` |
| 6 | `SELECT status FROM booking WHERE booking_id = 9001;` → **cancelled** | |
| 7 | `COMMIT;` | |

**Результат:** внутри одной транзакции A одно и то же чтение вернуло разные значения.

**Почему:** в `READ COMMITTED` каждый `SELECT` видит снимок данных на момент **начала запроса**, а не транзакции. Коммит B между двумя чтениями A становится видимым.

**На каком уровне исчезает:** `REPEATABLE READ` и `SERIALIZABLE`. В PostgreSQL `REPEATABLE READ` использует снимок, зафиксированный на **первом запросе транзакции**, поэтому второе чтение вернёт `active`.

---

### 1.2 Phantom read

**Уровень:** `READ COMMITTED` — аномалия **воспроизводится**.

Сбрасываем изменения из прошлой части:
```sql
UPDATE booking 
SET status = 'active' 
WHERE room_id = 9001;
```

Сценарий: считаем активные брони помещения 9001, конкурент добавляет ещё одну не пересекающуюся по времени.

| Шаг | Сессия A | Сессия B |
|---|---|---|
| 1 | `BEGIN;`<br>`SET TRANSACTION ISOLATION LEVEL READ COMMITTED;` | |
| 2 | `SELECT count(*) FROM booking WHERE room_id = 9001 AND status = 'active';` → **1** | |
| 3 | | `BEGIN;`<br>`SET TRANSACTION ISOLATION LEVEL READ COMMITTED;` |
| 4 | | `INSERT INTO booking (user_id, room_id, time_range, status)`<br>`VALUES (9001, 9001,`<br>`        tstzrange('2026-12-20 14:00','2026-12-20 16:00'),`<br>`        'active');` |
| 5 | | `COMMIT;` |
| 6 | `SELECT count(*) FROM booking WHERE room_id = 9001 AND status = 'active';` → **2** | |
| 7 | `COMMIT;` | |

**Результат:** набор строк, удовлетворяющих `WHERE`, изменился между двумя одинаковыми запросами одной транзакции.

**На каком уровне исчезает:** `REPEATABLE READ` и `SERIALIZABLE`. В PostgreSQL `REPEATABLE READ` подавляет фантомы, потому что транзакция работает со снимком на первом запросе.

> **Примечание.** В стандарте SQL `REPEATABLE READ` формально **разрешает** фантомы, но PostgreSQL реализует его строже и фантомы подавляет. Это подтверждается экспериментом: при `REPEATABLE READ` шаг 6 вернёт **1**.

---

### 1.3 Lost update

**Уровень:** `READ COMMITTED` — аномалия **воспроизводится** при «прочитать → вычислить → записать».

Демонстрируем на `room.capacity` (два приложения одновременно «добавляют по одному месту»).

| Шаг | Сессия A | Сессия B |
|---|---|---|
| 1 | `BEGIN;`<br>`SET TRANSACTION ISOLATION LEVEL READ COMMITTED;` | |
| 2 | `SELECT capacity FROM room WHERE room_id = 9001;` → **10** | |
| 3 | | `BEGIN;`<br>`SET TRANSACTION ISOLATION LEVEL READ COMMITTED;` |
| 4 | | `SELECT capacity FROM room WHERE room_id = 9001;` → **10** |
| 5 | `UPDATE room SET capacity = 10 + 1 WHERE room_id = 9001;` | |
| 6 | `COMMIT;` | |
| 7 | | `UPDATE room SET capacity = 10 + 1 WHERE room_id = 9001;` |
| 8 | | `COMMIT;` |
| 9 | `SELECT capacity FROM room WHERE room_id = 9001;` → **11** | |

**Результат:** оба приложения «увидели» 10, но сохранилось только одно изменение. Ожидали 12 (два +1), получили 11. Один инкремент **потерян**.

**Почему:** `UPDATE` в `READ COMMITTED` после снятия блокировки перечитывает строку, но приложение уже вычислило результат от старого значения. Это lost update на уровне логики приложения.

**На каком уровне исчезает:** `REPEATABLE READ` и `SERIALIZABLE`. В PostgreSQL при попытке обновить строку, изменённую другой транзакцией после начала снимка, возникает ошибка:

```
ERROR: could not serialize access due to concurrent update
```

Приложение должно повторить транзакцию.

> **Важно.** `READ COMMITTED` **не гарантирует** отсутствие lost update. Предотвратить его можно более строгим уровнем, явной блокировкой (`SELECT ... FOR UPDATE`) или атомарным `UPDATE ... SET capacity = capacity + 1` (без предварительного чтения).

---

### Сводная таблица аномалий

| Аномалия | `READ COMMITTED` | `REPEATABLE READ` | `SERIALIZABLE` |
|---|---|---|---|
| Non-repeatable read | **воспроизводится** | исчезает | исчезает |
| Phantom read | **воспроизводится** | исчезает (в PG строже стандарта) | исчезает |
| Lost update | **воспроизводится** (на уровне логики) | исчезает (ошибка сериализации) | исчезает |

---

## Часть 2. Deadlock

### Подготовка

```bash
docker compose cp ../lab5/scripts/deadlock.sql db:/tmp/deadlock.sql
docker compose exec db psql -U app -d coworking -f /tmp/deadlock.sql
```

Скрипт приводит `booking` 9001 и 9002 к `status = 'active'`. Это нужно, чтобы после части 1 (где мы меняли статусы) данные были в исходном состоянии.

### Сценарий

Две транзакции обновляют **две брони в разном порядке**.

| Шаг | Сессия A | Сессия B |
|---|---|---|
| 1 | `BEGIN;` | `BEGIN;` |
| 2 | `UPDATE booking SET status = 'completed' WHERE booking_id = 9001;` | |
| 3 | | `UPDATE booking SET status = 'completed' WHERE booking_id = 9002;` |
| 4 | `UPDATE booking SET status = 'completed' WHERE booking_id = 9002;` → **ждёт** | |
| 5 | | `UPDATE booking SET status = 'completed' WHERE booking_id = 9001;` → **DEADLOCK** |

**Результат в сессии B:**

```
ERROR:  deadlock detected
DETAIL:  Process 2658 waits for ShareLock on transaction 770; blocked by process 7017.
Process 7017 waits for ShareLock on transaction 771; blocked by process 2658.
HINT:  See server log for query details.
CONTEXT:  while updating tuple (0,4) in relation "booking"
```

**Лог сервера** (фрагмент):

```
course_db  | 2026-12-24 16:13:37.742 UTC [2658] ERROR:  deadlock detected
course_db  | 2026-12-24 16:13:37.742 UTC [2658] DETAIL:  Process 2658 waits for ShareLock on transaction 770; blocked by process 7017.
course_db  |    Process 7017 waits for ShareLock on transaction 771; blocked by process 2658.
course_db  |    Process 2658: UPDATE booking SET status = 'completed' WHERE booking_id = 9001;
course_db  |    Process 7017: UPDATE booking SET status = 'completed' WHERE booking_id = 9002;
course_db  | 2026-12-24 16:13:37.742 UTC [2658] HINT:  See server log for query details.
course_db  | 2026-12-24 16:13:37.742 UTC [2658] CONTEXT:  while updating tuple (0,4) in relation "booking"
```

> `deadlock detected` — штатный механизм PostgreSQL: он обнаруживает цикл ожидания и принудительно откатывает одну из транзакций (жертву).

### Фикс

**1. Упорядочить захват блокировок.** Все транзакции обновляют строки в одном порядке (по возрастанию `booking_id`):

```sql
BEGIN;
UPDATE booking SET status = 'completed' WHERE booking_id = 9001;
UPDATE booking SET status = 'completed' WHERE booking_id = 9002;
COMMIT;
```

**2. Явная блокировка с сортировкой.** Захватить строки в детерминированном порядке:

```sql
BEGIN;
SELECT booking_id FROM booking
WHERE booking_id IN (9001, 9002)
ORDER BY booking_id
FOR UPDATE;

UPDATE booking SET status = 'completed' WHERE booking_id = 9001;
UPDATE booking SET status = 'completed' WHERE booking_id = 9002;
COMMIT;
```

---

## Часть 3. Защита от двойной брони

Задача: не допустить, чтобы два пользователя забронировали одно помещение на пересекающиеся интервалы.

Схема `booking` из `init.sql`:

```sql
CREATE TABLE booking (
  booking_id BIGSERIAL PRIMARY KEY,
  user_id    BIGINT NOT NULL REFERENCES app_user(user_id),
  room_id    BIGINT NOT NULL REFERENCES room(room_id),
  time_range TSTZRANGE NOT NULL,
  status     TEXT NOT NULL CHECK (status IN ('active','cancelled','completed','no_show')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (lower(time_range) < upper(time_range))
);
```

> Тестовые данные из `scripts/anomalies.sql`: бронь `9001` уже занимает `room_id = 9001`, `[2026-12-20 10:00, 12:00)`, `active`. Поэтому для демонстрации подходов ниже используется свободный интервал `[16:00, 18:00)`.

### Подход 1. `SELECT ... FOR UPDATE` + проверка пересечения

Выполняется в транзакции вручную (см. комментарии в `scripts/booking_protection.sql`, раздел «Вариант 1»).  
**Важно:** проверять этот подход нужно до создания `EXCLUDE` constraint, иначе пересекающаяся вставка упадёт по `booking_no_overlap` независимо от `FOR UPDATE`.

**Сессия A:**

```sql
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

-- 1. Блокируем помещение (сериализует бронирования для room_id)
SELECT room_id FROM room WHERE room_id = 9001 FOR UPDATE;

-- 2. Проверяем пересечение на свободном интервале [16:00, 18:00)
SELECT EXISTS (
  SELECT 1 FROM booking
  WHERE room_id = 9001
    AND status = 'active'
    AND time_range && tstzrange('2026-12-20 16:00', '2026-12-20 18:00')
) AS conflict;  -- false

-- 3. Вставляем бронь
INSERT INTO booking (user_id, room_id, time_range, status)
VALUES (9001, 9001, tstzrange('2026-12-20 16:00', '2026-12-20 18:00'), 'active');
```

**Сессия B (пока A не сделала COMMIT):**

```sql
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

-- Ждёт, пока A не освободит блокировку room 9001
SELECT room_id FROM room WHERE room_id = 9001 FOR UPDATE;

-- После COMMIT от A видит вставленную бронь A и получает conflict = true
SELECT EXISTS (
  SELECT 1 FROM booking
  WHERE room_id = 9001
    AND status = 'active'
    AND time_range && tstzrange('2026-12-20 17:00', '2026-12-20 19:00')
) AS conflict;  -- true → вставку не делаем
ROLLBACK;
```

**Сессия A:** `COMMIT;`

**Поведение при конкуренции:** сессия B ждёт блокировку строки `room` 9001 до завершения A, затем видит вставленную бронь и отклоняет свою.

**Плюсы:** явный контроль, гибкая бизнес-логика.
**Минусы:** пессимистичная блокировка снижает пропускную способность; нужно управлять порядком блокировок, чтобы избежать deadlock.

---

### Подход 2. `EXCLUDE` constraint

Выполняется один раз (`scripts/booking_protection.sql`, раздел «Вариант 2»):

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'booking_no_overlap'
      AND conrelid = 'booking'::regclass
  ) THEN
    ALTER TABLE booking
    ADD CONSTRAINT booking_no_overlap
    EXCLUDE USING gist (
      room_id    WITH =,
      time_range WITH &&
    )
    WHERE (status = 'active');
  END IF;
END $$;
```

Проверка, что ограничение создано:

```sql
\d booking
-- В индексах/ограничениях должно быть:
-- "booking_no_overlap" EXCLUDE USING gist (room_id WITH =, time_range WITH &&) WHERE (status = 'active'::text)
```

**Поведение при конкуренции:** сессия B при попытке вставить пересекающуюся активную бронь немедленно получает ошибку:

```
course_db  | 2026-12-24 16:27:24.552 UTC [7017] ERROR:  conflicting key value violates exclusion constraint "booking_no_overlap"
course_db  | 2026-12-24 16:27:24.552 UTC [7017] DETAIL:  Key (room_id, time_range)=(9001, ["2026-12-20 16:00:00+00","2026-12-20 18:00:00+00")) conflicts with existing key (room_id, time_range)=(9001, ["2026-12-20 16:00:00+00","2026-12-20 18:00:00+00")).
```

Отменённые/завершённые брони не мешают, потому что в ограничении стоит `WHERE (status = 'active')`.

**Плюсы:** защита на уровне БД; нет явных блокировок; высокая пропускная способность.
**Минусы:** ошибка только в момент вставки; нужно расширение `btree_gist`; сложнее добавить нестандартные правила.

---

### Сравнение подходов

| Критерий | `SELECT ... FOR UPDATE` | `EXCLUDE` constraint |
|---|---|---|
| **Уровень защиты** | Приложение + БД (блокировка строки) | Только БД (декларативно) |
| **Блокировки** | Пессимистичная блокировка строки помещения | Внутренние блокировки GiST-индекса, без явного `FOR UPDATE` |
| **Пропускная способность** | Ниже: бронирования одного помещения сериализуются | Выше: конфликтующие вставки не ждут, а сразу отклоняются |
| **Сложность кода** | Средняя: управление порядком блокировок, таймауты, deadlock | Низкая: обработка `23P01` |
| **Риск deadlock** | Есть при блокировке нескольких помещений в разном порядке | Практически отсутствует |
| **Гибкость правил** | Высокая | Ограничена условием `WHERE` |
| **Когда выбирать** | Сложная бизнес-логика, несколько ресурсов | Простое правило «одно помещение — один активный интервал» |

**Вывод для проекта:** для базового правила «не более одной активной брони на помещение в пересекающийся интервал» **предпочтителен `EXCLUDE` constraint** — проще, надёжнее, не требует ручного управления блокировками. `SELECT ... FOR UPDATE` остаётся для сценариев, где правило пересечения зависит от дополнительных условий, невыразимых в `WHERE` ограничения.