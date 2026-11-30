#!/usr/bin/env bash
# Test de bout en bout du webmail, à travers le WAF (critère de fin du bloc 1, smoke test du bloc 3) :
#   1. alice se connecte et envoie un e-mail à bob depuis Roundcube ;
#   2. bob se connecte, retrouve l'e-mail et y attache une note (plugin mail_notes) ;
#   3. la note est relue dans la page de l'e-mail.
# Code de sortie non nul au premier échec.
#
#   scripts/smoke-webmail.sh
#   WEBMAIL_URL=https://webmail.lab.local WEBMAIL_RESOLVE=webmail.lab.local:443:127.0.0.1 scripts/smoke-webmail.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BASE="${WEBMAIL_URL:-https://webmail.lab.local}"
RESOLVE="${WEBMAIL_RESOLVE:-webmail.lab.local:443:127.0.0.1}"
CA="${WEBMAIL_CA:-deploy/certs/ca.crt}"
SUBJECT="smoke-$(date +%Y%m%d%H%M%S)-$RANDOM"
NOTE="Note de test ${SUBJECT} <b>non interprétée</b>"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

ok()   { printf '  \033[32mOK\033[0m    %s\n' "$*"; }
fail() { printf '  \033[31mÉCHEC\033[0m %s\n' "$*" >&2; exit 1; }

# curl avec le pot à cookies de l'utilisateur ($1)
rc() {
    local user="$1"; shift
    curl -sS --cacert "$CA" --resolve "$RESOLVE" -b "$work/$user.jar" -c "$work/$user.jar" "$@"
}

# Jeton CSRF de Roundcube, présent dans rcmail.env de chaque page
token_in() { grep -oE '"request_token":"[^"]+"' "$1" | head -1 | cut -d'"' -f4; }

# Requête AJAX authentifiée par l'en-tête X-Roundcube-Request
ajax() {
    local user="$1"; shift
    rc "$user" -H "X-Roundcube-Request: $(cat "$work/$user.token")" "$@"
}

login() {
    local user="$1" pass token code
    pass="$(cat "deploy/secrets/mail_${user}_password.txt")"
    rc "$user" -o "$work/$user.html" "$BASE/"
    token="$(token_in "$work/$user.html")"
    [[ -n "$token" ]] || fail "$user : pas de jeton CSRF sur la page de connexion"

    code="$(rc "$user" -o /dev/null -w '%{http_code}' "$BASE/?_task=login" \
        --data-urlencode "_token=$token" -d _task=login -d _action=login \
        -d _timezone=Europe/Paris -d _url= \
        --data-urlencode "_user=$user@lab.local" --data-urlencode "_pass=$pass")"
    [[ "$code" == 302 ]] || fail "$user : connexion refusée (HTTP $code)"

    rc "$user" -o "$work/$user.html" "$BASE/?_task=mail&_mbox=INBOX"
    token="$(token_in "$work/$user.html")"
    [[ -n "$token" ]] || fail "$user : session non ouverte après connexion"
    printf '%s' "$token" > "$work/$user.token"
    ok "$user connecté"
}

send_mail() {
    local from="$1" to="$2" compose_url id identity token
    compose_url="$(rc "$from" -L -o "$work/compose.html" -w '%{url_effective}' "$BASE/?_task=mail&_action=compose")"
    id="$(grep -oE '_id=[A-Za-z0-9]+' <<<"$compose_url" | head -1 | cut -d= -f2)"
    [[ -n "$id" ]] || fail "$from : pas d'identifiant de rédaction"
    identity="$(tr -d '\n' < "$work/compose.html" | grep -oP 'name="_from"[^>]*>\s*<option value="\K[0-9]+' | head -1 || true)"
    [[ -n "$identity" ]] || fail "$from : identité d'expéditeur introuvable dans le formulaire"
    token="$(token_in "$work/compose.html")"

    rc "$from" -o "$work/send.html" "$BASE/?_task=mail&_framed=1" \
        --data-urlencode "_token=$token" -d _task=mail -d _action=send -d "_id=$id" \
        -d "_from=$identity" --data-urlencode "_to=$to@lab.local" \
        --data-urlencode "_subject=$SUBJECT" -d _is_html=0 \
        --data-urlencode "_message=Message de test automatique ($SUBJECT)."
    grep -q 'sent_successfully' "$work/send.html" \
        || fail "$from → $to : envoi refusé ($(grep -oE 'display_message\([^)]*\)' "$work/send.html" | head -1))"
    ok "$from a envoyé « $SUBJECT » à $to"
}

find_uid() {
    local user="$1" uid=""
    # La distribution est asynchrone (Postfix → Dovecot) : quelques secondes de marge
    for _ in $(seq 1 15); do
        ajax "$user" -o "$work/search.json" \
            "$BASE/?_task=mail&_action=search&_mbox=INBOX&_headers=subject&_filter=ALL&_scope=base&_remote=1&_q=$SUBJECT"
        uid="$(grep -oE 'add_message_row\(\\?"?[0-9]+' "$work/search.json" | head -1 | grep -oE '[0-9]+$' || true)"
        [[ -n "$uid" ]] && break
        sleep 1
    done
    [[ -n "$uid" ]] || fail "$user : e-mail « $SUBJECT » introuvable dans INBOX"
    printf '%s' "$uid"
}

echo "Webmail : $BASE"

# Juste après un déploiement, php-fpm peut encore démarrer (502) : on attend la page de connexion.
for _ in $(seq 1 30); do
    rc probe -o "$work/probe.html" "$BASE/" && grep -q 'rcmloginuser' "$work/probe.html" && break
    sleep 2
done
grep -q 'rcmloginuser' "$work/probe.html" 2>/dev/null || fail "page de connexion indisponible après 60 s"
ok "page de connexion disponible"

login alice
send_mail alice bob

login bob
uid="$(find_uid bob)"
ok "bob a reçu l'e-mail (UID $uid)"

rc bob -o "$work/show.html" "$BASE/?_task=mail&_action=show&_mbox=INBOX&_uid=$uid"
grep -q 'id="mail-notes-text"' "$work/show.html" || fail "bloc mail_notes absent de la page de l'e-mail"
ok "bloc de note affiché"

ajax bob -o "$work/save.json" "$BASE/?_task=mail&_action=plugin.mail_notes.save" \
    -d _remote=1 -d "_uid=$uid" -d _mbox=INBOX --data-urlencode "_note=$NOTE"
grep -q 'mail_notes.saved\|confirmation' "$work/save.json" || fail "note non enregistrée : $(head -c 300 "$work/save.json")"
ok "note enregistrée"

rc bob -o "$work/show.html" "$BASE/?_task=mail&_action=show&_mbox=INBOX&_uid=$uid"
grep -qF "Note de test ${SUBJECT} &lt;b&gt;" "$work/show.html" || fail "note non relue (ou non échappée) dans la page"
ok "note relue, HTML échappé"

echo "Smoke test réussi."
