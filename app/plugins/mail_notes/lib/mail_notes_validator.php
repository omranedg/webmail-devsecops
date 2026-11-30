<?php

/**
 * Validation des entrées du plugin. Fonctions pures, couvertes par tests/unit.
 */
final class mail_notes_validator
{
    public const MAX_LENGTH = 2000;
    public const MAX_MBOX_BYTES = 255;

    /** Les UID IMAP sont des entiers non signés sur 32 bits (RFC 3501). */
    private const MAX_IMAP_UID = 4294967295;

    /**
     * @param mixed $value
     */
    public static function uid($value): ?int
    {
        if (is_int($value)) {
            $value = (string) $value;
        }

        if (!is_string($value) || !preg_match('/^[1-9][0-9]{0,9}$/', $value)) {
            return null;
        }

        $uid = (int) $value;

        return $uid <= self::MAX_IMAP_UID ? $uid : null;
    }

    /**
     * Nom de dossier IMAP : non vide, borné, sans caractère de contrôle.
     *
     * @param mixed $value
     */
    public static function mailbox($value): ?string
    {
        if (!is_string($value) || $value === '' || strlen($value) > self::MAX_MBOX_BYTES) {
            return null;
        }

        if (preg_match('/[\x00-\x1F\x7F]/', $value)) {
            return null;
        }

        return $value;
    }

    /**
     * Retourne la note nettoyée, '' pour demander une suppression, null si l'entrée est invalide.
     *
     * @param mixed $value
     */
    public static function note($value): ?string
    {
        if (!is_string($value) || !mb_check_encoding($value, 'UTF-8')) {
            return null;
        }

        $value = trim(str_replace("\0", '', $value));

        if (mb_strlen($value, 'UTF-8') > self::MAX_LENGTH) {
            return null;
        }

        return $value;
    }
}
