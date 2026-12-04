#!/usr/bin/env python3
"""
Normalisation des constats de sécurité et rapport de la pipeline (bloc 2).

  normalize : lit les rapports bruts des scanners et écrit un document unique
              {"context": {...}, "findings": [...]} évalué par la politique Conftest
              (security/policy/gate.rego).
  report    : combine les constats et le verdict de Conftest en un rapport Markdown
              (résumé du job GitHub et commentaire de la PR).

Format commun d'un constat (docs/architecture.md §5.3) :
  id, scanner, category (secret|sast|sca|image|iac|dast), rule, severity
  (critical|high|medium|low|info), title, location, fix_available, fixed_version, cve, kev

Bibliothèque standard uniquement : le script tourne tel quel sur un runner GitHub.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from pathlib import Path

SEVERITIES = ["critical", "high", "medium", "low", "info"]
COMMENT_MARKER = "<!-- webmail-devsecops:security-gate -->"


# --------------------------------------------------------------------------- lecture


def load_json(path: Path):
    if not path.is_file() or path.stat().st_size == 0:
        return None
    with path.open(encoding="utf-8") as fh:
        return json.load(fh)


def finding(scanner, category, rule, severity, title, location, *, fixed_version=None, cve=None, fix_available=None, id_suffix=None):
    severity = severity.lower() if severity else "info"
    if severity not in SEVERITIES:
        severity = {"unknown": "info", "error": "high", "warning": "medium", "note": "low", "style": "info"}.get(severity, "info")
    if fix_available is None:
        fix_available = bool(fixed_version)
    return {
        "id": f"{scanner}:{rule}:{id_suffix or location}",
        "scanner": scanner,
        "category": category,
        "rule": rule,
        "severity": severity,
        "title": (title or rule).strip().splitlines()[0][:200],
        "location": location,
        "fix_available": fix_available,
        "fixed_version": fixed_version or None,
        "cve": cve,
        "kev": False,
    }


def sarif_location(result) -> str:
    try:
        phys = result["locations"][0]["physicalLocation"]
        uri = phys["artifactLocation"]["uri"]
        line = phys.get("region", {}).get("startLine")
        return f"{uri}:{line}" if line else uri
    except (KeyError, IndexError):
        return "?"


def sarif_rule_severity(run, rule_id: str, level: str) -> str:
    """Sévérité SARIF : security-severity (score CVSS) si la règle en a un, sinon le niveau."""
    for rule in run.get("tool", {}).get("driver", {}).get("rules", []) or []:
        if rule.get("id") == rule_id:
            score = (rule.get("properties") or {}).get("security-severity")
            if score is not None:
                score = float(score)
                return "critical" if score >= 9 else "high" if score >= 7 else "medium" if score >= 4 else "low"
    return {"error": "high", "warning": "medium", "note": "low", "none": "info"}.get(level, "medium")


def parse_gitleaks(doc):
    for run in (doc or {}).get("runs", []):
        for r in run.get("results", []) or []:
            # Un secret est toujours critique, quelle que soit la règle
            yield finding("gitleaks", "secret", r["ruleId"], "critical",
                          r.get("message", {}).get("text", r["ruleId"]), sarif_location(r))


def parse_semgrep(doc):
    for run in (doc or {}).get("runs", []):
        for r in run.get("results", []) or []:
            rule = r["ruleId"]
            yield finding("semgrep", "sast", rule, sarif_rule_severity(run, rule, r.get("level", "warning")),
                          r.get("message", {}).get("text", rule), sarif_location(r))


def parse_hadolint(doc):
    for r in doc or []:
        sev = {"error": "high", "warning": "medium", "info": "low", "style": "info"}.get(r.get("level"), "low")
        yield finding("hadolint", "iac", r["code"], sev, r.get("message"), f"{r.get('file', 'Dockerfile')}:{r.get('line')}")


def parse_trivy_vulns(doc, scanner, category):
    for res in (doc or {}).get("Results", []) or []:
        for v in res.get("Vulnerabilities") or []:
            pkg = v.get("PkgName", "?")
            fixed = v.get("FixedVersion") or None
            yield finding(scanner, category, v["VulnerabilityID"], v.get("Severity", "UNKNOWN"),
                          v.get("Title") or v["VulnerabilityID"],
                          f"{pkg}@{v.get('InstalledVersion', '?')} ({res.get('Target', '?')})",
                          fixed_version=fixed, cve=v["VulnerabilityID"], id_suffix=pkg)


def parse_trivy_config(doc):
    for res in (doc or {}).get("Results", []) or []:
        for m in res.get("Misconfigurations") or []:
            if m.get("Status", "FAIL") != "FAIL":
                continue
            line = (m.get("CauseMetadata") or {}).get("StartLine")
            loc = f"{res.get('Target', '?')}:{line}" if line else res.get("Target", "?")
            yield finding("trivy-config", "iac", m["ID"], m.get("Severity", "LOW"), m.get("Title"), loc,
                          id_suffix=res.get("Target", "?"))


ZAP_RISK = {"3": "high", "2": "medium", "1": "low", "0": "info"}


def parse_zap(doc, scanner):
    """Rapport JSON « traditionnel » de ZAP (zap-baseline.py -J, ou modèle traditional-json)."""
    for site in (doc or {}).get("site", []) or []:
        for a in site.get("alerts", []) or []:
            if str(a.get("confidence")) == "0":  # marqué faux positif dans ZAP
                continue
            instances = a.get("instances") or [{}]
            uri = instances[0].get("uri") or site.get("@name", "?")
            path = "/" + uri.split("://", 1)[-1].split("/", 1)[-1] if "://" in uri else uri
            title = f"{a.get('alert') or a.get('name')} ({a.get('count', len(instances))} occurrence(s))"
            yield finding(scanner, "dast", str(a.get("alertRef") or a.get("pluginid")),
                          ZAP_RISK.get(str(a.get("riskcode")), "info"), title, path,
                          id_suffix=site.get("@host", "site"))


CONFTEST_MSG = re.compile(r"\[([A-Z]+-\d+)\]\s*(.*)")


def parse_conftest(doc, scanner):
    """Sortie JSON de conftest (politique de durcissement des fichiers Compose, security/policy/compose).
    Messages au format "[CMP-001] service : explication" ; deny → high (bloquant), warn → low."""
    for res in doc or []:
        for kind, severity in (("failures", "high"), ("warnings", "low")):
            for r in res.get(kind) or []:
                m = CONFTEST_MSG.match(r.get("msg", ""))
                rule, title = (m.group(1), m.group(2)) if m else ("compose", r.get("msg", ""))
                yield finding(scanner, "iac", rule, severity, title, res.get("filename", "?"),
                              id_suffix=f"{res.get('filename', '?')}:{title.split(' : ', 1)[0]}")


PARSERS = {
    "gitleaks.sarif": parse_gitleaks,
    "semgrep.sarif": parse_semgrep,
    "hadolint.json": parse_hadolint,
    "trivy-fs.json": lambda d: parse_trivy_vulns(d, "trivy-fs", "sca"),
    "trivy-image.json": lambda d: parse_trivy_vulns(d, "trivy-image", "image"),
    "trivy-config.json": parse_trivy_config,
    "zap.json": lambda d: parse_zap(d, "zap-baseline"),
    "conftest-compose.json": lambda d: parse_conftest(d, "conftest"),
}

# Rapports produits hors de la pipeline principale : lus seulement s'ils sont demandés (--only)
OPTIONAL_PARSERS = {
    "zap-full.json": lambda d: parse_zap(d, "zap-full"),
    "trivy-nightly.json": lambda d: parse_trivy_vulns(d, "trivy-nightly", "image"),
}

# Étiquette "scanner" des métriques (docs/contrat-interfaces.md)
METRIC_SCANNER = {"gitleaks": "gitleaks", "semgrep": "semgrep", "hadolint": "hadolint",
                  "trivy-fs": "trivy", "trivy-image": "trivy", "trivy-config": "trivy", "trivy-nightly": "trivy",
                  "zap-baseline": "zap", "zap-full": "zap", "conftest": "conftest"}


def load_kev(path: Path | None) -> set[str]:
    doc = load_json(path) if path else None
    return {v["cveID"] for v in (doc or {}).get("vulnerabilities", [])}


# --------------------------------------------------------------------------- commandes


def cmd_normalize(args) -> int:
    reports = Path(args.reports)
    kev = load_kev(Path(args.kev) if args.kev else None)
    findings, missing = {}, []
    all_parsers = {**PARSERS, **OPTIONAL_PARSERS}
    selected = {n: all_parsers[n] for n in args.only} if args.only else PARSERS

    for name, parser in selected.items():
        doc = load_json(reports / name)
        if doc is None:
            missing.append(name)
            continue
        for f in parser(doc):
            f["kev"] = bool(f["cve"] and f["cve"] in kev)
            findings[f["id"]] = f  # dédoublonnage : même identifiant = même constat

    out = {
        "context": {
            "event": args.event,
            "date": args.date or dt.date.today().isoformat(),
            "commit": args.commit,
            "kev_loaded": bool(kev),
            "missing_reports": missing,
        },
        "findings": sorted(findings.values(), key=lambda f: (SEVERITIES.index(f["severity"]), f["scanner"], f["id"])),
    }
    Path(args.output).write_text(json.dumps(out, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"{len(out['findings'])} constats normalisés ; rapports absents : {', '.join(missing) or 'aucun'}")
    return 0


def conftest_messages(doc):
    deny, warn = [], []
    for result in doc or []:
        deny += [f["msg"] for f in result.get("failures") or []]
        warn += [w["msg"] for w in result.get("warnings") or []]
    return deny, warn


def cmd_report(args) -> int:
    data = load_json(Path(args.findings))
    deny, warn = conftest_messages(load_json(Path(args.verdict)))
    ctx, findings = data["context"], data["findings"]
    blocked = bool(deny)

    counts = {s: {} for s in SEVERITIES}
    for f in findings:
        counts[f["severity"]][f["category"]] = counts[f["severity"]].get(f["category"], 0) + 1
    categories = ["secret", "sast", "sca", "image", "iac", "dast"]
    labels = {"secret": "Secrets", "sast": "SAST", "sca": "Dépendances", "image": "Image", "iac": "Dockerfile / IaC", "dast": "DAST"}

    event = {"pull_request": "pull request vers main", "main": "push sur main", "push_branch": "push sur une branche",
             "nightly": "re-scan nocturne de l'image déployée"}.get(ctx["event"], ctx["event"])
    ko, ok = {"pull_request": ("❌ Merge bloqué", "✅ Contrôle de sécurité réussi"),
              "main": ("❌ Livraison bloquée", "✅ Contrôle de sécurité réussi"),
              "nightly": ("❌ Vulnérabilités bloquantes dans l'image déployée", "✅ Image déployée conforme"),
              }.get(ctx["event"], ("❌ Politique non respectée", "✅ Contrôle de sécurité réussi"))
    lines = [
        COMMENT_MARKER,
        f"## {ko if blocked else ok} — {args.name}",
        "",
        f"Politique appliquée : **{event}** · commit `{(ctx.get('commit') or '')[:7]}` · {len(findings)} constat(s)",
        "",
        "| Sévérité | " + " | ".join(labels[c] for c in categories) + " |",
        "|---|" + "---|" * len(categories),
    ]
    for s in SEVERITIES:
        if any(counts[s].values()):
            lines.append(f"| {s} | " + " | ".join(str(counts[s].get(c, "")) for c in categories) + " |")
    if not findings:
        lines.append("| — | " + " | ".join("" for _ in categories) + " |")

    def section(title, msgs, limit=25):
        if not msgs:
            return
        lines.extend(["", f"### {title} ({len(msgs)})", ""])
        lines.extend(f"- {m}" for m in msgs[:limit])
        if len(msgs) > limit:
            lines.append(f"- … et {len(msgs) - limit} autre(s) : voir l'artefact `security-reports`")

    section("Bloquant", deny)
    section("Avertissements", warn, limit=15)

    notes = []
    if ctx.get("missing_reports"):
        notes.append(f"Rapports absents : {', '.join(ctx['missing_reports'])}.")
    if not ctx.get("kev_loaded"):
        notes.append("Catalogue CISA KEV indisponible : la règle « vulnérabilité exploitée activement » n'a pas pu être évaluée.")
    lines += ["", "<details><summary>Comment lire ce rapport</summary>", "",
              "Règles de décision : `security/policy/gate.rego` (voir docs/architecture.md §5.3).",
              "Acceptation de risque : ajouter une entrée datée dans `security/exceptions.yaml` (justification, responsable, expiration).",
              "Détail par outil : onglet **Security → Code scanning** et artefact `security-reports` du workflow.",
              *([""] + notes if notes else []), "", "</details>"]

    Path(args.output).write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"verdict : {'BLOQUÉ' if blocked else 'OK'} ({len(deny)} bloquant(s), {len(warn)} avertissement(s))")
    return 1 if blocked else 0


def excepted(f, exceptions, date) -> bool:
    """Même règle que security/policy/gate.rego : identifiant exact, ou règle + préfixe de chemin."""
    for e in exceptions:
        if str(e.get("expires", "")) <= date:
            continue
        if e.get("id"):
            if e["id"] == f["id"]:
                return True
        elif e.get("rule") == f["rule"] and f["location"].startswith(e.get("path", "")):
            return True
    return False


def cmd_metrics(args) -> int:
    """Métriques Prometheus (format texte) pour la Pushgateway : appsec_findings, appsec_gate_decision."""
    data = load_json(Path(args.findings))
    deny, _ = conftest_messages(load_json(Path(args.verdict))) if args.verdict else ([], [])
    exc_doc = load_json(Path(args.exceptions)) if args.exceptions else None
    # "conftest parse" enveloppe le document par nom de fichier
    if isinstance(exc_doc, dict) and "exceptions" not in exc_doc and len(exc_doc) == 1:
        exc_doc = next(iter(exc_doc.values()))
    exceptions = (exc_doc or {}).get("exceptions") or []
    date = data["context"].get("date") or dt.date.today().isoformat()

    counts = {}
    for f in data["findings"]:
        if f["severity"] == "info":
            continue
        key = (f["severity"], METRIC_SCANNER.get(f["scanner"], f["scanner"]),
               "accepted" if excepted(f, exceptions, date) else "active")
        counts[key] = counts.get(key, 0) + 1

    lines = ["# HELP appsec_findings Constats de sécurité ouverts, par sévérité, scanner et statut.",
             "# TYPE appsec_findings gauge"]
    scanners = sorted(set(METRIC_SCANNER.values()))
    for sev in SEVERITIES[:-1]:
        for sc in scanners:
            for st in ("active", "accepted"):
                lines.append(f'appsec_findings{{severity="{sev}",scanner="{sc}",status="{st}"}} {counts.get((sev, sc, st), 0)}')
    blocked = bool(deny)
    lines += ["# HELP appsec_gate_decision Décision de la dernière évaluation de la politique (1 = décision prise).",
              "# TYPE appsec_gate_decision gauge",
              f'appsec_gate_decision{{stage="{args.stage}",decision="pass"}} {0 if blocked else 1}',
              f'appsec_gate_decision{{stage="{args.stage}",decision="block"}} {1 if blocked else 0}',
              "# HELP appsec_gate_last_run_timestamp_seconds Heure de la dernière évaluation.",
              "# TYPE appsec_gate_last_run_timestamp_seconds gauge",
              f'appsec_gate_last_run_timestamp_seconds{{stage="{args.stage}"}} {int(dt.datetime.now(dt.timezone.utc).timestamp())}']
    Path(args.output).write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{sum(counts.values())} constats exportés ({args.stage} : {'block' if blocked else 'pass'})")
    return 0


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    n = sub.add_parser("normalize")
    n.add_argument("--reports", required=True, help="dossier des rapports bruts")
    n.add_argument("--only", nargs="+", choices=sorted({**PARSERS, **OPTIONAL_PARSERS}),
                   help="ne lire (et n'exiger) que ces rapports, ex. zap-full.json pour la gate 3")
    n.add_argument("--event", required=True, choices=["push_branch", "pull_request", "main", "nightly"])
    n.add_argument("--commit", default="")
    n.add_argument("--date", help="date d'évaluation des exceptions (AAAA-MM-JJ), aujourd'hui par défaut")
    n.add_argument("--kev", help="catalogue CISA KEV (JSON)")
    n.add_argument("--output", required=True)
    n.set_defaults(func=cmd_normalize)

    r = sub.add_parser("report")
    r.add_argument("--findings", required=True)
    r.add_argument("--verdict", required=True, help="sortie JSON de conftest")
    r.add_argument("--output", required=True)
    r.add_argument("--name", default="security-gate", help="nom de l'étape dans le titre du rapport")
    r.set_defaults(func=cmd_report)

    m = sub.add_parser("metrics")
    m.add_argument("--findings", required=True)
    m.add_argument("--verdict", help="sortie JSON de conftest (décision de la gate)")
    m.add_argument("--exceptions", help="security/exceptions.yaml converti en JSON (conftest parse)")
    m.add_argument("--stage", default="gate1", choices=["gate1", "gate2", "gate3", "nightly"])
    m.add_argument("--output", required=True)
    m.set_defaults(func=cmd_metrics)

    args = p.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
