<?php

declare(strict_types=1);

namespace WebmailLab\Otel;

use OpenTelemetry\SDK\Trace\IdGeneratorInterface;
use OpenTelemetry\SDK\Trace\RandomIdGenerator;

/**
 * Le premier trace_id créé pendant la requête est le $request_id de Nginx (32 caractères
 * hexadécimaux, déjà écrit dans le journal d'accès) : le span racine PHP devient la vraie racine
 * de la trace, et la ligne de log pointe vers elle. Tous les autres identifiants sont aléatoires.
 */
final class RequestIdGenerator implements IdGeneratorInterface
{
    private readonly RandomIdGenerator $random;

    public function __construct(private ?string $firstTraceId)
    {
        $this->random = new RandomIdGenerator();
    }

    public static function isValidTraceId(string $id): bool
    {
        return preg_match('/^[0-9a-f]{32}$/', $id) === 1 && $id !== str_repeat('0', 32);
    }

    public function generateTraceId(): string
    {
        $id = $this->firstTraceId;
        $this->firstTraceId = null;

        return $id !== null && self::isValidTraceId($id) ? $id : $this->random->generateTraceId();
    }

    public function generateSpanId(): string
    {
        return $this->random->generateSpanId();
    }
}
