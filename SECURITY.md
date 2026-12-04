# Politique de sécurité

## Signaler une vulnérabilité

Merci de **ne pas ouvrir de ticket public**. Utiliser le signalement privé de GitHub :
onglet **Security** → **Report a vulnerability**. Réponse sous 7 jours ; correctif selon la sévérité
(critique 7 j, haute 30 j, moyenne 90 j : mêmes délais que les SLA de DefectDojo).

Périmètre : le plugin `mail_notes`, la configuration Roundcube, l'image `ghcr.io/omranedg/webmail-roundcube`,
les fichiers Compose, la pipeline et les politiques de `security/`. Les failles de Roundcube lui-même
sont à signaler au projet Roundcube.

Ce dépôt est un projet d'école : la « production de test » tourne dans une VM locale, sans donnée réelle.

## Vérifier une image avant de l'utiliser

Chaque image de `main` est signée sans clé (Cosign, identité OIDC du workflow), porte une attestation
SBOM CycloneDX et une provenance SLSA. Le déploiement refuse toute image qui ne passe pas ces contrôles.

```bash
IMAGE=ghcr.io/omranedg/webmail-roundcube:main

# Signature : posée par le workflow devsecops.yml de la branche main de ce dépôt, et par rien d'autre
cosign verify "$IMAGE" \
  --certificate-identity https://github.com/omranedg/webmail-devsecops/.github/workflows/devsecops.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# SBOM attesté (liste signée des composants de l'image)
cosign verify-attestation "$IMAGE" --type cyclonedx \
  --certificate-identity https://github.com/omranedg/webmail-devsecops/.github/workflows/devsecops.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# Provenance SLSA : quel commit, quel workflow, quel runner ont produit l'image
gh attestation verify "oci://$IMAGE" -R omranedg/webmail-devsecops
```

## Ce que la chaîne garantit

| Contrôle | Où |
|---|---|
| Aucun secret commité (Gitleaks : pre-commit, CI, historique complet sur PR) | `security/gitleaks.toml` |
| SAST avec règles maison pour l'API Roundcube (injection SQL, XSS stockée) | `security/semgrep/` |
| Dépendances et image sans CVE critique/haute corrigeable, catalogue CISA KEV | `security/policy/gate.rego` |
| Fichiers Compose durcis (digest, ports locaux, privilèges, socket Docker…) | `security/policy/compose/` |
| DAST passif sur chaque PR, actif et authentifié sur chaque version de `main` | `security/zap/` |
| Exceptions motivées, avec responsable et date d'expiration | `security/exceptions.yaml` |
| Re-scan nocturne de l'image déployée, ticket automatique si nouvelle CVE bloquante | `.github/workflows/nightly.yml` |
| Pratiques du dépôt évaluées chaque semaine (OpenSSF Scorecard) | `.github/workflows/scorecard.yml` |

Modèle de menaces : [docs/modele-menaces.md](docs/modele-menaces.md).
