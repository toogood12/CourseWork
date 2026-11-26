import re

import psycopg

from .config import settings

APP_ROLES = ("owner", "bm_storekeeper", "bm_supply_manager", "bm_analyst")
IDENT_RE = re.compile(r"^[a-z_][a-z0-9_]*$")


def safe_ident(name):
    if not IDENT_RE.match(name or ""):
        raise ValueError(f"Недопустиме ім'я: {name!r}")
    return name


def connect(dbname=None, autocommit=False, role=None):
    params = dict(
        host=settings.host,
        port=settings.port,
        user=settings.user,
        dbname=dbname or settings.dbname,
        client_encoding="utf8",
        application_name="bm_course",
        connect_timeout=10,
    )
    if settings.password:
        params["password"] = settings.password
    conn = psycopg.connect(
        autocommit=autocommit, prepare_threshold=None, **params
    )
    if role and role != "owner":
        if role not in APP_ROLES:
            conn.close()
            raise ValueError(f"Невідома роль: {role}")
        conn.execute(f"SET ROLE {role}")
    return conn


def fetch(conn, sql, params=None):
    cur = conn.execute(sql, params)
    if cur.description is None:
        return [], []
    return [c.name for c in cur.description], cur.fetchall()


def fetch_dicts(conn, sql, params=None):
    columns, rows = fetch(conn, sql, params)
    return [dict(zip(columns, row)) for row in rows]


def scalar(conn, sql, params=None):
    row = conn.execute(sql, params).fetchone()
    return row[0] if row else None


def server_version(conn):
    return scalar(conn, "SHOW server_version")


def error_text(exc):
    if not isinstance(exc, psycopg.Error):
        return str(exc)
    diag = exc.diag
    message = diag.message_primary or str(exc).strip()
    parts = [f"[{exc.sqlstate}] {message}" if exc.sqlstate else message]
    if diag.message_detail:
        parts.append(diag.message_detail)
    if diag.message_hint:
        parts.append("Підказка: " + diag.message_hint)
    return " ".join(parts)
