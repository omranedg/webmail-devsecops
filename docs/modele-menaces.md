# Modèle de menaces (STRIDE)

Périmètre : le webmail en production de test (WAF → Roundcube → PostgreSQL, docker-mailserver), la
chaîne de livraison (GitHub, GHCR, runner auto-hébergé) et la plateforme de supervision.
Chaque menace renvoie à la mesure qui la traite et, quand elle existe, au scénario qui la démontre
(docs/demonstrations.md).

## Flux et frontières de confiance

```mermaid
flowchart LR
    U(["Utilisateur<br/>navigateur"]) -- "HTTPS (TLS, CA du labo)" --> W["WAF<br/>Nginx + ModSecurity CRS"]
    A(["Attaquant"]) -.-> W
    W -- "FastCGI" --> R["Roundcube<br/>+ mail_notes"]
    R -- "SQL" --> DB[("PostgreSQL")]
    R -- "IMAPS / SMTP+STARTTLS" --> M["docker-mailserver"]
    D(["Développeur"]) -- "git push / PR" --> GH["GitHub Actions"]
    GH -- "image signée" --> REG[("GHCR")]
    REG -- "cosign verify" --> RUN["Runner auto-hébergé<br/>(VM)"]
    RUN -- "docker compose" --> R
    R & W & M -- "journaux, métriques, traces" --> O["Observabilité<br/>Alloy · Prometheus · Loki · Tempo"]
    O --> AM["Alertmanager"] --> N(["Discord · e-mail"])

    subgraph Internet / poste
      U
      A
      D
    end
    subgraph "VM : réseau edge"
      W
    end
    subgraph "VM : réseau backend (interne)"
      R
      DB
      M
    end
```

Frontières : **(1)** Internet → WAF ; **(2)** WAF → application ; **(3)** dépôt/CI → registre → VM ;
**(4)** application → supervision (les journaux peuvent contenir des données d'attaque).

## Menaces et mesures

| # | STRIDE | Menace | Mesures | Démo |
|---|---|---|---|---|
| T1 | **S**poofing | Vol de mot de passe par force brute sur la page de connexion | `login_rate_limit` (verrouillage 1 min après 3 échecs), alerte `ForceBruteSuspectee` par IP, journal des échecs | S7 |
| T2 | Spoofing | Image malveillante poussée dans le registre et déployée | Signature Cosign *keyless* liée au workflow de `main`, vérifiée avant déploiement, avec l'attestation SBOM ; provenance SLSA | — |
| T3 | Spoofing | Vol de session (cookie) | Cookie de session `Secure`, `HttpOnly`, `SameSite=Strict` ; HTTPS seul avec HSTS ; session de 30 min ; jeton CSRF Roundcube sur chaque action | — |
| T4 | **T**ampering | Injection SQL dans le plugin `mail_notes` | Requêtes préparées ; règle Semgrep maison (analyse de flux) en pre-commit et en CI ; gate bloquante | S1 |
| T5 | Tampering | Modification de la pipeline ou d'une action tierce compromise | Actions épinglées par SHA, permissions minimales par job, Dependabot, OpenSSF Scorecard ; `main` protégée, approbation des PR de forks | — |
| T6 | Tampering | Dépendance vulnérable ou piégée | Trivy (composer.lock, image), CISA KEV, Dependabot ; exceptions datées et motivées | S5 |
| T7 | **R**epudiation | Action d'un attaquant non retraçable | Journaux centralisés dans Loki (accès Nginx, audit ModSecurity, connexions Roundcube, Falco), `trace_id` = `request_id` de Nginx | S6, S7 |
| T8 | **I**nformation disclosure | Secret commité dans le dépôt public | Gitleaks (pre-commit, CI, historique complet), secrets hors dépôt (`deploy/secrets/`), passés aux conteneurs par fichier ou variable, jamais en argument | S4 |
| T9 | Information disclosure | XSS stockée dans une note (vol de session, lecture des e-mails) | Échappement `rcube::Q()`, règle Semgrep maison, ZAP, WAF CRS en blocage, `X-Frame-Options` | S6 |
| T10 | Information disclosure | Données personnelles dans la supervision | Spans sans adresse ni sujet, SQL des spans nettoyé (valeurs retirées), ports d'observabilité sur 127.0.0.1 seulement | — |
| T11 | **D**enial of service | Saturation (pic de trafic, boucle, fuite mémoire) | Limites mémoire/CPU par conteneur (politique CMP-009), SLO et alertes de saturation, tests de charge k6 | S3, S9 |
| T12 | Denial of service | Régression de performance livrée | Vérification post-déploiement contre le SLO (p95 < 800 ms), rollback automatique | S8 |
| T13 | **E**levation of privilege | Évasion d'un conteneur compromis vers l'hôte | `no-new-privileges`, capacités retirées, pas de mode privilégié ni de socket Docker (politique Compose, exceptions justifiées) ; Falco détecte les shells et comportements anormaux | S10 |
| T14 | Elevation of privilege | Runner auto-hébergé détourné par une PR malveillante | Le runner n'exécute que les jobs de `main` (déploiement), jamais ceux des PR ; utilisateur dédié sans sudo ; approbation des PR de forks | — |

## Risques acceptés

- **Socket Docker monté (lecture) dans Alloy et Falco** : nécessaire pour nommer les conteneurs ;
  ces deux services n'ont pas de port publié (Falco n'a pas de réseau du tout).
- **Runner auto-hébergé membre du groupe `docker`** : équivalent root sur la VM, accepté parce que la
  VM est dédiée au projet et que le runner ne traite que `main`.
- **CA de laboratoire** : certificats auto-signés, acceptables hors production réelle.
- **Pas d'en-tête Content-Security-Policy** (signalé par ZAP, règle 10038, avertissement) : Roundcube
  injecte des scripts en ligne, une CSP stricte demande un réglage dédié. Piste d'amélioration ;
  l'échappement et le WAF couvrent la XSS en attendant.
