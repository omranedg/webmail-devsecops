# Scénarios de démonstration S1 → S10

Chaque scénario de validation (docs/architecture.md §12) se rejoue en **une commande**, depuis la VM
(`/home/omrane/webmail-devsecops`, pile démarrée) ou depuis un poste qui a `gh` connecté au dépôt :

```bash
scripts/demo/s1-injection-sql.sh        # chaque étape attend Entrée : rythme de la soutenance
DEMO_AUTO=1 scripts/demo/s7-force-brute.sh   # enchaîne sans pause (répétition)
```

Grafana, Alertmanager et DefectDojo sont joints depuis Windows par le tunnel SSH
(`localhost:3000`, `localhost:9093`, `localhost:8080`).

| # | Script | Ce qui se passe | Résultat attendu | Où le montrer |
|---|---|---|---|---|
| S1 | `s1-injection-sql.sh` | Recherche dans les notes : saisie concaténée dans le SQL | Hook pre-commit Semgrep refuse le commit ; contourné (`--no-verify`), la CI le bloque : **merge impossible** | Terminal, PR (commentaire « Merge bloqué »), onglet Security |
| S2 | `s2-dast.sh` | `dast-full.yml` : env. éphémère avec l'image signée, ZAP Automation Framework authentifié | Rapport ZAP, gate 3, constats importés dans **DefectDojo** | Actions (résumé gate 3), rapport HTML, DefectDojo |
| S3 | `s3-charge.sh` | k6 : charge (20 VU) puis pic (5 → 80 VU) sur la prod de test | CPU, RAM, latence visibles en direct, seuils k6 évalués, tir annoté | Grafana : k6, Infrastructure, Performances |
| S4 | `s4-secret.sh` | Jeton d'API (factice, généré à l'exécution) collé dans la config | **Gitleaks** refuse le commit, puis bloque la PR | Terminal, PR |
| S5 | `s5-dependance.sh` | `phpmailer/phpmailer` 6.4.1 (CVE-2021-34551 et CVE-2021-3603, hautes, corrigées en 6.5.0) | **Trivy** la signale ; correctif disponible → **bloquante** | Terminal (Trivy), PR, onglet Security |
| S6 | `s6-xss.sh` | Charge utile XSS envoyée au webmail, puis échappement retiré du code | **WAF** : HTTP 403 ; **Semgrep** (analyse de flux) : merge bloqué | Grafana Sécurité (WAF, règles CRS 941xxx), PR |
| S7 | `s7-force-brute.sh` | 40 connexions avec de faux mots de passe sur 5 comptes | Alerte **ForceBruteSuspectee** → Discord #sécurité | Discord, Grafana Sécurité (échecs, IP sources) |
| S8 | `s8-regression-latence.sh` | +1 s par requête dans le plugin | CI verte (seuil large), mais **p95 > 800 ms** après déploiement → **rollback automatique** + annotation | Actions (job Déploiement), Grafana Performances (annotations), DORA |
| S9 | `s9-panne.sh` | Arrêt immédiat de Roundcube (`docker stop -t 0`) | **WebmailIndisponible** → Discord #critique, puis **résolue** au redémarrage | Discord, Grafana Vue d'ensemble et SLO |
| S10 | `s10-shell-conteneur.sh` | Shell avec terminal ouvert dans le conteneur Roundcube | **Falco** le voit → alerte **ShellDansConteneur** → Discord #sécurité | Terminal (sortie Falco), Discord |

## Préparation (une fois)

```bash
scripts/compose.sh up -d                              # pile applicative + observabilité
scripts/compose.sh --profile vuln up -d               # DefectDojo (S2), ~2 Go de RAM
scripts/compose.sh --profile runtime up -d falco      # Falco (S10)
# Tout d'un coup : COMPOSE_PROFILES=app,obs,vuln,runtime scripts/compose.sh up -d
# (« --profile » remplace COMPOSE_PROFILES de deploy/.env au lieu de s'y ajouter)
pre-commit install                                    # hooks Gitleaks et Semgrep (S1, S4)
```

- La prod de test bloque les attaques : `MODSEC_RULE_ENGINE=On` dans `deploy/.env`. L'environnement
  éphémère de la CI garde `DetectionOnly` (valeur par défaut) pour que le DAST évalue l'application
  elle-même, pas le WAF placé devant.
- S1, S4, S5, S6 et S8 ouvrent des **PR brouillons** sur des branches `demo/…` ; le script affiche la
  commande de nettoyage (`gh pr close … --delete-branch`).
- S8 complet (fusion → déploiement → rollback) a besoin du runner auto-hébergé
  (`scripts/vm/install-runner.sh`). Sans lui : `scripts/demo/s8-regression-latence.sh local` construit
  l'image régressée, la démarre, mesure le SLO avec le même k6 et revient à la version précédente.

## Détails et pièges

**S1 / S6 : hooks pre-commit.** Le refus local est la première ligne de défense (*shift left*) ; le
script le contourne ensuite volontairement, pour montrer que la CI rattrape un développeur qui passe
outre. Sans `pre-commit install`, le commit passe directement et seule la CI bloque.

**S5 : pourquoi PHPMailer 6.4.1.** Deux CVE avec correctif (6.5.0) : la politique
(`security/policy/gate.rego`) bloque toute vulnérabilité critique ou haute *corrigeable*. Une CVE sans
correctif ne ferait qu'avertir et demanderait une acceptation de risque datée dans
`security/exceptions.yaml`.

**S7 : `login_rate_limit`.** Roundcube verrouille un compte pendant 1 min après 3 échecs. Les essais
suivants sont refusés sans interroger IMAP, mais restent journalisés (`error: 4`). L'attaque vise
donc plusieurs comptes, comme une attaque par dictionnaire réelle, et la règle LogQL compte les
échecs **par IP source** (> 10 par minute, pendant 1 min). Deux protections complémentaires : le
verrouillage limite les dégâts, l'alerte prévient l'équipe.

**S8 : pourquoi la CI passe.** Les runners GitHub sont partagés et plus lents que la VM : le seuil k6
de la CI est large (p95 < 1,5 s) pour ne pas bloquer à tort. Le SLO (p95 < 800 ms) est vérifié là où
il a un sens, sur la prod de test, juste après le déploiement. C'est le rôle de la vérification
post-déploiement : attraper ce que la CI ne peut pas mesurer.

**S9 : délai.** L'alerte attend 2 minutes d'échec de la sonde (`for: 2m`) avant de partir : on évite
de réveiller quelqu'un pour un redémarrage de quelques secondes.

**S10 : Falco.** Sonde eBPF moderne (CO-RE) : aucun module noyau à compiler, trois capacités au lieu
d'un conteneur privilégié (exceptions justifiées dans `security/policy/compose/compose.rego`). La règle
« Terminal shell in container » ne voit que les shells avec terminal (`docker exec -it`), pas les
commandes lancées par les scripts d'exploitation. Le script vérifie que Falco a bien écrit l'évènement ; sinon il redémarre la sonde et rejoue (un silence inexpliqué a été observé une fois sous WSL, dont le noyau n'offre pas tous les points de trace).

## Captures pour le rapport

Une capture par scénario, rangée dans `docs/captures/` : terminal du script, puis la preuve côté outil
(PR bloquée, alerte Discord, panneau Grafana, constats DefectDojo).
