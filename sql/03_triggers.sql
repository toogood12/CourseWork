CREATE FUNCTION bm.trg_batches_qty()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.qty_remaining := NEW.qty_received;

    ELSIF NEW.qty_received IS DISTINCT FROM OLD.qty_received THEN
        NEW.qty_remaining := OLD.qty_remaining
                             + (NEW.qty_received - OLD.qty_received);
        IF NEW.qty_remaining < 0 THEN
            RAISE EXCEPTION
                'Партію % не можна зменшити до %: уже використано %',
                OLD.batch_code, NEW.qty_received,
                OLD.qty_received - OLD.qty_remaining
                USING ERRCODE = 'BM007';
        END IF;

    ELSIF NEW.qty_remaining IS DISTINCT FROM OLD.qty_remaining
          AND pg_trigger_depth() < 2 THEN
        RAISE EXCEPTION 'Залишок партії % не можна змінювати напряму',
            OLD.batch_code
            USING ERRCODE = 'BM008',
                  HINT = 'Оформіть видачу/списання (bm.usages) '
                      || 'або скоригуйте qty_received';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_batches_qty
BEFORE INSERT OR UPDATE ON bm.batches
FOR EACH ROW EXECUTE FUNCTION bm.trg_batches_qty();

CREATE FUNCTION bm.trg_usages_validate()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_code  text;
    v_expires_on  date;
    v_received_on date;
    v_site_code   text;
    v_site_status text;
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.batch_id <> OLD.batch_id THEN
        RAISE EXCEPTION 'У записі використання не можна змінити партію'
            USING ERRCODE = 'BM005',
                  HINT = 'Видаліть помилковий запис і оформіть новий';
    END IF;

    SELECT b.batch_code, b.expires_on, r.received_on
      INTO v_batch_code, v_expires_on, v_received_on
    FROM bm.batches b JOIN bm.receipts r ON r.id = b.receipt_id
    WHERE b.id = NEW.batch_id;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    IF NEW.used_on < v_received_on THEN
        RAISE EXCEPTION
            'Дата використання % раніше дати надходження партії % (%)',
            NEW.used_on, v_batch_code, v_received_on
            USING ERRCODE = 'BM004';
    END IF;

    IF NEW.usage_type = 'site' THEN
        IF v_expires_on IS NOT NULL AND NEW.used_on > v_expires_on THEN
            RAISE EXCEPTION
                'Партія % прострочена (придатна до %), '
                'видача на об''єкт заборонена',
                v_batch_code, v_expires_on
                USING ERRCODE = 'BM002',
                      HINT = 'Прострочений залишок оформлюють '
                          || 'як списання (write_off)';
        END IF;

        SELECT s.code, s.status INTO v_site_code, v_site_status
        FROM bm.construction_sites s WHERE s.id = NEW.site_id;
        IF FOUND AND v_site_status <> 'active' THEN
            RAISE EXCEPTION
                'Об''єкт % має статус «%», '
                'видача можлива лише на активний об''єкт',
                v_site_code, v_site_status
                USING ERRCODE = 'BM003';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_usages_validate
BEFORE INSERT OR UPDATE ON bm.usages
FOR EACH ROW EXECUTE FUNCTION bm.trg_usages_validate();

CREATE FUNCTION bm.trg_usages_stock()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_need       numeric;
    v_remaining  numeric;
    v_batch_code text;
BEGIN
    IF TG_OP = 'DELETE' THEN
        UPDATE bm.batches
        SET qty_remaining = qty_remaining + OLD.quantity
        WHERE id = OLD.batch_id;
        RETURN NULL;
    END IF;

    v_need := NEW.quantity
              - CASE WHEN TG_OP = 'UPDATE' THEN OLD.quantity ELSE 0 END;
    IF v_need = 0 THEN
        RETURN NULL;
    END IF;

    SELECT b.qty_remaining, b.batch_code INTO v_remaining, v_batch_code
    FROM bm.batches b WHERE b.id = NEW.batch_id
    FOR UPDATE;

    IF v_remaining < v_need THEN
        RAISE EXCEPTION
            'Недостатньо матеріалу в партії %: доступно %, потрібно %',
            v_batch_code, v_remaining, v_need
            USING ERRCODE = 'BM001';
    END IF;

    UPDATE bm.batches SET qty_remaining = qty_remaining - v_need
    WHERE id = NEW.batch_id;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_usages_stock
AFTER INSERT OR UPDATE OF quantity OR DELETE ON bm.usages
FOR EACH ROW EXECUTE FUNCTION bm.trg_usages_stock();

CREATE FUNCTION bm.trg_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_role text := current_setting('role');
BEGIN
    INSERT INTO bm.audit_log (table_name, operation, row_id,
                              old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME,
            TG_OP,
            (to_jsonb(OLD) ->> 'id')::bigint,
            to_jsonb(OLD),
            CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(NEW) END,
            CASE WHEN v_role IS NULL OR v_role = 'none'
                 THEN session_user::text ELSE v_role END);
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_audit_batches_upd
AFTER UPDATE OF unit_price, qty_received ON bm.batches
FOR EACH ROW
WHEN (OLD.unit_price IS DISTINCT FROM NEW.unit_price
      OR OLD.qty_received IS DISTINCT FROM NEW.qty_received)
EXECUTE FUNCTION bm.trg_audit();

CREATE TRIGGER trg_audit_batches_del
AFTER DELETE ON bm.batches
FOR EACH ROW EXECUTE FUNCTION bm.trg_audit();

CREATE TRIGGER trg_audit_usages
AFTER UPDATE OR DELETE ON bm.usages
FOR EACH ROW EXECUTE FUNCTION bm.trg_audit();

CREATE FUNCTION bm.trg_sites_status()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = OLD.status THEN
        RETURN NEW;
    END IF;
    IF NOT ((OLD.status = 'planned'
             AND NEW.status IN ('active', 'completed'))
         OR (OLD.status = 'active' AND NEW.status = 'completed')) THEN
        RAISE EXCEPTION 'Недопустимий перехід статусу об''єкта %: % -> %',
            OLD.code, OLD.status, NEW.status
            USING ERRCODE = 'BM009';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sites_status
BEFORE UPDATE OF status ON bm.construction_sites
FOR EACH ROW EXECUTE FUNCTION bm.trg_sites_status();
