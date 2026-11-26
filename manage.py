import argparse
import sys

import psycopg

from bm import db


def build_parser():
    parser = argparse.ArgumentParser(
        description="База даних обліку будівельних матеріалів (варіант 166)"
    )
    sub = parser.add_subparsers(dest="command", required=True)

    deploy = sub.add_parser("deploy", help="створити БД і завантажити дані")
    deploy.add_argument(
        "--recreate",
        action="store_true",
        help="видалити базу і створити заново",
    )

    sub.add_parser("tests", help="протокол перевірок")

    queries = sub.add_parser("queries", help="запити користувачів")
    queries.add_argument(
        "codes", nargs="*", help="коди запитів, напр. Q01 Q15"
    )
    queries.add_argument("--max-rows", type=int, default=30)

    sub.add_parser("dml", help="операції зміни даних з ROLLBACK")

    perf = sub.add_parser("perf", help="дослідження індексів")
    perf.add_argument("--repeats", type=int, default=5)
    perf.add_argument("--skip-setup", action="store_true")
    perf.add_argument(
        "--plans", action="store_true", help="показати повні плани виконання"
    )

    conc = sub.add_parser(
        "concurrency", help="конкурентний доступ двох сеансів"
    )
    conc.add_argument(
        "--a-action", choices=["commit", "rollback"], default="commit"
    )
    conc.add_argument(
        "--isolation",
        choices=["read committed", "repeatable read"],
        default="read committed",
    )
    conc.add_argument("--hold", type=float, default=3.0)
    conc.add_argument("--keep", action="store_true")

    backup = sub.add_parser(
        "backup", help="резервна копія і перевірка відновлення"
    )
    backup.add_argument("--restore-db")
    backup.add_argument("--no-tests", action="store_true")

    web = sub.add_parser("web", help="веб-інтерфейс")
    web.add_argument("--debug", action="store_true")

    sub.add_parser("all", help="усі перевірки по черзі")
    return parser


def run(args):
    if args.command == "deploy":
        from bm.deploy import deploy

        deploy(recreate=args.recreate)
        return 0
    if args.command == "tests":
        from bm.tests_runner import main

        return main()
    if args.command == "queries":
        from bm.queries import main_queries

        return main_queries(args.codes, max_rows=args.max_rows)
    if args.command == "dml":
        from bm.queries import main_dml

        return main_dml()
    if args.command == "perf":
        from bm.perf import main

        return main(
            repeats=args.repeats,
            skip_setup=args.skip_setup,
            show_plans=args.plans,
        )
    if args.command == "concurrency":
        from bm.concurrency import main

        return main(
            a_action=args.a_action,
            isolation=args.isolation,
            hold_seconds=args.hold,
            keep=args.keep,
        )
    if args.command == "backup":
        from bm.backup import main

        return main(
            restore_db=args.restore_db, run_test_suite=not args.no_tests
        )
    if args.command == "web":
        from bm.config import settings
        from bm.web import create_app

        print(f"Веб-інтерфейс: http://{settings.web_host}:{settings.web_port}")
        create_app().run(
            host=settings.web_host, port=settings.web_port, debug=args.debug
        )
        return 0
    from bm import backup, concurrency, perf, queries, tests_runner
    from bm.deploy import deploy

    deploy()
    code = tests_runner.main()
    queries.main_queries(max_rows=10)
    queries.main_dml()
    perf.main(repeats=3)
    concurrency.main()
    return code | backup.main()


def main(argv=None):
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except (AttributeError, ValueError):
            pass
    args = build_parser().parse_args(argv)
    try:
        return run(args)
    except psycopg.OperationalError as exc:
        print(
            f"\nНе вдалося підключитися до PostgreSQL: {exc}\n"
            "Перевірте, що сервер запущено, і параметри у файлі .env",
            file=sys.stderr,
        )
        return 2
    except psycopg.Error as exc:
        print(f"\nПомилка PostgreSQL: {db.error_text(exc)}", file=sys.stderr)
        return 3


if __name__ == "__main__":
    sys.exit(main())
