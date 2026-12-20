import base64
import json
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path


with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
origin = f"http://127.0.0.1:{port}"


def request(method, path, status, body=None, authorization=None):
    headers = {"Content-Type": "application/json"}
    if authorization:
        headers["Authorization"] = authorization
    data = json.dumps(body).encode() if body is not None else (b"" if method == "POST" else None)
    req = urllib.request.Request(origin + path, data=data, headers=headers, method=method)
    try:
        response = urllib.request.urlopen(req, timeout=4)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        assert response.code == status, (path, response.code, status)
        return json.load(response)


with tempfile.TemporaryDirectory() as work:
    proc = subprocess.Popen(
        [sys.executable, "backend/server.py", "--database",
         str(Path(work) / "check.sqlite3"), "--port", str(port)],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        for attempt in range(40):
            try:
                request("GET", "/health", 200)
                print("T01: health endpoint 200")
                break
            except urllib.error.URLError:
                if attempt == 39:
                    raise
                time.sleep(.1)

        email = "final-check@example.invalid"
        request("POST", "/v1/accounts", 400, {"email": email, "password": "a" * 11})
        request("POST", "/v1/accounts", 201, {"email": email, "password": "a" * 12})
        request("POST", "/v1/accounts", 409, {"email": email, "password": "a" * 12})
        print("T02: 11 rejected, 12 accepted, duplicate rejected")

        def basic(password):
            return "Basic " + base64.b64encode(f"{email}:{password}".encode()).decode()

        request("POST", "/v1/sessions", 401, authorization=basic("wrong"))
        session = request("POST", "/v1/sessions", 201, authorization=basic("a" * 12))
        token = "Bearer " + session["token"]
        request("GET", "/v1/backup", 401)
        request("GET", "/v1/backup", 404, authorization=token)
        print("T03: wrong password 401, valid login 201, unauthenticated backup 401, missing backup 404")

        tables = {name: [] for name in (
            "profile", "food_entries", "water", "water_additions", "water_settings",
            "weight_history", "weekly_meal_templates",
        )}
        tables["profile"] = [{"name": "Fixture"}]
        payload = {"version": 1, "tables": tables, "ifRevision": None}
        result = request("PUT", "/v1/backup", 200, payload, token)
        assert request("GET", "/v1/backup", 200, authorization=token)["tables"] == tables
        request("PUT", "/v1/backup", 409, payload, token)
        assert request("GET", "/v1/backup", 200, authorization=token)["revision"] == result["revision"]
        print("T04: copy saved and read, stale revision rejected with 409")
        request("DELETE", "/v1/sessions/current", 200, authorization=token)
        request("GET", "/v1/backup", 401, authorization=token)
        print("T05: token rejected after sign-out")
    finally:
        proc.terminate()
        proc.wait(timeout=5)
