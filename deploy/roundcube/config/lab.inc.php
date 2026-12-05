<?php

// Réglages du laboratoire, inclus après config.docker.inc.php (généré par l'image officielle).
// Options vérifiées dans config/defaults.inc.php de Roundcube 1.7.5.

$config['product_name'] = 'Webmail Lab';
$config['language'] = 'fr_FR'; // langue par défaut (chaque utilisateur peut la changer dans ses préférences)
$config['display_product_info'] = 0;

// Identité visuelle : plugin lab_theme (palette, page de connexion) et logos
$config['skin_logo'] = [
    'elastic:login' => 'plugins/lab_theme/assets/logo-login.svg',
    'elastic:*'     => 'plugins/lab_theme/assets/logo.svg',
];

// Journaux sur la sortie standard, collectés par Alloy (contrat d'interfaces)
$config['log_driver'] = 'stdout';
$config['log_logins'] = true;

// Sessions et protection de la connexion
$config['session_lifetime'] = 30;
$config['session_samesite'] = 'Strict';
$config['login_rate_limit'] = 3;
$config['login_autocomplete'] = 0;
$config['ip_check'] = true;
$config['trusted_host_patterns'] = ['webmail\.lab\.local', 'waf(:8443)?', 'localhost(:\d+)?'];

// Pas d'images distantes dans les e-mails (pistage, fuite d'adresse IP)
$config['show_images'] = 0;

$config['mail_domain'] = 'lab.local';

// IMAP et SMTP en TLS vérifié contre l'autorité de certification du laboratoire
$lab_tls = [
    'ssl' => [
        'verify_peer'      => true,
        'verify_peer_name' => true,
        'cafile'           => '/etc/ssl/lab/ca.crt',
    ],
];
$config['imap_conn_options'] = $lab_tls;
$config['smtp_conn_options'] = $lab_tls;
