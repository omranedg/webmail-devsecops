#!/usr/bin/env python3
"""Demo control panel: one-click buttons for the runtime demo scenarios (S7, S9, S10).

Lab-only. No TLS, a single shared token, no rate limiting: only ever reachable through the
SSH tunnel from the student's own PC, never exposed on the VM's real network interface.
Run it with:  scripts/demo/panel/server.py
"""
import http.server
import json
import os
import secrets
import socketserver
import subprocess
import threading
import time
import uuid

ROOT = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(ROOT, "..", "..", ".."))
TOKEN_FILE = os.path.join(ROOT, "token.txt")
PORT = int(os.environ.get("DEMO_PANEL_PORT", "8787"))

SCENARIOS = {
    "s7": {
        "label": "Force brute (connexion)",
        "script": "scripts/demo/s7-force-brute.sh",
        "alert": "ForceBruteSuspectee -> Discord #securite",
        "needs": None,
    },
    "s9": {
        "label": "Panne du webmail",
        "script": "scripts/demo/s9-panne.sh",
        "alert": "WebmailIndisponible -> Discord #critique (environ 2 min)",
        "needs": None,
    },
    "s10": {
        "label": "Shell dans le conteneur",
        "script": "scripts/demo/s10-shell-conteneur.sh",
        "alert": "ShellDansConteneur -> Discord #securite",
        "needs": "Falco doit tourner : scripts/compose.sh --profile runtime up -d falco",
    },
}

jobs = {}
jobs_lock = threading.Lock()


def load_token():
    if not os.path.exists(TOKEN_FILE):
        tok = secrets.token_urlsafe(24)
        with open(TOKEN_FILE, "w") as f:
            f.write(tok)
        os.chmod(TOKEN_FILE, 0o600)
        return tok
    return open(TOKEN_FILE).read().strip()


TOKEN = load_token()


def run_job(job_id, script):
    env = dict(os.environ, DEMO_AUTO="1")
    proc = subprocess.Popen(
        [script],
        cwd=REPO,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
        env=env,
    )
    with jobs_lock:
        jobs[job_id]["proc"] = proc
    for line in proc.stdout:
        with jobs_lock:
            jobs[job_id]["lines"].append(line.rstrip("\n"))
    proc.wait()
    with jobs_lock:
        jobs[job_id]["done"] = True
        jobs[job_id]["code"] = proc.returncode


INDEX_HTML = """<!doctype html>
<html lang="fr"><head><meta charset="utf-8">
<title>Panneau de demo - webmail-devsecops</title>
<style>
  body { font-family: "Segoe UI", Arial, sans-serif; background: #15181d; color: #e6e6e6; margin: 0; padding: 24px; }
  h1 { font-size: 18px; color: #f2a93b; }
  .warn { background: #3a2a10; border-left: 4px solid #f2a93b; padding: 8px 12px; margin-bottom: 18px; font-size: 13px; }
  .cards { display: flex; gap: 14px; flex-wrap: wrap; }
  .card { background: #20242b; border: 1px solid #333; border-radius: 8px; padding: 14px; width: 260px; }
  .card h2 { font-size: 15px; margin: 0 0 6px; }
  .card p { font-size: 12.5px; color: #aaa; margin: 4px 0; }
  button { background: #2d6cdf; color: white; border: none; padding: 8px 14px; border-radius: 5px; cursor: pointer; font-size: 13px; margin-top: 8px; }
  button:disabled { background: #444; cursor: not-allowed; }
  #log { margin-top: 20px; background: #0c0e11; border: 1px solid #333; border-radius: 6px; padding: 10px; height: 320px; overflow-y: auto; white-space: pre-wrap; font-family: Consolas, monospace; font-size: 12.5px; }
</style></head>
<body>
<h1>Panneau de demo &mdash; webmail-devsecops</h1>
<div class="warn">Panneau de laboratoire, sans authentification forte : accessible seulement via votre tunnel SSH personnel. Ne jamais l'exposer ailleurs.</div>
<div class="cards" id="cards"></div>
<div id="log">Choisissez un scenario ci-dessus.</div>
<script>
const TOKEN = new URLSearchParams(location.search).get('token') || '';
const scenarios = __SCENARIOS__;
const cards = document.getElementById('cards');
for (const [id, s] of Object.entries(scenarios)) {
  const div = document.createElement('div');
  div.className = 'card';
  div.innerHTML = `<h2>${s.label}</h2><p>${s.alert}</p>` + (s.needs ? `<p style="color:#f2a93b">${s.needs}</p>` : '') + `<button id="btn-${id}">Lancer</button>`;
  cards.appendChild(div);
  div.querySelector('button').onclick = () => run(id);
}
let timer = null;
async function run(id) {
  document.querySelectorAll('button').forEach(b => b.disabled = true);
  const log = document.getElementById('log');
  log.textContent = `Lancement de ${id}...\n`;
  const r = await fetch(`/run/${id}?token=${TOKEN}`, {method: 'POST'});
  if (!r.ok) { log.textContent += 'Erreur : ' + await r.text(); document.querySelectorAll('button').forEach(b => b.disabled = false); return; }
  const {job_id} = await r.json();
  let seen = 0;
  timer = setInterval(async () => {
    const s = await fetch(`/status/${job_id}?token=${TOKEN}`).then(r => r.json());
    if (s.lines.length > seen) { log.textContent += s.lines.slice(seen).join('\n') + '\n'; seen = s.lines.length; log.scrollTop = log.scrollHeight; }
    if (s.done) { clearInterval(timer); log.textContent += `\n[termine, code ${s.code}]`; document.querySelectorAll('button').forEach(b => b.disabled = false); }
  }, 1500);
}
</script>
</body></html>
"""


class Handler(http.server.BaseHTTPRequestHandler):
    def _token_ok(self, qs):
        from urllib.parse import parse_qs
        q = parse_qs(qs)
        return q.get("token", [""])[0] == TOKEN

    def _send(self, code, body, ctype="application/json"):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        from urllib.parse import urlsplit
        u = urlsplit(self.path)
        if u.path == "/":
            html = INDEX_HTML.replace(
                "__SCENARIOS__",
                json.dumps({k: {"label": v["label"], "alert": v["alert"], "needs": v["needs"]} for k, v in SCENARIOS.items()}),
            )
            self._send(200, html, "text/html; charset=utf-8")
        elif u.path.startswith("/status/"):
            if not self._token_ok(u.query):
                return self._send(403, '{"error":"bad token"}')
            job_id = u.path.split("/")[-1]
            with jobs_lock:
                job = jobs.get(job_id)
                if not job:
                    return self._send(404, '{"error":"unknown job"}')
                self._send(200, json.dumps({"lines": job["lines"], "done": job["done"], "code": job.get("code")}))
        else:
            self._send(404, '{"error":"not found"}')

    def do_POST(self):
        from urllib.parse import urlsplit
        u = urlsplit(self.path)
        if not u.path.startswith("/run/"):
            return self._send(404, '{"error":"not found"}')
        if not self._token_ok(u.query):
            return self._send(403, '{"error":"bad token"}')
        name = u.path.split("/")[-1]
        scen = SCENARIOS.get(name)
        if not scen:
            return self._send(404, '{"error":"unknown scenario"}')
        job_id = uuid.uuid4().hex[:12]
        with jobs_lock:
            jobs[job_id] = {"lines": [], "done": False, "code": None, "proc": None}
        threading.Thread(target=run_job, args=(job_id, scen["script"]), daemon=True).start()
        self._send(200, json.dumps({"job_id": job_id}))

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    print(f"Panneau de demo sur http://127.0.0.1:{PORT}/?token={TOKEN}")
    print(f"(jeton aussi dans {TOKEN_FILE})")
    with socketserver.ThreadingTCPServer(("127.0.0.1", PORT), Handler) as httpd:
        httpd.serve_forever()
