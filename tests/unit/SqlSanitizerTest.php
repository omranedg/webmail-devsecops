<?php

declare(strict_types=1);

use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;
use WebmailLab\Otel\SqlSanitizer;

/**
 * Le SQL capturé dans les traces ne doit contenir aucune valeur : ni données de session,
 * ni contenu de note, ni identifiant.
 */
final class SqlSanitizerTest extends TestCase
{
    public function testRoundcubeSessionWriteLosesAllValues(): void
    {
        $sql = 'INSERT INTO "session" ("sess_id", "vars", "ip", "expires_at") VALUES '
            . "('213e2cdd8a', 'dXNlcm5hbWV8czoxNToiYWxpY2VAbGFiLmxvY2FsIjtwYXNzd29yZHxzOjI0OiJzZWNyZXQi', '172.18.0.1', now() + interval '30 minutes')";

        $clean = SqlSanitizer::sanitize($sql);

        self::assertSame(
            'INSERT INTO "session" ("sess_id", "vars", "ip", "expires_at") VALUES (?, ?, ?, now() + interval ?)',
            $clean
        );
    }

    public function testNoteContentAndUidAreRemoved(): void
    {
        $sql = "UPDATE mail_notes SET note = 'Rappeler Bob au 06 12 34 56 78' WHERE user_id = 3 AND uid = 42";

        self::assertSame('UPDATE mail_notes SET note = ? WHERE user_id = ? AND uid = ?', SqlSanitizer::sanitize($sql));
    }

    /**
     * @return iterable<string, array{string, string}>
     */
    public static function literalForms(): iterable
    {
        yield 'apostrophe doublée'   => ["SELECT 'l''été'", 'SELECT ?'];
        yield 'antislash échappé'    => ["SELECT E'a\\'b'", 'SELECT ?'];
        yield 'chaîne dollar'        => ['SELECT $$secret$$', 'SELECT ?'];
        yield 'chaîne dollar balisée' => ['SELECT $x$se$cret$x$', 'SELECT ?'];
        yield 'nombres'              => ['SELECT * FROM t WHERE a = -1.5 OR b = 2e10', 'SELECT * FROM t WHERE a = ? OR b = ?'];
    }

    #[DataProvider('literalForms')]
    public function testLiteralFormsAreReplaced(string $sql, string $expected): void
    {
        self::assertSame($expected, SqlSanitizer::sanitize($sql));
    }

    public function testStructureIsKept(): void
    {
        // Identifiants avec chiffres, paramètres liés et noms qualifiés : inchangés
        $sql = 'SELECT t1.col2, s3."x9" FROM table_v2 t1 JOIN s3 ON s3.id = t1.s3_id WHERE t1.a = $1 AND t1.b = ? AND t1.c = :note';

        self::assertSame($sql, SqlSanitizer::sanitize($sql));
    }

    public function testVeryLongStatementsAreTruncated(): void
    {
        $clean = SqlSanitizer::sanitize('SELECT ' . str_repeat('col, ', 1000) . 'x FROM t');

        self::assertSame(SqlSanitizer::MAX_LENGTH + 1, mb_strlen($clean));
        self::assertStringEndsWith('…', $clean);
    }
}
