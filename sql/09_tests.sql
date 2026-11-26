DO $$
DECLARE
    c_name constant text := 'Реєстрація накладної процедурою register_receipt';
    c_exp  constant text := '1 накладна, 2 партії; залишок = кількості; термін = виготовлення + 180 дн.';
    v_sup int; v_wh int; v_emp int; v_cem int; v_sand int;
    v_rid int; v_cnt int; v_exp date; v_rem numeric;
BEGIN
    BEGIN
        SELECT id INTO v_sup  FROM bm.suppliers  WHERE edrpou = '38765432';
        SELECT id INTO v_wh   FROM bm.warehouses WHERE code = 'WH-01';
        SELECT id INTO v_emp  FROM bm.employees  WHERE personnel_no = 'EMP-001';
        SELECT id INTO v_cem  FROM bm.materials  WHERE code = 'CEM-500';
        SELECT id INTO v_sand FROM bm.materials  WHERE code = 'SND-RIV';

        CALL bm.register_receipt(v_sup, v_wh, 'TEST-T01', DATE '2026-11-20', v_emp,
             jsonb_build_array(
                 jsonb_build_object('material_id', v_cem,  'qty', 100, 'unit_price', 170, 'manufactured_on', '2026-11-01'),
                 jsonb_build_object('material_id', v_sand, 'qty', 12.5, 'unit_price', 650)),
             v_rid, v_cnt);

        SELECT expires_on, qty_remaining INTO v_exp, v_rem
        FROM bm.batches WHERE receipt_id = v_rid AND material_id = v_cem;

        IF v_cnt <> 2 OR v_rem <> 100 OR v_exp <> DATE '2027-04-30' THEN
            RAISE EXCEPTION 'партій=%, залишок=%, термін=%', v_cnt, v_rem, v_exp USING ERRCODE = 'BMT01';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'BMT00',
              MESSAGE = format('накладна id=%s, партій=%s, залишок=%s, придатна до %s', v_rid, v_cnt, v_rem, v_exp);
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T01|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T01|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Повторний код матеріалу';
    c_exp  constant text := 'unique_violation (23505)';
BEGIN
    BEGIN
        INSERT INTO bm.materials (code, name, category_id, unit_id)
        SELECT 'CEM-500', 'Дублікат', category_id, unit_id FROM bm.materials WHERE code = 'CEM-500';
        RAISE EXCEPTION 'дублікат коду додано' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'PASS|T02|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T02|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Некоректний код ЄДРПОУ (7 цифр)';
    c_exp  constant text := 'check_violation (23514)';
BEGIN
    BEGIN
        INSERT INTO bm.suppliers (name, edrpou) VALUES ('ТОВ «Тест»', '1234567');
        RAISE EXCEPTION 'постачальника з некоректним ЄДРПОУ додано' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS|T03|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T03|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Партія з нульовою кількістю (граничне значення)';
    c_exp  constant text := 'check_violation (23514)';
BEGIN
    BEGIN
        INSERT INTO bm.batches (receipt_id, material_id, batch_code, qty_received, qty_remaining, unit_price)
        SELECT (SELECT MIN(id) FROM bm.receipts), (SELECT id FROM bm.materials WHERE code = 'CEM-500'),
               'TEST-T04', 0, 0, 100;
        RAISE EXCEPTION 'партію з кількістю 0 додано' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS|T04|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T04|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Термін придатності раніше дати виготовлення';
    c_exp  constant text := 'check_violation (batches_dates_order)';
BEGIN
    BEGIN
        INSERT INTO bm.batches (receipt_id, material_id, batch_code, qty_received, qty_remaining, unit_price,
                                manufactured_on, expires_on)
        SELECT (SELECT MIN(id) FROM bm.receipts), (SELECT id FROM bm.materials WHERE code = 'CEM-500'),
               'TEST-T05', 10, 10, 100, DATE '2026-10-01', DATE '2026-09-30';
        RAISE EXCEPTION 'партію з некоректними датами додано' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS|T05|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T05|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Повторний номер накладної того самого постачальника';
    c_exp  constant text := 'unique_violation (receipts_supplier_invoice_uq)';
BEGIN
    BEGIN
        INSERT INTO bm.receipts (invoice_number, supplier_id, warehouse_id, received_on, received_by)
        SELECT invoice_number, supplier_id, warehouse_id, DATE '2026-11-20', received_by
        FROM bm.receipts WHERE invoice_number = 'ВН-0112';
        RAISE EXCEPTION 'дублікат накладної додано' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'PASS|T06|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T06|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видача понад залишок партії';
    c_exp  constant text := 'BM001; залишок партії не змінився (290)';
    v_before numeric; v_after numeric;
BEGIN
    SELECT qty_remaining INTO v_before FROM bm.batches WHERE batch_code = 'B-2610-001';
    BEGIN
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
        SELECT b.id, 'site', s.id, v_before + 1, DATE '2026-11-25', 1
        FROM bm.batches b, bm.construction_sites s
        WHERE b.batch_code = 'B-2610-001' AND s.code = 'OBJ-01';
        RAISE EXCEPTION 'видачу понад залишок прийнято' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN SQLSTATE 'BM001' THEN
        SELECT qty_remaining INTO v_after FROM bm.batches WHERE batch_code = 'B-2610-001';
        IF v_after <> v_before THEN
            RAISE EXCEPTION 'залишок змінився: % -> %', v_before, v_after USING ERRCODE = 'BMT01';
        END IF;
        RAISE NOTICE 'PASS|T07|%|%|% Залишок: %', c_name, c_exp, SQLERRM, v_after;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T07|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видача простроченої партії на об''єкт';
    c_exp  constant text := 'BM002 для видачі; списання (write_off) тієї ж партії дозволене';
    v_msg text;
BEGIN
    BEGIN
        BEGIN
            INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
            SELECT b.id, 'site', s.id, 10, DATE '2026-11-20', 1
            FROM bm.batches b, bm.construction_sites s
            WHERE b.batch_code = 'B-2605-006' AND s.code = 'OBJ-01';
            RAISE EXCEPTION 'прострочену партію видано' USING ERRCODE = 'BMT01';
        EXCEPTION WHEN SQLSTATE 'BM002' THEN
            v_msg := SQLERRM;
        END;
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by, note)
        SELECT b.id, 'write_off', NULL, 10, DATE '2026-11-20', 1, 'Тест списання'
        FROM bm.batches b WHERE b.batch_code = 'B-2605-006';
        RAISE EXCEPTION USING ERRCODE = 'BMT00', MESSAGE = v_msg || ' Списання виконано.';
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T08|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T08|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видача на завершений об''єкт';
    c_exp  constant text := 'BM003';
BEGIN
    BEGIN
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
        SELECT b.id, 'site', s.id, 1, DATE '2026-11-20', 1
        FROM bm.batches b, bm.construction_sites s
        WHERE b.batch_code = 'B-2610-001' AND s.code = 'OBJ-04';
        RAISE EXCEPTION 'видачу на завершений об''єкт прийнято' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN SQLSTATE 'BM003' THEN
        RAISE NOTICE 'PASS|T09|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T09|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Використання раніше дати надходження партії';
    c_exp  constant text := 'BM004';
BEGIN
    BEGIN
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
        SELECT b.id, 'site', s.id, 1, DATE '2026-09-30', 1
        FROM bm.batches b, bm.construction_sites s
        WHERE b.batch_code = 'B-2610-001' AND s.code = 'OBJ-01';
        RAISE EXCEPTION 'видачу до надходження прийнято' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN SQLSTATE 'BM004' THEN
        RAISE NOTICE 'PASS|T10|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T10|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видача на об''єкт без зазначення об''єкта';
    c_exp  constant text := 'check_violation (usages_type_site)';
BEGIN
    BEGIN
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
        SELECT b.id, 'site', NULL, 1, DATE '2026-11-20', 1
        FROM bm.batches b WHERE b.batch_code = 'B-2610-001';
        RAISE EXCEPTION 'видачу без об''єкта прийнято' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS|T11|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T11|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видалення матеріалу, який має партії (ON DELETE RESTRICT)';
    c_exp  constant text := 'foreign_key_violation (23503) за ключем batches_material_id_fkey';
BEGIN
    BEGIN
        DELETE FROM bm.supplier_materials
        WHERE material_id = (SELECT id FROM bm.materials WHERE code = 'ARM-12');
        DELETE FROM bm.materials WHERE code = 'ARM-12';
        RAISE EXCEPTION 'матеріал з історією видалено' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN foreign_key_violation THEN
        IF SQLERRM NOT LIKE '%batches_material_id_fkey%' THEN
            RAISE EXCEPTION 'спрацював інший ключ: %', SQLERRM USING ERRCODE = 'BMT01';
        END IF;
        RAISE NOTICE 'PASS|T12|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T12|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видача зменшує залишок, видалення повертає його і пише аудит';
    c_exp  constant text := '250 -> 230 -> 250; +1 запис DELETE в audit_log';
    v_r0 numeric; v_r1 numeric; v_r2 numeric; v_uid bigint; v_audit int;
BEGIN
    BEGIN
        SELECT qty_remaining INTO v_r0 FROM bm.batches WHERE batch_code = 'B-2611-004';
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
        SELECT b.id, 'site', s.id, 20, DATE '2026-11-25', 1
        FROM bm.batches b, bm.construction_sites s
        WHERE b.batch_code = 'B-2611-004' AND s.code = 'OBJ-02'
        RETURNING id INTO v_uid;
        SELECT qty_remaining INTO v_r1 FROM bm.batches WHERE batch_code = 'B-2611-004';
        DELETE FROM bm.usages WHERE id = v_uid;
        SELECT qty_remaining INTO v_r2 FROM bm.batches WHERE batch_code = 'B-2611-004';
        SELECT COUNT(*) INTO v_audit FROM bm.audit_log WHERE table_name = 'usages' AND operation = 'DELETE' AND row_id = v_uid;
        IF v_r1 <> v_r0 - 20 OR v_r2 <> v_r0 OR v_audit <> 1 THEN
            RAISE EXCEPTION '% -> % -> %, аудит=%', v_r0, v_r1, v_r2, v_audit USING ERRCODE = 'BMT01';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'BMT00', MESSAGE = format('%s -> %s -> %s; записів аудиту: %s', v_r0, v_r1, v_r2, v_audit);
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T13|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T13|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Пряма зміна денормалізованого залишку';
    c_exp  constant text := 'BM008';
BEGIN
    BEGIN
        UPDATE bm.batches SET qty_remaining = qty_remaining + 100 WHERE batch_code = 'B-2610-001';
        RAISE EXCEPTION 'залишок змінено напряму' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN SQLSTATE 'BM008' THEN
        RAISE NOTICE 'PASS|T14|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T14|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Видача за правилом FEFO (функція issue_material)';
    c_exp  constant text := 'B-2610-001: 290, B-2611-004: 60; прострочена B-2605-006 пропущена';
    v_res text;
BEGIN
    BEGIN
        SELECT string_agg(f.batch_code || ': ' || f.quantity::text, ', ' ORDER BY f.usage_id) INTO v_res
        FROM bm.issue_material(
            (SELECT id FROM bm.materials          WHERE code = 'CEM-500'),
            (SELECT id FROM bm.warehouses         WHERE code = 'WH-01'),
            (SELECT id FROM bm.construction_sites WHERE code = 'OBJ-03'),
            350, 1, DATE '2026-11-25') AS f;
        IF v_res IS DISTINCT FROM 'B-2610-001: 290.000, B-2611-004: 60.000' THEN
            RAISE EXCEPTION 'розподіл: %', v_res USING ERRCODE = 'BMT01';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'BMT00', MESSAGE = v_res;
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T15|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T15|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Атомарність: накладна з помилковою позицією не зберігається';
    c_exp  constant text := 'check_violation; немає ні шапки, ні першої (коректної) позиції';
    v_rid int; v_cnt int; v_left int; v_msg text;
BEGIN
    BEGIN
        CALL bm.register_receipt(2, 1, 'TEST-T16', DATE '2026-11-20', 1,
             '[{"material_id": 6, "qty": 50, "unit_price": 170},
               {"material_id": 5, "qty": 0,  "unit_price": 4000}]'::jsonb,
             v_rid, v_cnt);
        RAISE EXCEPTION 'накладну з qty = 0 збережено' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN check_violation THEN
        v_msg := SQLERRM;
    END;
    SELECT COUNT(*) INTO v_left FROM bm.receipts WHERE invoice_number = 'TEST-T16';
    IF v_left <> 0 THEN
        RAISE EXCEPTION 'залишилось накладних: %', v_left USING ERRCODE = 'BMT01';
    END IF;
    RAISE NOTICE 'PASS|T16|%|%|% Накладних TEST-T16 у БД: %', c_name, c_exp, v_msg, v_left;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T16|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Недопустимий перехід статусу об''єкта completed -> active';
    c_exp  constant text := 'BM009';
BEGIN
    BEGIN
        UPDATE bm.construction_sites SET status = 'active' WHERE code = 'OBJ-04';
        RAISE EXCEPTION 'завершений об''єкт відкрито' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN SQLSTATE 'BM009' THEN
        RAISE NOTICE 'PASS|T17|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T17|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Роль bm_analyst: читання дозволено, запис заборонено';
    c_exp  constant text := 'SELECT з v_stock виконано; INSERT у usages — insufficient_privilege (42501)';
    v_rows int; v_msg text;
BEGIN
    BEGIN
        SET LOCAL ROLE bm_analyst;
        SELECT COUNT(*) INTO v_rows FROM bm.v_stock;
        BEGIN
            INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
            VALUES (1, 'site', 1, 1, DATE '2026-11-25', 1);
            RAISE EXCEPTION 'аналітик вставив рядок' USING ERRCODE = 'BMT01';
        EXCEPTION WHEN insufficient_privilege THEN
            v_msg := SQLERRM;
        END;
        RAISE EXCEPTION USING ERRCODE = 'BMT00',
              MESSAGE = format('від імені %s прочитано %s рядків; %s', current_user, v_rows, v_msg);
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T18|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T18|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Роль bm_storekeeper: видача дозволена, зміна цін і журналу аудиту — ні';
    c_exp  constant text := 'issue_material виконано; UPDATE batches.unit_price і DELETE audit_log — 42501';
    v_cnt int; v_m1 text; v_m2 text;
BEGIN
    BEGIN
        SET LOCAL ROLE bm_storekeeper;
        SELECT COUNT(*) INTO v_cnt
        FROM bm.issue_material(
            (SELECT id FROM bm.materials          WHERE code = 'ARM-12'),
            (SELECT id FROM bm.warehouses         WHERE code = 'WH-02'),
            (SELECT id FROM bm.construction_sites WHERE code = 'OBJ-01'),
            0.5, 2, DATE '2026-11-25');
        BEGIN
            UPDATE bm.batches SET unit_price = 1 WHERE batch_code = 'B-2611-001';
            RAISE EXCEPTION 'комірник змінив ціну' USING ERRCODE = 'BMT01';
        EXCEPTION WHEN insufficient_privilege THEN
            v_m1 := SQLERRM;
        END;
        BEGIN
            DELETE FROM bm.audit_log;
            RAISE EXCEPTION 'комірник очистив аудит' USING ERRCODE = 'BMT01';
        EXCEPTION WHEN insufficient_privilege THEN
            v_m2 := SQLERRM;
        END;
        RAISE EXCEPTION USING ERRCODE = 'BMT00',
              MESSAGE = format('від імені %s створено записів: %s; %s; %s', current_user, v_cnt, v_m1, v_m2);
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T19|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T19|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Роль bm_supply_manager: коригування ціни партії з аудитом';
    c_exp  constant text := 'UPDATE виконано; в audit_log changed_by = bm_supply_manager';
    v_who text;
BEGIN
    BEGIN
        SET LOCAL ROLE bm_supply_manager;
        UPDATE bm.batches SET unit_price = 34000 WHERE batch_code = 'B-2611-001';
        RESET ROLE;
        SELECT changed_by INTO v_who FROM bm.audit_log ORDER BY id DESC LIMIT 1;
        IF v_who IS DISTINCT FROM 'bm_supply_manager' THEN
            RAISE EXCEPTION 'автор зміни: %', v_who USING ERRCODE = 'BMT01';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'BMT00', MESSAGE = 'ціну змінено; автор у журналі: ' || v_who;
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T20|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T20|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Процедура write_off_expired';
    c_exp  constant text := 'на 26.11.2026 списано 2 партії, 55 од.; прострочених залишків не лишилось';
    v_b int; v_q numeric; v_left int;
BEGIN
    BEGIN
        CALL bm.write_off_expired(DATE '2026-11-26', 1, v_b, v_q);
        SELECT COUNT(*) INTO v_left FROM bm.batches WHERE expires_on < DATE '2026-11-26' AND qty_remaining > 0;
        IF v_b <> 2 OR v_q <> 55 OR v_left <> 0 THEN
            RAISE EXCEPTION 'партій=%, кількість=%, залишилось=%', v_b, v_q, v_left USING ERRCODE = 'BMT01';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'BMT00', MESSAGE = format('списано партій: %s, кількість: %s', v_b, v_q);
    EXCEPTION WHEN SQLSTATE 'BMT00' THEN
        RAISE NOTICE 'PASS|T21|%|%|%', c_name, c_exp, SQLERRM;
    END;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T21|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Багаторядковий INSERT, що сумарно перевищує залишок';
    c_exp  constant text := 'BM001 на другому рядку; не збережено жодного рядка';
    v_before int; v_after int; v_msg text;
BEGIN
    SELECT COUNT(*) INTO v_before FROM bm.usages;
    BEGIN
        INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
        SELECT b.id, 'site', s.id, 1.5, DATE '2026-11-25', 1
        FROM bm.batches b, bm.construction_sites s, generate_series(1, 2)
        WHERE b.batch_code = 'B-2608-002' AND s.code = 'OBJ-03';
        RAISE EXCEPTION 'перевитрату прийнято' USING ERRCODE = 'BMT01';
    EXCEPTION WHEN SQLSTATE 'BM001' THEN
        v_msg := SQLERRM;
    END;
    SELECT COUNT(*) INTO v_after FROM bm.usages;
    IF v_after <> v_before THEN
        RAISE EXCEPTION 'кількість записів змінилась: % -> %', v_before, v_after USING ERRCODE = 'BMT01';
    END IF;
    RAISE NOTICE 'PASS|T22|%|%|% Записів: % -> %', c_name, c_exp, v_msg, v_before, v_after;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T22|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;

DO $$
DECLARE
    c_name constant text := 'Узгодженість денормалізованого залишку з історією';
    c_exp  constant text := '0 партій з розбіжністю';
    v_bad int;
BEGIN
    SELECT COUNT(*) INTO v_bad
    FROM bm.batches b
    WHERE b.qty_remaining <> b.qty_received
          - COALESCE((SELECT SUM(u.quantity) FROM bm.usages u WHERE u.batch_id = b.id), 0);
    IF v_bad <> 0 THEN
        RAISE EXCEPTION 'партій з розбіжністю: %', v_bad USING ERRCODE = 'BMT01';
    END IF;
    RAISE NOTICE 'PASS|T23|%|%|партій з розбіжністю: %', c_name, c_exp, v_bad;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL|T23|%|%|% (%)', c_name, c_exp, SQLERRM, SQLSTATE;
END
$$;
