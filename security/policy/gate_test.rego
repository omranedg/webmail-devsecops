# Tests de la politique : conftest verify --policy security/policy
package gate

import rego.v1

ctx(event) := {"event": event, "date": "2026-11-30", "missing_reports": []}

f(category, severity) := {
	"id": sprintf("x:%s:%s", [category, severity]), "scanner": "x", "category": category,
	"rule": "R1", "severity": severity, "title": "t", "location": "app/a.php:1",
	"fix_available": true, "fixed_version": "2.0", "cve": null, "kev": false,
}

test_secret_blocks_even_on_a_work_branch if {
	count(deny) == 1 with input as {"context": ctx("push_branch"), "findings": [f("secret", "critical")]}
}

test_sast_high_blocks_a_pull_request if {
	count(deny) == 1 with input as {"context": ctx("pull_request"), "findings": [f("sast", "high")]}
}

test_sast_high_only_warns_on_a_work_branch if {
	inp := {"context": ctx("push_branch"), "findings": [f("sast", "high")]}
	count(deny) == 0 with input as inp
	count(warn) == 1 with input as inp
}

test_sast_medium_warns_on_a_pull_request if {
	inp := {"context": ctx("pull_request"), "findings": [f("sast", "medium")]}
	count(deny) == 0 with input as inp
	count(warn) == 1 with input as inp
}

test_image_high_with_fix_blocks_main if {
	count(deny) == 1 with input as {"context": ctx("main"), "findings": [f("image", "high")]}
}

test_image_high_without_fix_needs_risk_acceptance if {
	nofix := object.union(f("image", "high"), {"fix_available": false, "fixed_version": null})
	inp := {"context": ctx("pull_request"), "findings": [nofix]}
	count(deny) == 0 with input as inp
	count(warn) == 1 with input as inp
}

test_kev_blocks_whatever_the_severity if {
	kev := object.union(f("sca", "low"), {"kev": true})
	count(deny) == 1 with input as {"context": ctx("push_branch"), "findings": [kev]}
}

test_low_findings_are_not_reported if {
	inp := {"context": ctx("main"), "findings": [f("sast", "low"), f("image", "low")]}
	count(deny) == 0 with input as inp
	count(warn) == 0 with input as inp
}

test_valid_exception_suppresses_the_block if {
	inp := {"context": ctx("pull_request"), "findings": [f("sast", "high")]}
	exc := [{"id": "x:sast:high", "reason": "faux positif", "owner": "omrane", "expires": "2026-12-31"}]
	count(deny) == 0 with input as inp with data.exceptions as exc
	count(warn) == 1 with input as inp with data.exceptions as exc
}

test_expired_exception_blocks_again if {
	inp := {"context": ctx("pull_request"), "findings": [f("sast", "high")]}
	exc := [{"id": "x:sast:high", "reason": "r", "owner": "o", "expires": "2026-11-30"}]
	count(deny) == 1 with input as inp with data.exceptions as exc
}

test_rule_exception_is_limited_to_its_path if {
	inp := {"context": ctx("pull_request"), "findings": [f("sast", "high")]}
	elsewhere := [{"rule": "R1", "path": "deploy/", "reason": "r", "owner": "o", "expires": "2027-01-01"}]
	here := [{"rule": "R1", "path": "app/", "reason": "r", "owner": "o", "expires": "2027-01-01"}]
	count(deny) == 1 with input as inp with data.exceptions as elsewhere
	count(deny) == 0 with input as inp with data.exceptions as here
}

test_missing_report_blocks_a_pull_request if {
	c := object.union(ctx("pull_request"), {"missing_reports": ["semgrep.sarif"]})
	count(deny) == 1 with input as {"context": c, "findings": []}
}

test_image_vuln_with_fix_blocks_the_nightly_rescan if {
	count(deny) == 1 with input as {"context": ctx("nightly"), "findings": [f("image", "critical")]}
}
