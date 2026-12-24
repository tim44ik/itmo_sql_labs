-- Практическая работа 6, часть 3. Создание 4 индексов.
-- Запуск (из папки lab4):
--   docker compose cp ../lab6/scripts/03_indexes.sql db:/tmp/03_indexes.sql
--   docker compose exec db psql -U app -d coworking -f /tmp/03_indexes.sql

CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. GiST по time_range — под запрос 1
CREATE INDEX IF NOT EXISTS idx_booking_timerange_gist
  ON booking USING gist (time_range);

-- 2. GiST (status, time_range) — под запрос 2
CREATE INDEX IF NOT EXISTS idx_booking_status_timerange_gist
  ON booking USING gist (status, time_range);

-- 3. GiST (room_id, time_range) — под запрос 3
CREATE INDEX IF NOT EXISTS idx_booking_room_timerange_gist
  ON booking USING gist (room_id, time_range);

-- 4. B-tree (status, room_id) — под агрегат по помещению со статусом
CREATE INDEX IF NOT EXISTS idx_booking_status_room_btree
  ON booking (status, room_id);

ANALYZE booking;

-- После этого повтори 02_slow_queries.sql и зафиксируй планы «после».