import re

from . import db
from .config import settings
from .output import header, text_table
from .sqlfile import read

RESULT_RE = re.compile(r"^(PASS|FAIL)\|(\w+)\|(.*?)\|(.*?)\|(.*)$", re.S)


def run_tests(dbname=None):
    results = []

    def on_notice(diag):
        match = RESULT_RE.match(diag.message_primary or "")
        if match:
            status, code, name, expected, actual = match.groups()
            results.append(
                dict(
                    status=status,
                    code=code,
                    name=name,
                    expected=expected,
                    actual=actual,
                )
            )

    script = read("09_tests.sql")
    with db.connect(dbname, autocommit=True) as conn:
        conn.add_notice_handler(on_notice)
        conn.execute(script)
        version = db.server_version(conn)
    expected_count = len(re.findall(r"^DO \$\$", script, flags=re.M))
    return results, expected_count, version


def main(dbname=None):
    dbname = dbname or settings.dbname
    results, expected_count, version = run_tests(dbname)
    passed = sum(r["status"] == "PASS" for r in results)
    print(
        header(f"Протокол перевірок — база «{dbname}», PostgreSQL {version}")
    )
    columns = [
        "Код",
        "Статус",
        "Перевірка",
        "Очікуваний результат",
        "Фактичний результат",
    ]
    rows = [
        (r["code"], r["status"], r["name"], r["expected"], r["actual"][:90])
        for r in results
    ]
    print(text_table(columns, rows))
    ok = passed == expected_count == len(results)
    print(
        f"\nПройдено: {passed} з {expected_count}" + ("  ✓" if ok else "  ✗")
    )
    return 0 if ok else 1
