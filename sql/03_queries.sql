-- 03_queries.sql
-- Time-series query patterns unique to TimescaleDB


-- ─── 1. LATEST READING PER SENSOR ────────────────────────────────────────────
-- Classic "last known value" — useful for dashboards
SELECT
    s.location,
    s.type,
    r.value,
    r.time AS last_seen
FROM sensor_readings r
JOIN sensors s ON s.id = r.sensor_id
WHERE r.time = (
    SELECT max(time) FROM sensor_readings WHERE sensor_id = r.sensor_id
)
ORDER BY s.location, s.type;


-- ─── 2. TIME_BUCKET — Downsample to hourly averages ──────────────────────────
-- time_bucket() is the TimescaleDB equivalent of date_trunc but more flexible
SELECT
    time_bucket('5 seconds', time) AS bucket,
    s.location,
    s.type,
    round(avg(value)::numeric, 2) AS avg_value,
    round(min(value)::numeric, 2) AS min_value,
    round(max(value)::numeric, 2) AS max_value
FROM sensor_readings r
JOIN sensors s ON s.id = r.sensor_id
WHERE r.time >= now() - interval '24 hours'
GROUP BY bucket, s.location, s.type
ORDER BY bucket DESC, s.location;


-- ─── 3. TIME_BUCKET with different intervals — compare granularity ────────────
-- Change '1 hour' to '15 minutes', '1 day', etc. to see how data changes shape
SELECT
    time_bucket('6 hours', time) AS bucket,
    s.location,
    round(avg(value)::numeric, 2) AS avg_temp
FROM sensor_readings r
JOIN sensors s ON s.id = r.sensor_id
WHERE s.type = 'temperature'
  AND r.time >= now() - interval '7 days'
GROUP BY bucket, s.location
ORDER BY bucket DESC;


-- ─── 4. ALERT: SERVER ROOM OVERHEATING ───────────────────────────────────────
-- Find any 15-minute window where the average temperature exceeded 24°C
SELECT
    time_bucket('15 minutes', time) AS bucket,
    round(avg(value)::numeric, 2) AS avg_temp
FROM sensor_readings r
JOIN sensors s ON s.id = r.sensor_id
WHERE s.location = 'server-room'
  AND s.type     = 'temperature'
GROUP BY bucket, location
HAVING avg(value) > 24
ORDER BY bucket DESC;


-- ─── 5. CHUNK INSPECTION — see how TimescaleDB split the data ────────────────
-- This shows the physical chunks that TimescaleDB manages automatically
SELECT
    chunk_schema,
    chunk_name,
    range_start,
    range_end
FROM timescaledb_information.chunks
WHERE hypertable_name = 'sensor_readings'
ORDER BY range_start;
