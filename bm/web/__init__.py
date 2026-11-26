import datetime as dt
import decimal
import json
import time

import psycopg
from flask import (
    Flask,
    flash,
    g,
    redirect,
    render_template,
    request,
    session,
    url_for,
)

from .. import db
from ..config import settings
from ..queries import list_queries
from ..tests_runner import run_tests

ROLE_LABELS = {
    "owner": "Власник БД (усі права)",
    "bm_storekeeper": "Комірник",
    "bm_supply_manager": "Менеджер з постачання",
    "bm_analyst": "Аналітик (лише читання)",
}

LABELS = {
    "code": "Код",
    "name": "Назва",
    "unit": "Од.",
    "min_stock": "Мін. залишок",
    "material_code": "Матеріал",
    "material_name": "Найменування",
    "material": "Матеріал",
    "warehouse_code": "Склад",
    "warehouse_name": "Склад",
    "qty_on_hand": "Залишок",
    "stock_value": "Вартість, грн",
    "active_batches": "Партій",
    "nearest_expiry": "Найближчий термін",
    "batch_code": "Партія",
    "batch_id": "ID партії",
    "receipt_id": "ID накладної",
    "category": "Категорія",
    "supplier": "Постачальник",
    "invoice_number": "Накладна",
    "received_on": "Дата надходження",
    "qty_received": "Надійшло",
    "qty_used": "Використано",
    "qty_remaining": "Залишок",
    "unit_price": "Ціна, грн",
    "remaining_value": "Вартість залишку",
    "manufactured_on": "Виготовлено",
    "expires_on": "Придатна до",
    "days_to_expiry": "Днів до кінця",
    "state": "Стан",
    "usage_id": "ID",
    "used_on": "Дата",
    "usage_type": "Операція",
    "site_code": "Об'єкт",
    "site_name": "Назва об'єкта",
    "quantity": "Кількість",
    "cost": "Вартість, грн",
    "issued_by": "Оформив",
    "note": "Примітка",
    "shortage": "Дефіцит",
    "below_min": "Нижче мінімуму",
    "opening_qty": "Залишок на початок",
    "received_qty": "Надійшло",
    "used_qty": "Витрачено",
    "closing_qty": "Залишок на кінець",
    "total_qty": "Кількість",
    "total_cost": "Вартість, грн",
    "received_by": "Прийняв",
    "batches": "Партій",
    "total_uah": "Сума, грн",
    "status": "Стан",
    "cost_uah": "Вартість, грн",
    "operations": "Операцій",
    "site": "Об'єкт",
    "prev_price": "Попередня ціна",
    "diff": "Зміна, грн",
    "diff_pct": "Зміна, %",
    "invoices": "Накладних",
    "share_pct": "Частка, %",
    "month": "Місяць",
    "qty": "Кількість",
    "avg_price": "Середня ціна",
    "contract_price": "Договірна ціна",
    "deviation_pct": "Відхилення, %",
    "full_name": "ПІБ",
    "position": "Посада",
    "is_active": "Активний",
    "rank": "Місце",
    "cumulative_qty": "Накопичено, од.",
    "cumulative_cost": "Накопичено, грн",
    "to_order": "Дозамовити",
    "category_path": "Категорія",
    "shelf_life_days": "Термін зберігання, дн.",
    "edrpou": "ЄДРПОУ",
    "phone": "Телефон",
    "price_positions": "Позицій у прайсі",
    "level": "Рівень",
    "materials_in_branch": "Матеріалів у гілці",
    "receipts_accepted": "Прийнято накладних",
    "usages_issued": "Оформлено видач",
    "moving_avg_3m": "Ковзне середнє (3 міс.)",
    "personnel_no": "Таб. №",
    "rank_by_operations": "Місце за операціями",
    "expected_remaining": "Очікуваний залишок",
    "binders": "В'яжучі, грн",
    "metal": "Метал, грн",
    "walls": "Стінові, грн",
    "other": "Інше, грн",
    "changed_at": "Момент",
    "changed_by": "Хто",
    "table_name": "Таблиця",
    "operation": "Операція",
    "row_id": "Рядок",
    "old_price": "Стара ціна",
    "new_price": "Нова ціна",
    "old_qty": "Стара к-сть",
    "new_qty": "Нова к-сть",
    "inserted": "Вставлено",
}

STATE_LABELS = {
    "used_up": "використано",
    "expired": "прострочено",
    "expiring": "спливає ≤30 дн.",
    "ok": "норма",
    "site": "видача",
    "write_off": "списання",
    "planned": "планується",
    "active": "активний",
    "completed": "завершений",
    "storekeeper": "комірник",
    "foreman": "прораб",
    "supply_manager": "менеджер з постачання",
}


def fmt(value):
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "так" if value else "ні"
    if isinstance(value, decimal.Decimal):
        if value == value.to_integral():
            return f"{int(value):,}".replace(",", " ")
        text = f"{value:,.3f}".rstrip("0").rstrip(".")
        return text.replace(",", " ").replace(".", ",")
    if isinstance(value, float):
        return f"{value:,.3f}".replace(",", " ").replace(".", ",")
    if isinstance(value, int):
        return str(value)
    if isinstance(value, dt.datetime):
        return value.strftime("%d.%m.%Y %H:%M")
    if isinstance(value, dt.date):
        return value.strftime("%d.%m.%Y")
    if isinstance(value, str) and value in STATE_LABELS:
        return STATE_LABELS[value]
    return str(value)


def create_app() -> Flask:
    app = Flask(__name__)
    app.secret_key = settings.secret_key
    app.jinja_env.filters["fmt"] = fmt
    app.jinja_env.filters["label"] = lambda c: LABELS.get(c, c)
    app.jinja_env.globals.update(zip=zip)

    def conn():
        if "conn" not in g:
            g.conn = db.connect(role=session.get("role", "owner"))
        return g.conn

    @app.teardown_appcontext
    def close_conn(_exc):
        c = g.pop("conn", None)
        if c is not None:
            try:
                c.rollback()
            finally:
                c.close()

    @app.context_processor
    def inject():
        return dict(
            current_role=session.get("role", "owner"),
            role_labels=ROLE_LABELS,
            dbname=settings.dbname,
            today=dt.date.today(),
        )

    def q(sql, params=None):
        return db.fetch(conn(), sql, params)

    def opt(sql, params=None):
        return q(sql, params)[1]

    def fail(exc):
        conn().rollback()
        flash(db.error_text(exc), "error")

    def none_if_empty(v):
        return v if v not in ("", None) else None

    def page(title, columns=None, rows=None, **kw):
        return render_template(
            "table.html",
            title=title,
            columns=columns or [],
            rows=rows or [],
            **kw,
        )

    @app.errorhandler(psycopg.Error)
    def db_error(exc):
        status = 403 if getattr(exc, "sqlstate", None) == "42501" else 500
        return render_template(
            "error.html", message=db.error_text(exc)
        ), status

    @app.post("/role")
    def set_role():
        role = request.form.get("role", "owner")
        if role in db.APP_ROLES:
            session["role"] = role
            flash(f"Поточна роль: {ROLE_LABELS[role]}", "info")
        return redirect(request.referrer or url_for("index"))

    @app.get("/")
    def index():
        kpi = db.fetch_dicts(
            conn(),
            """
            SELECT (SELECT COUNT(*) FROM bm.materials WHERE is_active)                         AS materials,
                   (SELECT COUNT(*) FROM bm.batches WHERE qty_remaining > 0)                   AS batches,
                   (SELECT COALESCE(SUM(stock_value), 0) FROM bm.v_stock)                      AS stock_value,
                   (SELECT COUNT(*) FROM bm.v_material_stock_total WHERE below_min)            AS low_stock,
                   (SELECT COUNT(*) FROM bm.v_batches WHERE qty_remaining > 0 AND state = 'expired')  AS expired,
                   (SELECT COUNT(*) FROM bm.v_batches WHERE qty_remaining > 0 AND state = 'expiring') AS expiring
        """,
        )[0]
        low = q("""SELECT material_code, material_name, unit, min_stock, qty_on_hand, shortage
                   FROM bm.v_material_stock_total WHERE below_min ORDER BY shortage DESC""")
        exp = q("""SELECT batch_code, material_code, warehouse_code, qty_remaining, unit, expires_on, state
                   FROM bm.v_batches WHERE qty_remaining > 0 AND state IN ('expired', 'expiring')
                   ORDER BY expires_on""")
        last = q("""SELECT used_on, usage_type, site_code, material_code, quantity, unit, cost, issued_by
                    FROM bm.v_usage_journal ORDER BY used_on DESC, usage_id DESC LIMIT 10""")
        return render_template(
            "index.html", kpi=kpi, low=low, exp=exp, last=last
        )

    @app.get("/stock")
    def stock():
        wh = none_if_empty(request.args.get("warehouse"))
        cols, rows = q(
            """SELECT * FROM bm.v_stock WHERE (%s::text IS NULL OR warehouse_code = %s::text)
                          ORDER BY warehouse_code, material_code""",
            (wh, wh),
        )
        total = sum(
            (r[cols.index("stock_value")] for r in rows), decimal.Decimal(0)
        )
        filters = [
            dict(
                name="warehouse",
                label="Склад",
                type="select",
                value=wh or "",
                options=[("", "усі")]
                + opt(
                    "SELECT code, code || ' — ' || name FROM bm.warehouses ORDER BY code"
                ),
            )
        ]
        return page(
            "Залишки на складах",
            cols,
            rows,
            filters=filters,
            subtitle=f"Загальна вартість залишків: {fmt(total)} грн (представлення bm.v_stock)",
        )

    @app.get("/materials")
    def materials():
        cols, rows = q("""
            SELECT m.code, m.name, COALESCE(p.name || ' / ', '') || c.name AS category, t.unit,
                   t.min_stock, t.qty_on_hand, t.shortage, t.below_min
            FROM bm.materials m
            JOIN bm.material_categories c ON c.id = m.category_id
            LEFT JOIN bm.material_categories p ON p.id = c.parent_id
            JOIN bm.v_material_stock_total t ON t.material_id = m.id
            ORDER BY category, m.code""")
        return page(
            "Номенклатура матеріалів",
            cols,
            rows,
            highlight="below_min",
            subtitle="Рядки з дефіцитом підсвічено (bm.v_material_stock_total)",
        )

    @app.get("/batches")
    def batches():
        state = none_if_empty(request.args.get("state"))
        mat = none_if_empty(request.args.get("material"))
        cols, rows = q(
            """
            SELECT batch_code, receipt_id, material_code, material_name, warehouse_code, supplier, received_on,
                   qty_received, qty_used, qty_remaining, unit, unit_price, expires_on, days_to_expiry, state
            FROM bm.v_batches
            WHERE (%s::text IS NULL OR state = %s::text) AND (%s::text IS NULL OR material_code = %s::text)
            ORDER BY received_on DESC, batch_code""",
            (state, state, mat, mat),
        )
        filters = [
            dict(
                name="state",
                label="Стан",
                type="select",
                value=state or "",
                options=[
                    ("", "усі"),
                    ("ok", "норма"),
                    ("expiring", "спливає"),
                    ("expired", "прострочено"),
                    ("used_up", "використано"),
                ],
            ),
            dict(
                name="material",
                label="Матеріал",
                type="select",
                value=mat or "",
                options=[("", "усі")]
                + opt(
                    "SELECT code, code || ' — ' || name FROM bm.materials ORDER BY code"
                ),
            ),
        ]
        employees = opt(
            "SELECT id, full_name FROM bm.employees WHERE position = 'storekeeper' AND is_active ORDER BY id"
        )
        return page(
            "Партії матеріалів",
            cols,
            rows,
            filters=filters,
            state_col="state",
            writeoff_form=True,
            employees=employees,
            subtitle="Залишок партії підтримується тригером trg_usages_stock",
        )

    @app.post("/writeoff")
    def writeoff():
        try:
            row = (
                conn()
                .execute(
                    "CALL bm.write_off_expired(%s::date, %s::int, NULL, NULL)",
                    (request.form["on_date"], request.form["employee_id"]),
                )
                .fetchone()
            )
            conn().commit()
            flash(
                f"Списано партій: {row[0]}, загальна кількість: {fmt(row[1])}",
                "success",
            )
        except psycopg.Error as e:
            fail(e)
        return redirect(url_for("batches", state="expired"))

    @app.get("/receipts")
    def receipts():
        cols, rows = q("""
            SELECT r.id, r.invoice_number, r.received_on, s.name AS supplier, w.code AS warehouse_code,
                   e.full_name AS received_by, COUNT(b.id) AS batches,
                   ROUND(SUM(b.qty_received * b.unit_price), 2) AS total_uah
            FROM bm.receipts r
            JOIN bm.suppliers s  ON s.id = r.supplier_id
            JOIN bm.warehouses w ON w.id = r.warehouse_id
            JOIN bm.employees e  ON e.id = r.received_by
            LEFT JOIN bm.batches b ON b.receipt_id = r.id
            GROUP BY r.id, s.name, w.code, e.full_name
            ORDER BY r.received_on DESC, r.id DESC""")
        return page(
            "Надходження (накладні)",
            cols,
            rows,
            link_col="id",
            link_endpoint="receipt_detail",
            action=(url_for("receipt_new"), "+ Нова накладна"),
        )

    @app.get("/receipts/<int:rid>")
    def receipt_detail(rid):
        cols, rows = q(
            """SELECT batch_code, material_code, material_name, qty_received, qty_remaining, unit,
                                 unit_price, manufactured_on, expires_on, state
                          FROM bm.v_batches WHERE receipt_id = %s::int ORDER BY batch_code""",
            (rid,),
        )
        head = db.fetch_dicts(
            conn(),
            """SELECT r.invoice_number, r.received_on, s.name AS supplier, w.name AS wh
                                          FROM bm.receipts r JOIN bm.suppliers s ON s.id = r.supplier_id
                                          JOIN bm.warehouses w ON w.id = r.warehouse_id WHERE r.id = %s::int""",
            (rid,),
        )
        if not head:
            flash("Накладну не знайдено", "error")
            return redirect(url_for("receipts"))
        h = head[0]
        return page(
            f"Накладна {h['invoice_number']} від {fmt(h['received_on'])}",
            cols,
            rows,
            state_col="state",
            subtitle=f"{h['supplier']} → {h['wh']}",
        )

    @app.route("/receipts/new", methods=["GET", "POST"])
    def receipt_new():
        form = request.form
        if request.method == "POST":
            items = []
            for i in range(5):
                mid = form.get(f"material_{i}")
                if not mid:
                    continue
                item = {
                    "material_id": int(mid),
                    "qty": form.get(f"qty_{i}", "").replace(",", "."),
                    "unit_price": form.get(f"price_{i}", "").replace(",", "."),
                }
                for key in ("manufactured_on", "batch_code", "certificate_no"):
                    val = form.get(f"{key}_{i}", "").strip()
                    if val:
                        item[key] = val
                items.append(item)
            try:
                row = (
                    conn()
                    .execute(
                        "CALL bm.register_receipt(%s::int, %s::int, %s, %s::date, %s::int, %s::jsonb, NULL, NULL)",
                        (
                            form["supplier_id"],
                            form["warehouse_id"],
                            form["invoice_number"].strip(),
                            form["received_on"],
                            form["received_by"],
                            json.dumps(items, ensure_ascii=False),
                        ),
                    )
                    .fetchone()
                )
                conn().commit()
                flash(
                    f"Накладну зареєстровано (id={row[0]}), партій: {row[1]}",
                    "success",
                )
                return redirect(url_for("receipt_detail", rid=row[0]))
            except psycopg.Error as e:
                fail(e)
        return render_template(
            "receipt_form.html",
            form=form,
            suppliers=opt(
                "SELECT id, name FROM bm.suppliers WHERE is_active ORDER BY name"
            ),
            warehouses=opt(
                "SELECT id, code || ' — ' || name FROM bm.warehouses ORDER BY code"
            ),
            employees=opt(
                "SELECT id, full_name FROM bm.employees WHERE is_active AND position = 'storekeeper' ORDER BY id"
            ),
            materials=opt("""SELECT m.id, m.code || ' — ' || m.name || ' (' || u.code || ')'
                             FROM bm.materials m JOIN bm.units u ON u.id = m.unit_id
                             WHERE m.is_active ORDER BY m.code"""),
        )

    @app.route("/issue", methods=["GET", "POST"])
    def issue():
        form = request.form
        result = None
        if request.method == "POST":
            try:
                result = db.fetch(
                    conn(),
                    """
                    SELECT * FROM bm.issue_material(%s::int, %s::int, %s::int, %s::numeric, %s::int, %s::date, %s)""",
                    (
                        form["material_id"],
                        form["warehouse_id"],
                        form["site_id"],
                        form["quantity"].replace(",", "."),
                        form["issued_by"],
                        form["used_on"],
                        none_if_empty(form.get("note", "").strip()),
                    ),
                )
                conn().commit()
                flash(
                    f"Видано за {len(result[1])} записом(ами) — партії обрано за правилом FEFO",
                    "success",
                )
            except psycopg.Error as e:
                fail(e)
                result = None
        return render_template(
            "issue_form.html",
            form=form,
            result=result,
            materials=opt("""
                SELECT m.id, m.code || ' — ' || m.name || ' [' ||
                       COALESCE((SELECT string_agg(s.warehouse_code || ': ' || s.qty_on_hand::float8, ', '
                                                   ORDER BY s.warehouse_code)
                                 FROM bm.v_stock s WHERE s.material_code = m.code), 'немає') || ' ' || u.code || ']'
                FROM bm.materials m JOIN bm.units u ON u.id = m.unit_id WHERE m.is_active ORDER BY m.code"""),
            warehouses=opt(
                "SELECT id, code || ' — ' || name FROM bm.warehouses ORDER BY code"
            ),
            sites=opt("""SELECT id, code || ' — ' || name || ' (' ||
                                CASE status WHEN 'active' THEN 'активний' WHEN 'planned' THEN 'планується'
                                            ELSE 'завершений' END || ')'
                         FROM bm.construction_sites ORDER BY code"""),
            employees=opt(
                "SELECT id, full_name FROM bm.employees WHERE is_active AND position = 'storekeeper' ORDER BY id"
            ),
        )

    @app.get("/usages")
    def usages():
        site = none_if_empty(request.args.get("site"))
        utype = none_if_empty(request.args.get("type"))
        cols, rows = q(
            """
            SELECT usage_id, used_on, usage_type, site_code, material_code, material_name, batch_code,
                   warehouse_code, quantity, unit, cost, issued_by, note
            FROM bm.v_usage_journal
            WHERE (%s::text IS NULL OR site_code = %s::text) AND (%s::text IS NULL OR usage_type = %s::text)
            ORDER BY used_on DESC, usage_id DESC""",
            (site, site, utype, utype),
        )
        filters = [
            dict(
                name="site",
                label="Об'єкт",
                type="select",
                value=site or "",
                options=[("", "усі")]
                + opt(
                    "SELECT code, code || ' — ' || name FROM bm.construction_sites ORDER BY code"
                ),
            ),
            dict(
                name="type",
                label="Операція",
                type="select",
                value=utype or "",
                options=[
                    ("", "усі"),
                    ("site", "видача"),
                    ("write_off", "списання"),
                ],
            ),
        ]
        return page(
            "Журнал використання",
            cols,
            rows,
            filters=filters,
            delete_col="usage_id",
            subtitle="Видалення помилкового запису повертає кількість у партію і фіксується в аудиті",
        )

    @app.post("/usages/<int:uid>/delete")
    def usage_delete(uid):
        try:
            cur = conn().execute(
                "DELETE FROM bm.usages WHERE id = %s::bigint", (uid,)
            )
            conn().commit()
            flash(
                f"Запис {uid} видалено"
                if cur.rowcount
                else f"Запис {uid} не знайдено",
                "success" if cur.rowcount else "error",
            )
        except psycopg.Error as e:
            fail(e)
        return redirect(request.referrer or url_for("usages"))

    @app.get("/reports/turnover")
    def turnover():
        first = dt.date.today().replace(day=1)
        d_from = request.args.get("from") or first.isoformat()
        d_to = (
            request.args.get("to")
            or (first + dt.timedelta(days=32)).replace(day=1).isoformat()
        )
        wh = none_if_empty(request.args.get("warehouse"))
        cols, rows = q(
            "SELECT * FROM bm.stock_turnover(%s::date, %s::date, %s::int)",
            (d_from, d_to, wh),
        )
        filters = [
            dict(name="from", label="З (включно)", type="date", value=d_from),
            dict(name="to", label="По (не включно)", type="date", value=d_to),
            dict(
                name="warehouse",
                label="Склад",
                type="select",
                value=wh or "",
                options=[("", "усі")]
                + opt(
                    "SELECT id::text, code FROM bm.warehouses ORDER BY code"
                ),
            ),
        ]
        return page(
            "Оборотна відомість",
            cols,
            rows,
            filters=filters,
            subtitle="Функція bm.stock_turnover(p_from, p_to, p_warehouse_id)",
        )

    @app.get("/reports/sites")
    def sites_report():
        site = request.args.get("site") or "1"
        d_from = request.args.get("from") or "2026-01-01"
        d_to = request.args.get("to") or "2027-01-01"
        cols, rows = q(
            "SELECT * FROM bm.site_consumption(%s::int, %s::date, %s::date)",
            (site, d_from, d_to),
        )
        total = sum(
            (r[cols.index("total_cost")] for r in rows), decimal.Decimal(0)
        )
        filters = [
            dict(
                name="site",
                label="Об'єкт",
                type="select",
                value=site,
                options=opt(
                    "SELECT id::text, code || ' — ' || name FROM bm.construction_sites ORDER BY code"
                ),
            ),
            dict(name="from", label="З", type="date", value=d_from),
            dict(name="to", label="По (не включно)", type="date", value=d_to),
        ]
        return page(
            "Витрата матеріалів на об'єкт",
            cols,
            rows,
            filters=filters,
            subtitle=f"Разом: {fmt(total)} грн — функція bm.site_consumption",
        )

    @app.get("/queries")
    def queries_list():
        return render_template("queries.html", blocks=list_queries())

    @app.get("/queries/<code>")
    def query_run(code):
        block = next(
            (b for b in list_queries() if b.code.upper() == code.upper()), None
        )
        if block is None:
            flash("Запит не знайдено", "error")
            return redirect(url_for("queries_list"))
        t0 = time.perf_counter()
        try:
            cols, rows = q(block.sql)
            error = None
        except psycopg.Error as e:
            conn().rollback()
            cols, rows, error = [], [], db.error_text(e)
        ms = (time.perf_counter() - t0) * 1000
        return render_template(
            "query_result.html",
            block=block,
            columns=cols,
            rows=rows,
            error=error,
            ms=ms,
            blocks=list_queries(),
        )

    @app.route("/tests", methods=["GET", "POST"])
    def tests():
        results, expected, version = ([], 0, "")
        if request.method == "POST":
            results, expected, version = run_tests()
        return render_template(
            "tests.html", results=results, expected=expected, version=version
        )

    @app.post("/reset")
    def reset():
        if session.get("role", "owner") != "owner":
            flash("Перерозгортання доступне лише власнику БД", "error")
            return redirect(url_for("tests"))
        from ..deploy import deploy

        deploy(verbose=False)
        flash(
            "Базу перерозгорнуто: схема bm створена заново, завантажено початкові дані",
            "success",
        )
        return redirect(url_for("tests"))

    @app.get("/audit")
    def audit():
        rows = db.fetch_dicts(
            conn(), "SELECT * FROM bm.audit_log ORDER BY id DESC LIMIT 200"
        )
        for r in rows:
            old, new = r["old_data"] or {}, r["new_data"] or {}
            if r["operation"] == "UPDATE":
                r["changes"] = ", ".join(
                    f"{k}: {old.get(k)} → {new.get(k)}"
                    for k in new
                    if old.get(k) != new.get(k)
                )
            else:
                keys = (
                    "batch_code",
                    "batch_id",
                    "quantity",
                    "used_on",
                    "note",
                )
                r["changes"] = "видалено: " + ", ".join(
                    f"{k}={old[k]}" for k in keys if k in old
                )
        return render_template("audit.html", rows=rows)

    return app
