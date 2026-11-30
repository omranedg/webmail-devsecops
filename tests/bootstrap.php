<?php

declare(strict_types=1);

// Les classes testées sont du PHP pur : pas besoin de démarrer Roundcube.
require_once __DIR__ . '/../app/plugins/mail_notes/lib/mail_notes_validator.php';
require_once __DIR__ . '/../app/plugins/mail_notes/lib/mail_notes_store.php';
require_once __DIR__ . '/support/FakeDb.php';
require_once __DIR__ . '/../app/otel/src/SqlSanitizer.php';
