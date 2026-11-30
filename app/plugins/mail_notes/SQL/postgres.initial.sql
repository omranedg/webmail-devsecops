-- Installation manuelle (convention Roundcube). En déploiement, la migration
-- SQL/postgres/2026113000.sql est appliquée automatiquement au démarrage.
CREATE TABLE IF NOT EXISTS mail_notes (
    note_id  serial PRIMARY KEY,
    user_id  integer NOT NULL REFERENCES users (user_id) ON DELETE CASCADE ON UPDATE CASCADE,
    mbox     varchar(255) NOT NULL,
    uid      bigint NOT NULL CHECK (uid > 0),
    note     text NOT NULL CHECK (char_length(note) <= 2000),
    created  timestamp with time zone NOT NULL DEFAULT now(),
    changed  timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT mail_notes_user_message UNIQUE (user_id, mbox, uid)
);
