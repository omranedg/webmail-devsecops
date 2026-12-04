<?php

/**
 * mail_notes : notes privées attachées à un e-mail.
 *
 * C'est le code métier du projet : la chaîne DevSecOps l'analyse (Semgrep, PHPUnit) et les
 * vulnérabilités de démonstration (scénarios S1, S6) sont introduites sur des branches demo/*.
 * Version de référence : requêtes paramétrées, sortie échappée, entrées validées,
 * notes isolées par utilisateur.
 */
class mail_notes extends rcube_plugin
{
    public $task = 'mail';

    /** @var rcmail */
    private $rc;

    /** @var mail_notes_store|null */
    private $store;

    public function init()
    {
        require_once __DIR__ . '/lib/mail_notes_validator.php';
        require_once __DIR__ . '/lib/mail_notes_store.php';

        $this->rc = rcmail::get_instance();
        $viewing  = in_array($this->rc->action, ['show', 'preview'], true);

        $this->add_texts('localization/', $viewing);
        $this->register_action('plugin.mail_notes.save', [$this, 'action_save']);
        $this->register_action('plugin.mail_notes.search', [$this, 'action_search']);

        if ($viewing) {
            $this->add_hook('template_object_messagebody', [$this, 'render_box']);
            $this->include_script('mail_notes.js');
            $this->include_stylesheet('mail_notes.css');
        }
    }

    /**
     * Ajoute le bloc de note au-dessus du corps de l'e-mail affiché.
     */
    public function render_box($args)
    {
        $uid  = mail_notes_validator::uid(rcube_utils::get_input_string('_uid', rcube_utils::INPUT_GET));
        $mbox = mail_notes_validator::mailbox(rcube_utils::get_input_string('_mbox', rcube_utils::INPUT_GET));

        if ($uid === null || $mbox === null) {
            return $args;
        }

        $note = $this->store()->get($this->user_id(), $mbox, $uid) ?? '';

        $box = html::div(['id' => 'mail-notes', 'class' => 'mail-notes'],
            html::label(['for' => 'mail-notes-text'], rcube::Q($this->gettext('label')))
            . html::tag('textarea', [
                'id'        => 'mail-notes-text',
                'rows'      => 3,
                'maxlength' => mail_notes_validator::MAX_LENGTH,
            ], rcube::Q($note, 'strict', false))
            . html::div('mail-notes-actions',
                html::tag('button', [
                    'type'  => 'button',
                    'id'    => 'mail-notes-save',
                    'class' => 'button btn btn-secondary',
                ], rcube::Q($this->gettext('save')))
            )
        );

        $args['content'] = $box . $args['content'];

        return $args;
    }

    /**
     * Requête AJAX (jeton CSRF vérifié par Roundcube via l'en-tête X-Roundcube-Request).
     * Une note vide supprime la note existante.
     */
    public function action_save()
    {
        $uid  = mail_notes_validator::uid(rcube_utils::get_input_string('_uid', rcube_utils::INPUT_POST));
        $mbox = mail_notes_validator::mailbox(rcube_utils::get_input_string('_mbox', rcube_utils::INPUT_POST));
        // Texte brut conservé tel quel : l'échappement se fait à l'affichage
        $note = mail_notes_validator::note(rcube_utils::get_input_string('_note', rcube_utils::INPUT_POST, true));

        if ($uid === null || $mbox === null || $note === null) {
            $this->rc->output->show_message('mail_notes.invalid', 'error');
            $this->rc->output->send();
            return;
        }

        if ($note === '') {
            $ok      = $this->store()->delete($this->user_id(), $mbox, $uid);
            $message = 'mail_notes.deleted';
        } else {
            $ok      = $this->store()->save($this->user_id(), $mbox, $uid, $note);
            $message = 'mail_notes.saved';
        }

        $this->rc->output->show_message($ok ? $message : 'mail_notes.error', $ok ? 'confirmation' : 'error');
        $this->rc->output->send();
    }

    /**
     * Recherche dans les notes de l'utilisateur connecté (requête AJAX).
     */
    public function action_search()
    {
        $term  = rcube_utils::get_input_string('_q', rcube_utils::INPUT_POST);
        $notes = $this->store()->search($this->user_id(), $term);

        $this->rc->output->set_env('mail_notes_results', $notes);
        $this->rc->output->send();
    }

    private function store(): mail_notes_store
    {
        if ($this->store === null) {
            $this->store = new mail_notes_store($this->rc->get_dbh());
        }

        return $this->store;
    }

    private function user_id(): int
    {
        return (int) $this->rc->user->ID;
    }
}
