// Step 7 (OD-206; R-287): the owner's own Outlook mailbox, seen from the Worker, for reading only. The permission is Mail.Read: with it no message can
// be sent, moved, marked or deleted. The database says which company has which folder and which message is asked for (tfai_agent_outlook); it hands
// the encrypted permission to this file only, and the automation agent receives what Microsoft answers, never the permission. No address, token or text of
// a message is in a log, and none is kept here.
//
// Secrets (app.js takes them out of the environment of every other handler): MS_CLIENT_ID and MS_CLIENT_SECRET of the free registration of this
// installation at Microsoft, MS_SECRET_ENDS, the last day of that secret (YYYY-MM-DD). The key that encrypts is STORE_KEY (seal.js).
import { Buffer } from 'node:buffer';
import { b64url, fromB64url, randomToken, sha256Hex } from './util.js';
import { hasStoreKey, openText, sealText, storeKeyMark } from './seal.js';

export const OUTLOOK_SECRETS = ['MS_CLIENT_ID', 'MS_CLIENT_SECRET', 'MS_SECRET_ENDS'];
export const MS_LOGIN = 'https://login.microsoftonline.com';
export const GRAPH_ORIGIN = 'https://graph.microsoft.com';
export const OUTLOOK_SCOPE = 'https://graph.microsoft.com/Mail.Read';
const AUTHORIZE = `${MS_LOGIN}/common/oauth2/v2.0/authorize`;
const TOKEN = `${MS_LOGIN}/common/oauth2/v2.0/token`;
const API = `${GRAPH_ORIGIN}/v1.0/me`;
const SCOPES = `openid email offline_access ${OUTLOOK_SCOPE}`;
const CALLBACK = '/app/outlook/callback';
// The calls of Graph that this program knows, all of them reading (OD-207): the folders of the mailbox, the messages of one folder, one message, its
// attachments and the bytes of one. An address that Microsoft gives for the next page of a list must have one of these forms as well.
const ONE = "(?:/[^/]+|\\((?:'|%27)[^/]+(?:'|%27)\\))";
const READS = new RegExp(`^/v1\\.0/(?:me|users${ONE})/(?:mailFolders(?:${ONE}/(?:childFolders|messages))?|messages${ONE}(?:/attachments(?:${ONE}/\\$value)?)?)$`);
const GUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const CODE = /^E-MAIL-[A-Z-]{1,40}$/;
const STEP = 'SELECT tfai_bk.mail_step($1::jsonb, $2, $3::jsonb) AS r';
export const OUTLOOK_TIMEOUT_MS = 45_000;
export const OUTLOOK_PAGES = 8;      // of 250 messages: more than 2,000 in one folder are not looked through
const WAITS = [500, 2_000];          // a busy service is asked again twice
const tokens = new Map();            // the short-lived access of this isolate: id of the connection -> { access, until }

const mailError = (code) => Object.assign(new Error(code), { code });
const sleep = (ms) => new Promise((done) => { setTimeout(done, ms); });
const value = (env, k) => String(env?.[k] ?? '').trim();
const bound = (account) => `outlook:${account}`;

export const outlookReady = (env) => GUID.test(value(env, 'MS_CLIENT_ID')) && value(env, 'MS_CLIENT_SECRET') !== '' && hasStoreKey(env);
// the last day of the secret, or '' when none was entered
export const outlookEnds = (env) => (/^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$/.test(value(env, 'MS_SECRET_ENDS')) ? value(env, 'MS_SECRET_ENDS') : '');
// what the page of the settings shows of the address
export const maskedAddress = (address) => {
  const [, name, host] = /^([^@]+)@([^@]+)$/.exec(address) ?? [];
  return host ? `${name.slice(0, 2)}…@${host}`.slice(0, 200) : 'Outlook';
};

const askToken = (env, fetchImpl, fields) => fetchImpl(TOKEN, { method: 'POST', redirect: 'manual', headers: { 'content-type': 'application/x-www-form-urlencoded' },
  body: new URLSearchParams({ client_id: value(env, 'MS_CLIENT_ID'), client_secret: value(env, 'MS_CLIENT_SECRET'), ...fields }).toString() });
// the secret of the registration has expired or is wrong: the permission of the owner is still good
const secretFault = (t) => ['invalid_client', 'unauthorized_client'].includes(t?.error);
// Microsoft gives a program every permission that the person has granted to its registration, asked for or not. While other programs share the registration
// (OD-207), an access that could change or send mail is therefore possible: it is not used and not kept
const grants = (t) => String(t?.scope ?? '').toLowerCase().split(/\s+/).filter(Boolean).map((s) => s.replace(`${GRAPH_ORIGIN}/`, ''));
const tooWide = (t) => grants(t).some((s) => /^(https:\/\/outlook\.office|mail|ews|imap|pop|smtp)/.test(s) && !/^mail\w*\.read(basic)?(\.shared)?$/.test(s));

// ------------------------------------------------------------------------------------------ the sign-in of the owner
export async function outlookConsent(env, origin, state) {
  const verifier = randomToken(32);
  const nonce = randomToken(16);
  const u = new URL(AUTHORIZE);
  u.search = new URLSearchParams({ client_id: value(env, 'MS_CLIENT_ID'), redirect_uri: `${origin}${CALLBACK}`, response_type: 'code', response_mode: 'query', scope: SCOPES, state,
    code_challenge: b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))), code_challenge_method: 'S256', nonce, prompt: 'select_account' }).toString();
  return { url: u.toString(), verifier, nonce };
}

// The answer of Microsoft -> { sealed, key_mark, account_sha256, account } for the database, or { error }. The id_token comes from the token endpoint over TLS.
export async function outlookGrant(env, origin, code, { verifier, nonce }, fetchImpl, now = Date.now()) {
  if (!outlookReady(env)) return { error: 'E-MAIL-SETUP' };
  if (!code) return { error: 'E-MAIL-DENIED' };
  let t;
  try {
    const res = await askToken(env, fetchImpl, { code, redirect_uri: `${origin}${CALLBACK}`, grant_type: 'authorization_code', code_verifier: verifier, scope: SCOPES });
    t = await res.json().catch(() => ({}));
    if (!res.ok) return { error: secretFault(t) ? 'E-MAIL-SECRET' : 'E-MAIL-DENIED' };
  } catch {
    return { error: 'E-MAIL-BUSY' };
  }
  let c;
  try {
    c = JSON.parse(new TextDecoder().decode(fromB64url(String(t.id_token).split('.')[1])));
  } catch {
    return { error: 'E-MAIL-DENIED' };
  }
  if (c.nonce !== nonce || String(c.aud).toLowerCase() !== value(env, 'MS_CLIENT_ID').toLowerCase() || !GUID.test(c.tid ?? '') || c.iss !== `${MS_LOGIN}/${c.tid}/v2.0`
      || !(c.exp * 1000 > now) || typeof c.sub !== 'string' || !c.sub) return { error: 'E-MAIL-DENIED' };
  if (!grants(t).includes('mail.read') || !t.refresh_token) return { error: 'E-MAIL-SCOPE' };
  if (tooWide(t)) return { error: 'E-MAIL-WIDE' };
  const address = String(c.email ?? c.preferred_username ?? '').trim().toLowerCase();
  const account_sha256 = await sha256Hex(`${c.tid}:${c.sub}`);
  const kept = await sealText(env, bound(account_sha256), JSON.stringify({ refresh: t.refresh_token, address }));
  return kept ? { ...kept, account_sha256, account: maskedAddress(address) } : { error: 'E-MAIL-SETUP' };
}

// ------------------------------------------------------------------------------------------ reading for the automation agent
const same = (a, b) => String(a ?? '').trim().replace(/\s+/g, ' ').toLowerCase() === String(b ?? '').trim().replace(/\s+/g, ' ').toLowerCase();
const addressOf = (x) => String(x?.emailAddress?.address ?? '').trim();
const personOf = (x) => {
  const address = addressOf(x);
  const name = String(x?.emailAddress?.name ?? '').replace(/[<>"\u0000-\u001f\u007f]+/g, ' ').trim();
  return !address ? name || 'Unknown sender' : name && !same(name, address) ? `${name} <${address}>` : `<${address}>`;
};
const headOf = (m) => ({ received_at: m.receivedDateTime, sender: personOf(m.from ?? m.sender).slice(0, 500), subject: String(m.subject ?? '').slice(0, 500) });
const text64 = (s) => Buffer.from(String(s), 'utf8').toString('base64url');

// deps: { query (the tfai_backup login), binding, env (with the secrets), fetchImpl, wait }
// -> answer(o), o: result.outlook of agent_mail; its value is a Response for the agent
export function outlookMail({ query, binding, env, fetchImpl, wait = sleep }) {
  const step = (name, p) => query(STEP, [JSON.stringify(binding), name, JSON.stringify(p)]);
  const reply = (body, status) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });

  async function open(o) {
    const text = await openText(env, bound(o.account), o.sealed);
    if (!text) {
      if (hasStoreKey(env) && await storeKeyMark(env) !== o.key_mark) await step('ENDED', { id: o.id, code: 'E-MAIL-KEY' });
      throw mailError('E-MAIL-KEY');
    }
    const kept = JSON.parse(text);
    const token = async (again) => {
      const has = tokens.get(o.id);
      if (!again && has && has.until > Date.now()) return has.access;
      const res = await askToken(env, fetchImpl, { refresh_token: kept.refresh, grant_type: 'refresh_token', scope: SCOPES });
      const t = await res.json().catch(() => ({}));
      if (res.ok && t.access_token) {
        if (tooWide(t)) {
          tokens.delete(o.id);
          throw mailError('E-MAIL-WIDE');
        }
        if (!grants(t).includes('mail.read')) throw mailError('E-MAIL-ACCESS');
        tokens.set(o.id, { access: t.access_token, until: Date.now() + (Number(t.expires_in) || 600) * 1000 - 120_000 });
        // Microsoft gives a new permission at every use, good for another 90 days; it is kept twice a day
        if (o.renew && t.refresh_token) {
          const next = await sealText(env, bound(o.account), JSON.stringify({ ...kept, refresh: t.refresh_token }));
          await step('RENEWED', { id: o.id, ...next });
        }
        return t.access_token;
      }
      if (secretFault(t)) throw mailError('E-MAIL-SECRET');
      if (!['invalid_grant', 'interaction_required', 'consent_required', 'login_required'].includes(t.error)) throw mailError('E-MAIL-BUSY');
      tokens.delete(o.id);
      await step('ENDED', { id: o.id, code: 'E-MAIL-SIGNIN' });
      throw mailError('E-MAIL-SIGNIN');
    };
    const ask = async (url) => {
      const to = new URL(url);
      if (to.origin !== GRAPH_ORIGIN || !READS.test(to.pathname)) throw mailError('E-MAIL-BOX');
      let renewed = false;
      for (let n = 0; ; n += 1) {
        const ctl = new AbortController();
        const timer = setTimeout(() => ctl.abort(), OUTLOOK_TIMEOUT_MS);
        let res;
        try {
          res = await fetchImpl(url, { method: 'GET', redirect: 'manual', signal: ctl.signal, headers: { authorization: `Bearer ${await token(renewed && n > 0)}`, prefer: 'IdType="ImmutableId"' } });
        } catch (x) {
          if (CODE.test(x?.code ?? '')) throw x;
          if (n >= WAITS.length) throw mailError('E-MAIL-BUSY');
          await wait(WAITS[n]);
          continue;
        } finally {
          clearTimeout(timer);
        }
        if (res.ok) return res;
        await res.body?.cancel().catch(() => {});
        if (res.status === 401 && !renewed) {
          renewed = true;
          continue;
        }
        if (res.status === 404) throw mailError('E-MAIL-MOVED');
        if (res.status === 401 || res.status === 403) throw mailError('E-MAIL-ACCESS');
        if (res.status !== 429 && res.status < 500) throw mailError('E-MAIL-BOX');
        if (n >= WAITS.length) throw mailError('E-MAIL-BUSY');
        await wait(Math.min(5_000, (Number(res.headers.get('retry-after')) || 0) * 1000) || WAITS[n]);
      }
    };
    // the pages of a list; a next page is taken from Microsoft Graph only
    const list = async (url, pages) => {
      const out = [];
      for (let next = url, n = 0; next && n < pages; n += 1) {
        const x = await (await ask(next)).json();
        out.push(...(x.value ?? []));
        next = x['@odata.nextLink'];
      }
      return out;
    };
    return { ask, list, address: kept.address };
  }

  // the folder of the company: beside the Inbox or directly inside it. Two of the same name are read both
  async function folders(box, name) {
    const q = '?$select=id,displayName&$top=100';
    const all = [...await box.list(`${API}/mailFolders${q}`, 10), ...await box.list(`${API}/mailFolders/inbox/childFolders${q}`, 10)];
    const ids = [...new Set(all.filter((f) => same(f.displayName, name)).map((f) => f.id))];
    if (!ids.length) throw mailError('E-MAIL-LABEL');
    return ids;
  }

  const STEPS = {
    async LOOK(box, o) {
      const seen = new Map();
      for (const id of await folders(box, o.folder)) {
        const found = await box.list(`${API}/mailFolders/${encodeURIComponent(id)}/messages?$select=id,receivedDateTime,subject,from,sender,isDraft&$orderby=${encodeURIComponent('receivedDateTime desc')}&$top=250`, OUTLOOK_PAGES);
        for (const m of found) if (!m.isDraft && m.receivedDateTime) seen.set(m.id, { remote: m.id, ...headOf(m) });
      }
      return { messages: [...seen.values()] };
    },
    async OPEN(box, o) {
      const at = `${API}/messages/${encodeURIComponent(o.remote)}`;
      const m = await (await box.ask(`${at}?$select=id,receivedDateTime,subject,from,sender,toRecipients,ccRecipients,parentFolderId,isDraft,body`)).json();
      // the folder is asked of the message itself once more: one that was taken out of it is not opened further
      if (m.isDraft || !(await folders(box, o.folder)).includes(m.parentFolderId)) throw mailError('E-MAIL-MOVED');
      const to = [...(m.toRecipients ?? []), ...(m.ccRecipients ?? [])];
      const files = [];
      let skipped = 0;
      for (const a of await box.list(`${at}/attachments?$select=id,name,contentType,size,isInline`, 5)) {
        const kind = String(a['@odata.type'] ?? '');
        const name = String(a.name ?? '').trim() || 'attachment';
        const inline = a.isInline ? [{ name: 'Content-Disposition', value: 'inline' }] : [];
        if (/fileAttachment$/.test(kind)) files.push({ filename: name, mimeType: String(a.contentType ?? '').split(';')[0].trim().toLowerCase(), body: { size: Number(a.size) || 0, attachmentId: a.id }, headers: inline });
        else if (/itemAttachment$/.test(kind)) files.push({ filename: /\.eml$/i.test(name) ? name : `${name}.eml`, mimeType: 'message/rfc822', body: { size: Number(a.size) || 0, attachmentId: a.id }, headers: [] });
        else skipped += 1;  // a link to a file in a cloud store: its file is not in the message
      }
      const part = [{ body: { data: text64(m.body?.content ?? '') } }];
      const html = same(m.body?.contentType, 'html');
      return { message: { ...headOf(m), own: box.address !== '' && same(addressOf(m.from ?? m.sender), box.address) && !to.some((x) => same(addressOf(x), box.address)) }, skipped, parts: { files, html: html ? part : [], text: html ? [] : part } };
    },
  };

  return async function answer(o) {
    try {
      if (!outlookReady(env)) throw mailError('E-MAIL-SECRET');
      const box = await open(o);
      if (o.step === 'PART') {
        const res = await box.ask(`${API}/messages/${encodeURIComponent(o.remote)}/attachments/${encodeURIComponent(o.part)}/$value`);
        return new Response(res.body, { status: 200, headers: { 'content-type': 'application/octet-stream', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
      }
      return reply({ ok: true, result: await STEPS[o.step](box, o) }, 200);
    } catch (x) {
      const code = CODE.test(x?.code ?? '') ? x.code : 'E-MAIL-BOX';
      return reply({ ok: false, code: o.step === 'LOOK' && code === 'E-MAIL-MOVED' ? 'E-MAIL-ACCESS' : code }, 409);
    }
  };
}
