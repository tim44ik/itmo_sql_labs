-- Практическая работа 5, часть 2.
-- Сброс статусов броней 9001 и 9002 в 'active' для сценария deadlock.
-- Предполагает, что anomalies.sql уже выполнялся.
-- Запуск: psql -U app -d coworking -f scripts/deadlock.sql

-- Убедиться, что обе брони существуют и активны
UPDATE booking
SET status = 'active'
WHERE booking_id IN (9001, 9002);

-- Далее — вручную в двух сессиях psql:
--
-- Сессия A:                                | Сессия B:
-- BEGIN;                                   | BEGIN;
-- UPDATE booking                           |
--   SET status = 'completed'               |
--   WHERE booking_id = 9001;               |
--                                          | UPDATE booking
--                                          |   SET status = 'completed'
--                                          |   WHERE booking_id = 9002;
-- UPDATE booking                           |
--   SET status = 'completed'               |
--   WHERE booking_id = 9002;  -- ждёт     |
--                                          | UPDATE booking
--                                          |   SET status = 'completed'
--                                          |   WHERE booking_id = 9001;
--                                          |   -- DEADLOCK
--
-- Одна из сессий получит:
--   ERROR: deadlock detected
--   DETAIL: Process ... waits for ShareLock on transaction ...
--   SQLSTATE: 40P01 (deadlock_detected)