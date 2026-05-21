<!--
  Copyright (c) 2026 Jérôme Drescig. All rights reserved.
  Unauthorized copying, distribution, or use of this material is strictly
  prohibited without prior written consent. See LICENSE for details.
-->

# TimescaleDB — Data Engineering Bootcamp

A hands-on introduction to TimescaleDB using IoT sensor data.

---

## What is TimescaleDB?

**TimescaleDB is PostgreSQL — supercharged for time-series data.**

It is an open-source extension that adds time-series capabilities on top of regular PostgreSQL. You keep everything you already know (SQL, indexes, joins, ACID transactions) and gain new tools designed specifically for data that arrives ordered by time.

```
TimescaleDB = PostgreSQL + time-series superpowers
```

### Why does time-series data need special treatment?

Time-series data has unique characteristics:

| Property | Example |
|---|---|
| Append-heavy | Sensors write millions of rows per day, rarely update |
| Time-ordered | Almost every query filters by a time range |
| High cardinality | Thousands of devices each producing a stream |
| Aggregation-heavy | Averages, min/max over windows are the most common queries |

A plain PostgreSQL table will become slow as it grows to hundreds of millions of rows. TimescaleDB solves this with **automatic partitioning**, **compression**, and **time-aware query planning**.

---

## Core Concepts

### 1. Hypertable

A **hypertable** is a regular PostgreSQL table that TimescaleDB automatically splits into **chunks** behind the scenes.

```
              hypertable: sensor_readings
         ┌──────────────────────────────────────┐
         │  chunk_1    │  chunk_2    │  chunk_3  │
         │  Jan 1–7    │  Jan 8–14   │  Jan 15+  │
         └──────────────────────────────────────┘
```

- You query the hypertable with normal SQL — you never touch chunks directly.
- Each chunk is a real PostgreSQL table, so indexes and compression work per-chunk.
- Older chunks can be compressed automatically, saving 90–95% storage.

**Creating a hypertable:**

```sql
-- Step 1: create a normal table
CREATE TABLE sensor_readings (
    time      TIMESTAMPTZ NOT NULL,
    sensor_id INTEGER     NOT NULL,
    value     DOUBLE PRECISION
);

-- Step 2: convert it to a hypertable (one command)
SELECT create_hypertable('sensor_readings', by_range('time'));
```

---

### 2. time_bucket()

`time_bucket()` is like `date_trunc()` but flexible with any interval. It is the building block for downsampling.

```sql
-- Hourly averages
SELECT
    time_bucket('1 hour', time) AS hour,
    avg(value) AS avg_temp
FROM sensor_readings
GROUP BY hour
ORDER BY hour DESC;
```

Change `'1 hour'` to `'15 minutes'`, `'1 day'`, `'1 week'` — the query stays the same.

---

### 3. Continuous Aggregates

A **continuous aggregate** is a materialized view that TimescaleDB refreshes incrementally and automatically. Instead of re-scanning all rows every time your dashboard loads, it only recomputes the buckets that changed.

```
New data arrives → TimescaleDB refreshes only affected buckets
Dashboard queries → hits the pre-computed view (fast!)
```

```sql
CREATE MATERIALIZED VIEW hourly_stats
WITH (timescaledb.continuous) AS
SELECT
    time_bucket('1 hour', time) AS bucket,
    sensor_id,
    avg(value), min(value), max(value)
FROM sensor_readings
GROUP BY bucket, sensor_id;
```

---

### 4. Data Retention Policies

Automatically drop old data without manual cron jobs:

```sql
-- Delete data older than 90 days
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

TimescaleDB will be available at `localhost:5432`.

### 2. Connect with your SQL client

| Field    | Value        |
|----------|--------------|
| Host     | `localhost`  |
| Port     | `5432`       |
| Database | `sensors`    |
| User     | `tsuser`     |
| Password | `tspassword` |

> The SQL scripts in `sql/` are automatically run when the container first starts.  
> If the database is already initialised, run them manually in order.

### 3. Run the SQL scripts manually (if needed)

```bash
# Connect via psql inside the container
docker exec -it timescaledb psql -U tsuser -d sensors

# Then run each file in order:
\i /docker-entrypoint-initdb.d/01_setup.sql
\i /docker-entrypoint-initdb.d/02_ingest.sql
\i /docker-entrypoint-initdb.d/03_queries.sql
\i /docker-entrypoint-initdb.d/04_continuous_aggregate.sql
```

---

## Repository Structure

```
timescaledb/
├── docker-compose.yml          # Starts TimescaleDB locally
└── sql/
    ├── 01_setup.sql            # Create tables + hypertable
    ├── 02_ingest.sql           # Generate 7 days of sensor data
    ├── 03_queries.sql          # Time-series query patterns
    └── 04_continuous_aggregate.sql  # Pre-computed aggregates
```

---

## Exercises

Work through these after the live demo. Answers are intentionally not provided — use the queries in `03_queries.sql` as a reference.

**Level 1 — Basic**
1. How many total readings are stored in the `sensor_readings` table?
2. What is the most recent reading for every sensor?
3. Using `time_bucket`, compute 30-minute averages for `warehouse-A` temperature over the last 24 hours.

**Level 2 — Intermediate**
4. Identify all 1-hour windows in the last 7 days where the server-room humidity exceeded 45%.
5. Compare hourly averages between `warehouse-A` and `warehouse-B` temperatures side by side.
6. Inspect the chunks of the hypertable — how many chunks were created? What is the time range of each?

**Level 3 — Advanced**
7. Create a continuous aggregate for daily statistics (min, max, avg) per sensor.
8. Add an automatic refresh policy that refreshes the last 3 days every 30 minutes.
9. Add a data retention policy to automatically drop readings older than 30 days.

---

## TimescaleDB vs Plain PostgreSQL — at a glance

| Feature | Plain PostgreSQL | TimescaleDB |
|---|---|---|
| Time-range queries on large tables | Full table scan risk | Chunk pruning — only scans relevant chunks |
| Downsampling | Manual `date_trunc` + GROUP BY | `time_bucket` + continuous aggregates |
| Storage for old data | Rows stay full size | Automatic columnar compression |
| Retention | Manual DELETE jobs | `add_retention_policy()` |
| Learning curve | — | Minimal — it's still just SQL |

---

## Useful Links

- [TimescaleDB Docs](https://docs.timescale.com)
- [time_bucket reference](https://docs.timescale.com/api/latest/hyperfunctions/time_bucket/)
- [Continuous Aggregates guide](https://docs.timescale.com/use-timescale/latest/continuous-aggregates/)
- [Compression guide](https://docs.timescale.com/use-timescale/latest/compression/)
