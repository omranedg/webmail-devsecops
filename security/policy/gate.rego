# Politique de décision de la pipeline (docs/architecture.md §5.3), évaluée par Conftest.
#
# Entrée : sortie de scripts/ci/security_report.py normalize
#   input.context  = {event: push_branch|pull_request|main|nightly, date: "AAAA-MM-JJ", missing_reports: [...]}
#   input.findings = [{id, scanner, category, rule, severity, title, location, fix_available, cve, kev}]
# Données : security/exceptions.yaml (data.exceptions), acceptations de risque datées.
#
# deny = bloquant (le job security-gate échoue), warn = signalé dans le rapport.
package gate

import rego.v1

high_or_critical := {"critical", "high"}

# Re-scan nocturne : mêmes règles que main (l'image analysée est celle qui tourne)
strict if input.context.event in {"pull_request", "main", "nightly"}

# ------------------------------------------------------------------ exceptions

# Référence directe (lire tout "data" inclurait ce paquet lui-même : récursion)
default exceptions := []

exceptions := data.exceptions

expired(e) if e.expires <= input.context.date

matches(e, f) if e.id == f.id

matches(e, f) if {
	not e.id
	e.rule == f.rule
	startswith(f.location, object.get(e, "path", ""))
}

excepted(f) if {
	some e in exceptions
	matches(e, f)
	not expired(e)
}

active contains f if {
	some f in input.findings
	not excepted(f)
}

describe(f) := sprintf("**%s** · %s · `%s` · `%s` — %s", [upper(f.severity), f.scanner, f.rule, f.location, f.title])

# ------------------------------------------------------------------ bloquant

# Un secret bloque partout, y compris sur une branche de travail
deny contains msg if {
	some f in active
	f.category == "secret"
	msg := sprintf("🔑 Secret détecté : %s", [describe(f)])
}

# Vulnérabilité exploitée activement (catalogue CISA KEV) : bloquante partout, quelle que soit la sévérité
deny contains msg if {
	some f in active
	f.kev
	msg := sprintf("🔥 Vulnérabilité exploitée activement (CISA KEV) : %s", [describe(f)])
}

deny contains msg if {
	strict
	some f in active
	f.category in {"sast", "iac", "dast"}
	f.severity in high_or_critical
	msg := sprintf("%s", [describe(f)])
}

# Dépendance ou image : bloquant seulement si un correctif existe (sinon : acceptation de risque)
deny contains msg if {
	strict
	some f in active
	f.category in {"sca", "image"}
	f.severity in high_or_critical
	f.fix_available
	msg := sprintf("%s → corrigé en `%s`", [describe(f), f.fixed_version])
}

# Un scanner qui n'a pas produit de rapport ne doit pas passer pour « aucun constat »
deny contains msg if {
	strict
	some name in input.context.missing_reports
	msg := sprintf("Rapport manquant : `%s` (le scanner a échoué ou n'a pas tourné)", [name])
}

# ------------------------------------------------------------------ avertissements

warn contains msg if {
	not strict
	some f in active
	f.category in {"sast", "iac"}
	f.severity in high_or_critical
	msg := sprintf("%s (bloquant sur une PR)", [describe(f)])
}

warn contains msg if {
	not strict
	some f in active
	f.category in {"sca", "image"}
	f.severity in high_or_critical
	f.fix_available
	msg := sprintf("%s → corrigé en `%s` (bloquant sur une PR)", [describe(f), f.fixed_version])
}

warn contains msg if {
	strict
	some f in active
	f.category in {"sast", "dast"}
	f.severity == "medium"
	msg := describe(f)
}

warn contains msg if {
	strict
	some f in active
	f.category in {"sca", "image"}
	f.severity in high_or_critical
	not f.fix_available
	msg := sprintf("%s — aucun correctif : acceptation de risque requise dans `security/exceptions.yaml`", [describe(f)])
}

warn contains msg if {
	some e in exceptions
	expired(e)
	msg := sprintf("Exception expirée le %s (%s) : le constat redevient actif", [e.expires, object.get(e, "id", e.rule)])
}

warn contains msg if {
	some f in input.findings
	excepted(f)
	f.severity in high_or_critical
	msg := sprintf("Accepté par exception : %s", [describe(f)])
}
