import re

from .config import SQL_DIR

DOLLAR_RE = re.compile(r"\$[A-Za-z_]*\$")


def split_statements(text):
    statements, buf = [], []
    i, n = 0, len(text)
    in_string, dollar = False, None
    while i < n:
        ch = text[i]
        if dollar:
            if text.startswith(dollar, i):
                buf.append(dollar)
                i += len(dollar)
                dollar = None
            else:
                buf.append(ch)
                i += 1
            continue
        if in_string:
            buf.append(ch)
            if ch == "'" and text.startswith("''", i):
                buf.append("'")
                i += 2
                continue
            if ch == "'":
                in_string = False
            i += 1
            continue
        if ch == "'":
            in_string = True
            buf.append(ch)
            i += 1
            continue
        match = DOLLAR_RE.match(text, i)
        if match:
            dollar = match.group(0)
            buf.append(dollar)
            i += len(dollar)
            continue
        if ch == ";":
            statement = "".join(buf).strip()
            if statement:
                statements.append(statement)
            buf = []
        else:
            buf.append(ch)
        i += 1
    tail = "".join(buf).strip()
    if tail:
        statements.append(tail)
    return statements


def read(name):
    return (SQL_DIR / name).read_text(encoding="utf-8")


def load(name):
    return split_statements(read(name))
