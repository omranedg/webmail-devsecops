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

# Server and channel IDs of the Discord webhooks, so the panel can link straight to the
# channel a scenario posts to (fetched once from Discord's own webhook-info endpoint,
# never from the webhook token itself).
DISCORD_GUILD = "1580675890721980510"
DISCORD_CHANNELS = {"securite": "1580675999064924396", "critique": "1580675975858102292"}

# Other interfaces worth one click away during a demo.
LINKS = [
    {"label": "Webmail", "url": "https://webmail.lab.local"},
    {"label": "Grafana", "url": "http://localhost:3000"},
    {"label": "Prometheus", "url": "http://localhost:9090/targets"},
    {"label": "Alertmanager", "url": "http://localhost:9093"},
    {"label": "Discord #securite", "url": f"https://discord.com/channels/{DISCORD_GUILD}/{DISCORD_CHANNELS['securite']}"},
    {"label": "Discord #critique", "url": f"https://discord.com/channels/{DISCORD_GUILD}/{DISCORD_CHANNELS['critique']}"},
]

SCENARIOS = {
    "s7": {
        "label": "Force brute (connexion)",
        "script": "scripts/demo/s7-force-brute.sh",
        "alert": "ForceBruteSuspectee",
        "channel": "securite",
        "needs": None,
        "duration": "~20 s",
    },
    "s9": {
        "label": "Panne du webmail",
        "script": "scripts/demo/s9-panne.sh",
        "alert": "WebmailIndisponible",
        "channel": "critique",
        "needs": None,
        "duration": "~2 min",
    },
    "s10": {
        "label": "Shell dans le conteneur",
        "script": "scripts/demo/s10-shell-conteneur.sh",
        "alert": "ShellDansConteneur",
        "channel": "securite",
        "needs": "Falco doit tourner : scripts/compose.sh --profile runtime up -d falco",
        "duration": "~90 s",
    },
}
for sid, s in SCENARIOS.items():
    s["channel_url"] = f"https://discord.com/channels/{DISCORD_GUILD}/{DISCORD_CHANNELS[s['channel']]}"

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
  :root { --bg:#15181d; --panel:#20242b; --border:#333; --accent:#f2a93b; --blue:#2d6cdf; --green:#3dbd6a; --text:#e6e6e6; --muted:#9aa0a6; }
  * { box-sizing: border-box; }
  body { font-family: "Segoe UI", Arial, sans-serif; background: var(--bg); color: var(--text); margin: 0; padding: 20px 24px 32px; }
  h1 { font-size: 19px; color: var(--accent); margin: 0 0 12px; }
  .warn { background: #3a2a10; border-left: 4px solid var(--accent); padding: 8px 12px; margin-bottom: 16px; font-size: 13px; border-radius: 4px; }
  nav { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 20px; }
  nav a { color: var(--text); background: var(--panel); border: 1px solid var(--border); border-radius: 6px; padding: 6px 12px; font-size: 13px; text-decoration: none; }
  nav a:hover { border-color: var(--accent); color: var(--accent); }
  h2.section { font-size: 14px; color: var(--muted); text-transform: uppercase; letter-spacing: .04em; margin: 0 0 10px; border-bottom: 1px solid var(--border); padding-bottom: 6px; }
  .cards { display: flex; gap: 14px; flex-wrap: wrap; margin-bottom: 20px; }
  .card { background: var(--panel); border: 1px solid var(--border); border-radius: 8px; padding: 16px; width: 270px; display: flex; flex-direction: column; }
  .card.running { border-color: var(--blue); }
  .card.done { border-color: var(--green); }
  .card h3 { font-size: 16px; margin: 0 0 6px; }
  .card p { font-size: 12.5px; color: var(--muted); margin: 4px 0; }
  .card .needs { color: var(--accent); }
  .card .chan { margin-top: 8px; }
  .card .chan a { color: #8ab4f8; font-size: 12.5px; text-decoration: none; }
  .card .chan a:hover { text-decoration: underline; }
  .state { margin-top: 10px; font-size: 12px; font-weight: 600; min-height: 16px; }
  .state.idle { color: var(--muted); }
  .state.running { color: var(--blue); }
  .state.done-ok { color: var(--green); }
  .state.done-err { color: #e05252; }
  button { background: var(--blue); color: white; border: none; padding: 10px 16px; border-radius: 6px; cursor: pointer; font-size: 14px; font-weight: 600; margin-top: 10px; width: 100%; }
  button:disabled { background: #444; cursor: not-allowed; }
  #log-wrap h2.section { display: flex; justify-content: space-between; align-items: baseline; }
  #log-wrap h2.section span { font-size: 11px; color: var(--muted); text-transform: none; letter-spacing: 0; }
  #log { background: #0c0e11; border: 1px solid var(--border); border-radius: 6px; padding: 12px; height: 320px; overflow-y: auto; white-space: pre-wrap; font-family: Consolas, monospace; font-size: 12.5px; }
</style></head>
<body>
<h1>Panneau de demo &mdash; webmail-devsecops</h1>
<div class="warn">Panneau de laboratoire, sans authentification forte : accessible seulement via votre tunnel SSH personnel. Ne jamais l'exposer ailleurs.</div>

<h2 class="section">Acces rapide</h2>
<nav id="links"></nav>

<h2 class="section">Scenarios (cliquer pour lancer)</h2>
<div class="cards" id="cards"></div>

<div id="log-wrap">
  <h2 class="section">Sortie en direct <span id="log-title">choisissez un scenario</span></h2>
  <div id="log">En attente...</div>
</div>

<script>
const TOKEN = new URLSearchParams(location.search).get('token') || '';
const scenarios = __SCENARIOS__;
const links = __LINKS__;

const nav = document.getElementById('links');
for (const l of links) {
  const a = document.createElement('a');
  a.href = l.url; a.target = '_blank'; a.rel = 'noopener'; a.textContent = l.label;
  nav.appendChild(a);
}

const cards = document.getElementById('cards');
const cardEls = {};
for (const [id, s] of Object.entries(scenarios)) {
  const div = document.createElement('div');
  div.className = 'card';
  div.id = 'card-' + id;
  const needsHtml = s.needs ? '<p class="needs">' + s.needs + '</p>' : '';
  div.innerHTML =
    '<h3>' + s.label + '</h3>' +
    '<p>Alerte attendue : <b>' + s.alert + '</b> (' + s.duration + ')</p>' +
    needsHtml +
    '<div class="chan"><a href="' + s.channel_url + '" target="_blank" rel="noopener">Voir #' + s.channel + ' sur Discord &rarr;</a></div>' +
    '<button id="btn-' + id + '">Lancer ' + id.toUpperCase() + '</button>' +
    '<div class="state idle" id="state-' + id + '">pret</div>';
  cards.appendChild(div);
  cardEls[id] = div;
  div.querySelector('button').onclick = () => run(id, s);
}

let timer = null;
async function run(id, s) {
  if (timer) clearInterval(timer);
  document.querySelectorAll('button').forEach(b => b.disabled = true);
  for (const el of Object.values(cardEls)) el.classList.remove('running', 'done');
  cardEls[id].classList.add('running');
  setState(id, 'running', 'en cours...');
  document.getElementById('log-title').textContent = id.toUpperCase() + ' : ' + s.label;
  const log = document.getElementById('log');
  log.textContent = 'Lancement de ' + id + '...\\n';
  let r;
  try {
    r = await fetch('/run/' + id + '?token=' + TOKEN, { method: 'POST' });
  } catch (e) {
    setState(id, 'done-err', 'erreur reseau');
    document.querySelectorAll('button').forEach(b => b.disabled = false);
    return;
  }
  if (!r.ok) {
    log.textContent += 'Erreur : ' + await r.text();
    setState(id, 'done-err', 'echec au demarrage');
    document.querySelectorAll('button').forEach(b => b.disabled = false);
    return;
  }
  const { job_id } = await r.json();
  let seen = 0;
  timer = setInterval(async () => {
    const st = await fetch('/status/' + job_id + '?token=' + TOKEN).then(r => r.json());
    if (st.lines.length > seen) {
      log.textContent += st.lines.slice(seen).join('\\n') + '\\n';
      seen = st.lines.length;
      log.scrollTop = log.scrollHeight;
    }
    if (st.done) {
      clearInterval(timer);
      cardEls[id].classList.remove('running');
      cardEls[id].classList.add('done');
      if (st.code === 0) {
        log.textContent += '\\n[termine avec succes]';
        setState(id, 'done-ok', 'termine - regardez Discord #' + s.channel);
      } else {
        log.textContent += '\\n[termine, code ' + st.code + ']';
        setState(id, 'done-err', 'termine avec une erreur (code ' + st.code + ')');
      }
      log.scrollTop = log.scrollHeight;
      document.querySelectorAll('button').forEach(b => b.disabled = false);
    }
  }, 1500);
}

function setState(id, cls, text) {
  const el = document.getElementById('state-' + id);
  el.className = 'state ' + cls;
  el.textContent = text;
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
            html = (
                INDEX_HTML
                .replace("__SCENARIOS__", json.dumps(SCENARIOS))
                .replace("__LINKS__", json.dumps(LINKS))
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
