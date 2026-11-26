DROP SCHEMA IF EXISTS bm_perf CASCADE;

CREATE SCHEMA bm_perf;

CREATE TABLE bm_perf.batches (
    id           integer PRIMARY KEY,
    material_id  integer NOT NULL,
    received_on  date NOT NULL,
    qty_received numeric(12,3) NOT NULL,
    unit_price   numeric(12,2) NOT NULL
);

CREATE TABLE bm_perf.usages (
    id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_id  integer NOT NULL REFERENCES bm_perf.batches(id),
    site_id   integer NOT NULL,
    quantity  numeric(12,3) NOT NULL,
    used_on   date NOT NULL
);

SELECT setseed(0.166);

INSERT INTO bm_perf.batches (id, material_id, received_on, qty_received, unit_price)
SELECT g, 1 + (g % 22), DATE '2024-01-01' + (g % 1000), 100 + (g % 50), 50 + (g % 500)
FROM generate_series(1, 20000) AS g;

INSERT INTO bm_perf.usages (batch_id, site_id, quantity, used_on)
SELECT 1 + floor(random() * 20000)::int,
       1 + floor(random() * 50)::int,
       round((1 + random() * 20)::numeric, 3),
       DATE '2024-01-01' + floor(random() * 1035)::int
FROM generate_series(1, 500000);

ANALYZE bm_perf.batches;
ANALYZE bm_perf.usages;

EXPLAIN (ANALYZE, BUFFERS)
SELECT u.used_on, u.quantity, b.material_id
FROM bm_perf.usages u
JOIN bm_perf.batches b ON b.id = u.batch_id
WHERE u.site_id = 17
  AND u.used_on >= DATE '2025-03-01' AND u.used_on < DATE '2025-04-01'
ORDER BY u.used_on;

EXPLAIN (ANALYZE, BUFFERS)
SELECT COALESCE(SUM(quantity), 0)
FROM bm_perf.usages
WHERE batch_id = 12345;

EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO bm_perf.usages (batch_id, site_id, quantity, used_on)
SELECT 1 + (g % 20000), 1 + (g % 50), 1, DATE '2026-12-01'
FROM generate_series(1, 50000) AS g;

DELETE FROM bm_perf.usages WHERE used_on = DATE '2026-12-01';

VACUUM ANALYZE bm_perf.usages;

CREATE INDEX usages_site_date_idx ON bm_perf.usages (site_id, used_on);
CREATE INDEX usages_batch_idx ON bm_perf.usages (batch_id);

ANALYZE bm_perf.usages;

EXPLAIN (ANALYZE, BUFFERS)
SELECT u.used_on, u.quantity, b.material_id
FROM bm_perf.usages u
JOIN bm_perf.batches b ON b.id = u.batch_id
WHERE u.site_id = 17
  AND u.used_on >= DATE '2025-03-01' AND u.used_on < DATE '2025-04-01'
ORDER BY u.used_on;

EXPLAIN (ANALYZE, BUFFERS)
SELECT COALESCE(SUM(quantity), 0)
FROM bm_perf.usages
WHERE batch_id = 12345;

EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO bm_perf.usages (batch_id, site_id, quantity, used_on)
SELECT 1 + (g % 20000), 1 + (g % 50), 1, DATE '2026-12-01'
FROM generate_series(1, 50000) AS g;

DELETE FROM bm_perf.usages WHERE used_on = DATE '2026-12-01';

SELECT c.relname AS object,
       CASE c.relkind WHEN 'r' THEN 'table' WHEN 'i' THEN 'index' END AS kind,
       pg_size_pretty(pg_relation_size(c.oid)) AS size
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'bm_perf' AND c.relkind IN ('r', 'i')
ORDER BY c.relkind DESC, c.relname;
