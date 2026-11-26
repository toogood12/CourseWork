import datetime as dt
import decimal


def fmt_value(value):
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "так" if value else "ні"
    if isinstance(value, decimal.Decimal):
        if value == value.to_integral():
            return format(value.normalize(), "f")
        return str(value)
    if isinstance(value, dt.datetime):
        return value.strftime("%Y-%m-%d %H:%M:%S")
    if isinstance(value, dt.date):
        return value.isoformat()
    return str(value)


def text_table(columns, rows, max_rows=None):
    rows = list(rows)
    shown = rows if max_rows is None else rows[:max_rows]
    data = [[fmt_value(v) for v in row] for row in shown]
    widths = [
        max([len(str(c))] + [len(r[i]) for r in data])
        for i, c in enumerate(columns)
    ]
    lines = [
        "  ".join(str(c).ljust(w) for c, w in zip(columns, widths)),
        "  ".join("-" * w for w in widths),
    ]
    lines += ["  ".join(v.ljust(w) for v, w in zip(r, widths)) for r in data]
    if max_rows is not None and len(rows) > max_rows:
        lines.append(f"... ще {len(rows) - max_rows} рядк.")
    return "\n".join(lines)


def header(title):
    line = "=" * 78
    return f"\n{line}\n{title}\n{line}"
