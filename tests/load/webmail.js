// Tests de charge du webmail (bloc 7, scénario S3). Un fichier, plusieurs profils de charge :
//
//   k6 run -e SCENARIO=smoke  -e K6_PASSWORD=... tests/load/webmail.js   # 1 utilisateur, 30 s (CI)
//   k6 run -e SCENARIO=load   ...   # charge nominale : 20 utilisateurs, 5 min de palier
//   k6 run -e SCENARIO=stress ...   # montée par paliers jusqu'à 80 utilisateurs
//   k6 run -e SCENARIO=spike  ...   # pic soudain de 5 à 80 utilisateurs
//   k6 run -e SCENARIO=soak   ...   # endurance : 10 utilisateurs, 30 min (DURATION pour changer)
//
// Chaque utilisateur virtuel suit le parcours d'un vrai utilisateur : connexion, boîte de réception,
// lecture d'un message, note, et un envoi d'e-mail une itération sur cinq.
// Les seuils (thresholds) font échouer k6 (code 99) : c'est le critère d'acceptation du test.
import { group, sleep } from 'k6';
import { login, listInbox, openMessage, saveNote, sendMail, logout, requirePassword } from './lib/webmail.js';

const SCENARIO = __ENV.SCENARIO || 'smoke';

const profiles = {
  smoke: { executor: 'constant-vus', vus: 1, duration: __ENV.DURATION || '30s' },
  load: {
    executor: 'ramping-vus', startVUs: 0,
    stages: [{ duration: '1m', target: 20 }, { duration: __ENV.DURATION || '5m', target: 20 }, { duration: '30s', target: 0 }],
  },
  stress: {
    executor: 'ramping-vus', startVUs: 0,
    stages: [
      { duration: '1m', target: 20 }, { duration: '2m', target: 20 },
      { duration: '1m', target: 50 }, { duration: '2m', target: 50 },
      { duration: '1m', target: 80 }, { duration: '2m', target: 80 },
      { duration: '1m', target: 0 },
    ],
  },
  spike: {
    executor: 'ramping-vus', startVUs: 5,
    stages: [{ duration: '1m', target: 5 }, { duration: '10s', target: 80 }, { duration: '1m', target: 80 },
             { duration: '10s', target: 5 }, { duration: '1m', target: 5 }],
  },
  soak: { executor: 'constant-vus', vus: 10, duration: __ENV.DURATION || '30m' },
};

// Seuils : stricts pour smoke/load (service nominal), relâchés pour stress/spike (on cherche la limite)
const nominal = SCENARIO === 'smoke' || SCENARIO === 'load' || SCENARIO === 'soak';
// P95_MAX (ms) remplace le seuil de latence globale : 800 après un déploiement (SLO de latence,
// scripts/deploy/deploy.sh), contre 1500 en CI où le runner partagé est plus lent que la VM.
const p95Max = Number(__ENV.P95_MAX) || (nominal ? 1500 : 5000);
export const options = {
  scenarios: { [SCENARIO]: profiles[SCENARIO] },
  insecureSkipTLSVerify: true, // CA du laboratoire
  thresholds: {
    http_req_failed: [nominal ? 'rate<0.01' : 'rate<0.10'],
    checks: [nominal ? 'rate>0.99' : 'rate>0.90'],
    http_req_duration: [`p(95)<${p95Max}`],
    'http_req_duration{name:connexion}': [nominal ? 'p(95)<2000' : 'p(95)<8000'],
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
  tags: { testid: __ENV.TESTID || `${SCENARIO}-${new Date().toISOString().slice(0, 16)}`, scenario: SCENARIO },
};

const PASSWORD = requirePassword();

export default function () {
  const session = group('connexion', () => login('k6', PASSWORD));
  if (!session) {
    sleep(1);
    return;
  }
  group('consultation', () => {
    const uids = listInbox(session);
    sleep(1);
    if (uids.length > 0) {
      const uid = uids[Math.floor(Math.random() * uids.length)];
      openMessage(session, uid);
      sleep(1);
      saveNote(session, uid, `Note k6 ${__VU}-${__ITER}`);
    }
  });
  if (__ITER % 5 === 0) {
    // Le compte k6 s'écrit à lui-même : la boîte de réception se remplit pour les lectures suivantes
    group('envoi', () => sendMail(session, 'k6', `k6 ${SCENARIO} ${__VU}-${__ITER}`));
  }
  sleep(1);
  logout(session);
  sleep(Math.random() * 2);
}
