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


PARSERS = {
    "gitleaks.sarif": parse_gitleaks,
    "semgrep.sarif": parse_semgrep,
    "hadolint.json": parse_hadolint,
    "trivy-fs.json": lambda d: parse_trivy_vulns(d, "trivy-fs", "sca"),
    "trivy-image.json": lambda d: parse_trivy_vulns(d, "trivy-image", "image"),
    "trivy-config.json": parse_trivy_config,
}


def load_kev(path: Path | None) -> set[str]:
    doc = load_json(path) if path else None
    return {v["cveID"] for v in (doc or {}).get("vulnerabilities", [])}


# --------------------------------------------------------------------------- commandes


def cmd_normalize(args) -> int:
    reports = Path(args.reports)
    kev = load_kev(Path(args.kev) if args.kev else None)
    findings, missing = {}, []

    for name, parser in PARSERS.items():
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

    event = {"pull_request": "pull request vers main", "main": "push sur main", "push_branch": "push sur une branche"}.get(ctx["event"], ctx["event"])
    lines = [
        COMMENT_MARKER,
        f"## {'❌ Merge bloqué' if blocked else '✅ Contrôle de sécurité réussi'} — security-gate",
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


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    n = sub.add_parser("normalize")
    n.add_argument("--reports", required=True, help="dossier des rapports bruts")
    n.add_argument("--event", required=True, choices=["push_branch", "pull_request", "main"])
    n.add_argument("--commit", default="")
    n.add_argument("--date", help="date d'évaluation des exceptions (AAAA-MM-JJ), aujourd'hui par défaut")
    n.add_argument("--kev", help="catalogue CISA KEV (JSON)")
    n.add_argument("--output", required=True)
    n.set_defaults(func=cmd_normalize)

    r = sub.add_parser("report")
    r.add_argument("--findings", required=True)
    r.add_argument("--verdict", required=True, help="sortie JSON de conftest")
    r.add_argument("--output", required=True)
    r.set_defaults(func=cmd_report)

    args = p.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
