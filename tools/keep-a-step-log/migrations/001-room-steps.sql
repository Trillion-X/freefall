CREATE TABLE IF NOT EXISTS room_steps (
  id bigserial PRIMARY KEY,
  at timestamptz NOT NULL,
  day date NOT NULL,
  agent text NOT NULL,
  step text NOT NULL,
  point_x double precision,
  point_y double precision,
  outcome text NOT NULL CHECK (outcome IN ('done', 'refused')),
  error text NOT NULL DEFAULT '',
  reason text NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS room_steps_day_at ON room_steps (day, at);
