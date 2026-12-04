#!/usr/bin/env bash
# Import des rapports de sécurité dans DefectDojo (bloc 6, scénario S2).
#
# Produit "webmail-devsecops", un engagement CI/CD par branche, un test par outil. "reimport-scan" met
# à jour le test existant : les constats déjà connus sont dédoublonnés, ceux qui ont disparu du
# rapport sont fermés automatiquement (close_old_findings). DefectDojo est démarré à la demande
# (scripts/compose.sh --profile vuln up -d) : s'il ne répond pas, l'import est simplement ignoré.
#
#   scripts/defectdojo-import.sh <dossier des rapports>
set -euo pipefail
cd "$(dirname "$0")/.."

DD_URL="${DD_URL:-http://127.0.0.1:8080}"
reports="${1:?dossier des rapports}"
branch="${GITHUB_REF_NAME:-$(git rev-parse --abbrev-ref HEAD)}"
commit="${GITHUB_SHA:-$(git rev-parse HEAD)}"

if ! curl -fsS --max-time 5 -o /dev/null "$DD_URL/login"; then
    echo "DefectDojo injoignable sur $DD_URL (profil vuln arrêté ?) : import ignoré"
    exit 0
fi

# Jeton d'API du compte admin ; le mot de passe passe par l'entrée standard, jamais en argument
password=$(sed -n 's/^DD_ADMIN_PASSWORD=//p' deploy/secrets/defectdojo.env)
token=$(printf '{"username": "admin", "password": "%s"}' "$password" |
    curl -fsS --max-time 15 -H 'Content-Type: application/json' -d @- "$DD_URL/api/v2/api-token-auth/" |
    python3 -c 'import json, sys; print(json.load(sys.stdin)["token"])')

reimport() { # fichier, type de scan DefectDojo, titre du test
    local file="$reports/$1" code
    if [ ! -s "$file" ]; then
        printf '  absent    %s\n' "$1"
        return 0
    fi
    code=$(curl -sS --max-time 300 -K - -o /tmp/dd-import.json -w '%{http_code}' \
        --form-string "scan_type=$2" -F "file=@$file" --form-string "test_title=$3" \
        --form-string "product_type_name=Webmail" --form-string "product_name=webmail-devsecops" \
        --form-string "engagement_name=CI/CD $branch" --form-string "auto_create_context=true" \
        --form-string "deduplication_on_engagement=true" --form-string "close_old_findings=true" \
        --form-string "minimum_severity=Info" --form-string "active=true" --form-string "verified=false" \
        --form-string "commit_hash=$commit" --form-string "branch_tag=$branch" \
        "$DD_URL/api/v2/reimport-scan/" <<< "header = \"Authorization: Token $token\"")
    if [ "$code" = 201 ]; then
        printf '  importé   %-28s → %s\n' "$1" "$3"
    else
        printf '  ÉCHEC     %-28s HTTP %s : %s\n' "$1" "$code" "$(head -c 300 /tmp/dd-import.json)" >&2
        return 1
    fi
}

echo "Import dans DefectDojo ($DD_URL), engagement « CI/CD $branch », commit ${commit:0:12}"
failed=0
reimport gitleaks.sarif       "SARIF"                     "Gitleaks (secrets)" || failed=1
reimport semgrep.sarif        "SARIF"                     "Semgrep (SAST)" || failed=1
reimport trivy-fs.json        "Trivy Scan"                "Trivy fs (dépendances)" || failed=1
reimport trivy-image.json     "Trivy Scan"                "Trivy image" || failed=1
reimport trivy-config.json    "Trivy Scan"                "Trivy config (IaC)" || failed=1
reimport hadolint.json        "Hadolint Dockerfile check" "Hadolint" || failed=1
reimport zap.xml              "ZAP Scan"                  "ZAP baseline (PR)" || failed=1
reimport zap/zap-full.xml     "ZAP Scan"                  "ZAP complet authentifié (gate 3)" || failed=1
reimport trivy-nightly.json   "Trivy Scan"                "Trivy rescan nocturne" || failed=1
rm -f /tmp/dd-import.json
exit "$failed"
