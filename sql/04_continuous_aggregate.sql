-- 04_continuous_aggregate.sql
-- Continuous Aggregates: pre-computed, auto-refreshed materialized views
-- This is one of TimescaleDB's most powerful features for dashboards


-- ─── CREATE the continuous aggregate ─────────────────────────────────────────
-- TimescaleDB incrementally refreshes only the changed time buckets
CREATE MATERIALIZED VIEW hourly_sensor_stats
WITH (timescaledb.continuous) AS
SELECT
    time_bucket('1 hour', r.time) AS bucket,
    r.sensor_id,
    avg(value)  AS avg_value,
    min(value)  AS min_value,
    max(value)  AS max_value,
    count(*)    AS reading_count
FROM sensor_readings r
GROUP BY bucket, r.sensor_id
WITH NO DATA;

-- ─── Manually refresh the aggregate for the past 7 days ──────────────────────
CALL refresh_continuous_aggregate(
    'hourly_sensor_stats',
    now() - interval '7 days',
    now()
);

-- ─── SET UP automatic refresh policy (refresh last 2 days every hour) ────────
SELECT add_continuous_aggregate_policy(
    'hourly_sensor_stats',
    start_offset  => INTERVAL '2 days',
    end_offset    => INTERVAL '1 hour',
    schedule_interval => INTERVAL '1 hour'
);

-- ─── Query the aggregate — much faster than querying raw readings ─────────────
SELECT
    bucket,
    s.location,
    s.type,
    round(avg_value::numeric, 2) AS avg_value,
    reading_count
FROM hourly_sensor_stats h
JOIN sensors s ON s.id = h.sensor_id
ORDER BY bucket DESC, s.location
LIMIT 30;
