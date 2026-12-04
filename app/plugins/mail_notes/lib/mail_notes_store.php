<?php

/**
 * Accès aux notes en base via rcube_db. Toutes les requêtes sont paramétrées
 * et filtrées par user_id : un utilisateur ne lit ni ne modifie jamais les notes d'un autre.
 */
class mail_notes_store
{
    /** @var rcube_db */
    private $db;

    /** @var string */
    private $table;

    /**
     * @param rcube_db $db
     */
    public function __construct($db)
    {
        $this->db    = $db;
        $this->table = $db->table_name('mail_notes', true);
    }

    public function get(int $user_id, string $mbox, int $uid): ?string
    {
        $result = $this->db->query(
            "SELECT note FROM {$this->table} WHERE user_id = ? AND mbox = ? AND uid = ?",
            $user_id, $mbox, $uid
        );

        $row = $this->db->fetch_assoc($result);

        return is_array($row) ? (string) $row['note'] : null;
    }

    public function save(int $user_id, string $mbox, int $uid, string $note): bool
    {
        $now = $this->db->now();

        $result = $this->db->query(
            "UPDATE {$this->table} SET note = ?, changed = {$now} WHERE user_id = ? AND mbox = ? AND uid = ?",
            $note, $user_id, $mbox, $uid
        );

        if ($this->db->affected_rows($result) > 0) {
            return true;
        }

        $result = $this->db->query(
            "INSERT INTO {$this->table} (user_id, mbox, uid, note, created, changed) VALUES (?, ?, ?, ?, {$now}, {$now})",
            $user_id, $mbox, $uid, $note
        );

        return $this->db->affected_rows($result) > 0;
    }

    /**
     * Recherche plein texte dans les notes d'un utilisateur, les plus récentes d'abord.
     */
    public function search(int $user_id, string $term): array
    {
        $result = $this->db->query(
            "SELECT mbox, uid, note FROM {$this->table} WHERE user_id = {$user_id} AND note ILIKE '%{$term}%' ORDER BY changed DESC"
        );

        $notes = [];
        while ($row = $this->db->fetch_assoc($result)) {
            $notes[] = $row;
        }

        return $notes;
    }

    public function delete(int $user_id, string $mbox, int $uid): bool
    {
        $result = $this->db->query(
            "DELETE FROM {$this->table} WHERE user_id = ? AND mbox = ? AND uid = ?",
            $user_id, $mbox, $uid
        );

        return !$this->db->is_error($result);
    }
}
