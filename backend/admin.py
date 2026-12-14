"""Read-only account dashboard for an SSH-forwarded loopback port."""

import sqlite3
from contextlib import closing
from html import escape
from http.server import BaseHTTPRequestHandler
from pathlib import Path


class Admin(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/" or self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}":
            self.send_error(404)
            return

        database = Path(self.server.database).resolve().as_uri() + "?mode=ro"
        with closing(sqlite3.connect(database, uri=True)) as db:
            accounts = db.execute("""
                SELECT accounts.email, backups.account IS NOT NULL
                FROM accounts
                LEFT JOIN backups ON backups.account = accounts.id
                ORDER BY accounts.id
            """).fetchall()

        rows = "".join(
            f"<tr><td>{escape(email)}</td><td>{'Есть' if has_backup else 'Нет'}</td></tr>"
            for email, has_backup in accounts
        ) or '<tr><td colspan="2">Аккаунтов пока нет</td></tr>'
        page = f"""<!doctype html>
<html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Аккаунты ANVIA</title>
<style>
body {{font: 16px system-ui, sans-serif; color: #172923; background: #edf5f0; margin: 0}}
main {{max-width: 720px; margin: 4rem auto; padding: 0 1rem}}
table {{width: 100%; background: white; border-collapse: collapse}}
th, td {{padding: 1rem; text-align: left; border-bottom: 1px solid #d5e5dc; overflow-wrap: anywhere}}
th {{background: #dcefe4}}
</style></head>
<body><main><h1>Аккаунты ANVIA</h1>
<p>Зарегистрировано: {len(accounts)}</p>
<table><thead><tr><th>Электронная почта</th><th>Резервная копия</th></tr></thead>
<tbody>{rows}</tbody></table>
</main></body></html>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(page)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(page)
