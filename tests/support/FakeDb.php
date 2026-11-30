<?php

declare(strict_types=1);

/**
 * Double de rcube_db : enregistre chaque requête et ses paramètres, renvoie des résultats préparés.
 * Permet de vérifier qu'aucune valeur utilisateur n'est concaténée dans le SQL.
 */
final class FakeDb
{
    /** @var list<array{sql: string, params: list<mixed>}> */
    public array $queries = [];

    /** @var list<array{rows?: list<array<string, mixed>>, affected?: int}> */
    private array $results;

    public function __construct(array $results = [])
    {
        $this->results = $results;
    }

    public function table_name(string $table, bool $quoted = false): string
    {
        return $quoted ? '"' . $table . '"' : $table;
    }

    public function now(int $interval = 0): string
    {
        return 'now()';
    }

    public function query(string $sql, ...$params): array
    {
        $this->queries[] = ['sql' => $sql, 'params' => $params];

        return array_shift($this->results) ?? ['rows' => [], 'affected' => 0];
    }

    /** @return array<string, mixed>|false */
    public function fetch_assoc(array $result)
    {
        return $result['rows'][0] ?? false;
    }

    public function affected_rows(array $result): int
    {
        return $result['affected'] ?? 0;
    }

    public function is_error($result = null): bool
    {
        return false;
    }
}
