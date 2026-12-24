-- Практическая работа 6, часть 4. Партиционированная копия booking по месяцам.
-- Запуск (из папки lab4):
--   docker compose cp ../lab6/scripts/04_partitioning.sql db:/tmp/04_partitioning.sql
--   docker compose exec db psql -U app -d coworking -f /tmp/04_partitioning.sql

DROP TABLE IF EXISTS booking_part CASCADE;

CREATE TABLE booking_part (
  booking_id BIGINT NOT NULL,
  user_id    BIGINT NOT NULL,
  room_id    BIGINT NOT NULL,
  time_range TSTZRANGE NOT NULL,
  status     TEXT NOT NULL CHECK (status IN ('active','cancelled','completed','no_show')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  start_at   TIMESTAMPTZ NOT NULL,
  CHECK (lower(time_range) < upper(time_range)),
  PRIMARY KEY (booking_id, start_at)
) PARTITION BY RANGE (start_at);

-- 24 помесячные партиции: 2025-01 .. 2026-12
DO $$
DECLARE
  m date := date '2025-01-01';
BEGIN
  WHILE m < date '2027-01-01' LOOP
    EXECUTE format(
      'CREATE TABLE booking_part_%s PARTITION OF booking_part FOR VALUES FROM (%L::timestamptz) TO (%L::timestamptz)',
      to_char(m, 'YYYY_MM'),
      to_char(m, 'YYYY-MM-DD') || ' 00:00:00+00',
      to_char(m + interval '1 month', 'YYYY-MM-DD') || ' 00:00:00+00'
    );
    m := (m + interval '1 month')::date;
  END LOOP;
END $$;

-- Переносим данные из booking
INSERT INTO booking_part (booking_id, user_id, room_id, time_range, status, created_at, start_at)
SELECT booking_id, user_id, room_id, time_range, status, created_at, lower(time_range)
FROM booking;

ANALYZE booking_part;

-- Локальные индексы (для партиционированной таблицы создадутся на каждой партиции)
CREATE INDEX IF NOT EXISTS idx_booking_part_status_start
  ON booking_part (status, start_at);

CREATE INDEX IF NOT EXISTS idx_booking_part_timerange_gist
  ON booking_part USING gist (time_range);

ANALYZE booking_part;

-- Демонстрация pruning: фильтр по ключу партиционирования start_at
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM booking_part
WHERE start_at >= '2026-03-01 00:00:00+00'
  AND start_at <  '2026-04-01 00:00:00+00'
  AND status = 'cancelled';

-- Комбинированный запрос: pruning + пересечение по time_range
EXPLAIN (ANALYZE, BUFFERS)
SELECT booking_id, room_id, status
FROM booking_part
WHERE start_at >= '2026-03-01 00:00:00+00'
  AND start_at <  '2026-04-01 00:00:00+00'
  AND time_range && tstzrange('2026-03-01 00:00:00+00', '2026-03-08 00:00:00+00');