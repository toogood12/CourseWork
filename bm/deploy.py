import time

from . import db
from .config import settings
from .output import header, text_table
from .sqlfile import read

DEPLOY_SCRIPTS = (
    "01_schema.sql",
    "02_functions.sql",
    "03_triggers.sql",
    "04_views.sql",
    "05_roles.sql",
    "06_data.sql",
)

SUMMARY_SQL = """
SELECT 'Таблиці' AS object, COUNT(*) AS cnt FROM information_schema.tables
       WHERE table_schema = 'bm' AND table_type = 'BASE TABLE'
UNION ALL SELECT 'Представлення', COUNT(*) FROM information_schema.views WHERE table_schema = 'bm'
UNION ALL SELECT 'Функції', COUNT(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'bm' AND p.prokind = 'f' AND p.prorettype <> 'trigger'::regtype
UNION ALL SELECT 'Процедури', COUNT(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'bm' AND p.prokind = 'p'
UNION ALL SELECT 'Тригери', COUNT(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
       JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'bm' AND NOT t.tgisinternal
UNION ALL SELECT 'Індекси', COUNT(*) FROM pg_indexes WHERE schemaname = 'bm'
UNION ALL SELECT 'Ролі bm_*', COUNT(*) FROM pg_roles WHERE rolname LIKE 'bm\\_%'
"""

COUNTS_SQL = """
SELECT 'materials' AS table_name, COUNT(*) AS row_count FROM bm.materials
UNION ALL SELECT 'suppliers', COUNT(*) FROM bm.suppliers
UNION ALL SELECT 'supplier_materials', COUNT(*) FROM bm.supplier_materials
UNION ALL SELECT 'receipts', COUNT(*) FROM bm.receipts
UNION ALL SELECT 'batches', COUNT(*) FROM bm.batches
UNION ALL SELECT 'usages', COUNT(*) FROM bm.usages
UNION ALL SELECT 'construction_sites', COUNT(*) FROM bm.construction_sites
UNION ALL SELECT 'audit_log', COUNT(*) FROM bm.audit_log
"""


def ensure_database(dbname, recreate=False):
    name = db.safe_ident(dbname)
    with db.connect(settings.maintenance_db, autocommit=True) as conn:
        exists = db.scalar(
            conn, "SELECT 1 FROM pg_database WHERE datname = %s", (name,)
        )
        if exists and recreate:
            conn.execute(f'DROP DATABASE "{name}" WITH (FORCE)')
            exists = False
        if not exists:
            conn.execute(
                f"CREATE DATABASE \"{name}\" ENCODING 'UTF8' TEMPLATE template0"
            )
            return True
    return False


def deploy(recreate=False, dbname=None, verbose=True):
    dbname = dbname or settings.dbname
    created = ensure_database(dbname, recreate)
    if verbose:
        print(
            header(
                f"Розгортання бази «{dbname}» на {settings.host}:{settings.port}"
            )
        )
        print(
            "Базу створено."
            if created
            else "База існує — схему bm буде створено заново."
        )
    with db.connect(dbname, autocommit=True) as conn:
        for name in DEPLOY_SCRIPTS:
            started = time.perf_counter()
            conn.execute(read(name))
            if verbose:
                print(f"  ✓ {name:<18} {time.perf_counter() - started:6.2f} с")
        if verbose:
            print(f"\nPostgreSQL {db.server_version(conn)}")
            print(text_table(*db.fetch(conn, SUMMARY_SQL)))
            print()
            print(text_table(*db.fetch(conn, COUNTS_SQL)))
