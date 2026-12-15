"""ANVIA account and versioned backup service."""
import argparse
import base64
import hashlib
import hmac
import json
import secrets
import sqlite3
import ssl
import threading
import time
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from admin import Admin

MAX_BACKUP = 8 * 1024 * 1024
SESSION_SECONDS = 7 * 24 * 60 * 60


def revision(body):
    return hashlib.sha256(body.encode()).hexdigest()
BACKUP_TABLES = frozenset({
    "profile", "food_entries", "water", "water_additions",
    "water_settings", "weight_history", "weekly_meal_templates",
})


def password_hash(password, salt):
    return hashlib.scrypt(password, salt=salt, n=32768, r=8, p=1, maxmem=64 * 1024 * 1024)


class RequestError(Exception):
    def __init__(self, status, code):
        self.status = status
        self.code = code


class Api(BaseHTTPRequestHandler):
    def reply(self, status, data):
        body = json.dumps(data, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def json_body(self, limit):
        raw_length = self.headers.get("Content-Length", "")
        if not raw_length.isdecimal() or len(raw_length) > 12:
            raise RequestError(400, "invalid_body")
        length = int(raw_length)
        if length > limit:
            raise RequestError(413, "backup_too_large")
        try:
            body = json.loads(self.rfile.read(length))
        except (ValueError, RecursionError):
            raise RequestError(400, "invalid_body") from None
        if not isinstance(body, dict):
            raise RequestError(400, "invalid_body")
        return body

    def authenticate(self, db):
        try:
            scheme, encoded = self.headers.get("Authorization", "").split()
            if scheme.lower() != "basic" or len(encoded) > 2048:
                raise ValueError()
            email, password = base64.b64decode(encoded, validate=True).decode().split(":", 1)
        except (ValueError, UnicodeError):
            raise RequestError(401, "invalid_credentials") from None
        email = email.strip().lower()
        if len(password.encode()) > 256:
            raise RequestError(401, "invalid_credentials")
        row = db.execute("SELECT id, salt, hash FROM accounts WHERE email = ?", (email,)).fetchone()
        salt = row[1] if row else bytes(16)
        candidate = password_hash(password.encode(), salt)
        if not row or not hmac.compare_digest(candidate, row[2]):
            raise RequestError(401, "invalid_credentials")
        return row[0]

    def session(self, db):
        parts = self.headers.get("Authorization", "").split()
        if len(parts) != 2 or parts[0].lower() != "bearer" or len(parts[1]) > 128:
            raise RequestError(401, "session_required")
        token_hash = hashlib.sha256(parts[1].encode()).digest()
        row = db.execute(
            "SELECT account FROM sessions WHERE token = ? AND expires > ?",
            (token_hash, int(time.time())),
        ).fetchone()
        if not row:
            raise RequestError(401, "session_required")
        return row[0], token_hash

    def dispatch(self, db):
        if self.path == "/health" and self.command == "GET":
            return 200, {"ok": True}
        if self.path == "/v1/accounts" and self.command == "POST":
            body = self.json_body(4096)
            email = body.get("email")
            password = body.get("password")
            if not isinstance(email, str) or not isinstance(password, str):
                raise RequestError(400, "invalid_account")
            email = email.strip().lower()
            local, separator, domain = email.partition("@")
            if (not separator or not local or "." not in domain or ":" in email
                    or any(c.isspace() for c in email) or len(email) > 254
                    or len(password) < 12 or len(password.encode()) > 256):
                raise RequestError(400, "invalid_account")
            salt = secrets.token_bytes(16)
            digest = password_hash(password.encode(), salt)
            with db:
                row = db.execute(
                    "INSERT OR IGNORE INTO accounts(email, salt, hash, created_at) VALUES (?, ?, ?, ?)",
                    (email, salt, digest, int(time.time())),
                )
            if row.rowcount == 0:
                raise RequestError(409, "account_exists")
            return 201, {"ok": True}

        if self.path == "/v1/sessions" and self.command == "POST":
            account = self.authenticate(db)
            email = db.execute("SELECT email FROM accounts WHERE id = ?", (account,)).fetchone()[0]
            token = secrets.token_urlsafe(32)
            now = int(time.time())
            with db:
                db.execute("DELETE FROM sessions WHERE expires <= ?", (now,))
                db.execute(
                    "INSERT INTO sessions(token, account, expires) VALUES (?, ?, ?)",
                    (hashlib.sha256(token.encode()).digest(), account, now + SESSION_SECONDS),
                )
                db.execute("UPDATE accounts SET last_login_at = ? WHERE id = ?", (now, account))
            return 201, {"email": email, "token": token}

        if self.path == "/v1/sessions/current" and self.command == "DELETE":
            _, token_hash = self.session(db)
            with db:
                db.execute("DELETE FROM sessions WHERE token = ?", (token_hash,))
            return 200, {"ok": True}

        if self.path != "/v1/backup" or self.command not in ("GET", "PUT"):
            raise RequestError(404, "not_found")
        account, _ = self.session(db)
        if self.command == "GET":
            row = db.execute("SELECT body FROM backups WHERE account = ?", (account,)).fetchone()
            if row is None:
                raise RequestError(404, "backup_missing")
            return 200, {**json.loads(row[0]), "revision": revision(row[0])}

        body = self.json_body(MAX_BACKUP)
        tables = body.get("tables")
        if (type(body.get("version")) is not int or body["version"] != 1
                or not isinstance(tables, dict) or tables.keys() != BACKUP_TABLES
                or any(not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows)
                       for rows in tables.values())
                or len(tables["profile"]) != 1):
            raise RequestError(400, "invalid_backup")
        expected = body.get("ifRevision")
        if "ifRevision" not in body or (expected is not None and not isinstance(expected, str)):
            raise RequestError(400, "revision_required")
        payload = json.dumps(
            {"version": 1, "tables": tables}, ensure_ascii=False, allow_nan=False,
        )
        with db:
            db.execute("BEGIN IMMEDIATE")
            self.session(db)
            row = db.execute("SELECT body FROM backups WHERE account = ?", (account,)).fetchone()
            if expected != (revision(row[0]) if row else None):
                raise RequestError(409, "backup_changed")
            db.execute("""
                INSERT INTO backups(account, body, updated_at) VALUES (?, ?, ?)
                ON CONFLICT(account) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
            """, (account, payload, int(time.time())))
        return 200, {"revision": revision(payload)}

    def handle_api(self):
        try:
            with closing(sqlite3.connect(self.server.database)) as db:
                status, body = self.dispatch(db)
            self.reply(status, body)
        except RequestError as error:
            self.reply(error.status, {"error": error.code})
        except (ValueError, RecursionError):
            self.reply(400, {"error": "invalid_body"})
        except sqlite3.Error:
            self.reply(500, {"error": "storage_error"})

    do_GET = do_POST = do_PUT = do_DELETE = handle_api


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--database", default="anvia-server.sqlite3")
    parser.add_argument("--cert")
    parser.add_argument("--key")
    parser.add_argument("--admin-port", type=int)
    args = parser.parse_args()
    if bool(args.cert) != bool(args.key):
        parser.error("--cert and --key must be supplied together")
    if args.host != "127.0.0.1" and not args.cert:
        parser.error("Use a TLS certificate when listening outside loopback")
    with closing(sqlite3.connect(args.database)) as db, db:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS accounts (
                id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE,
                salt BLOB NOT NULL, hash BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token BLOB PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id),
                expires INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS backups (
                account INTEGER PRIMARY KEY REFERENCES accounts(id), body TEXT NOT NULL
            );
        """)
        db.execute("BEGIN IMMEDIATE")
        for table, columns in (
            ("accounts", ("created_at", "last_login_at")),
            ("backups", ("updated_at",)),
        ):
            existing = {row[1] for row in db.execute(f"PRAGMA table_info({table})")}
            for column in columns:
                if column not in existing:
                    db.execute(f"ALTER TABLE {table} ADD COLUMN {column} INTEGER")
        db.execute("CREATE INDEX IF NOT EXISTS sessions_account_expires ON sessions(account, expires)")
    with ThreadingHTTPServer((args.host, args.port), Api) as server:
        server.database = args.database
        if args.cert:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(args.cert, args.key)
            server.socket = context.wrap_socket(server.socket, server_side=True)
        if args.admin_port is None:
            server.serve_forever()
            return
        with ThreadingHTTPServer(("127.0.0.1", args.admin_port), Admin) as admin:
            admin.database = args.database
            admin.csrf_token = secrets.token_urlsafe(32)
            thread = threading.Thread(target=admin.serve_forever, daemon=True)
            thread.start()
            try:
                server.serve_forever()
            finally:
                admin.shutdown()


if __name__ == "__main__":
    main()
