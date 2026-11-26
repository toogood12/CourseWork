CREATE VIEW bm.v_batches AS
SELECT b.id AS batch_id,
       b.receipt_id,
       b.batch_code,
       m.code AS material_code,
       m.name AS material_name,
       c.name AS category,
       un.code AS unit,
       s.name AS supplier,
       w.code AS warehouse_code,
       r.invoice_number,
       r.received_on,
       b.qty_received,
       b.qty_received - b.qty_remaining AS qty_used,
       b.qty_remaining,
       b.unit_price,
       ROUND(b.qty_remaining * b.unit_price, 2) AS remaining_value,
       b.manufactured_on,
       b.expires_on,
       b.expires_on - current_date AS days_to_expiry,
       CASE
           WHEN b.qty_remaining = 0 THEN 'used_up'
           WHEN b.expires_on < current_date THEN 'expired'
           WHEN b.expires_on < current_date + 30 THEN 'expiring'
           ELSE 'ok'
       END AS state
FROM bm.batches b
JOIN bm.receipts r            ON r.id  = b.receipt_id
JOIN bm.suppliers s           ON s.id  = r.supplier_id
JOIN bm.warehouses w          ON w.id  = r.warehouse_id
JOIN bm.materials m           ON m.id  = b.material_id
JOIN bm.material_categories c ON c.id  = m.category_id
JOIN bm.units un              ON un.id = m.unit_id;

CREATE VIEW bm.v_stock AS
SELECT w.code AS warehouse_code,
       w.name AS warehouse_name,
       m.code AS material_code,
       m.name AS material_name,
       un.code AS unit,
       SUM(b.qty_remaining) AS qty_on_hand,
       ROUND(SUM(b.qty_remaining * b.unit_price), 2) AS stock_value,
       COUNT(*) FILTER (WHERE b.qty_remaining > 0) AS active_batches,
       MIN(b.expires_on) FILTER (WHERE b.qty_remaining > 0)
           AS nearest_expiry
FROM bm.batches b
JOIN bm.receipts r   ON r.id  = b.receipt_id
JOIN bm.warehouses w ON w.id  = r.warehouse_id
JOIN bm.materials m  ON m.id  = b.material_id
JOIN bm.units un     ON un.id = m.unit_id
GROUP BY w.code, w.name, m.code, m.name, un.code
HAVING SUM(b.qty_remaining) > 0;

CREATE VIEW bm.v_material_stock_total AS
SELECT m.id AS material_id,
       m.code AS material_code,
       m.name AS material_name,
       un.code AS unit,
       m.min_stock,
       COALESCE(SUM(b.qty_remaining), 0) AS qty_on_hand,
       GREATEST(m.min_stock - COALESCE(SUM(b.qty_remaining), 0), 0)
           AS shortage,
       COALESCE(SUM(b.qty_remaining), 0) < m.min_stock AS below_min
FROM bm.materials m
JOIN bm.units un       ON un.id = m.unit_id
LEFT JOIN bm.batches b ON b.material_id = m.id
WHERE m.is_active
GROUP BY m.id, m.code, m.name, un.code, m.min_stock;

CREATE VIEW bm.v_usage_journal AS
SELECT u.id AS usage_id,
       u.used_on,
       u.usage_type,
       cs.code AS site_code,
       cs.name AS site_name,
       m.code AS material_code,
       m.name AS material_name,
       un.code AS unit,
       b.batch_code,
       w.code AS warehouse_code,
       u.quantity,
       b.unit_price,
       ROUND(u.quantity * b.unit_price, 2) AS cost,
       e.full_name AS issued_by,
       u.note
FROM bm.usages u
JOIN bm.batches b    ON b.id  = u.batch_id
JOIN bm.receipts r   ON r.id  = b.receipt_id
JOIN bm.warehouses w ON w.id  = r.warehouse_id
JOIN bm.materials m  ON m.id  = b.material_id
JOIN bm.units un     ON un.id = m.unit_id
JOIN bm.employees e  ON e.id  = u.issued_by
LEFT JOIN bm.construction_sites cs ON cs.id = u.site_id;
