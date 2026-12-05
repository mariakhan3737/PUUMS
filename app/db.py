"""Thin SQL Server (pyodbc) database layer with live SQL logging and PBKDF2 hashing."""
import datetime
import hashlib
import hmac
import os
import re
import secrets

import pyodbc

from app import config

_listeners = []
_PBKDF2_ITERS = 100_000
_RESOLVED_SERVER = None
_DEFAULT_SERVERS = (r"localhost\SQLEXPRESS", "localhost", r"(localdb)\MSSQLLocalDB")


def hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt.encode("utf-8"), _PBKDF2_ITERS).hex()
    return f"pbkdf2_sha256${salt}${dk}"


def verify_password(password: str, stored: str | None) -> bool:
    if not stored or not stored.startswith("pbkdf2_sha256$"):
        return False
    _, salt, expected = stored.split("$", 2)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt.encode("utf-8"), _PBKDF2_ITERS).hex()
    return hmac.compare_digest(dk, expected)


def on_sql(callback):
    """Register a function(str) that receives every executed SQL statement."""
    _listeners.append(callback)


def _format_sql(sql, params):
    if not params:
        return sql
    it = iter(params)

    def _rep(_):
        try:
            v = next(it)
        except StopIteration:
            return "?"
        if v is None:
            return "NULL"
        if isinstance(v, bool):
            return "1" if v else "0"
        if isinstance(v, (int, float)):
            return str(v)
        return "'" + str(v).replace("'", "''") + "'"

    return re.sub(r"\?", _rep, sql)


def _emit(text):
    stamp = datetime.datetime.now().strftime("%H:%M:%S")
    redacted = re.sub(r"pbkdf2_sha256\$[^'\s]+", "[REDACTED_HASH]", text)
    one_line = re.sub(r"\s+", " ", redacted).strip()
    for cb in _listeners:
        cb(f"-- {stamp}\n{one_line};\n")


def _clean_error(exc: Exception) -> str:
    raw = exc.args[1] if len(exc.args) > 1 else str(exc)
    # Strip ODBC driver prefixes like [Microsoft][ODBC Driver 17 for SQL Server][SQL Server]
    cleaned = re.sub(r"(?:\[[^\]]*\])+", "", str(raw)).strip()
    cleaned = re.sub(r"\(\d+\)\s*\(SQL\w+\)$", "", cleaned).strip()
    return cleaned or str(exc)


def connection_string(database: str | None = None, server: str | None = None) -> str:
    db_name = database or config.DB_NAME
    srv = server or _RESOLVED_SERVER or os.environ.get("PUUMS_DB_SERVER") or config.DB_SERVER or _DEFAULT_SERVERS[0]
    driver = config.DB_DRIVER
    available = pyodbc.drivers()
    if driver not in available:
        for fallback in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server", "SQL Server"):
            if fallback in available:
                driver = fallback
                break
    trust = "TrustServerCertificate=yes;" if "18" in driver else ""
    if config.USE_WINDOWS_AUTH:
        return f"DRIVER={{{driver}}};SERVER={srv};DATABASE={db_name};Trusted_Connection=yes;{trust}"
    return (f"DRIVER={{{driver}}};SERVER={srv};DATABASE={db_name};"
            f"UID={config.DB_USER};PWD={config.DB_PASSWORD};{trust}")


def connect_sql_server(database: str | None = None, autocommit: bool = True):
    """Connect using configured server, or auto-detect local SQL Server instance."""
    global _RESOLVED_SERVER
    explicit = os.environ.get("PUUMS_DB_SERVER") or config.DB_SERVER
    candidates = (explicit,) if explicit else ((_RESOLVED_SERVER,) if _RESOLVED_SERVER else _DEFAULT_SERVERS)
    last_err = None
    for srv in candidates:
        try:
            conn = pyodbc.connect(connection_string(database=database, server=srv),
                                  autocommit=autocommit, timeout=3)
            _RESOLVED_SERVER = srv
            return conn
        except pyodbc.Error as e:
            last_err = e
    raise last_err


class DBError(Exception):
    """Raised with the SQL Server message (trigger / constraint text) for the UI."""


class Database:
    def __init__(self):
        self.conn = connect_sql_server(autocommit=True)

    def _run(self, cur, sql, params=None):
        _emit(_format_sql(sql, params))
        try:
            if params is not None:
                cur.execute(sql, tuple(params))
            else:
                cur.execute(sql)
        except pyodbc.Error as e:
            msg = _clean_error(e)
            _emit(f"-- ERROR: {msg}")
            raise DBError(msg) from e

    def query(self, sql, params=None):
        """SELECT -> (column_names, rows)."""
        cur = self.conn.cursor()
        try:
            self._run(cur, sql, params)
            cols = [d[0] for d in cur.description] if cur.description else []
            rows = [tuple(r) for r in cur.fetchall()] if cur.description else []
            return cols, rows
        finally:
            cur.close()

    def one(self, sql, params=None):
        _, rows = self.query(sql, params)
        return rows[0] if rows else None

    def execute(self, sql, params=None):
        """INSERT/UPDATE/DELETE -> newly inserted identity (or None)."""
        cur = self.conn.cursor()
        try:
            self._run(cur, sql, params)
            if sql.lstrip().upper().startswith("INSERT"):
                cur.execute("SELECT SCOPE_IDENTITY()")
                r = cur.fetchone()
                return int(r[0]) if r and r[0] is not None else None
            return None
        finally:
            cur.close()

    def call(self, sql, params=None, has_out=False):
        """Execute a T-SQL stored procedure batch.
        Returns (result_rows, out_tuple) when has_out=True (last result set is OUT vars)."""
        cur = self.conn.cursor()
        try:
            self._run(cur, sql, params)
            sets = []
            while True:
                if cur.description is not None:
                    sets.append([tuple(r) for r in cur.fetchall()])
                if not cur.nextset():
                    break
            if has_out:
                out = sets.pop()[0] if sets and sets[-1] else ()
                rows = [r for s in sets for r in s]
                return rows, out
            return [r for s in sets for r in s], ()
        finally:
            cur.close()

    def transaction(self, statements):
        """Run [(sql, params), ...] atomically on SQL Server."""
        cur = self.conn.cursor()
        self.conn.autocommit = False
        try:
            _emit("BEGIN TRANSACTION")
            for sql, params in statements:
                self._run(cur, sql, params)
            self.conn.commit()
            _emit("COMMIT TRANSACTION")
        except (DBError, pyodbc.Error) as e:
            self.conn.rollback()
            _emit("ROLLBACK TRANSACTION")
            if isinstance(e, DBError):
                raise
            raise DBError(_clean_error(e)) from e
        finally:
            self.conn.autocommit = True
            cur.close()
