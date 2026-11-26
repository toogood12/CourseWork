import re
import statistics

from . import db
from .output import header, text_table
from .sqlfile import load

EXEC_RE = re.compile(r"Execution Time: ([\d.]+) ms")
BUFFERS_RE = re.compile(r"Buffers: shared ([^\n]+)")
NODE_RE = re.compile(
    r"^\s*(?:->\s*)?([A-Z][A-Za-z ]+?(?: using \S+)?(?: on \S+(?: \w+)?)?)\s+\(cost="
)
INDEX_NAME_RE = re.compile(r"CREATE INDEX (\w+)", re.I)


def _script_parts():
    statements = load("10_performance.sql")
    explains = [s for s in statements if s.upper().startswith("EXPLAIN")]
    return dict(
        setup=statements[: statements.index(explains[0])],
        queries={"P1": explains[0], "P2": explains[1]},
        insert=explains[2],
        cleanup=next(s for s in statements if s.upper().startswith("DELETE")),
        indexes=[
            s for s in statements if s.upper().startswith("CREATE INDEX")
        ],
        sizes=statements[-1],
    )


def explain(conn, sql):
    _, rows = db.fetch(conn, sql)
    text = "\n".join(r[0] for r in rows)
    buffers = BUFFERS_RE.search(text)
    nodes = [
        m.group(1).strip() for m in map(NODE_RE.match, text.splitlines()) if m
    ]
    return dict(
        text=text,
        ms=float(EXEC_RE.search(text).group(1)),
        buffers=buffers.group(1).strip() if buffers else "",
        nodes=nodes,
    )


def main(repeats=5, skip_setup=False, show_plans=False):
    parts = _script_parts()
    runs = {}
    inserts = {}
    with db.connect(autocommit=True) as conn:
        print(
            header(
                f"Дослідження продуктивності — PostgreSQL {db.server_version(conn)}"
            )
        )
        if not skip_setup:
            print(
                "Генерація даних: 20 000 партій, 500 000 записів використання..."
            )
            for statement in parts["setup"]:
                conn.execute(statement)
        for statement in parts["indexes"]:
            conn.execute(
                f"DROP INDEX IF EXISTS bm_perf.{INDEX_NAME_RE.search(statement).group(1)}"
            )
        conn.execute("ANALYZE bm_perf.usages")
        print(
            f"Рядків у bm_perf.usages: {db.scalar(conn, 'SELECT COUNT(*) FROM bm_perf.usages')}"
        )
        for state in ("до", "після"):
            if state == "після":
                for statement in parts["indexes"]:
                    conn.execute(statement)
                conn.execute("ANALYZE bm_perf.usages")
            for code, sql in parts["queries"].items():
                runs[(code, state)] = [
                    explain(conn, sql) for _ in range(repeats)
                ]
            inserts[state] = explain(conn, parts["insert"])
            conn.execute(parts["cleanup"])
            conn.execute("VACUUM ANALYZE bm_perf.usages")
        sizes = db.fetch(conn, parts["sizes"])

    summary = []
    for (code, state), results in runs.items():
        first, rest = results[0], results[1:] or results
        summary.append(
            (
                code,
                state,
                " → ".join(dict.fromkeys(first["nodes"]))[:70],
                f"{first['ms']:.3f}",
                f"{statistics.median(r['ms'] for r in rest):.3f}",
                f"{min(r['ms'] for r in rest):.3f}",
                rest[-1]["buffers"],
            )
        )
    summary.sort(key=lambda row: (row[0], row[1] != "до"))
    print(
        text_table(
            [
                "Запит",
                "Індекси",
                "Вузли плану",
                "1-й запуск, мс",
                "Медіана, мс",
                "Мін., мс",
                "Buffers",
            ],
            summary,
        )
    )
    print()
    print(
        text_table(
            ["Операція", "Індекси", "Execution Time, мс", "Buffers"],
            [
                ("INSERT 50 000 рядків", s, f"{r['ms']:.1f}", r["buffers"])
                for s, r in inserts.items()
            ],
        )
    )
    print()
    print(text_table(*sizes))
    if show_plans:
        for (code, state), results in runs.items():
            print(header(f"{code}, {state} створення індексів"))
            print(results[-1]["text"])
    return 0
