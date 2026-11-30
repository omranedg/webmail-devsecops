<?php

declare(strict_types=1);

namespace WebmailLab\Otel;

/**
 * Retire les valeurs littérales d'une requête SQL avant qu'elle ne parte dans une trace.
 *
 * L'auto-instrumentation PDO enregistre le texte complet des requêtes. Pour Roundcube, cela
 * inclut les données de session (identifiant, mot de passe IMAP chiffré) et le contenu des notes :
 * rien de cela ne doit atteindre Tempo. On garde la forme de la requête (tables, colonnes,
 * opérations), utile au diagnostic, et chaque valeur devient "?".
 *
 * Sans dépendance : testé par PHPUnit (tests/unit/SqlSanitizerTest.php).
 */
final class SqlSanitizer
{
    public const MAX_LENGTH = 2000;

    public static function sanitize(string $sql): string
    {
        $patterns = [
            // Chaînes de dollars PostgreSQL : $$…$$ ou $tag$…$tag$ (groupe vide plutôt qu'optionnel :
            // en PCRE, une référence à un groupe non capturé échoue au lieu de valoir "")
            '/\$([A-Za-z_]\w*|)\$.*?\$\1\$/s',
            // Chaînes entre apostrophes, avec préfixe E/N/B/X éventuel et '' ou \' échappées
            "/(?<!\\w)[EeNnBbXx]?'(?:[^'\\\\]|''|\\\\.)*'/s",
            // Nombres isolés (pas les suffixes d'identifiants comme t1, ni les paramètres $1)
            '/(?<![\w$.])-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b/',
        ];

        $sql = (string) preg_replace($patterns, '?', $sql);

        if (mb_strlen($sql) > self::MAX_LENGTH) {
            $sql = mb_substr($sql, 0, self::MAX_LENGTH) . '…';
        }

        return $sql;
    }
}
