<?php

/**
 * observability : instrumentation de Roundcube (bloc 4).
 *
 * - Traces : nomme le span racine ouvert par /opt/otel/bootstrap.php d'après la tâche et l'action
 *   Roundcube, et ajoute des spans autour de la connexion IMAP et de l'envoi SMTP, que
 *   l'auto-instrumentation ne voit pas. Les requêtes SQL (PDO) sont tracées automatiquement.
 * - RUM : injecte le SDK Grafana Faro (Web Vitals, erreurs JS), qui envoie à /faro/collect.
 *
 * Si le SDK OpenTelemetry est absent (tests, image sans l'extension), le plugin ne fait rien
 * côté traces : la supervision ne doit jamais casser le webmail.
 * Aucune donnée personnelle dans les spans : ni adresse e-mail, ni sujet, ni destinataires.
 */
class observability extends rcube_plugin
{
    /** @var rcmail */
    private $rc;

    /** @var bool */
    private $tracing = false;

    /** @var array<string, array{0: \OpenTelemetry\API\Trace\SpanInterface, 1: \OpenTelemetry\Context\ScopeInterface}> */
    private $open = [];

    public function init()
    {
        $this->rc      = rcmail::get_instance();
        $this->tracing = class_exists(\OpenTelemetry\API\Trace\LocalRootSpan::class)
            && \OpenTelemetry\API\Trace\LocalRootSpan::current()->isRecording();

        if ($this->tracing) {
            $this->add_hook('startup', [$this, 'name_root_span']);
            $this->add_hook('authenticate', [$this, 'login_start']);
            $this->add_hook('login_after', [$this, 'login_ok']);
            $this->add_hook('login_failed', [$this, 'login_failed']);
            $this->add_hook('message_before_send', [$this, 'send_start']);
            $this->add_hook('message_sent', [$this, 'send_ok']);
            $this->add_hook('message_send_error', [$this, 'send_failed']);
            register_shutdown_function([$this, 'close_open_spans']);
        }

        $this->add_hook('render_page', [$this, 'inject_faro']);
    }

    /**
     * "GET mail/show", "POST login/login"… : un nom par action, cardinalité bornée.
     */
    public function name_root_span($args)
    {
        $task   = self::label($args['task'] ?? '');
        $action = self::label($args['action'] ?? '') ?: 'index';
        $root   = \OpenTelemetry\API\Trace\LocalRootSpan::current();

        $root->updateName(($_SERVER['REQUEST_METHOD'] ?? 'GET') . ' ' . $task . '/' . $action);
        $root->setAttribute('roundcube.task', $task);
        $root->setAttribute('roundcube.action', $action);
        $root->setAttribute('roundcube.ajax', !empty($_SERVER['HTTP_X_ROUNDCUBE_REQUEST']));

        return $args;
    }

    public function login_start($args)
    {
        $this->start('login', 'roundcube.login', ['rpc.system' => 'imap', 'server.address' => (string) ($args['host'] ?? '')]);
        return $args;
    }

    public function login_ok($args)
    {
        $root = \OpenTelemetry\API\Trace\LocalRootSpan::current();
        $root->setAttribute('enduser.id', (string) $this->rc->user->ID); // identifiant interne, pas l'adresse
        $this->finish('login', true);
        return $args;
    }

    public function login_failed($args)
    {
        $this->finish('login', false, 'échec de connexion (code ' . (int) ($args['code'] ?? 0) . ')');
        return $args;
    }

    public function send_start($args)
    {
        $this->start('send', 'roundcube.send', ['rpc.system' => 'smtp']);
        return $args;
    }

    public function send_ok($args)
    {
        $this->finish('send', true);
        return $args;
    }

    public function send_failed($args)
    {
        $this->finish('send', false, 'envoi refusé');
        return $args;
    }

    /**
     * Un span resté ouvert (exception, sortie anticipée) est fermé en erreur.
     */
    public function close_open_spans(): void
    {
        foreach (array_keys($this->open) as $key) {
            $this->finish($key, false, 'non terminé');
        }
    }

    /**
     * SDK Faro sur les pages HTML complètes (pas dans les cadres d'aperçu ni les réponses AJAX).
     */
    public function inject_faro($args)
    {
        if ($this->rc->output->type !== 'html' || rcube_utils::get_input_string('_framed', rcube_utils::INPUT_GET)) {
            return $args;
        }

        $this->rc->output->set_env('faro', [
            'url'         => '/faro/collect',
            'version'     => getenv('APP_VERSION') ?: 'local',
            'environment' => getenv('APP_ENVIRONMENT') ?: 'prod-test',
        ]);
        $this->include_script('js/faro-web-sdk.iife.js');
        $this->include_script('js/faro-init.js');

        return $args;
    }

    private function start(string $key, string $name, array $attributes): void
    {
        $this->finish($key, false, 'remplacé');

        $span = \OpenTelemetry\API\Globals::tracerProvider()
            ->getTracer('webmail-lab/roundcube', '1.0.0')
            ->spanBuilder($name)
            ->setSpanKind(\OpenTelemetry\API\Trace\SpanKind::KIND_CLIENT)
            ->setAttributes($attributes)
            ->startSpan();

        $this->open[$key] = [$span, $span->activate()];
    }

    private function finish(string $key, bool $ok, string $error = ''): void
    {
        if (!isset($this->open[$key])) {
            return;
        }

        [$span, $scope] = $this->open[$key];
        unset($this->open[$key]);

        if ($ok) {
            $span->setStatus(\OpenTelemetry\API\Trace\StatusCode::STATUS_OK);
        } else {
            $span->setStatus(\OpenTelemetry\API\Trace\StatusCode::STATUS_ERROR, $error);
        }

        $scope->detach();
        $span->end();
    }

    /**
     * Tâches et actions Roundcube : lettres, chiffres, point, tiret, souligné. Le reste (entrée
     * forgée, scan ZAP) devient "autre", comme dans les métriques Alloy.
     */
    private static function label(string $value): string
    {
        return preg_match('/^[a-z0-9._-]{1,40}$/i', $value) ? strtolower($value) : ($value === '' ? '' : 'autre');
    }
}
