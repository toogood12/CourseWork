DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles
                   WHERE rolname = 'bm_storekeeper') THEN
        CREATE ROLE bm_storekeeper NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles
                   WHERE rolname = 'bm_supply_manager') THEN
        CREATE ROLE bm_supply_manager NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles
                   WHERE rolname = 'bm_analyst') THEN
        CREATE ROLE bm_analyst NOLOGIN;
    END IF;
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO bm_storekeeper, '
                   'bm_supply_manager, bm_analyst', current_database());
END
$$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bm FROM PUBLIC;
REVOKE ALL ON ALL PROCEDURES IN SCHEMA bm FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA bm FROM PUBLIC;

GRANT USAGE ON SCHEMA bm TO bm_storekeeper, bm_supply_manager, bm_analyst;

GRANT SELECT ON bm.units, bm.material_categories, bm.materials,
                bm.suppliers, bm.supplier_materials, bm.warehouses,
                bm.employees, bm.construction_sites,
                bm.receipts, bm.batches, bm.usages,
                bm.v_batches, bm.v_stock, bm.v_material_stock_total,
                bm.v_usage_journal
      TO bm_storekeeper, bm_supply_manager, bm_analyst;

GRANT EXECUTE ON FUNCTION bm.material_stock(integer, integer),
                          bm.site_consumption(integer, date, date),
                          bm.stock_turnover(date, date, integer)
      TO bm_storekeeper, bm_supply_manager, bm_analyst;

GRANT INSERT ON bm.receipts, bm.batches, bm.usages TO bm_storekeeper;
GRANT UPDATE (note) ON bm.usages TO bm_storekeeper;
GRANT DELETE ON bm.usages TO bm_storekeeper;
GRANT EXECUTE ON FUNCTION bm.issue_material(integer, integer, integer,
      numeric, integer, date, text) TO bm_storekeeper;
GRANT EXECUTE ON PROCEDURE bm.register_receipt(integer, integer, text,
      date, integer, jsonb, integer, integer) TO bm_storekeeper;
GRANT EXECUTE ON PROCEDURE bm.write_off_expired(date, integer, integer,
      numeric) TO bm_storekeeper;

GRANT INSERT, UPDATE ON bm.materials, bm.material_categories,
                        bm.suppliers, bm.supplier_materials,
                        bm.construction_sites
      TO bm_supply_manager;
GRANT DELETE ON bm.supplier_materials TO bm_supply_manager;
GRANT UPDATE (unit_price, qty_received, certificate_no) ON bm.batches
      TO bm_supply_manager;

GRANT SELECT ON bm.audit_log TO bm_analyst;
