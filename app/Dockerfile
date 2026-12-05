# Image Roundcube du projet : image officielle non-root, épinglée par digest, plus les plugins maison
# et l'instrumentation OpenTelemetry. Construite et signée par la pipeline (bloc 3) ; c'est la seule
# image applicative déployée.

ARG BASE_IMAGE=roundcube/roundcubemail:1.7.5-fpm-alpine-nonroot@sha256:65a19c0f3df11a6b214a3eff8b93c55f4d7a9db839a416ad978a6bcc95a533ff

# ---------- Étape de construction : extension OpenTelemetry + SDK. Rien de cette étape n'est livré
# hormis l'extension compilée et /opt/otel : ni compilateur, ni Composer dans l'image finale. ----------
FROM composer:2.11.3@sha256:5b2137f112f939a92788ceb5e55f54859d9dbf467a44037cf7760bdda949f365 AS composer

FROM ${BASE_IMAGE} AS otel-build
# Étape de construction jetée après le build : root et paquets de compilation non épinglés n'y
# atteignent jamais l'image livrée (dont le dernier USER est 82). $PHPIZE_DEPS est une liste à éclater.
# hadolint ignore=DL3002
USER root
# hadolint ignore=DL3018,SC2086
RUN apk add --no-cache $PHPIZE_DEPS \
 && pecl install opentelemetry-1.5.0 \
 && mkdir -p /out \
 && cp "$(php-config --extension-dir)/opentelemetry.so" /out/
COPY --from=composer /usr/bin/composer /usr/local/bin/composer
COPY otel/composer.json otel/composer.lock /opt/otel/
# Installation stricte depuis le lock ; ext-opentelemetry est activée dans l'image finale
RUN COMPOSER_ALLOW_SUPERUSER=1 composer install -d /opt/otel --no-dev --no-interaction --no-progress \
        --optimize-autoloader --ignore-platform-req=ext-opentelemetry \
 && rm -rf /root/.composer

# ---------- Image finale ----------
FROM ${BASE_IMAGE}

LABEL org.opencontainers.image.title="webmail-roundcube" \
      org.opencontainers.image.description="Roundcube 1.7.5 + plugins du projet DevSecOps + OpenTelemetry" \
      org.opencontainers.image.licenses="GPL-3.0-or-later"

USER root
# Correctifs de sécurité Alpine publiés après l'image de base (Trivy les bloque en PR quand un
# correctif existe). Compromis assumé : l'image dépend du jour du build ; Dependabot propose en
# parallèle les nouveaux digests de l'image de base.
RUN apk upgrade --no-cache
COPY --from=otel-build /out/opentelemetry.so /tmp/opentelemetry.so
RUN mv /tmp/opentelemetry.so "$(php-config --extension-dir)/" \
 && docker-php-ext-enable opentelemetry
COPY --from=otel-build /opt/otel/ /opt/otel/
COPY otel/bootstrap.php /opt/otel/bootstrap.php
COPY otel/src/ /opt/otel/src/

# Les fichiers restent propriété de root : l'utilisateur d'exécution (82) ne peut pas les modifier.
COPY plugins/mail_notes/ /usr/src/roundcubemail/plugins/mail_notes/
COPY plugins/observability/ /usr/src/roundcubemail/plugins/observability/
COPY plugins/lab_theme/lab_theme.php /usr/src/roundcubemail/plugins/lab_theme/lab_theme.php
COPY plugins/lab_theme/assets/ /usr/src/roundcubemail/plugins/lab_theme/assets/
COPY php/zz-lab.ini php/zz-otel.ini /usr/local/etc/php/conf.d/
COPY php-fpm/zz-lab.conf /usr/local/etc/php-fpm.d/zz-lab.conf
# Exécuté par l'entrypoint officiel après la configuration (phase "post")
COPY --chmod=0755 entrypoint-tasks/ /entrypoint-tasks/

USER 82:82
