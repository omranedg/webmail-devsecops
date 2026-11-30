/*
 * Initialisation de Grafana Faro (RUM) : Web Vitals, erreurs JS, sessions.
 * Configuration fournie par le plugin dans rcmail.env.faro ; envoi même origine vers /faro/collect,
 * relayé par Nginx vers Alloy. Les Web Vitals sont mesurées depuis le début du chargement
 * (entrées de performance mises en tampon), même si Faro démarre à l'événement "init".
 */
(function () {
  if (!window.rcmail || !window.GrafanaFaroWebSdk) {
    return;
  }

  rcmail.addEventListener('init', function () {
    var cfg = rcmail.env.faro;
    var sdk = window.GrafanaFaroWebSdk;

    if (!cfg || (sdk.faro && sdk.faro.api)) {
      return;
    }

    try {
      sdk.initializeFaro({
        url: cfg.url,
        app: { name: 'webmail', version: cfg.version, environment: cfg.environment },
        // Pas de capture de la console : elle peut contenir des fragments d'e-mails
        instrumentations: sdk.getWebInstrumentations({ captureConsole: false }),
        sessionTracking: { enabled: true, persistent: false }
      });

      sdk.faro.api.setView({ name: (rcmail.env.task || 'login') + '/' + (rcmail.env.action || 'index') });
    } catch (e) {
      // La supervision ne doit jamais casser le webmail
    }
  });
})();
