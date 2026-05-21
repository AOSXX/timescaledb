-- 01_setup.sql
-- Enable TimescaleDB extension and create the schema

CREATE EXTENSION IF NOT EXISTS timescaledb;

-- A regular PostgreSQL table describing each sensor device
CREATE TABLE IF NOT EXISTS sensors (
    id          SERIAL PRIMARY KEY,
    location    TEXT        NOT NULL,
    type        TEXT        NOT NULL  -- e.g. 'temperature', 'humidity', 'pressure'
);

-- The time-series measurements table
-- Notice: this is a regular CREATE TABLE — TimescaleDB extends it in the next step
CREATE TABLE IF NOT EXISTS sensor_readings (
    time        TIMESTAMPTZ NOT NULL,
    sensor_id   INTEGER     NOT NULL REFERENCES sensors(id),
    value       DOUBLE PRECISION NOT NULL
);

-- Convert sensor_readings into a hypertable, partitioned by time
-- TimescaleDB will automatically manage chunks behind the scenes
SELECT create_hypertable('sensor_readings', by_range('time'));

-- Seed some sensor devices
INSERT INTO sensors (location, type) VALUES
    ('warehouse-A', 'temperature'),
    ('warehouse-A', 'humidity'),
    ('warehouse-B', 'temperature'),
    ('server-room', 'temperature'),
    ('server-room', 'humidity');
