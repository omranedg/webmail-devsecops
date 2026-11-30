# Image Roundcube du projet : image officielle non-root, épinglée par digest, plus les plugins maison.
# Construite et signée par la pipeline (bloc 3) ; c'est la seule image applicative déployée.
FROM roundcube/roundcubemail:1.7.5-fpm-alpine-nonroot@sha256:65a19c0f3df11a6b214a3eff8b93c55f4d7a9db839a416ad978a6bcc95a533ff

LABEL org.opencontainers.image.title="webmail-roundcube" \
      org.opencontainers.image.description="Roundcube 1.7.5 + plugins du projet DevSecOps" \
      org.opencontainers.image.licenses="GPL-3.0-or-later"

# Les fichiers restent propriété de root : l'utilisateur d'exécution (82) ne peut pas les modifier.
COPY plugins/mail_notes/ /usr/src/roundcubemail/plugins/mail_notes/
COPY php/zz-lab.ini /usr/local/etc/php/conf.d/zz-lab.ini
COPY php-fpm/zz-lab.conf /usr/local/etc/php-fpm.d/zz-lab.conf
# Exécuté par l'entrypoint officiel après la configuration (phase "post")
COPY --chmod=0755 entrypoint-tasks/ /entrypoint-tasks/

USER 82:82
