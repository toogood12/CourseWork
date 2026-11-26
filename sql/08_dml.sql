BEGIN;

INSERT INTO bm.materials (code, name, category_id, unit_id, min_stock, shelf_life_days)
SELECT 'CEM-SRC', 'Цемент сульфатостійкий ПЦ I-500-СС, 25 кг', c.id, u.id, 50, 180
FROM bm.material_categories c, bm.units u
WHERE c.name = 'Цемент' AND u.code = 'міш'
RETURNING id, code, name, min_stock;

INSERT INTO bm.supplier_materials (supplier_id, material_id, contract_price, lead_time_days)
SELECT s.id, m.id, v.price, v.lead
FROM (VALUES ('38765432', 'CEM-500', 172.00, 1),
             ('38765432', 'CEM-SRC', 210.00, 3))
     AS v(edrpou, material, price, lead)
JOIN bm.suppliers s ON s.edrpou = v.edrpou
JOIN bm.materials m ON m.code = v.material
ON CONFLICT (supplier_id, material_id)
DO UPDATE SET contract_price = EXCLUDED.contract_price,
              lead_time_days = EXCLUDED.lead_time_days
RETURNING supplier_id, material_id, contract_price, (xmax = 0) AS inserted;

UPDATE bm.batches SET unit_price = 4000.00
WHERE batch_code = 'B-2610-002'
RETURNING batch_code, unit_price;

SELECT table_name, operation, old_data ->> 'unit_price' AS old_price, new_data ->> 'unit_price' AS new_price
FROM bm.audit_log ORDER BY id DESC LIMIT 1;

DELETE FROM bm.usages u
USING bm.batches b
WHERE b.id = u.batch_id AND b.batch_code = 'B-2611-003'
RETURNING u.id, b.batch_code, u.quantity,
          (SELECT qty_remaining FROM bm.batches WHERE batch_code = 'B-2611-003') AS remaining_seen_in_statement;

SELECT batch_code, qty_received, qty_remaining FROM bm.batches WHERE batch_code = 'B-2611-003';

CALL bm.register_receipt(6, 1, 'ТІ-2026/015', DATE '2026-11-25', 1,
    '[{"material_id": 12, "qty": 250, "unit_price": 185.00, "certificate_no": "UA.TI.1501"},
      {"material_id": 11, "qty": 120, "unit_price": 92.00}]'::jsonb,
    NULL, NULL);

SELECT batch_code, material_code, qty_received, qty_remaining, unit_price
FROM bm.v_batches WHERE invoice_number = 'ТІ-2026/015' ORDER BY batch_code;

SELECT *
FROM bm.issue_material(
    (SELECT id FROM bm.materials          WHERE code = 'CEM-500'),
    (SELECT id FROM bm.warehouses         WHERE code = 'WH-01'),
    (SELECT id FROM bm.construction_sites WHERE code = 'OBJ-03'),
    350,
    (SELECT id FROM bm.employees          WHERE personnel_no = 'EMP-001'),
    DATE '2026-11-25',
    'Видача через FEFO');

CALL bm.write_off_expired(DATE '2026-11-26', 1, NULL, NULL);

SELECT used_on, batch_code, material_code, quantity, usage_type, note
FROM bm.v_usage_journal WHERE usage_type = 'write_off' ORDER BY usage_id;

UPDATE bm.construction_sites SET status = 'active'
WHERE code = 'OBJ-05'
RETURNING code, status;

ROLLBACK;
