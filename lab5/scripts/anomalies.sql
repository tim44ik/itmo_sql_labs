INSERT INTO app_user (user_id, email, full_name, role)
VALUES (9001, 'concurrency-test@example.com', 'Concurrency Test', 'guest')
ON CONFLICT (user_id) DO UPDATE
  SET email     = EXCLUDED.email,
      full_name = EXCLUDED.full_name,
      role      = EXCLUDED.role;

INSERT INTO room (room_id, code, capacity)
VALUES
  (9001, 'CT-A', 10),
  (9002, 'CT-B', 10)
ON CONFLICT (room_id) DO UPDATE
  SET code     = EXCLUDED.code,
      capacity = EXCLUDED.capacity;

DELETE FROM booking
WHERE booking_id IN (9001, 9002, 9003)
   OR (room_id IN (9001, 9002)
       AND time_range IN (
         tstzrange('2026-12-20 10:00', '2026-12-20 12:00'),
         tstzrange('2026-12-20 14:00', '2026-12-20 16:00')
       ));

INSERT INTO booking (booking_id, user_id, room_id, time_range, status)
VALUES
  (9001, 9001, 9001, tstzrange('2026-12-20 10:00', '2026-12-20 12:00'), 'active'),
  (9002, 9001, 9002, tstzrange('2026-12-20 10:00', '2026-12-20 12:00'), 'active');

SELECT setval(
  pg_get_serial_sequence('booking', 'booking_id'),
  (SELECT COALESCE(MAX(booking_id), 1) FROM booking),
  true
);
SELECT setval(
  pg_get_serial_sequence('app_user', 'user_id'),
  (SELECT COALESCE(MAX(user_id), 1) FROM app_user),
  true
);
SELECT setval(
  pg_get_serial_sequence('room', 'room_id'),
  (SELECT COALESCE(MAX(room_id), 1) FROM room),
  true
);
