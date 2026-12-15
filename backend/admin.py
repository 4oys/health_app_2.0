"""Account operations on an SSH-forwarded loopback port."""

import hmac
import json
import re
import sqlite3
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone
from html import escape
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit


PAGE_SIZE = 30
COUNTS = {
    "food_entries": "Записи питания",
    "water": "Дни с учётом воды",
    "water_additions": "Добавления воды",
    "weight_history": "Измерения веса",
    "weekly_meal_templates": "Шаблоны приёмов пищи",
}
ACCOUNT_PATH = re.compile(r"/accounts/([1-9][0-9]{0,17})(/revoke)?")
STYLE = """
* { box-sizing: border-box }
body { margin: 0; background: #edf5f0; color: #172923; font: 16px system-ui, sans-serif }
main { max-width: 1080px; margin: auto; padding: 2rem 1rem 3rem }
h1 { margin: .4rem 0; overflow-wrap: anywhere }
h2 { font-size: 1.15rem; margin-top: 0 }
a { color: #085944 }
.muted, small { color: #445e52 }
.stats { display: grid; grid-template-columns: repeat(auto-fit,minmax(145px,1fr));
  gap: .75rem; margin: 1.2rem 0 }
.card, .panel { background: white; border: 1px solid #c8ded2; border-radius: 12px; padding: 1rem }
.card strong { display: block; font-size: 1.65rem; margin-top: .25rem }
.panel { margin: 1rem 0 }
form.filters, nav { display: flex; flex-wrap: wrap; align-items: end; gap: .75rem }
label > span { display: block; font-size: .88rem; margin-bottom: .2rem }
input, select, button { font: inherit; padding: .5rem .65rem; border-radius: 7px; border: 1px solid #829e91 }
button { background: #085944; color: white; cursor: pointer }
.danger { background: #8e2929; border-color: #8e2929 }
.scroll { overflow-x: auto }
table { width: 100%; border-collapse: collapse }
th, td { padding: .75rem; text-align: left; border-bottom: 1px solid #d5e5dc; overflow-wrap: anywhere }
th { background: #edf5f0 }
dl { display: grid; grid-template-columns: minmax(110px,1fr) 2fr; gap: .6rem 1rem }
dd { margin: 0; overflow-wrap: anywhere }
.notice { background: #dcefe4; padding: .75rem 1rem; border-radius: 8px }
"""


def date_label(timestamp):
    if timestamp is None:
        return "Не зафиксировано"
    return datetime.fromtimestamp(timestamp, timezone(timedelta(hours=3))).strftime("%d.%m.%Y %H:%M МСК")


class Admin(BaseHTTPRequestHandler):
    @property
    def local_host(self):
        return f"127.0.0.1:{self.server.server_port}"

    def reply(self, body, status=200, location=None):
        page = f"""<!doctype html><html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Админ-панель ANVIA</title><style>{STYLE}</style></head>
<body><main>{body}</main></body></html>""".encode()
        self.send_response(status)
        if location:
            self.send_header("Location", location)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(page)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'",
        )
        self.end_headers()
        self.wfile.write(page)

    def open_db(self, mode):
        path = Path(self.server.database).resolve().as_uri()
        db = sqlite3.connect(f"{path}?mode={mode}", uri=True)
        db.row_factory = sqlite3.Row
        return closing(db)

    def do_GET(self):
        if self.headers.get("Host") != self.local_host:
            self.reply("<h1>Страница недоступна</h1>", 404)
            return
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        match = ACCOUNT_PATH.fullmatch(url.path)
        if url.path != "/" and (match is None or match[2]):
            self.reply("<h1>Страница не найдена</h1>", 404)
            return
        try:
            with self.open_db("ro") as db:
                if match:
                    self.account(db, int(match[1]), query.get("revoked") == ["1"])
                else:
                    self.dashboard(db, query)
        except sqlite3.Error:
            self.reply("<h1>База временно недоступна</h1>", 503)

    def dashboard(self, db, query):
        search = query.get("q", [""])[0].strip().lower()[:254]
        backup = query.get("backup", ["all"])[0]
        filters = {"all": "", "yes": " AND b.account IS NOT NULL", "no": " AND b.account IS NULL"}
        if backup not in filters:
            backup = "all"
        requested = query.get("page", ["1"])[0]
        page = max(1, int(requested)) if re.fullmatch(r"[0-9]{1,9}", requested) else 1
        now = int(time.time())
        total, copies, sessions = db.execute("""
            SELECT (SELECT count(*) FROM accounts), (SELECT count(*) FROM backups),
                   (SELECT count(*) FROM sessions WHERE expires > ?)
        """, (now,)).fetchone()
        source = """
            FROM accounts a LEFT JOIN backups b ON b.account = a.id
            WHERE instr(a.email, ?) > 0
        """ + filters[backup]
        found = db.execute("SELECT count(*) " + source, (search,)).fetchone()[0]
        last_page = max(1, (found + PAGE_SIZE - 1) // PAGE_SIZE)
        page = min(page, last_page)
        accounts = db.execute("""
            SELECT a.id, a.email, a.last_login_at, b.account AS has_backup, b.updated_at,
                   (SELECT count(*) FROM sessions WHERE account = a.id AND expires > ?) AS active
        """ + source + " ORDER BY a.id DESC LIMIT ? OFFSET ?", (now, search, PAGE_SIZE, (page - 1) * PAGE_SIZE))
        rows = "".join(
            f'<tr><td><a href="/accounts/{a["id"]}">{escape(a["email"])}</a></td>'
            f'<td>{date_label(a["last_login_at"])}</td>'
            f'<td>{date_label(a["updated_at"]) if a["has_backup"] is not None else "Нет копии"}</td>'
            f'<td>{a["active"]}</td></tr>' for a in accounts
        ) or '<tr><td colspan="4">Аккаунты не найдены</td></tr>'
        options = "".join(
            f'<option value="{key}"{" selected" if key == backup else ""}>{label}</option>'
            for key, label in (("all", "Все"), ("yes", "С копией"), ("no", "Без копии"))
        )
        links = "".join(
            f'<a href="/?{escape(urlencode(dict(q=search, backup=backup, page=p)))}">{label}</a>'
            for p, label in ((page - 1, "Назад"), (page + 1, "Далее")) if 1 <= p <= last_page
        )
        self.reply(f"""
<small>Админ-панель ANVIA</small><h1>Аккаунты</h1>
<div class="stats">
<div class="card">Всего аккаунтов<strong>{total}</strong></div>
<div class="card">С резервной копией<strong>{copies}</strong></div>
<div class="card">Без резервной копии<strong>{total - copies}</strong></div>
<div class="card">Активные сеансы<strong>{sessions}</strong></div>
</div>
<div class="panel">
<form class="filters" method="get" action="/">
<label><span>Почта</span><input type="search" name="q" maxlength="254" value="{escape(search)}"></label>
<label><span>Резервная копия</span><select name="backup">{options}</select></label>
<button>Найти</button><a href="/">Сбросить</a>
</form>
<p class="muted">Найдено: {found}. Страница {page} из {last_page}.</p>
<div class="scroll"><table><thead><tr><th>Почта</th><th>Последний вход</th>
<th>Обновление копии</th><th>Сеансы</th></tr></thead><tbody>{rows}</tbody></table></div>
<nav>{links}</nav>
</div>""")

    def account(self, db, account, revoked):
        row = db.execute("""
            SELECT a.email, a.created_at, a.last_login_at, b.body, b.updated_at,
              (SELECT count(*) FROM sessions WHERE account = a.id AND expires > ?) AS active
            FROM accounts a LEFT JOIN backups b ON b.account = a.id WHERE a.id = ?
        """, (int(time.time()), account)).fetchone()
        if row is None:
            self.reply('<h1>Аккаунт не найден</h1><a href="/">К списку</a>', 404)
            return
        copy = "<p>Копии пока нет.</p>"
        if row["body"] is not None:
            try:
                tables = json.loads(row["body"])["tables"]
                counters = "".join(f"<dt>{label}</dt><dd>{len(tables[key])}</dd>" for key, label in COUNTS.items())
                copy = f'<p>Последнее сохранение: {date_label(row["updated_at"])}</p><dl>{counters}</dl>'
            except (ValueError, KeyError, TypeError):
                copy = "<p>Копия сохранена. Сводка недоступна.</p>"
        notice = '<p class="notice" role="status">Сеансы аккаунта завершены.</p>' if revoked else ""
        action = "<p>Активных сеансов сейчас нет.</p>"
        if row["active"]:
            action = f"""
<p>Пользователю потребуется повторно войти на устройствах. Дневник и копия сохранятся.</p>
<form method="post" action="/accounts/{account}/revoke">
<input type="hidden" name="csrf" value="{self.server.csrf_token}">
<label><input type="checkbox" name="confirm" value="yes" required> Подтверждаю завершение всех сеансов</label>
<p><button class="danger">Завершить все сеансы</button></p></form>"""
        self.reply(f"""
<a href="/">← Все аккаунты</a><h1>{escape(row["email"])}</h1>{notice}
<section class="panel"><h2>Аккаунт</h2><dl>
<dt>ID</dt><dd>{account}</dd><dt>Регистрация</dt><dd>{date_label(row["created_at"])}</dd>
<dt>Последний вход</dt><dd>{date_label(row["last_login_at"])}</dd>
<dt>Активные сеансы</dt><dd>{row["active"]}</dd></dl></section>
<section class="panel"><h2>Резервная копия</h2>{copy}</section>
<section class="panel"><h2>Управление сеансами</h2>{action}</section>""")

    def do_POST(self):
        match = ACCOUNT_PATH.fullmatch(self.path)
        if not match or not match[2] or self.headers.get("Host") != self.local_host:
            self.reply("<h1>Страница не найдена</h1>", 404)
            return
        length = self.headers.get("Content-Length", "")
        if (self.headers.get("Origin") != f"http://{self.local_host}"
                or self.headers.get_content_type() != "application/x-www-form-urlencoded"
                or not re.fullmatch(r"[0-9]{1,4}", length) or int(length) > 1024):
            self.reply("<h1>Запрос отклонён</h1>", 403)
            return
        params = parse_qs(self.rfile.read(int(length)).decode("ascii", errors="replace"))
        token = params.get("csrf", [""])[0]
        if not hmac.compare_digest(token.encode(), self.server.csrf_token.encode()) or params.get("confirm") != ["yes"]:
            self.reply("<h1>Обновите страницу и подтвердите действие</h1>", 403)
            return
        account = int(match[1])
        try:
            with self.open_db("rw") as db, db:
                if db.execute("SELECT 1 FROM accounts WHERE id = ?", (account,)).fetchone() is None:
                    self.reply('<h1>Аккаунт не найден</h1><a href="/">К списку</a>', 404)
                    return
                db.execute("DELETE FROM sessions WHERE account = ?", (account,))
        except sqlite3.Error:
            self.reply("<h1>База временно недоступна</h1>", 503)
            return
        self.reply("<p>Сеансы завершены.</p>", 303, f"/accounts/{account}?revoked=1")
