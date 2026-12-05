#!/usr/bin/env python3
"""Remplit les boîtes alice et bob de messages réalistes (démonstration, captures d'écran).

Les messages sont remis par la commande sendmail de Postfix, dans le conteneur docker-mailserver :
aucun mot de passe, aucun port publié. Dates échelonnées sur les dernières heures.

    scripts/demo/seed-mailbox.py                 # pile du projet : conteneur webmail-mailserver-1
    scripts/demo/seed-mailbox.py --container X   # autre nom de conteneur
"""
import argparse
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from email.utils import format_datetime

MESSAGES = [
    # (heures écoulées, expéditeur, destinataire, sujet, corps)
    (30, "admin", "bob", "Bienvenue sur Webmail Lab",
     "Bonjour Bob,\n\nVotre boîte est prête. Quelques repères :\n\n"
     "  • les notes privées (sous chaque message) ne sont visibles que de vous ;\n"
     "  • la connexion est chiffrée et son activité supervisée ;\n"
     "  • en cas de problème, écrivez à admin@lab.local.\n\nBonne découverte,\nL'administrateur"),
    (26, "alice", "bob", "Compte rendu de la réunion projet",
     "Salut Bob,\n\nRésumé de la réunion d'hier :\n\n"
     "  1. La chaîne CI/CD bloque bien les vulnérabilités critiques (démonstration S1 validée).\n"
     "  2. Les tableaux de bord Grafana sont prêts ; il reste les captures pour le rapport.\n"
     "  3. Répétition de la soutenance jeudi à 14 h.\n\nÀ jeudi,\nAlice"),
    (20, "alertmanager", "bob", "[RÉSOLU] WebmailIndisponible",
     "Résumé : le webmail ne répondait plus (sonde de la page de connexion en échec).\n\n"
     "Début : hier 22:41\nFin : hier 22:44 (redémarrage de Roundcube)\n"
     "Durée : 3 minutes\n\nL'alerte s'est résolue d'elle-même. Aucune action requise."),
    (14, "alice", "bob", "Planning de la soutenance",
     "Bob,\n\nVoici l'ordre de passage proposé :\n\n"
     "  09:00  Architecture et choix techniques\n"
     "  09:15  Chaîne DevSecOps (démonstrations S1, S4, S5)\n"
     "  09:35  Supervision (S3, S7, S9)\n"
     "  09:55  Questions\n\nDis-moi si cet ordre te convient."),
    (9, "admin", "bob", "Rapport de sécurité hebdomadaire",
     "Cette semaine :\n\n"
     "  • 0 secret détecté dans le dépôt ;\n"
     "  • 0 vulnérabilité critique dans l'image déployée ;\n"
     "  • 2 constats moyens du scan dynamique (en-têtes de sécurité), suivis dans DefectDojo ;\n"
     "  • 1 tentative de force brute détectée et bloquée (alerte reçue en 20 secondes).\n\n"
     "Le détail est dans le tableau de bord « Sécurité »."),
    (3, "alice", "bob", "Question sur les tests de charge",
     "Bob, quand tu lances k6, tu peux me dire à partir de combien d'utilisateurs la latence "
     "dépasse la seconde ? J'aimerais mettre la valeur dans le rapport.\n\nMerci !"),
    (22, "bob", "alice", "Re: Compte rendu de la réunion projet",
     "Merci Alice, c'est clair. Je prends les captures des tableaux de bord demain matin."),
    (5, "bob", "alice", "Captures pour le rapport",
     "Alice, les captures de Grafana et de DefectDojo sont prêtes dans le dossier partagé."),
]


def build(hours: float, sender: str, rcpt: str, subject: str, body: str) -> EmailMessage:
    msg = EmailMessage()
    msg["From"] = f"{sender.capitalize()} <{sender}@lab.local>"
    msg["To"] = f"{rcpt.capitalize()} <{rcpt}@lab.local>"
    msg["Subject"] = subject
    msg["Date"] = format_datetime(datetime.now(timezone.utc) - timedelta(hours=hours))
    msg.set_content(body, charset="utf-8")
    return msg


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--container", default="webmail-mailserver-1")
    args = ap.parse_args()
    for hours, sender, rcpt, subject, body in sorted(MESSAGES, key=lambda m: -m[0]):
        msg = build(hours, sender, rcpt, subject, body)
        r = subprocess.run(["docker", "exec", "-i", args.container, "sendmail", "-t", "-i", "-f",
                            f"{sender}@lab.local"], input=msg.as_bytes(), capture_output=True)
        status = "ok" if r.returncode == 0 else f"ÉCHEC ({r.stderr.decode(errors='replace').strip()})"
        print(f"  {status:<6} {sender}@ → {rcpt}@  {subject}")
        if r.returncode != 0:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
