import datetime as dt
import os
import shutil
import subprocess
from pathlib import Path

from . import db
from .config import BACKUPS_DIR, settings
from .deploy import ensure_database
from .output import header, text_table
from .tests_runner import run_tests

CHECKS = (
    (
        "Таблиць у схемі bm",
        "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'bm' AND table_type = 'BASE TABLE'",
    ),
    (
        "Представлень",
        "SELECT COUNT(*) FROM information_schema.views WHERE table_schema = 'bm'",
    ),
    (
        "Функцій і процедур",
        "SELECT COUNT(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'bm'",
    ),
    (
        "Тригерів",
        "SELECT COUNT(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid "
        "JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'bm' AND NOT t.tgisinternal",
    ),
    ("Індексів", "SELECT COUNT(*) FROM pg_indexes WHERE schemaname = 'bm'"),
    (
        "Обмежень",
        "SELECT COUNT(*) FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace "
        "WHERE n.nspname = 'bm'",
    ),
    ("Рядків materials", "SELECT COUNT(*) FROM bm.materials"),
    ("Рядків receipts", "SELECT COUNT(*) FROM bm.receipts"),
    ("Рядків batches", "SELECT COUNT(*) FROM bm.batches"),
    ("Рядків usages", "SELECT COUNT(*) FROM bm.usages"),
    ("Рядків audit_log", "SELECT COUNT(*) FROM bm.audit_log"),
    ("Сума залишків партій", "SELECT SUM(qty_remaining) FROM bm.batches"),
    ("Вартість залишків, грн", "SELECT SUM(stock_value) FROM bm.v_stock"),
    ("Сума використання", "SELECT SUM(quantity) FROM bm.usages"),
    (
        "Контрольна сума v_stock (md5)",
        "SELECT md5(string_agg(warehouse_code || material_code || qty_on_hand::text, ',' "
        "ORDER BY warehouse_code, material_code)) FROM bm.v_stock",
    ),
    (
        "Права bm_storekeeper на usages",
        "SELECT string_agg(privilege_type, ',' ORDER BY privilege_type) FROM information_schema.role_table_grants "
        "WHERE table_schema = 'bm' AND table_name = 'usages' AND grantee = 'bm_storekeeper'",
    ),
)


def _tool(name):
    exe = name + (".exe" if os.name == "nt" else "")
    if settings.pg_bin and (Path(settings.pg_bin) / exe).exists():
        return str(Path(settings.pg_bin) / exe)
    found = shutil.which(name)
    if not found:
        raise SystemExit(
            f"Не знайдено {name}. Вкажіть у .env PG_BIN=<каталог bin PostgreSQL>"
        )
    return found


def _env():
    env = os.environ.copy()
    if settings.password:
        env["PGPASSWORD"] = settings.password
    return env


def _connection_args():
    return ["-h", settings.host, "-p", str(settings.port), "-U", settings.user]


def _collect(dbname):
    with db.connect(dbname, autocommit=True) as conn:
        return [str(db.scalar(conn, sql)) for _, sql in CHECKS]


def main(restore_db=None, run_test_suite=True):
    source = settings.dbname
    target = db.safe_ident(restore_db or f"{source}_restore")
    BACKUPS_DIR.mkdir(exist_ok=True)
    dump_file = (
        BACKUPS_DIR / f"{source}_{dt.datetime.now():%Y%m%d_%H%M%S}.dump"
    )
    pg_dump, pg_restore = _tool("pg_dump"), _tool("pg_restore")

    print(
        header(f"Резервне копіювання «{source}» -> відновлення в «{target}»")
    )
    print(
        subprocess.run(
            [pg_dump, "--version"], capture_output=True, text=True
        ).stdout.strip()
    )
    dump_cmd = [
        pg_dump,
        *_connection_args(),
        "-d",
        source,
        "-Fc",
        "--exclude-schema=bm_perf",
        "-f",
        str(dump_file),
    ]
    print("$ " + " ".join(dump_cmd))
    subprocess.run(dump_cmd, check=True, env=_env())
    print(
        f"  ✓ Дамп: {dump_file.name} ({dump_file.stat().st_size / 1024:.1f} КБ)"
    )

    ensure_database(target, recreate=True)
    restore_cmd = [
        pg_restore,
        *_connection_args(),
        "--exit-on-error",
        "--no-owner",
        "-d",
        target,
        str(dump_file),
    ]
    print("$ " + " ".join(restore_cmd))
    subprocess.run(restore_cmd, check=True, env=_env())
    print(f"  ✓ Відновлено в «{target}»")

    before, after = _collect(source), _collect(target)
    rows = [
        (name, a, b, "збігається" if a == b else "РОЗБІЖНІСТЬ")
        for (name, _), a, b in zip(CHECKS, before, after)
    ]
    print(text_table(["Показник", "Оригінал", "Відновлена", "Висновок"], rows))
    ok = before == after
    if run_test_suite:
        results, expected, _ = run_tests(target)
        passed = sum(r["status"] == "PASS" for r in results)
        print(f"Перевірки на відновленій базі: пройдено {passed} з {expected}")
        ok = ok and passed == expected
    print("\nВідновлення підтверджено ✓" if ok else "\nВиявлено розбіжності ✗")
    return 0 if ok else 1
