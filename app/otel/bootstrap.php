<?php

/**
 * Chargé avant tout script PHP (auto_prepend_file, voir app/php/zz-otel.ini).
 *
 * Pour chaque requête web vers index.php :
 * 1. construit le SDK OpenTelemetry à partir des variables OTEL_* (Compose), avec :
 *    - un générateur d'identifiants qui reprend le $request_id de Nginx comme trace_id :
 *      la ligne du journal d'accès (Loki) pointe vers cette trace (Tempo) ;
 *    - un processeur qui retire les valeurs du SQL capturé par l'auto-instrumentation PDO ;
 * 2. ouvre le span racine SERVER. Si le navigateur envoie un traceparent W3C (SDK Faro), la trace
 *    du navigateur est poursuivie.
 * Le plugin Roundcube `observability` renomme ensuite ce span (tâche/action) et ajoute les spans
 * métier (connexion, envoi).
 *
 * CLI (bin/updatedb.sh…) et static.php : SDK désactivé, aucun span.
 * Tout échec ici est silencieux : la supervision ne doit jamais casser le webmail.
 */

declare(strict_types=1);

(static function (): void {
    $web = PHP_SAPI === 'fpm-fcgi'
        && ($_SERVER['SCRIPT_NAME'] ?? '') === '/index.php'
        && extension_loaded('opentelemetry');

    if (!$web) {
        putenv('OTEL_SDK_DISABLED=true');
        $_SERVER['OTEL_SDK_DISABLED'] = 'true';
    }

    try {
        require __DIR__ . '/vendor/autoload.php';
    } catch (\Throwable $e) {
        error_log('[otel] SDK non chargé : ' . $e->getMessage());
        return;
    }

    if (!$web) {
        return;
    }

    // Ordre de fin de requête voulu : fonctions d'arrêt de Roundcube (écriture de la session en
    // base), puis fin du span racine, puis vidage du SDK.
    // - ce crochet est enregistré AVANT le SDK, donc il s'exécute avant le crochet du SDK ;
    // - il replace la fin du span en fin de file (après Roundcube) ;
    // - le crochet du SDK, exécuté juste après, replace le vidage encore derrière.
    $end = null;
    register_shutdown_function(static function () use (&$end): void {
        if ($end !== null) {
            register_shutdown_function($end);
        }
    });

    try {
        require_once __DIR__ . '/src/SqlSanitizer.php';
        require_once __DIR__ . '/src/SqlSanitizingProcessor.php';
        require_once __DIR__ . '/src/RequestIdGenerator.php';

        // Paramètre FastCGI posé par Nginx (sans préfixe HTTP_ : le client ne peut pas le forger)
        $requestId = (string) ($_SERVER['WEBMAIL_REQUEST_ID'] ?? '');

        $exporter  = (new \OpenTelemetry\SDK\Trace\ExporterFactory())->create();
        $processor = new \WebmailLab\Otel\SqlSanitizingProcessor(
            (new \OpenTelemetry\SDK\Trace\SpanProcessorFactory())->create($exporter)
        );
        $provider  = new \OpenTelemetry\SDK\Trace\TracerProvider(
            $processor,
            (new \OpenTelemetry\SDK\Trace\SamplerFactory())->create(),
            \OpenTelemetry\SDK\Resource\ResourceInfoFactory::defaultResource(),
            null,
            new \WebmailLab\Otel\RequestIdGenerator($requestId),
        );
        // Le SDK vide ses tampons à la fin de la file des fonctions d'arrêt (setAutoShutdown)
        \OpenTelemetry\SDK\Sdk::builder()
            ->setTracerProvider($provider)
            ->setPropagator(\OpenTelemetry\API\Trace\Propagation\TraceContextPropagator::getInstance())
            ->setAutoShutdown(true)
            ->buildAndRegisterGlobal();

        $carrier = ['traceparent' => (string) ($_SERVER['HTTP_TRACEPARENT'] ?? '')];
        if (isset($_SERVER['HTTP_TRACESTATE'])) {
            $carrier['tracestate'] = (string) $_SERVER['HTTP_TRACESTATE'];
        }
        $parent = \OpenTelemetry\API\Trace\Propagation\TraceContextPropagator::getInstance()->extract($carrier);

        $method = (string) ($_SERVER['REQUEST_METHOD'] ?? 'GET');
        $span   = $provider
            ->getTracer('webmail-lab/roundcube', '1.0.0')
            ->spanBuilder($method . ' /index.php')
            ->setParent($parent)
            ->setSpanKind(\OpenTelemetry\API\Trace\SpanKind::KIND_SERVER)
            ->setAttribute('http.request.method', $method)
            ->setAttribute('url.path', '/index.php')
            ->setAttribute('webmail.request_id', $requestId)
            ->startSpan();
        $scope = $span->activate();
    } catch (\Throwable $e) {
        error_log('[otel] instrumentation désactivée pour cette requête : ' . $e->getMessage());
        return;
    }

    $end = static function () use ($span, $scope): void {
        $status = http_response_code();
        $status = is_int($status) ? $status : 200;
        $span->setAttribute('http.response.status_code', $status);

        $error = error_get_last();
        if ($error !== null && in_array($error['type'], [E_ERROR, E_PARSE, E_CORE_ERROR, E_COMPILE_ERROR], true)) {
            $span->setAttribute('error.type', 'php_fatal');
            $span->setStatus(\OpenTelemetry\API\Trace\StatusCode::STATUS_ERROR, $error['message']);
        } elseif ($status >= 500) {
            $span->setAttribute('error.type', (string) $status);
            $span->setStatus(\OpenTelemetry\API\Trace\StatusCode::STATUS_ERROR);
        }

        $scope->detach();
        $span->end();

        // Réponse rendue au navigateur AVANT l'export des spans (vidage du SDK, juste après) : un
        // collecteur lent ou arrêté coûtait jusqu'à OTEL_EXPORTER_OTLP_TIMEOUT (500 ms) à chaque page.
        // Sans risque pour la session : rcube::shutdown l'a déjà écrite (il s'exécute avant ce crochet).
        if (function_exists('fastcgi_finish_request')) {
            fastcgi_finish_request();
        }
    };
})();
