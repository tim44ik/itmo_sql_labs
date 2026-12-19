-- Практическая работа 5, часть 3.
-- Защита от двойной брони.
--
-- ВАРИАНТ 1 (SELECT ... FOR UPDATE) — выполнять вручную в транзакции:
--
-- BEGIN;
-- SELECT room_id FROM room WHERE room_id = 9001 FOR UPDATE;
-- SELECT EXISTS (
--   SELECT 1 FROM booking
--   WHERE room_id = 9001
--     AND status = 'active'
--     AND time_range && tstzrange('2026-12-20 10:00', '2026-12-20 12:00')
-- ) AS conflict;
-- -- если conflict = false:
-- INSERT INTO booking (user_id, room_id, time_range, status)
-- VALUES (9001, 9001, tstzrange('2026-12-20 10:00', '2026-12-20 12:00'), 'active');
-- COMMIT;
--
-- ВАРИАНТ 2 (EXCLUDE constraint) — выполнить один раз как миграцию.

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

-- При попытке вставить пересекающуюся активную бронь PostgreSQL вернёт:
--   ERROR: conflicting key value violates exclusion constraint "booking_no_overlap"
--   DETAIL: Key (room_id, time_range)=(9001, [...]) conflicts with existing key (9001, [...]).
--   SQLSTATE: 23P01 (exclusion_violation) — обрабатывать в приложении.