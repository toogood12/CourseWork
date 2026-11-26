DROP SCHEMA IF EXISTS bm CASCADE;

CREATE SCHEMA bm;

CREATE TABLE bm.units (
    id    smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code  text NOT NULL UNIQUE,
    name  text NOT NULL CHECK (btrim(name) <> '')
);

CREATE TABLE bm.material_categories (
    id         integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name       text NOT NULL UNIQUE CHECK (btrim(name) <> ''),
    parent_id  integer REFERENCES bm.material_categories(id)
               ON DELETE RESTRICT,
    CONSTRAINT categories_not_self_parent
        CHECK (parent_id IS NULL OR parent_id <> id)
);

CREATE TABLE bm.materials (
    id               integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code             text NOT NULL UNIQUE
                     CHECK (code ~ '^[A-Z0-9-]{3,20}$'),
    name             text NOT NULL CHECK (btrim(name) <> ''),
    category_id      integer NOT NULL
                     REFERENCES bm.material_categories(id)
                     ON DELETE RESTRICT,
    unit_id          smallint NOT NULL
                     REFERENCES bm.units(id) ON DELETE RESTRICT,
    min_stock        numeric(12,3) NOT NULL DEFAULT 0
                     CHECK (min_stock >= 0),
    shelf_life_days  integer CHECK (shelf_life_days > 0),
    is_active        boolean NOT NULL DEFAULT true
);

CREATE TABLE bm.suppliers (
    id         integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name       text NOT NULL CHECK (btrim(name) <> ''),
    edrpou     text NOT NULL UNIQUE CHECK (edrpou ~ '^[0-9]{8}$'),
    phone      text CHECK (phone ~ '^\+380[0-9]{9}$'),
    email      text CHECK (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    address    text,
    is_active  boolean NOT NULL DEFAULT true
);

CREATE TABLE bm.supplier_materials (
    supplier_id     integer NOT NULL
                    REFERENCES bm.suppliers(id) ON DELETE CASCADE,
    material_id     integer NOT NULL
                    REFERENCES bm.materials(id) ON DELETE RESTRICT,
    contract_price  numeric(12,2) NOT NULL CHECK (contract_price > 0),
    lead_time_days  integer NOT NULL DEFAULT 3
                    CHECK (lead_time_days BETWEEN 0 AND 365),
    PRIMARY KEY (supplier_id, material_id)
);

CREATE TABLE bm.warehouses (
    id       smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code     text NOT NULL UNIQUE,
    name     text NOT NULL CHECK (btrim(name) <> ''),
    address  text
);

CREATE TABLE bm.employees (
    id            integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    personnel_no  text NOT NULL UNIQUE,
    full_name     text NOT NULL CHECK (btrim(full_name) <> ''),
    position      text NOT NULL CHECK (position IN
                  ('storekeeper', 'foreman', 'supply_manager')),
    is_active     boolean NOT NULL DEFAULT true
);

CREATE TABLE bm.construction_sites (
    id          integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code        text NOT NULL UNIQUE,
    name        text NOT NULL CHECK (btrim(name) <> ''),
    address     text,
    status      text NOT NULL DEFAULT 'active'
                CHECK (status IN ('planned', 'active', 'completed')),
    foreman_id  integer REFERENCES bm.employees(id) ON DELETE SET NULL
);

CREATE TABLE bm.receipts (
    id              integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    invoice_number  text NOT NULL CHECK (btrim(invoice_number) <> ''),
    supplier_id     integer NOT NULL
                    REFERENCES bm.suppliers(id) ON DELETE RESTRICT,
    warehouse_id    smallint NOT NULL
                    REFERENCES bm.warehouses(id) ON DELETE RESTRICT,
    received_on     date NOT NULL,
    received_by     integer NOT NULL
                    REFERENCES bm.employees(id) ON DELETE RESTRICT,
    note            text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT receipts_supplier_invoice_uq
        UNIQUE (supplier_id, invoice_number)
);

CREATE TABLE bm.batches (
    id               integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    receipt_id       integer NOT NULL
                     REFERENCES bm.receipts(id) ON DELETE CASCADE,
    material_id      integer NOT NULL
                     REFERENCES bm.materials(id) ON DELETE RESTRICT,
    batch_code       text NOT NULL UNIQUE,
    qty_received     numeric(12,3) NOT NULL CHECK (qty_received > 0),
    qty_remaining    numeric(12,3) NOT NULL,
    unit_price       numeric(12,2) NOT NULL CHECK (unit_price >= 0),
    manufactured_on  date,
    expires_on       date,
    certificate_no   text,
    CONSTRAINT batches_remaining_range
        CHECK (qty_remaining >= 0 AND qty_remaining <= qty_received),
    CONSTRAINT batches_dates_order
        CHECK (expires_on IS NULL OR manufactured_on IS NULL
               OR expires_on >= manufactured_on)
);

CREATE TABLE bm.usages (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_id    integer NOT NULL
                REFERENCES bm.batches(id) ON DELETE RESTRICT,
    usage_type  text NOT NULL CHECK (usage_type IN ('site', 'write_off')),
    site_id     integer
                REFERENCES bm.construction_sites(id) ON DELETE RESTRICT,
    quantity    numeric(12,3) NOT NULL CHECK (quantity > 0),
    used_on     date NOT NULL,
    issued_by   integer NOT NULL
                REFERENCES bm.employees(id) ON DELETE RESTRICT,
    note        text,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT usages_type_site CHECK (
        (usage_type = 'site' AND site_id IS NOT NULL)
        OR (usage_type = 'write_off' AND site_id IS NULL
            AND note IS NOT NULL AND btrim(note) <> '')
    )
);

CREATE TABLE bm.audit_log (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name  text NOT NULL,
    operation   text NOT NULL
                CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    row_id      bigint NOT NULL,
    old_data    jsonb,
    new_data    jsonb,
    changed_by  text NOT NULL DEFAULT session_user,
    changed_at  timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX batches_material_idx ON bm.batches (material_id);
CREATE INDEX batches_receipt_idx ON bm.batches (receipt_id);
CREATE INDEX usages_batch_idx ON bm.usages (batch_id);
CREATE INDEX usages_site_date_idx ON bm.usages (site_id, used_on)
    WHERE site_id IS NOT NULL;
CREATE INDEX receipts_date_idx ON bm.receipts (received_on);
CREATE INDEX batches_expiry_idx ON bm.batches (expires_on)
    WHERE qty_remaining > 0 AND expires_on IS NOT NULL;
