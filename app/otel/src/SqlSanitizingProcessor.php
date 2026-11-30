<?php

declare(strict_types=1);

namespace WebmailLab\Otel;

use OpenTelemetry\Context\ContextInterface;
use OpenTelemetry\SDK\Common\Future\CancellationInterface;
use OpenTelemetry\SDK\Trace\ReadableSpanInterface;
use OpenTelemetry\SDK\Trace\ReadWriteSpanInterface;
use OpenTelemetry\SDK\Trace\SpanProcessorInterface;

/**
 * Processeur placé devant le BatchSpanProcessor : nettoie le texte SQL au démarrage du span.
 * L'instrumentation PDO pose db.query.text avant le démarrage, il est donc visible ici.
 */
final class SqlSanitizingProcessor implements SpanProcessorInterface
{
    private const SQL_ATTRIBUTES = ['db.query.text', 'db.statement'];

    public function __construct(private readonly SpanProcessorInterface $inner)
    {
    }

    public function onStart(ReadWriteSpanInterface $span, ContextInterface $parentContext): void
    {
        foreach (self::SQL_ATTRIBUTES as $key) {
            $value = $span->getAttribute($key);
            if (is_string($value)) {
                $span->setAttribute($key, SqlSanitizer::sanitize($value));
            }
        }

        $this->inner->onStart($span, $parentContext);
    }

    public function onEnd(ReadableSpanInterface $span): void
    {
        $this->inner->onEnd($span);
    }

    public function forceFlush(?CancellationInterface $cancellation = null): bool
    {
        return $this->inner->forceFlush($cancellation);
    }

    public function shutdown(?CancellationInterface $cancellation = null): bool
    {
        return $this->inner->shutdown($cancellation);
    }
}
