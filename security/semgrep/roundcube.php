<?php

// Cas de test des règles roundcube.yaml (semgrep --test security/semgrep).
// "ruleid:" = la ligne suivante doit être signalée ; "ok:" = elle ne doit pas l'être.

class notes_store_examples
{
    private $db;
    private $table = 'mail_notes';

    public function bad_interpolated_parameter(string $mbox)
    {
        // ruleid: roundcube-sqli-string-building
        return $this->db->query("SELECT note FROM {$this->table} WHERE mbox = '$mbox'");
    }

    public function bad_concatenated_parameter($uid)
    {
        // ruleid: roundcube-sqli-string-building
        return $this->db->query("DELETE FROM mail_notes WHERE uid = " . $uid);
    }

    public function bad_sql_built_beforehand(string $note)
    {
        $sql = "UPDATE mail_notes SET note = '" . $note . "'";
        // ruleid: roundcube-sqli-string-building
        return $this->db->query($sql);
    }

    public function bad_direct_input()
    {
        $mbox = rcube_utils::get_input_string('_mbox', rcube_utils::INPUT_GET);
        // ruleid: roundcube-sqli-string-building
        return $this->db->limitquery("SELECT * FROM mail_notes WHERE mbox = '{$mbox}'", 0, 10);
    }

    public function ok_bound_parameters(string $mbox, int $uid)
    {
        // ok: roundcube-sqli-string-building
        return $this->db->query("SELECT note FROM {$this->table} WHERE mbox = ? AND uid = ?", $mbox, $uid);
    }

    public function ok_now_and_table(string $note)
    {
        $now = $this->db->now();
        // ok: roundcube-sqli-string-building
        return $this->db->query("UPDATE {$this->table} SET note = ?, changed = {$now}", $note);
    }

    public function ok_quoted(string $mbox)
    {
        // ok: roundcube-sqli-string-building
        return $this->db->query("SELECT * FROM mail_notes WHERE mbox = " . $this->db->quote($mbox));
    }

    public function ok_cast($uid)
    {
        // ok: roundcube-sqli-string-building
        return $this->db->query("SELECT * FROM mail_notes WHERE uid = " . (int) $uid);
    }
}

class render_examples
{
    public function bad_stored_note($store, $uid)
    {
        $note = $store->get(1, 'INBOX', $uid);
        // ruleid: roundcube-xss-unescaped-output
        return html::tag('textarea', ['id' => 'mail-notes-text'], $note);
    }

    public function bad_reflected_input()
    {
        $q = rcube_utils::get_input_string('_q', rcube_utils::INPUT_GET);
        // ruleid: roundcube-xss-unescaped-output
        return html::div('search', 'Résultats pour ' . $q);
    }

    public function ok_escaped_note($store, $uid)
    {
        $note = $store->get(1, 'INBOX', $uid);
        // ok: roundcube-xss-unescaped-output
        return html::tag('textarea', ['id' => 'mail-notes-text'], rcube::Q($note, 'strict', false));
    }

    public function ok_static_label()
    {
        // ok: roundcube-xss-unescaped-output
        return html::label(['for' => 'x'], rcube::Q('Note'));
    }
}
