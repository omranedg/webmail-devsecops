#!/bin/sh
# Recopie les plugins maison de l'image vers /var/www/html à chaque démarrage, puis applique leurs
# migrations SQL. Sans cette étape, un volume /var/www/html existant garderait l'ancienne version
# du plugin après un redéploiement (l'entrypoint officiel ne met à jour que Roundcube lui-même).
set -eu

SRC=/usr/src/roundcubemail/plugins
DST=/var/www/html/plugins

for plugin in mail_notes observability lab_theme; do
    rm -rf "$DST/$plugin.new"
    cp -R "$SRC/$plugin" "$DST/$plugin.new"
    rm -rf "$DST/$plugin"
    mv "$DST/$plugin.new" "$DST/$plugin"

    if [ -d "$DST/$plugin/SQL" ]; then
        php /var/www/html/bin/updatedb.sh --package="$plugin" --dir="$DST/$plugin/SQL"
    fi
    echo "plugin $plugin synchronisé"
done
