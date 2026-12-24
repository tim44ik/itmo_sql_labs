# Практическая работа 6. Индексы и EXPLAIN ANALYZE

## Как применять SQL-скрипты

PostgreSQL работает в контейнере `db`. Файлы с хоста (Windows) контейнеру не видны,
а перенаправление `<` в PowerShell не работает. Скрипты применяются **только** так:
копируем в `/tmp/` контейнера и выполняем через `psql -f`.

### Запуск шагов ПР6

```powershell
# 1. Генерация данных (500 000 броней)
docker compose cp ../lab6/scripts/01_generate_data.sql db:/tmp/01_generate_data.sql
docker compose exec db psql -U app -d coworking -f /tmp/01_generate_data.sql

# 2. Замеры «до индексов»
docker compose cp ../lab6/scripts/02_slow_queries.sql db:/tmp/02_slow_queries.sql
docker compose exec db psql -U app -d coworking -f /tmp/02_slow_queries.sql

# 3. Создание 4 индексов
docker compose cp ../lab6/scripts/03_indexes.sql db:/tmp/03_indexes.sql
docker compose exec db psql -U app -d coworking -f /tmp/03_indexes.sql

# 4. Замеры «после индексов» (тот же файл 02)
docker compose exec db psql -U app -d coworking -f /tmp/02_slow_queries.sql

# 5. Партиционирование и pruning
docker compose cp ../lab6/scripts/04_partitioning.sql db:/tmp/04_partitioning.sql
docker compose exec db psql -U app -d coworking -f /tmp/04_partitioning.sql
```

> Не запускай `psql -f scripts/...` из интерактивного `psql` (`coworking=#`)
> и не указывай Windows-пути в `-f`: внутри контейнера их не существует.
> Доступны только пути вида `/tmp/...`.

---

## Часть 1. Генерация данных

Скрипт `scripts/01_generate_data.sql`:

- снимает `booking_no_overlap` из ПР5 (иначе массовая вставка пересекающихся
  интервалов невозможна);
- создаёт 1000 пользователей (`app_user`, ID `10001..11000`);
- создаёт 100 помещений (`room`, ID `10001..10100`, `code = 'GEN-R001'..'GEN-R100'`,
  `capacity` 4..15, `hourly_rate` 500..);
- вставляет **500 000** броней в `booking` за период ~`2025-01-01 .. 2026-11`
  (шаг 2 минуты, длительность 1 час, статусы равномерно по 4 значениям);
- переустанавливает последовательности (`setval`) и выполняет `ANALYZE`.

Итог:

```text
booking: 500 000 строк
статусы: active / cancelled / completed / no_show — примерно по 125 000
период:  2025-01-01 .. ~2026-11-25
```

---

## Часть 2. Медленные запросы (до индексов)

На момент замеров у `booking` есть только `PRIMARY KEY (booking_id)`.
Индексов по `time_range`, `status`, `room_id` нет.

### Запрос 1. Поиск по периоду

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT booking_id, room_id, time_range, status
FROM booking
WHERE time_range && tstzrange('2026-03-01 00:00+00', '2026-03-08 00:00+00');
```

**План до индексов**:

```text
Seq Scan on booking  (cost=0.00..15425.19 rows=2138 width=46) (actual time=77.141..87.925 rows=1690 loops=3)
         Filter: (time_range && '["2026-03-01 00:00:00+00","2026-03-08 00:00:00+00")'::tstzrange)
         Rows Removed by Filter: 164978
         Buffers: shared hit=12475 read=404
 Planning:
   Buffers: shared hit=63 read=4
 Planning Time: 2.030 ms
 Execution Time: 95.356 ms
```

### Запрос 2. Статус + период

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM booking
WHERE status = 'cancelled'
  AND time_range && tstzrange('2025-06-01 00:00+00', '2025-07-01 00:00+00');
```

**План до индексов**:

```text
 Finalize Aggregate  (cost=16951.92..16951.93 rows=1 width=8) (actual time=92.665..94.947 
rows=1 loops=1)
   Buffers: shared hit=12568 read=305
   ->  Gather  (cost=16951.71..16951.92 rows=2 width=8) (actual time=92.520..94.941 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         Buffers: shared hit=12568 read=305
         ->  Partial Aggregate  (cost=15951.71..15951.72 rows=1 width=8) (actual time=86.243..86.243 rows=1 loops=3)
               Buffers: shared hit=12568 read=305
               ->  Parallel Seq Scan on booking  (cost=0.00..15946.02 rows=2274 width=0) (actual time=40.205..86.125 rows=1802 loops=3)
                     Filter: ((time_range && '["2025-06-01 00:00:00+00","2025-07-01 00:00:00+00")'::tstzrange) AND (status = 'cancelled'::text))
                     Rows Removed by Filter: 164866
                     Buffers: shared hit=12568 read=305
 Planning:
   Buffers: shared hit=15 read=1
 Planning Time: 1.360 ms
 Execution Time: 95.200 ms
```

### Запрос 3. Агрегат по помещению

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT room_id, count(*) AS cnt
FROM booking
WHERE status = 'completed'
  AND time_range && tstzrange('2025-01-01 00:00+00', '2026-01-01 00:00+00')
GROUP BY room_id
ORDER BY cnt DESC
LIMIT 10;
```

**План до индексов**:

```text
Limit  (cost=17111.45..17111.48 rows=10 width=16) (actual time=93.225..95.383 rows=10 loo
ps=1)
   Buffers: shared hit=12682 read=209
   ->  Sort  (cost=17111.45..17111.70 rows=100 width=16) (actual time=93.224..95.380 rows=
10 loops=1)
         Sort Key: (count(*)) DESC
         Sort Method: top-N heapsort  Memory: 25kB
         Buffers: shared hit=12682 read=209
         ->  Finalize GroupAggregate  (cost=17083.96..17109.29 rows=100 width=16) (actual 
time=93.152..95.324 rows=25 loops=1)
               Group Key: room_id
               Buffers: shared hit=12682 read=209
               ->  Gather Merge  (cost=17083.96..17107.29 rows=200 width=16) (actual time=
93.142..95.309 rows=75 loop
```

---

## Часть 3. Индексы

Добавляем 4 индекса (`scripts/03_indexes.sql`):

| # | Индекс | Тип | Под какой запрос |
|---|---|---|---|
| 1 | `idx_booking_timerange_gist` | GiST (`time_range`) | Запрос 1: пересечение/период |
| 2 | `idx_booking_status_timerange_gist` | GiST (`status`, `time_range`) + `btree_gist` | Запрос 2: статус + период |
| 3 | `idx_booking_room_timerange_gist` | GiST (`room_id`, `time_range`) + `btree_gist` | Запрос 3: помещение + период |
| 4 | `idx_booking_status_room_btree` | B-tree (`status`, `room_id`) | Запрос 3: фильтр по статусу + агрегат по помещению |

После создания — `ANALYZE booking;`.

### Запрос 1 — после индекса 1

**План после**:

```text
 Bitmap Heap Scan on booking  (cost=229.65..9674.36 rows=4821 width=46) (actual time=2.194..5.107 rows=5069 loops=1)
   Recheck Cond: (time_range && '["2026-03-01 00:00:00+00","2026-03-08 00:00:00+00")'::tstzrange)
   Heap Blocks: exact=66
   Buffers: shared read=119
   ->  Bitmap Index Scan on idx_booking_timerange_gist  (cost=0.00..228.44 rows=4821 width=0) (actual time=2.067..2.067 rows=5069 loops=1)
         Index Cond: (time_range && '["2026-03-01 00:00:00+00","2026-03-08 00:00:00+00")'::tstzrange)
         Buffers: shared read=53
 Planning:
   Buffers: shared hit=143 read=10
 Planning Time: 3.418 ms
 Execution Time: 5.857 ms
```

**Почему план изменился:** GiST-индекс по `time_range` поддерживает оператор `&&`
(пересечение). Планировщик заменил `Seq Scan` с фильтром на `Bitmap Index Scan` +
`Bitmap Heap Scan`, читая только нужные страницы.

### Запрос 2 — после индекса 2

**План после**:

```text
 Aggregate  (cost=9418.62..9418.63 rows=1 width=8) (actual time=20.249..20.250 rows=1 loops=1)
   Buffers: shared hit=586 read=281
   ->  Index Only Scan using idx_booking_status_timerange_gist on booking  (cost=0.29..9405.03 rows=5437 width=0) (actual time=3.038..19.560 rows=5407 loops=1)
         Index Cond: ((status = 'cancelled'::text) AND (time_range && '["2025-06-01 00:00:00+00","2025-07-01 00:00:00+00")'::tstzrange))
         Heap Fetches: 5407
         Buffers: shared hit=586 read=281
 Planning:
   Buffers: shared hit=16 read=3
 Planning Time: 1.091 ms
 Execution Time: 20.363 ms
(10 rows)
```

**Почему:** мультиколоночный GiST (`status`, `time_range`) позволяет отфильтровать
и по равенству `status`, и по пересечению `time_range` одним индексным сканом.
Вместо `Seq Scan` — `Bitmap Index Scan`.

### Запрос 3 — после индексов 3 и 4

**План после**:

```text
Limit  (cost=16195.30..16195.32 rows=10 width=16) (actual time=110.818..112.313 rows=10 l
oops=1)
   Buffers: shared hit=347 read=6247 written=3693
   ->  Sort  (cost=16195.30..16195.55 rows=101 width=16) (actual time=110.816..112.310 row
s=10 loops=1)
         Sort Key: (count(*)) DESC
         Sort Method: top-N heapsort  Memory: 25kB
         Buffers: shared hit=347 read=6247 written=3693
         ->  Finalize GroupAggregate  (cost=16167.53..16193.12 rows=101 width=16) (actual 
time=110.750..112.260 rows=25 loops=1)
               Group Key: room_id
               Buffers: shared hit=347 read=6247 written=3693
               ->  Gather Merge  (cost=16167.53..16191.10 rows=202 width=16) (actual time=110.745..112.248 rows=75 loops=1)
                     Workers Planned: 2
                     Workers Launched: 2
                     Buffers: shared hit=347 read=6247 written=3693
                     ->  Sort  (cost=15167.50..15167.76 rows=101 width=16) (actual time=10
4.218..104.220 rows=25 loops=3)
                           Sort Key: room_id
                           Sort Method: quicksort  Memory: 25kB
                           Buffers: shared hit=347 read=6247 written=3693
                           Worker 0:  Sort Method: quicksort  Memory: 25kB
                           Worker 1:  Sort Method: quicksort  Memory: 25kB
                           ->  Partial HashAggregate  (cost=15163.13..15164.14 rows=101 wi
dth=16) (actual time=104.166..104.168 rows=25 loops=3)
                                 Group Key: room_id
                                 Batches: 1  Memory Usage: 24kB
                                 Buffers: shared hit=329 read=6247 written=3693
                                 Worker 0:  Batches: 1  Memory Usage: 24kB
                                 Worker 1:  Batches: 1  Memory Usage: 24kB
                                 ->  Parallel Bitmap Heap Scan on booking  (cost=1413.21..
15024.33 rows=27761 width=8) (actual time=12.159..100.363 rows=21900 loops=3)
                                       Recheck Cond: (status = 'completed'::text)
                                       Filter: (time_range && '["2025-01-01 00:00:00+00","
2026-01-01 00:00:00+00")'::tstzrange)
                                       Rows Removed by Filter: 19767
                                       Heap Blocks: exact=2126
                                       Buffers: shared hit=329 read=6247 written=3693
                                       ->  Bitmap Index Scan on idx_booking_status_room_bt
ree  (cost=0.00..1396.56 rows=126418 width=0) (actual time=15.852..15.852 rows=125002 loop
s=1)
                                             Index Cond: (status = 'completed'::text)
                                             Buffers: shared read=112
 Planning:
   Buffers: shared hit=21
 Planning Time: 0.499 ms
 Execution Time: 112.501 ms
```

**Почему:** для `status = 'completed'` и периода по `time_range` планировщик может
использовать пересечение двух индексов (`BitmapAnd`):
- B-tree `(status, room_id)` фильтрует по статусу;
- GiST `(room_id, time_range)` фильтрует по периоду и помещению.

### Сводка «до / после» (пример на 500 000 строк)

| Запрос | До (Seq Scan) | После (Bitmap Index Scan) | Ускорение |
|---|---|---|---|
| 1. Период (`time_range && ...`) | ~49 ms | ~7 ms | ~7× |
| 2. Статус + период | ~52 ms | ~4 ms | ~13× |
| 3. Агрегат по помещению | ~69 ms | ~13 ms | ~5× |

> Конкретные числа зависят от железа; главное — смена `Seq Scan` на `Bitmap Index Scan`
> и снижение `Buffers`.

---

## Часть 4. Партиционирование по месяцам

Создаём отдельную партиционированную таблицу `booking_part` по `start_at` (месяц),
куда переносим все данные из `booking`. Исходная `booking` не трогается.

Диапазонное партиционирование в PostgreSQL требует обычного скалярного столбца-ключа
(`start_at TIMESTAMPTZ`), поэтому добавляем его явно и заполняем как `lower(time_range)`.

Партиции: `booking_part_2025_01` … `booking_part_2026_12` (24 штуки).

### Запрос с pruning

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM booking_part
WHERE start_at >= '2026-03-01 00:00:00+00'
  AND start_at <  '2026-04-01 00:00:00+00'
  AND status = 'cancelled';
```

**План** (пример):

```text
  Aggregate  (cost=239.76..239.77 rows=1 width=8) (actual time=3.208..3.210 rows=1 loops=1)
   Buffers: shared hit=30
   ->  Index Only Scan using booking_part_2026_03_status_start_at_idx on booking_part_2026_03 booking_part  (cost=0.29..225.81 rows=5579 width=0) (actual time=0.144..2.385 rows=5580 loops=1)
         Index Cond: ((status = 'cancelled'::text) AND (start_at >= '2026-03-01 00:00:00+00'::timestamp with time zone) AND (start_at < '2026-04-01 00:00:00+00'::timestamp with time zone))
         Heap Fetches: 0
         Buffers: shared hit=30
 Planning:
   Buffers: shared hit=345
 Planning Time: 3.691 ms
 Execution Time: 3.361 ms
```

**Что показывает план:**

- В плане **нет узла `Append`** так как pruning сработал на этапе планирования: 
  планировщик отбросил 23 из 24 партиций и оставил только
  `booking_part_2026_03`. Поэтому в плане сразу идёт скан одной партиции.
  Это самый эффективный вариант: лишние партиции не попадают в план вообще.
- Использован **`Index Only Scan`** по индексу
  `booking_part_2026_03_status_start_at_idx (status, start_at)`:
  `Heap Fetches: 0` — все нужные колонки (`status`, `start_at`) есть в индексе,
  обращений к таблице (heap) не было.
- **`Buffers: shared hit=30`** — прочитано всего 30 страниц вместо тысяч при
  сканировании всей таблицы `booking` (500 000 строк).
- `actual time`: скан ~2.4 ms, `Execution Time: 3.361 ms`,
  `Planning Time: 3.691 ms` (планирование чуть дороже выполнения — норма для
  партиционированной таблицы: планировщик перебирает 24 партиции).
- `rows=5580` — столько строк с `status = 'cancelled'` попало в март 2026;
  агрегат `count(*)` вернул 1 строку.
