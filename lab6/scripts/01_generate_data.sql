-- Практическая работа 6, часть 1. Генерация данных.
-- Запуск (из папки lab4):
--   docker compose cp ../lab6/scripts/01_generate_data.sql db:/tmp/01_generate_data.sql
--   docker compose exec db psql -U app -d coworking -f /tmp/01_generate_data.sql
-- Идемпотентно: повторный запуск не плодит дубли.

-- 1. Снять exclusion constraint из ПР5 (если остался)
ALTER TABLE booking DROP CONSTRAINT IF EXISTS booking_no_overlap;

-- 2. Пользователи 10001..11000
--    Роль 'guest' — допустима в app_user_role_check.
INSERT INTO app_user (user_id, email, full_name, role)
SELECT 10000 + g,
       'user' || (10000 + g) || '@example.com',
       'User ' || g,
       'guest'
FROM generate_series(1, 1000) AS g
ON CONFLICT (user_id) DO NOTHING;

-- 3. Помещения 10001..10100
--    В room нет колонки name; hourly_rate имеет DEFAULT 0, задаём явно.
INSERT INTO room (room_id, code, capacity, is_active, hourly_rate)
SELECT 10000 + g,
       'GEN-R' || lpad(g::text, 3, '0'),
       4 + (g % 12),
       true,
       500.00 + (g * 25)
FROM generate_series(1, 100) AS g
ON CONFLICT (room_id) DO NOTHING;

-- 4. Удалить ранее сгенерированные брони (если были) и вставить 500 000 новых
DELETE FROM booking WHERE user_id BETWEEN 10001 AND 11000;

INSERT INTO booking (user_id, room_id, time_range, status, created_at)
SELECT 10001 + (g % 1000),
       10001 + (g % 100),
       tstzrange(
         TIMESTAMPTZ '2025-01-01 00:00:00+00' + (g * interval '2 minutes'),
         TIMESTAMPTZ '2025-01-01 00:00:00+00' + (g * interval '2 minutes') + interval '1 hour'
       ),
       (ARRAY['active','cancelled','completed','no_show'])[1 + (g % 4)],
       TIMESTAMPTZ '2025-01-01 00:00:00+00' + (g * interval '2 minutes') - interval '1 day'
FROM generate_series(1, 500000) AS g;

-- 5. Обновить последовательности, чтобы новые INSERT'ы не конфликтовали
SELECT setval(pg_get_serial_sequence('booking','booking_id'),
              (SELECT COALESCE(MAX(booking_id), 1) FROM booking), true);
SELECT setval(pg_get_serial_sequence('app_user','user_id'),
              (SELECT COALESCE(MAX(user_id), 1) FROM app_user), true);
SELECT setval(pg_get_serial_sequence('room','room_id'),
              (SELECT COALESCE(MAX(room_id), 1) FROM room), true);

-- 6. Статистика
ANALYZE booking;
ANALYZE room;
ANALYZE app_user;

-- 7. Проверка
SELECT count(*) AS bookings_total FROM booking;
SELECT count(*) AS users_generated FROM app_user WHERE user_id BETWEEN 10001 AND 11000;
SELECT count(*) AS rooms_generated FROM room WHERE room_id BETWEEN 10001 AND 10100;