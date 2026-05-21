-- 02_ingest.sql
-- Insert realistic IoT sensor readings spanning the last 7 days

INSERT INTO sensor_readings (time, sensor_id, value)
SELECT
    now() - (interval '1 second' * s),
    (1 + floor(random() * 5))::int,
    CASE (1 + floor(random() * 5))::int
        WHEN 1 THEN 18 + random() * 10          -- warehouse-A temperature: 18-28°C
        WHEN 2 THEN 40 + random() * 30           -- warehouse-A humidity: 40-70%
        WHEN 3 THEN 17 + random() * 12           -- warehouse-B temperature: 17-29°C
        WHEN 4 THEN 20 + random() * 5            -- server-room temperature: 20-25°C (controlled)
        WHEN 5 THEN 30 + random() * 20           -- server-room humidity: 30-50%
    END
FROM generate_series(0, 604800, 60) AS s;  -- one reading every 60s for 7 days

-- Check how many rows we just inserted (should be ~10,080)
SELECT count(*) AS total_readings FROM sensor_readings;
