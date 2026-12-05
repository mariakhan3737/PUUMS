"""Build the PUUMS database on SQL Server from sql/01..05 (splits on GO batches).

Run:
    py setup_db.py
"""
import re
import sys
from pathlib import Path

import pyodbc

from app import db as db_mod

SQL_DIR = Path(__file__).resolve().parent / "sql"
FILES = ["01_schema.sql", "02_triggers.sql", "03_views.sql", "04_procedures.sql", "05_seed.sql"]


def split_go_batches(text: str):
    """Split a T-SQL script on standalone GO lines (same behavior as SSMS)."""
    batches = re.split(r"^\s*GO\s*(?:--.*)?$", text, flags=re.MULTILINE | re.IGNORECASE)
    return [b.strip() for b in batches if b.strip()]


def main():
    print("Connecting to SQL Server (auto-detecting local instance)...")
    conn = db_mod.connect_sql_server(database="master", autocommit=True)
    print(f"Connected to {db_mod._RESOLVED_SERVER}")
    cur = conn.cursor()
    try:
        for fname in FILES:
            path = SQL_DIR / fname
            print(f"Running {fname}...")
            for batch in split_go_batches(path.read_text(encoding="utf-8")):
                cur.execute(batch)
                while cur.nextset():
                    pass
        print("Done! Database 'puums' is ready.")
    except pyodbc.Error as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)
    finally:
        cur.close()
        conn.close()


if __name__ == "__main__":
    main()
