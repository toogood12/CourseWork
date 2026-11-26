import json
import threading
import time

import psycopg

from . import db
from .output import header, text_table

DEMO_INVOICE = "DEMO-CONC"
DEMO_BATCH = "DEMO-CONC-1"

INSERT_USAGE = """
INSERT INTO bm.usages (batch_id, usage_type, site_id, quantity, used_on, issued_by)
SELECT b.id, 'site', s.id, %s::numeric, current_date, e.id
FROM bm.batches b, bm.construction_sites s, bm.employees e
WHERE b.batch_code = %s AND s.code = %s AND e.personnel_no = %s
RETURNING id
"""

CLEANUP = (
    (
        "DELETE FROM bm.usages WHERE batch_id IN (SELECT id FROM bm.batches WHERE batch_code = %s)",
        (DEMO_BATCH,),
    ),
    ("DELETE FROM bm.receipts WHERE invoice_number = %s", (DEMO_INVOICE,)),
    (
        "DELETE FROM bm.audit_log WHERE (table_name = 'batches' AND old_data ->> 'batch_code' = %s) "
        "OR (table_name = 'usages' AND (old_data ->> 'batch_id')::int NOT IN (SELECT id FROM bm.batches))",
        (DEMO_BATCH,),
    ),
)


def _cleanup(conn):
    for sql, params in CLEANUP:
        conn.execute(sql, params)


def _prepare(conn):
    _cleanup(conn)
    ids = db.fetch_dicts(
        conn,
        """
        SELECT (SELECT id FROM bm.suppliers WHERE edrpou = '35123890') AS supplier,
               (SELECT id FROM bm.warehouses WHERE code = 'WH-01') AS warehouse,
               (SELECT id FROM bm.employees WHERE personnel_no = 'EMP-001') AS employee,
               (SELECT id FROM bm.materials WHERE code = 'ARM-10') AS material
    """,
    )[0]
    items = json.dumps(
        [
            {
                "material_id": ids["material"],
                "qty": 2,
                "unit_price": 34000,
                "batch_code": DEMO_BATCH,
            }
        ]
    )
    conn.execute(
        "CALL bm.register_receipt(%s::int, %s::int, %s, current_date, %s::int, %s::jsonb, NULL, NULL)",
        (
            ids["supplier"],
            ids["warehouse"],
            DEMO_INVOICE,
            ids["employee"],
            items,
        ),
    )


def _remaining(conn):
    return db.scalar(
        conn,
        "SELECT qty_remaining FROM bm.batches WHERE batch_code = %s",
        (DEMO_BATCH,),
    )


def main(
    a_action="commit", isolation="read committed", hold_seconds=3.0, keep=False
):
    log = []
    started = time.perf_counter()
    order = threading.RLock()

    def event(session, text):
        with order:
            moment = time.perf_counter() - started
            log.append((f"{moment:6.2f}", session, text))
            print(f"[{moment:6.2f} c] {session:<8} {text}")

    print(
        header(
            f"Конкурентний доступ: сеанс А -> {a_action.upper()}, "
            f"ізоляція сеансу Б: {isolation}"
        )
    )
    with db.connect(autocommit=True) as admin:
        _prepare(admin)
        event("підгот.", f"Партія {DEMO_BATCH}, залишок {_remaining(admin)} т")
        conn_a = db.connect(autocommit=False)
        conn_b = db.connect(autocommit=False)
        pid_a = db.scalar(conn_a, "SELECT pg_backend_pid()")
        conn_a.commit()
        pid_b = db.scalar(conn_b, "SELECT pg_backend_pid()")
        conn_b.commit()
        event(
            "підгот.",
            f"Два незалежні підключення: PID А = {pid_a}, PID Б = {pid_b}",
        )

        conn_a.execute(INSERT_USAGE, ("1.5", DEMO_BATCH, "OBJ-01", "EMP-001"))
        event(
            "А",
            "INSERT 1.5 т виконано, транзакція відкрита; "
            f"А бачить залишок {_remaining(conn_a)} т",
        )

        outcome = {}

        def session_b():
            begin = time.perf_counter()
            try:
                if isolation != "read committed":
                    conn_b.execute(
                        f"SET TRANSACTION ISOLATION LEVEL {isolation.upper()}"
                    )
                conn_b.execute("SET LOCAL lock_timeout = '30s'")
                event("Б", "INSERT 1.5 т ... очікування блокування")
                begin = time.perf_counter()
                conn_b.execute(
                    INSERT_USAGE, ("1.5", DEMO_BATCH, "OBJ-02", "EMP-002")
                )
                wait = time.perf_counter() - begin
                outcome.update(wait=wait, result="успіх")
                left = _remaining(conn_b)
                event(
                    "Б",
                    f"INSERT виконано через {wait:.2f} с; "
                    f"Б бачить залишок {left} т",
                )
                conn_b.commit()
                event("Б", "COMMIT")
            except psycopg.Error as exc:
                wait = time.perf_counter() - begin
                outcome.update(wait=wait, result=db.error_text(exc))
                event("Б", f"ПОМИЛКА через {wait:.2f} с: {outcome['result']}")
                conn_b.rollback()
                event("Б", "ROLLBACK")

        worker = threading.Thread(target=session_b)
        worker.start()
        time.sleep(hold_seconds)
        _, activity = db.fetch(
            admin,
            """
            SELECT pid, state, wait_event_type, wait_event
            FROM pg_stat_activity WHERE pid = ANY(%s::int[]) ORDER BY pid
        """,
            (f"{{{pid_a},{pid_b}}}",),
        )
        event(
            "монітор",
            "; ".join(
                f"PID {pid}: {state}, очікування {wtype or '—'}/{wevent or '—'}"
                for pid, state, wtype, wevent in activity
            ),
        )
        with order:
            if a_action == "commit":
                conn_a.commit()
            else:
                conn_a.rollback()
            event("А", a_action.upper())
        worker.join()
        event(
            "підсумок", f"Залишок партії {DEMO_BATCH}: {_remaining(admin)} т"
        )
        conn_a.close()
        conn_b.close()
        if not keep:
            _cleanup(admin)
            event("прибир.", "Демонстраційні дані видалено")
    print()
    print(text_table(["Час, с", "Сеанс", "Подія"], log))
    return 0
