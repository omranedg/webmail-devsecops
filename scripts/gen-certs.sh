#!/usr/bin/env bash
# Autorité de certification du laboratoire + certificats du webmail et du serveur de messagerie.
# Sortie : deploy/certs/ (ignoré par git). Idempotent : les fichiers existants sont conservés.
# Pour faire confiance au webmail dans le navigateur, importer deploy/certs/ca.crt dans le magasin
# "Autorités de certification racines de confiance" de Windows.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=deploy/certs
mkdir -p "$OUT"
cd "$OUT"

if [[ ! -f ca.key ]]; then
    openssl req -x509 -newkey rsa:3072 -sha256 -days 825 -nodes \
        -keyout ca.key -out ca.crt -subj "/CN=Webmail Lab Local CA" \
        -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
    echo "créé      $OUT/ca.crt"
fi

issue() {
    local name="$1" sans="$2"
    if [[ -f "$name.crt" ]]; then
        echo "conservé  $OUT/$name.crt"
        return
    fi
    openssl req -newkey rsa:2048 -nodes -keyout "$name.key" -out "$name.csr" -subj "/CN=$name"
    printf 'subjectAltName=%s\nbasicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n' \
        "$sans" > "$name.ext"
    openssl x509 -req -in "$name.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
        -days 397 -sha256 -extfile "$name.ext" -out "$name.crt"
    rm -f "$name.csr" "$name.ext"
    echo "créé      $OUT/$name.crt"
}

issue webmail.lab.local "DNS:webmail.lab.local,DNS:waf,DNS:localhost"
issue mail.lab.local    "DNS:mail.lab.local,DNS:mailserver"

# Laboratoire : clés lisibles par les utilisateurs non-root des conteneurs (nginx, dovecot).
# La clé de la CA reste privée.
chmod 0644 ./*.crt webmail.lab.local.key mail.lab.local.key
chmod 0600 ca.key
