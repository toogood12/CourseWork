import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
SQL_DIR = ROOT / "sql"
BACKUPS_DIR = ROOT / "backups"

load_dotenv(ROOT / ".env")


@dataclass(frozen=True)
class Settings:
    host: str = os.getenv("PGHOST", "localhost")
    port: int = int(os.getenv("PGPORT", "5432"))
    user: str = os.getenv("PGUSER", "postgres")
    password: str = os.getenv("PGPASSWORD", "")
    dbname: str = os.getenv("PGDATABASE", "building_materials")
    maintenance_db: str = os.getenv("PG_MAINTENANCE_DB", "postgres")
    pg_bin: str = os.getenv("PG_BIN", "")
    web_host: str = os.getenv("WEB_HOST", "127.0.0.1")
    web_port: int = int(os.getenv("WEB_PORT", "5000"))
    secret_key: str = os.getenv("FLASK_SECRET", "change-me")


settings = Settings()
