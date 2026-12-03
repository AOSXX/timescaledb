<!--
  Copyright (c) 2026 Jérôme Drescig. All rights reserved.
  Unauthorized copying, distribution, or use of this material is strictly
  prohibited without prior written consent. See LICENSE for details.
-->

# TimescaleDB : Time-Series Data Engineering

![TimescaleDB](https://img.shields.io/badge/TimescaleDB-FDB515?style=for-the-badge&logo=timescale&logoColor=black)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL_16-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=for-the-badge&logo=docker&logoColor=white)
![Docker Compose](https://img.shields.io/badge/Docker_Compose-2496ED?style=for-the-badge&logo=docker&logoColor=white)
![SQL](https://img.shields.io/badge/SQL-4479A1?style=for-the-badge&logo=databricks&logoColor=white)

---

A production-grade demonstration of time-series data engineering with TimescaleDB : covering hypertable design, chunk pruning, incremental materialized views, columnar compression, and automated retention policies on a simulated IoT sensor fleet.

---

## What is TimescaleDB?

**TimescaleDB is PostgreSQL : supercharged for time-series data.**

It is an open-source extension that adds time-series capabilities on top of regular PostgreSQL. You keep everything you already know (SQL, indexes, joins, ACID transactions) and gain new tools designed specifically for data that arrives ordered by time.

```
TimescaleDB = PostgreSQL + time-series superpowers
```

### Why does time-series data need special treatment?

| Property | Example |
|---|---|
| Append-heavy | Sensors write millions of rows per day, rarely update |
| Time-ordered | Almost every query filters by a time range |
| High cardinality | Thousands of devices each producing a stream |
| Aggregation-heavy | Averages, min/max over windows are the most common queries |

A plain PostgreSQL table becomes a liability as it grows past tens of millions of rows. TimescaleDB solves this with **automatic time-based partitioning**, **columnar compression**, and a **time-aware query planner** that skips irrelevant chunks entirely.

---

## Architecture

```
Sensor fleet (IoT)
        │
        ▼
 sensor_readings          ← hypertable: auto-partitioned by time
 ┌──────────────────────────────────────────────┐
 │  chunk Nov 26 – Dec 3  │  chunk Dec 3 – 10  │
 └──────────────────────────────────────────────┘
        │                    │
        │                    └── JOIN ──► sensors   ← plain PostgreSQL table
        │                                             (id, location, type)
        │  incremental refresh
        ▼
 hourly_sensor_stats (continuous aggregate)  ← pre-computed, query-time fast
        │
        ▼
 retention policy → auto-drop chunks older than N days
```

Note the shape: the measurements live in the hypertable, while the *description*
of each device lives in an ordinary relational table, and a plain `JOIN` puts
them back together. Every query that filters on a location goes through that
join — and that join is the whole argument for TimescaleDB over a dedicated
metrics store.

---

## Core Concepts

### 1. Hypertable + Automatic Partitioning

A **hypertable** is a regular PostgreSQL table that TimescaleDB automatically splits into **chunks** based on time ranges. Queries with a `WHERE time > ...` clause skip irrelevant chunks entirely : this is **chunk pruning**, and it is the primary reason time-range queries stay fast regardless of total table size.

```sql
-- A plain PostgreSQL table describing each device. Not a hypertable:
-- this data is small, mutable, and has nothing to do with time.
CREATE TABLE sensors (
    id       SERIAL PRIMARY KEY,
    location TEXT NOT NULL,
    type     TEXT NOT NULL        -- 'temperature', 'humidity', …
);

-- Step 1: the measurements, as a normal table
CREATE TABLE sensor_readings (
    time      TIMESTAMPTZ      NOT NULL,
    sensor_id INTEGER          NOT NULL REFERENCES sensors(id),
    value     DOUBLE PRECISION NOT NULL
);

-- Step 2: convert to hypertable : one call, zero schema change
SELECT create_hypertable('sensor_readings', by_range('time'));
```

Two things are worth noticing. The hypertable is **narrow** : a timestamp, a foreign key, and a measurement. Nothing is repeated on every row, because `location` and `type` belong to the device, not to the reading. And the foreign key still works — a hypertable is a PostgreSQL table, so it keeps referential integrity, and TimescaleDB propagates the constraint to every chunk.

Each chunk is an independent PostgreSQL table: indexes, compression, and statistics are all scoped per-chunk. Older chunks can be compressed with **90–95% storage savings**.

---

### 2. `time_bucket()` : Flexible Downsampling

`time_bucket()` is the TimescaleDB equivalent of `date_trunc()` but accepts any interval. It is the building block for every downsampling query.

```sql
-- Hourly averages : change the interval without touching the rest
SELECT
    time_bucket('1 hour', r.time) AS bucket,
    s.location,
    s.type,
    round(avg(r.value)::numeric, 2) AS avg_value,
    round(min(r.value)::numeric, 2) AS min_value,
    round(max(r.value)::numeric, 2) AS max_value
FROM sensor_readings r
JOIN sensors s ON s.id = r.sensor_id
WHERE r.time >= NOW() - INTERVAL '24 hours'
GROUP BY bucket, s.location, s.type
ORDER BY bucket DESC, s.location;
```

Swap `'1 hour'` for `'15 minutes'`, `'1 day'`, or `'1 week'` : the query is unchanged.

---

### 3. Continuous Aggregates : Incremental Materialized Views

A **continuous aggregate** is a materialized view with a key difference: TimescaleDB refreshes it **incrementally**. Only the time buckets touched by new inserts are recomputed. A dashboard scanning months of data never re-aggregates the entire history.

```sql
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

-- WITH NO DATA creates it empty and instant. Backfill explicitly:
CALL refresh_continuous_aggregate(
    'hourly_sensor_stats', now() - INTERVAL '7 days', now()
);

-- Then automate it: keep the last 2 days current, every hour
SELECT add_continuous_aggregate_policy('hourly_sensor_stats',
    start_offset => INTERVAL '2 days',
    end_offset   => INTERVAL '1 hour',
    schedule_interval => INTERVAL '1 hour'
);
```

The aggregate groups by `sensor_id` only — a continuous aggregate can read the hypertable but **not join to another table**, so `location` cannot appear here. You join `sensors` at query time instead, which is cheap because the aggregate is already reduced to one row per sensor per hour:

```sql
SELECT bucket, s.location, s.type,
       round(h.avg_value::numeric, 2) AS avg_value, h.reading_count
FROM hourly_sensor_stats h
JOIN sensors s ON s.id = h.sensor_id
ORDER BY bucket DESC, s.location
LIMIT 30;
```

---

### 4. Data Retention Policies

Old data is dropped automatically on a schedule : no cron jobs, no manual `DELETE` batches, no locking surprises.

```sql
-- Automatically drop raw readings older than 90 days
SELECT add_retention_policy('sensor_readings', INTERVAL '90 days');
```

---

## Quick Start

### Prerequisites

- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (or Docker + Docker Compose)
- A SQL client: [DBeaver](https://dbeaver.io/) (recommended), TablePlus, or `psql`

### 1. Start TimescaleDB

```bash
docker compose up -d
```

TimescaleDB will be available at `localhost:5433`.

### 2. Connect

| Field    | Value        |
|----------|--------------|
| Host     | `localhost`  |
| Port     | `5433`       |
| Database | `sensors`    |
| User     | `tsuser`     |
| Password | `tspassword` |

The `sql/` scripts run automatically on first container start. To re-run them manually:

```bash
docker exec -it timescaledb psql -U tsuser -d sensors
```

```sql
\i /docker-entrypoint-initdb.d/01_setup.sql
\i /docker-entrypoint-initdb.d/02_ingest.sql
\i /docker-entrypoint-initdb.d/03_queries.sql
\i /docker-entrypoint-initdb.d/04_continuous_aggregate.sql
```

---

## Repository Structure

```
timescaledb/
├── docker-compose.yml               # TimescaleDB (PostgreSQL 16) via Docker
└── sql/
    ├── 01_setup.sql                 # sensors table + hypertable + 5 seed devices
    ├── 02_ingest.sql                # 7 days of synthetic IoT sensor data
    ├── 03_queries.sql               # time_bucket patterns, chunk inspection
    └── 04_continuous_aggregate.sql  # Continuous aggregate + refresh policy
```

---

## Exercises

> `location` and `type` live on `sensors`, not on `sensor_readings`. Every
> exercise below that names a location needs `JOIN sensors s ON s.id = r.sensor_id`.
> Forgetting it is the single most common mistake on this dataset.

**Level 1 : Basic**
1. How many total readings are stored in `sensor_readings`? (Expect 10 081.)
2. What is the most recent reading for every sensor, with its location and type?
3. Using `time_bucket`, compute 30-minute averages for `warehouse-A` temperature over the last 24 hours.

**Level 2 : Intermediate**

4. Identify all 1-hour windows in the last 7 days where server-room humidity **peaked** above 49%, then the windows where its **average** exceeded 43%. You should get 75 and 10. Why is one list so much longer than the other? (This is the whole point of keeping `min`/`max` alongside `avg` in a bucket: an average hides the spike that actually tripped the alarm.)
5. Compare hourly averages between `warehouse-A` and `warehouse-B` temperatures side by side, as two columns. (Hint: `avg(…) FILTER (WHERE …)`.)
6. Inspect the chunks of the hypertable : how many were created and what is the time range of each? (Expect 2, since the default chunk interval is 7 days.)

**Level 3 : Advanced**

7. Create a continuous aggregate for daily statistics (min, max, avg) per sensor. Why can you not add `s.location` to it?
8. Add an automatic refresh policy that refreshes the last 3 days every 30 minutes. (`04_continuous_aggregate.sql` already sets 2 days / 1 hour : replace it with `remove_continuous_aggregate_policy` first.)
9. Add a data retention policy to automatically drop raw readings older than 30 days. Then check `timescaledb_information.jobs` to see it alongside the refresh policy.
10. Enable compression on `sensor_readings` segmented by `sensor_id`, add a policy for chunks older than 7 days, then compare `before_compression_total_bytes` and `after_compression_total_bytes` in `chunk_compression_stats('sensor_readings')`. Nothing in `sql/` sets this up : it is yours to write.

---

## TimescaleDB vs Plain PostgreSQL

| Feature | Plain PostgreSQL | TimescaleDB |
|---|---|---|
| Time-range queries on large tables | Full table scan risk | Chunk pruning : skips irrelevant partitions |
| Downsampling | Manual `date_trunc` + GROUP BY | `time_bucket` + continuous aggregates |
| Materialized view refresh | Full recompute on every refresh | Incremental : only recomputes changed buckets |
| Storage for historical data | Rows stay full-size forever | Automatic columnar compression (90–95% savings) |
| Data expiry | Manual DELETE jobs | `add_retention_policy()` : automated, zero-lock |
| Learning curve | : | Minimal : it's still SQL |

---

## Frequently Asked Questions

**"Why not just use a dedicated time-series DB like InfluxDB or Prometheus?"**
> TimescaleDB's core advantage is that it is PostgreSQL. You can join time-series data with relational data (users, devices, products) in a single query, use standard SQL tooling, and keep a single operational database instead of two. InfluxDB and Prometheus are purpose-built for metrics but force you to maintain a separate system for everything else. If your use case is purely append-only metrics with no relational joins, those tools are valid. If you need both, TimescaleDB wins.

**"What about Kafka or streaming ingestion : where does TimescaleDB fit?"**
> TimescaleDB is the **store**, not the pipeline. A typical production architecture is: `IoT devices → MQTT broker → Kafka → consumer (Flink / Kafka Streams / custom service) → TimescaleDB`. TimescaleDB handles the persistence, indexing, aggregation, and retention. The streaming layer handles fan-out, backpressure, and schema evolution upstream.

**"How does compression work under the hood?"**
> TimescaleDB compresses older chunks using **columnar storage + delta/delta-of-delta encoding**. Because time-series values within a short window are numerically similar (temperature doesn't jump from 20°C to 80°C between readings), columnar layout lets the compressor exploit that locality and typically achieves 90–95% size reduction on cold chunks. You enable it per table and can set a policy to compress chunks automatically after a given age:
> ```sql
> ALTER TABLE sensor_readings SET (timescaledb.compress = true, timescaledb.compress_segmentby = 'sensor_id');
> SELECT add_compression_policy('sensor_readings', INTERVAL '7 days');
> ```

**"How does TimescaleDB handle schema migrations on a hypertable?"**
> The same as plain PostgreSQL : `ALTER TABLE` works on the hypertable and TimescaleDB propagates it to all existing chunks automatically. Adding a nullable column is instant (metadata-only). Adding a `NOT NULL` column requires a default or a backfill, just like regular Postgres. There is no special migration tooling required.

**"What is `compress_segmentby` and why does it matter?"**
> `segmentby` tells TimescaleDB which column to use as a logical grouping key within a compressed chunk. Setting it to `sensor_id` means each sensor's data is stored contiguously : a query filtering on a single sensor only decompresses that sensor's segment, not the entire chunk. Choosing the wrong (or no) `segmentby` column is the most common reason compression queries are slower than expected.

**"Can I still use standard PostgreSQL extensions alongside TimescaleDB?"**
> Yes. TimescaleDB is a PostgreSQL extension, not a fork. You can run PostGIS, pg_partman, pgvector, pg_stat_statements, and any other extension in the same database. This is a major operational advantage over purpose-built time-series databases.

---

## Useful Links

- [TimescaleDB Docs](https://docs.timescale.com)
- [time_bucket reference](https://docs.timescale.com/api/latest/hyperfunctions/time_bucket/)
- [Continuous Aggregates guide](https://docs.timescale.com/use-timescale/latest/continuous-aggregates/)
- [Compression guide](https://docs.timescale.com/use-timescale/latest/compression/)
