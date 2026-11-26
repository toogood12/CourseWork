SELECT m.code,
       m.name,
       COALESCE(p.name || ' / ', '') || c.name AS category_path,
       u.code AS unit,
       m.min_stock,
       m.shelf_life_days
FROM bm.materials m
JOIN bm.material_categories c      ON c.id = m.category_id
LEFT JOIN bm.material_categories p ON p.id = c.parent_id
JOIN bm.units u                    ON u.id = m.unit_id
ORDER BY category_path, m.code;

SELECT warehouse_code, material_code, material_name, unit,
       qty_on_hand, stock_value, active_batches, nearest_expiry
FROM bm.v_stock
ORDER BY warehouse_code, material_code;

SELECT m.code,
       m.name,
       u.code AS unit,
       m.min_stock,
       COALESCE(SUM(b.qty_remaining), 0) AS qty_on_hand,
       m.min_stock - COALESCE(SUM(b.qty_remaining), 0) AS to_order
FROM bm.materials m
JOIN bm.units u        ON u.id = m.unit_id
LEFT JOIN bm.batches b ON b.material_id = m.id
WHERE m.is_active
GROUP BY m.id, m.code, m.name, u.code, m.min_stock
HAVING COALESCE(SUM(b.qty_remaining), 0) < m.min_stock
ORDER BY to_order DESC;

SELECT s.name, s.edrpou, s.phone,
       (SELECT COUNT(*) FROM bm.supplier_materials sm
        WHERE sm.supplier_id = s.id) AS price_positions
FROM bm.suppliers s
WHERE NOT EXISTS (SELECT 1 FROM bm.receipts r WHERE r.supplier_id = s.id)
ORDER BY s.name;

SELECT s.name AS supplier,
       COUNT(DISTINCT r.id) AS invoices,
       COUNT(b.id) AS batches,
       ROUND(SUM(b.qty_received * b.unit_price), 2) AS total_uah,
       ROUND(100.0 * SUM(b.qty_received * b.unit_price)
             / SUM(SUM(b.qty_received * b.unit_price)) OVER (), 1)
           AS share_pct
FROM bm.suppliers s
JOIN bm.receipts r ON r.supplier_id = s.id
JOIN bm.batches b  ON b.receipt_id  = r.id
WHERE r.received_on >= DATE '2026-01-01'
  AND r.received_on < DATE '2027-01-01'
GROUP BY s.id, s.name
ORDER BY total_uah DESC;

WITH lines AS (
    SELECT r.id AS receipt_id,
           date_trunc('month', r.received_on) AS month,
           b.qty_received * b.unit_price AS amount,
           root.name AS root_category
    FROM bm.batches b
    JOIN bm.receipts r               ON r.id = b.receipt_id
    JOIN bm.materials m              ON m.id = b.material_id
    JOIN bm.material_categories c    ON c.id = m.category_id
    JOIN bm.material_categories root ON root.id = COALESCE(c.parent_id, c.id)
)
SELECT to_char(month, 'YYYY-MM') AS month,
       ROUND(SUM(amount), 2) AS total_uah,
       ROUND(COALESCE(SUM(amount) FILTER (
           WHERE root_category = 'В''яжучі та сухі суміші'), 0), 2) AS binders,
       ROUND(COALESCE(SUM(amount) FILTER (
           WHERE root_category = 'Металопрокат'), 0), 2) AS metal,
       ROUND(COALESCE(SUM(amount) FILTER (
           WHERE root_category = 'Стінові матеріали'), 0), 2) AS walls,
       ROUND(COALESCE(SUM(amount) FILTER (
           WHERE root_category NOT IN ('В''яжучі та сухі суміші',
               'Металопрокат', 'Стінові матеріали')), 0), 2) AS other,
       COUNT(DISTINCT receipt_id) AS invoices
FROM lines
GROUP BY month
ORDER BY month;

SELECT DISTINCT ON (m.id)
       m.code, m.name, r.received_on, s.name AS supplier,
       b.batch_code, b.qty_received, b.unit_price
FROM bm.batches b
JOIN bm.receipts r  ON r.id = b.receipt_id
JOIN bm.suppliers s ON s.id = r.supplier_id
JOIN bm.materials m ON m.id = b.material_id
ORDER BY m.id, r.received_on DESC, b.id DESC;

SELECT batch_code, material_code, material_name, warehouse_code,
       qty_remaining, unit, expires_on, days_to_expiry, state,
       remaining_value
FROM bm.v_batches
WHERE qty_remaining > 0 AND state IN ('expired', 'expiring')
ORDER BY expires_on;

SELECT cs.code AS site, cs.name AS site_name, m.code AS material,
       un.code AS unit,
       SUM(u.quantity) AS qty,
       ROUND(SUM(u.quantity * b.unit_price), 2) AS cost_uah
FROM bm.usages u
JOIN bm.construction_sites cs ON cs.id = u.site_id
JOIN bm.batches b             ON b.id  = u.batch_id
JOIN bm.materials m           ON m.id  = b.material_id
JOIN bm.units un              ON un.id = m.unit_id
WHERE u.usage_type = 'site'
GROUP BY cs.code, cs.name, m.code, un.code
ORDER BY cs.code, cost_uah DESC;

SELECT cs.code, cs.name, cs.status,
       COALESCE(ROUND(SUM(u.quantity * b.unit_price), 2), 0) AS cost_uah,
       RANK() OVER (ORDER BY COALESCE(SUM(u.quantity * b.unit_price), 0)
                    DESC) AS rank,
       DENSE_RANK() OVER (ORDER BY COUNT(u.id) DESC)
           AS rank_by_operations,
       COUNT(u.id) AS operations
FROM bm.construction_sites cs
LEFT JOIN bm.usages u  ON u.site_id = cs.id
LEFT JOIN bm.batches b ON b.id = u.batch_id
GROUP BY cs.id, cs.code, cs.name, cs.status
ORDER BY rank, cs.code;

SELECT u.used_on, b.batch_code, u.quantity,
       SUM(u.quantity) OVER w AS cumulative_qty,
       ROUND(SUM(u.quantity * b.unit_price) OVER w, 2) AS cumulative_cost
FROM bm.usages u
JOIN bm.batches b             ON b.id = u.batch_id
JOIN bm.materials m           ON m.id = b.material_id
JOIN bm.construction_sites cs ON cs.id = u.site_id
WHERE m.code = 'CEM-500' AND cs.code = 'OBJ-01'
WINDOW w AS (ORDER BY u.used_on, u.id ROWS UNBOUNDED PRECEDING)
ORDER BY u.used_on, u.id;

SELECT r.received_on, s.name AS supplier, b.batch_code, b.unit_price,
       LAG(b.unit_price) OVER w AS prev_price,
       b.unit_price - LAG(b.unit_price) OVER w AS diff,
       ROUND(100.0 * (b.unit_price / LAG(b.unit_price) OVER w - 1), 2)
           AS diff_pct
FROM bm.batches b
JOIN bm.receipts r  ON r.id = b.receipt_id
JOIN bm.suppliers s ON s.id = r.supplier_id
JOIN bm.materials m ON m.id = b.material_id
WHERE m.code = 'ARM-12'
WINDOW w AS (PARTITION BY b.material_id ORDER BY r.received_on, b.id)
ORDER BY r.received_on;

SELECT m.code, b.batch_code, b.unit_price,
       ROUND((SELECT AVG(b2.unit_price) FROM bm.batches b2
              WHERE b2.material_id = b.material_id), 2) AS avg_price
FROM bm.batches b
JOIN bm.materials m ON m.id = b.material_id
WHERE b.unit_price > (SELECT AVG(b2.unit_price) FROM bm.batches b2
                      WHERE b2.material_id = b.material_id)
ORDER BY m.code, b.unit_price DESC;

SELECT cs.code, cs.name, cs.status
FROM bm.construction_sites cs
WHERE EXISTS (SELECT 1
              FROM bm.usages u JOIN bm.batches b ON b.id = u.batch_id
              JOIN bm.materials m ON m.id = b.material_id
              JOIN bm.material_categories c ON c.id = m.category_id
              WHERE u.site_id = cs.id AND c.name = 'Цемент')
  AND EXISTS (SELECT 1
              FROM bm.usages u JOIN bm.batches b ON b.id = u.batch_id
              JOIN bm.materials m ON m.id = b.material_id
              JOIN bm.material_categories c ON c.id = m.category_id
              WHERE u.site_id = cs.id AND c.name = 'Арматура та дріт')
ORDER BY cs.code;

WITH params AS (
    SELECT DATE '2026-10-01' AS d_from, DATE '2026-11-01' AS d_to
), moves AS (
    SELECT b.material_id, r.received_on AS move_on, b.qty_received AS qty
    FROM bm.batches b JOIN bm.receipts r ON r.id = b.receipt_id
    UNION ALL
    SELECT b.material_id, u.used_on, -u.quantity
    FROM bm.usages u JOIN bm.batches b ON b.id = u.batch_id
), per_material AS (
    SELECT mv.material_id,
           COALESCE(SUM(mv.qty) FILTER (
               WHERE mv.move_on < p.d_from), 0) AS opening_qty,
           COALESCE(SUM(mv.qty) FILTER (
               WHERE mv.move_on >= p.d_from AND mv.move_on < p.d_to
                 AND mv.qty > 0), 0) AS received_qty,
           COALESCE(-SUM(mv.qty) FILTER (
               WHERE mv.move_on >= p.d_from AND mv.move_on < p.d_to
                 AND mv.qty < 0), 0) AS used_qty
    FROM moves mv CROSS JOIN params p
    GROUP BY mv.material_id
)
SELECT m.code, m.name, un.code AS unit,
       pm.opening_qty, pm.received_qty, pm.used_qty,
       pm.opening_qty + pm.received_qty - pm.used_qty AS closing_qty
FROM per_material pm
JOIN bm.materials m ON m.id = pm.material_id
JOIN bm.units un    ON un.id = m.unit_id
WHERE pm.opening_qty <> 0 OR pm.received_qty <> 0 OR pm.used_qty <> 0
ORDER BY m.code;

WITH RECURSIVE tree AS (
    SELECT c.id, c.name, c.parent_id, 0 AS level,
           c.name::text AS path
    FROM bm.material_categories c
    WHERE c.parent_id IS NULL
    UNION ALL
    SELECT ch.id, ch.name, ch.parent_id, t.level + 1,
           t.path || ' / ' || ch.name
    FROM bm.material_categories ch
    JOIN tree t ON ch.parent_id = t.id
)
SELECT repeat('    ', t.level) || t.name AS category,
       t.level,
       (SELECT COUNT(*) FROM bm.materials m
        WHERE m.category_id IN (
            SELECT d.id FROM tree d
            WHERE d.path = t.path OR d.path LIKE t.path || ' / %'))
           AS materials_in_branch
FROM tree t
ORDER BY t.path;

SELECT s.name AS supplier, m.code AS material, b.batch_code,
       r.received_on, sm.contract_price, b.unit_price,
       ROUND(100.0 * (b.unit_price - sm.contract_price)
             / sm.contract_price, 2) AS deviation_pct
FROM bm.batches b
JOIN bm.receipts r            ON r.id = b.receipt_id
JOIN bm.suppliers s           ON s.id = r.supplier_id
JOIN bm.materials m           ON m.id = b.material_id
JOIN bm.supplier_materials sm ON sm.supplier_id = r.supplier_id
                             AND sm.material_id = b.material_id
WHERE b.unit_price <> sm.contract_price
ORDER BY abs(b.unit_price - sm.contract_price) / sm.contract_price DESC;

SELECT e.personnel_no, e.full_name, e.position, e.is_active,
       COALESCE(rc.cnt, 0) AS receipts_accepted,
       COALESCE(us.cnt, 0) AS usages_issued
FROM bm.employees e
LEFT JOIN (SELECT received_by, COUNT(*) AS cnt
           FROM bm.receipts GROUP BY received_by) rc
       ON rc.received_by = e.id
LEFT JOIN (SELECT issued_by, COUNT(*) AS cnt
           FROM bm.usages GROUP BY issued_by) us
       ON us.issued_by = e.id
ORDER BY e.personnel_no;

WITH monthly AS (
    SELECT date_trunc('month', u.used_on)::date AS month,
           SUM(u.quantity) AS qty
    FROM bm.usages u
    JOIN bm.batches b   ON b.id = u.batch_id
    JOIN bm.materials m ON m.id = b.material_id
    WHERE m.code = 'CEM-500' AND u.usage_type = 'site'
    GROUP BY 1
)
SELECT to_char(month, 'YYYY-MM') AS month, qty,
       ROUND(AVG(qty) OVER (ORDER BY month
             ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 1) AS moving_avg_3m
FROM monthly
ORDER BY month;

SELECT *
FROM bm.site_consumption(
    (SELECT id FROM bm.construction_sites WHERE code = 'OBJ-01'),
    DATE '2026-07-01', DATE '2026-10-01');

SELECT b.batch_code, b.qty_received, b.qty_remaining,
       b.qty_received - COALESCE(SUM(u.quantity), 0) AS expected_remaining
FROM bm.batches b
LEFT JOIN bm.usages u ON u.batch_id = b.id
GROUP BY b.id, b.batch_code, b.qty_received, b.qty_remaining
HAVING b.qty_remaining <> b.qty_received - COALESCE(SUM(u.quantity), 0);

SELECT a.changed_at, a.changed_by, a.table_name, a.operation, a.row_id,
       a.old_data ->> 'unit_price' AS old_price,
       a.new_data ->> 'unit_price' AS new_price,
       a.old_data ->> 'quantity' AS old_qty,
       a.new_data ->> 'quantity' AS new_qty
FROM bm.audit_log a
ORDER BY a.changed_at DESC, a.id DESC;
