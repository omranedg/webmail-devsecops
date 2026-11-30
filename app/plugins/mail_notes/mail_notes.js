/* mail_notes : enregistre la note de l'e-mail affiché (cadre d'aperçu ou vue complète). */
if (window.rcmail) {
  rcmail.addEventListener('init', function () {
    var button = document.getElementById('mail-notes-save');
    var field = document.getElementById('mail-notes-text');

    if (!button || !field) {
      return;
    }

    button.addEventListener('click', function () {
      rcmail.http_post('plugin.mail_notes.save', {
        _uid: rcmail.env.uid,
        _mbox: rcmail.env.mailbox,
        _note: field.value
      }, rcmail.set_busy(true, 'loading'));
    });
  });
}
