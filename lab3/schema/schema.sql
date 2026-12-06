CREATE TABLE booking_event (
  event_id    BIGSERIAL PRIMARY KEY,
  booking_id  BIGINT NOT NULL REFERENCES booking(booking_id) ON DELETE CASCADE,
  event_type  TEXT NOT NULL
              CHECK (event_type IN ('created','cancelled','completed','no_show')),
  payload     JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_booking_event_booking ON booking_event(booking_id, created_at);
CREATE INDEX idx_booking_event_created ON booking_event(created_at);
CREATE INDEX idx_booking_event_payload ON booking_event USING GIN (payload);