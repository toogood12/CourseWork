from dataclasses import dataclass

from . import db
from .catalog import DML, QUERIES
from .output import header, text_table
from .sqlfile import load


@dataclass
class Block:
    code: str
    title: str
    question: str
    sql: str


def _blocks(file_name, meta, prefix):
    statements = [
        s for s in load(file_name) if s.upper() not in ("BEGIN", "ROLLBACK")
    ]
    if len(statements) != len(meta):
        raise RuntimeError(
            f"{file_name}: {len(statements)} команд, а описів {len(meta)}"
        )
    return [
        Block(f"{prefix}{i:02d}", title, question, sql)
        for i, ((title, question), sql) in enumerate(zip(meta, statements), 1)
    ]


def list_queries():
    return _blocks("07_queries.sql", QUERIES, "Q")


def list_dml():
    return _blocks("08_dml.sql", DML, "M")


def _print_block(block, columns, rows, max_rows=None):
    print(header(f"{block.code}. {block.title}"))
    print(f"Питання: {block.question}")
    if columns:
        print(text_table(columns, rows, max_rows=max_rows))


def main_queries(codes=None, max_rows=30):
    blocks = list_queries()
    if codes:
        wanted = {c.upper() for c in codes}
        blocks = [b for b in blocks if b.code in wanted]
        if not blocks:
            print(
                "Запити не знайдено. Доступні: "
                + ", ".join(b.code for b in list_queries())
            )
            return 1
    with db.connect(autocommit=True) as conn:
        for block in blocks:
            columns, rows = db.fetch(conn, block.sql)
            _print_block(block, columns, rows, max_rows)
            print(f"({len(rows)} рядк.)")
    return 0


def main_dml():
    conn = db.connect(autocommit=False)
    try:
        for block in list_dml():
            cur = conn.execute(block.sql)
            columns = (
                [c.name for c in cur.description] if cur.description else []
            )
            rows = cur.fetchall() if cur.description else []
            _print_block(block, columns, rows)
            print(f"Статус: {cur.statusmessage}")
    finally:
        conn.rollback()
        conn.close()
    print("\nТранзакцію скасовано (ROLLBACK), дані не змінено.")
    return 0
