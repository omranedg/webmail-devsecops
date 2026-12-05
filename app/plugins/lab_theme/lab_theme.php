<?php

/**
 * lab_theme : identité visuelle du webmail (bloc 4 : expérience utilisateur).
 *
 * - palette.css : la skin Elastic recolorée (bleu nuit et indigo), générée par tools/build_palette.py ;
 * - theme.css : page de connexion, cartes, arrondis et ombres, bloc de notes ;
 * - logo : fourni par la configuration (skin_logo, voir deploy/roundcube/config/lab.inc.php).
 *
 * Aucun script, aucune police ni image distante : la page reste servie par une seule origine.
 * Le plugin ne touche pas à la skin : une mise à jour de Roundcube la remplace sans conflit.
 */
class lab_theme extends rcube_plugin
{
    public function init()
    {
        $this->include_stylesheet('assets/palette.css');
        $this->include_stylesheet('assets/theme.css');
    }
}
