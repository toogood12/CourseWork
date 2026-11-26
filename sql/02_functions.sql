CREATE FUNCTION bm.material_stock(
    p_material_id  integer,
    p_warehouse_id integer DEFAULT NULL
)
RETURNS numeric
LANGUAGE sql STABLE
AS $$
    SELECT COALESCE(SUM(b.qty_remaining), 0)
    FROM bm.batches  AS b
    JOIN bm.receipts AS r ON r.id = b.receipt_id
    WHERE b.material_id = p_material_id
      AND (p_warehouse_id IS NULL OR r.warehouse_id = p_warehouse_id);
$$;

CREATE FUNCTION bm.site_consumption(
    p_site_id integer,
    p_from    date,
    p_to      date
)
RETURNS TABLE (material_code text, material_name text, unit text,
               total_qty numeric, total_cost numeric)
LANGUAGE sql STABLE
AS $$
    SELECT m.code, m.name, un.code,
           SUM(u.quantity),
           ROUND(SUM(u.quantity * b.unit_price), 2)
    FROM bm.usages    AS u
    JOIN bm.batches   AS b  ON b.id  = u.batch_id
    JOIN bm.materials AS m  ON m.id  = b.material_id
    JOIN bm.units     AS un ON un.id = m.unit_id
    WHERE u.site_id = p_site_id
      AND u.used_on >= p_from AND u.used_on < p_to
    GROUP BY m.code, m.name, un.code
    ORDER BY SUM(u.quantity * b.unit_price) DESC;
$$;

CREATE FUNCTION bm.stock_turnover(
    p_from         date,
    p_to           date,
    p_warehouse_id integer DEFAULT NULL
)
RETURNS TABLE (material_code text, material_name text, unit text,
               opening_qty numeric, received_qty numeric,
               used_qty numeric, closing_qty numeric)
LANGUAGE sql STABLE
AS $$
    WITH moves AS (
        SELECT b.material_id, r.received_on AS move_on,
               b.qty_received AS qty
        FROM bm.batches b JOIN bm.receipts r ON r.id = b.receipt_id
        WHERE p_warehouse_id IS NULL OR r.warehouse_id = p_warehouse_id
        UNION ALL
        SELECT b.material_id, u.used_on, -u.quantity
        FROM bm.usages u
        JOIN bm.batches b  ON b.id = u.batch_id
        JOIN bm.receipts r ON r.id = b.receipt_id
        WHERE p_warehouse_id IS NULL OR r.warehouse_id = p_warehouse_id
    ), agg AS (
        SELECT material_id,
               COALESCE(SUM(qty) FILTER (WHERE move_on < p_from), 0)
                   AS opening_qty,
               COALESCE(SUM(qty) FILTER (WHERE move_on >= p_from
                   AND move_on < p_to AND qty > 0), 0) AS received_qty,
               COALESCE(-SUM(qty) FILTER (WHERE move_on >= p_from
                   AND move_on < p_to AND qty < 0), 0) AS used_qty
        FROM moves
        GROUP BY material_id
    )
    SELECT m.code, m.name, un.code,
           a.opening_qty, a.received_qty, a.used_qty,
           a.opening_qty + a.received_qty - a.used_qty
    FROM agg a
    JOIN bm.materials m ON m.id = a.material_id
    JOIN bm.units un    ON un.id = m.unit_id
    WHERE a.opening_qty <> 0 OR a.received_qty <> 0 OR a.used_qty <> 0
    ORDER BY m.code;
$$;

CREATE FUNCTION bm.issue_material(
    p_material_id  integer,
    p_warehouse_id integer,
    p_site_id      integer,
    p_quantity     numeric,
    p_issued_by    integer,
    p_used_on      date DEFAULT current_date,
    p_note         text DEFAULT NULL
)
RETURNS TABLE (usage_id bigint, batch_code text, quantity numeric,
               expires_on date)
LANGUAGE plpgsql VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_available numeric;
    v_left      numeric := p_quantity;
    v_take      numeric;
    v_mat_code  text;
    r           record;
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION
            'Кількість для видачі повинна бути більшою за нуль '
            '(отримано %)',
            p_quantity
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT m.code INTO v_mat_code
    FROM bm.materials m WHERE m.id = p_material_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Матеріал з id=% не існує', p_material_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    SELECT COALESCE(SUM(t.qty_remaining), 0) INTO v_available
    FROM (
        SELECT b.qty_remaining
        FROM bm.batches b
        JOIN bm.receipts rc ON rc.id = b.receipt_id
        WHERE b.material_id = p_material_id
          AND rc.warehouse_id = p_warehouse_id
          AND b.qty_remaining > 0
          AND rc.received_on <= p_used_on
          AND (b.expires_on IS NULL OR b.expires_on >= p_used_on)
        FOR UPDATE OF b
    ) AS t;

    IF v_available < p_quantity THEN
        RAISE EXCEPTION
            'Недостатньо матеріалу % на складі: доступно %, запитано %',
            v_mat_code, v_available, p_quantity
            USING ERRCODE = 'BM001',
                  HINT = 'Прострочені партії не враховуються; '
                      || 'перевірте інший склад або оформіть надходження';
    END IF;

    FOR r IN
        SELECT b.id, b.batch_code, b.qty_remaining, b.expires_on
        FROM bm.batches b
        JOIN bm.receipts rc ON rc.id = b.receipt_id
        WHERE b.material_id = p_material_id
          AND rc.warehouse_id = p_warehouse_id
          AND b.qty_remaining > 0
          AND rc.received_on <= p_used_on
          AND (b.expires_on IS NULL OR b.expires_on >= p_used_on)
        ORDER BY b.expires_on NULLS LAST, rc.received_on, b.id
    LOOP
        EXIT WHEN v_left <= 0;
        v_take := LEAST(r.qty_remaining, v_left)::numeric(12,3);

        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity,
                               used_on, issued_by, note)
        VALUES (r.id, 'site', p_site_id, v_take,
                p_used_on, p_issued_by, p_note)
        RETURNING id INTO usage_id;

        batch_code := r.batch_code;
        quantity   := v_take;
        expires_on := r.expires_on;
        RETURN NEXT;

        v_left := v_left - v_take;
    END LOOP;
END;
$$;

CREATE PROCEDURE bm.register_receipt(
    IN  p_supplier_id    integer,
    IN  p_warehouse_id   integer,
    IN  p_invoice_number text,
    IN  p_received_on    date,
    IN  p_received_by    integer,
    IN  p_items          jsonb,
    OUT p_receipt_id     integer,
    OUT p_batch_count    integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array'
       OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'Накладна % повинна містити хоча б одну позицію',
            p_invoice_number
            USING ERRCODE = 'BM006';
    END IF;

    INSERT INTO bm.receipts (invoice_number, supplier_id, warehouse_id,
                             received_on, received_by)
    VALUES (p_invoice_number, p_supplier_id, p_warehouse_id,
            p_received_on, p_received_by)
    RETURNING id INTO p_receipt_id;

    INSERT INTO bm.batches (receipt_id, material_id, batch_code,
                            qty_received, qty_remaining, unit_price,
                            manufactured_on, expires_on, certificate_no)
    SELECT p_receipt_id,
           (e.item ->> 'material_id')::integer,
           COALESCE(NULLIF(e.item ->> 'batch_code', ''),
                    format('B%s-%s-%s', to_char(p_received_on, 'YYMMDD'),
                           p_receipt_id, e.n)),
           (e.item ->> 'qty')::numeric,
           (e.item ->> 'qty')::numeric,
           (e.item ->> 'unit_price')::numeric,
           (e.item ->> 'manufactured_on')::date,
           COALESCE((e.item ->> 'expires_on')::date,
                    (e.item ->> 'manufactured_on')::date
                        + m.shelf_life_days),
           e.item ->> 'certificate_no'
    FROM jsonb_array_elements(p_items) WITH ORDINALITY AS e(item, n)
    LEFT JOIN bm.materials m ON m.id = (e.item ->> 'material_id')::integer
    ORDER BY e.n;

    GET DIAGNOSTICS p_batch_count = ROW_COUNT;
END;
$$;

CREATE PROCEDURE bm.write_off_expired(
    IN  p_on_date    date,
    IN  p_issued_by  integer,
    OUT p_batches    integer,
    OUT p_quantity   numeric
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    WITH expired AS (
        SELECT b.id, b.qty_remaining, b.expires_on
        FROM bm.batches b
        WHERE b.expires_on < p_on_date
          AND b.qty_remaining > 0
        ORDER BY b.id
        FOR UPDATE
    ), ins AS (
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity,
                               used_on, issued_by, note)
        SELECT e.id, 'write_off', NULL, e.qty_remaining, p_on_date,
               p_issued_by,
               format('Списання: термін придатності сплив %s',
                      to_char(e.expires_on, 'DD.MM.YYYY'))
        FROM expired e
        RETURNING quantity
    )
    SELECT COUNT(*), COALESCE(SUM(quantity), 0)
    INTO p_batches, p_quantity
    FROM ins;
END;
$$;
