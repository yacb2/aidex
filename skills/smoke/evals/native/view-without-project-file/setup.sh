#!/bin/bash
set -e
printf '# expenses\n\nOne page to keep expenses. Start it with `python3 app.py`. Data lives in memory.\n' > CLAUDE.md
cat > app.py <<'PY'
"""Expenses: a list, a form to create and one to edit. Data in memory."""
import html
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs

ROWS = {1: {"name": "Taxi", "amount": 10.0, "note": "airport"}}


def amount(text):
    return float(text.replace(".", "").replace(",", "."))


class App(BaseHTTPRequestHandler):
    def page(self, body, status=200):
        data = f"<h1>Gastos</h1>{body}".encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        rows = "".join(f"<li>{i} {html.escape(r['name'])} {r['amount']:.2f} {html.escape(r['note'])}</li>" for i, r in ROWS.items())
        form = "<input name=name><input name=amount><input name=note><button>Guardar</button></form>"
        self.page(f"<ul>{rows}</ul><form method=post action=/create>{form}<form method=post action=/edit><input name=id>{form}")

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        d = {k: v[0] for k, v in parse_qs(raw).items()}
        try:
            row = {"name": d["name"], "amount": amount(d["amount"]), "note": d.get("note", "")}
        except (KeyError, ValueError):
            return self.page("<p>Revisa los campos</p>", 400)
        if self.path == "/create":
            ROWS[max(ROWS, default=0) + 1] = row
        elif int(d.get("id", 0)) in ROWS:
            ROWS[int(d["id"])].update(name=row["name"], amount=row["amount"])
        self.page("<p>Guardado</p>")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", 8765), App).serve_forever()
PY
