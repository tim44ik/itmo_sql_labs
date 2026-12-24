-- Практическая работа 6, часть 2. Замеры EXPLAIN (ANALYZE, BUFFERS).
-- Запуск (из папки lab4):
--   docker compose cp ../lab6/scripts/02_slow_queries.sql db:/tmp/02_slow_queries.sql
--   docker compose exec db psql -U app -d coworking -f /tmp/02_slow_queries.sql
-- Тот же файл используется и для «до», и для «после» индексов.

-- Запрос 1: поиск по периоду
EXPLAIN (ANALYZE, BUFFERS)
SELECT booking_id, room_id, time_range, status
FROM booking
WHERE time_range && tstzrange('2026-03-01 00:00+00', '2026-03-08 00:00+00');

-- Запрос 2: статус + период
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM booking
WHERE status = 'cancelled'
  AND time_range && tstzrange('2025-06-01 00:00+00', '2025-07-01 00:00+00');

-- Запрос 3: агрегат по помещению
EXPLAIN (ANALYZE, BUFFERS)
SELECT room_id, count(*) AS cnt
FROM booking
WHERE status = 'completed'
  AND time_range && tstzrange('2025-01-01 00:00+00', '2026-01-01 00:00+00')
GROUP BY room_id
ORDER BY cnt DESC
LIMIT 10;