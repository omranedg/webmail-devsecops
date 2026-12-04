// Parcours Roundcube pour k6 : connexion (jeton CSRF), boîte de réception, lecture, note, envoi.
// Mêmes requêtes que scripts/smoke-webmail.sh, réparties en fonctions réutilisables par scénario.
import http from 'k6/http';
import { check, fail } from 'k6';

export const BASE = __ENV.BASE_URL || 'https://webmail.lab.local';
const DOMAIN = __ENV.MAIL_DOMAIN || 'lab.local';

// Jeton CSRF exposé par Roundcube dans rcmail.env de chaque page
function token(body) {
  const m = /"request_token":"([^"]+)"/.exec(body || '');
  return m ? m[1] : null;
}

// Requête AJAX authentifiée par l'en-tête X-Roundcube-Request
function ajax(session, name) {
  return { headers: { 'X-Roundcube-Request': session.token }, tags: { name } };
}

export function login(user, password) {
  let res = http.get(`${BASE}/`, { tags: { name: 'page de connexion' } });
  const loginToken = token(res.body);
  if (!check(res, { 'page de connexion servie': (r) => r.status === 200 && loginToken !== null })) {
    return null;
  }

  res = http.post(`${BASE}/?_task=login`, {
    _token: loginToken, _task: 'login', _action: 'login', _timezone: 'Europe/Paris', _url: '',
    _user: `${user}@${DOMAIN}`, _pass: password,
  }, { redirects: 0, tags: { name: 'connexion' } });
  if (!check(res, { 'connexion acceptée (302)': (r) => r.status === 302 })) {
    return null;
  }

  res = http.get(`${BASE}/?_task=mail&_mbox=INBOX`, { tags: { name: 'boîte de réception' } });
  const sessionToken = token(res.body);
  check(res, { 'boîte de réception affichée': (r) => r.status === 200 && sessionToken !== null });
  return sessionToken ? { user, token: sessionToken } : null;
}

export function listInbox(session) {
  const res = http.get(`${BASE}/?_task=mail&_action=list&_mbox=INBOX&_page=1&_remote=1`, ajax(session, 'liste des messages'));
  check(res, { 'liste des messages (200)': (r) => r.status === 200 });
  const uids = [];
  const re = /add_message_row\(\\?"?(\d+)/g;
  let m;
  while ((m = re.exec(res.body || '')) !== null) uids.push(m[1]);
  return uids;
}

export function openMessage(session, uid) {
  const res = http.get(`${BASE}/?_task=mail&_action=show&_mbox=INBOX&_uid=${uid}`, { tags: { name: 'lecture d\'un message' } });
  check(res, { 'message affiché avec son bloc de note': (r) => r.status === 200 && r.body.includes('mail-notes-text') });
}

export function saveNote(session, uid, text) {
  const res = http.post(`${BASE}/?_task=mail&_action=plugin.mail_notes.save`,
    { _remote: '1', _uid: String(uid), _mbox: 'INBOX', _note: text }, ajax(session, 'enregistrement d\'une note'));
  check(res, { 'note enregistrée': (r) => r.status === 200 && /mail_notes\.saved|confirmation/.test(r.body) });
}

export function sendMail(session, to, subject) {
  let res = http.get(`${BASE}/?_task=mail&_action=compose`, { tags: { name: 'rédaction' } });
  const id = (/_id=([A-Za-z0-9]+)/.exec(res.url) || [])[1];
  const identity = (/name="_from"[^>]*>\s*<option value="(\d+)"/.exec((res.body || '').replace(/\n/g, '')) || [])[1];
  const composeToken = token(res.body);
  if (!check(res, { 'formulaire de rédaction': () => id && identity && composeToken })) {
    return;
  }
  res = http.post(`${BASE}/?_task=mail&_framed=1`, {
    _token: composeToken, _task: 'mail', _action: 'send', _id: id, _from: identity,
    _to: `${to}@${DOMAIN}`, _subject: subject, _is_html: '0', _message: `Message de test k6 (${subject}).`,
  }, { tags: { name: 'envoi' } });
  check(res, { 'e-mail envoyé': (r) => r.status === 200 && r.body.includes('sent_successfully') });
}

export function logout(session) {
  http.get(`${BASE}/?_task=logout&_token=${session.token}`, { redirects: 0, tags: { name: 'déconnexion' } });
}

export function requirePassword() {
  const password = __ENV.K6_PASSWORD;
  if (!password) fail('K6_PASSWORD manquant (deploy/secrets/mail_k6_password.txt)');
  return password;
}
