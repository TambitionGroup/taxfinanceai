// Registration without a CPA (OD-170; R-019 to R-022, R-215, R-216) and the terms of the platform. The page is reached only from a sign-in while the
// administrator has registration switched on; without that a visitor sees one page that says so, and nothing is stored. The text of the terms is
// entered by the administrator; no legal text stands in the program. K3 decides (tfai_web_register).
import { escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, field, get, hidden } from './invoice_view.js';

const CODES = {
  'E-REGISTER-CLOSED': 'Registration is not open at present. Nothing about you was stored.', 'E-REGISTER-LIMIT': 'No further registration is possible today. Please come back tomorrow. Nothing about you was stored.',
  'E-REGISTER-ENDED': 'This registration has expired. Please sign in again.', 'E-REGISTER-TERMS': 'The terms have changed. Please read the present version and accept it.',
  'E-INPUT-TEXT': 'Please enter your name, from 2 to 120 characters.', 'E-INPUT-PRIVATE': 'A social insurance number does not belong here.', 'E-INPUT': 'Please accept the terms to go on.', 'E-PERSON-GMAIL-TAKEN': 'This address is in use already. If your CPA added you, sign in with exactly that address.',
  'E-SELF-BOUND': 'This e-mail address was registered with another Google account.', 'E-MAINTENANCE': 'TaxFinanceAI is being updated. Try again later.',
};
export const SIGNUP_CODES = new Set(['E-REGISTER-CLOSED', 'E-REGISTER-LIMIT', 'E-REGISTER-ENDED', 'E-SELF-BOUND']);
export const signupLabels = () => Object.values(CODES);
export const signupRefusal = (r) => CODES[r?.code] ?? `Not done: ${unknown(r?.code)}.`;
// the text as it was entered: empty lines make paragraphs, and a line that begins with # is a heading. It is never taken as HTML
const written = (body) => String(body).split(/\r?\n\s*\r?\n/).map((p) => p.trim()).filter(Boolean).map((p) => (/^#+\s/.test(p) && !p.includes('\n') ? `<h3>${e(p.replace(/^#+\s*/, ''))}</h3>` : `<p>${e(p).replace(/\r?\n/g, '<br>')}</p>`)).join('');
export const termsHtml = (t) => (t ? `<p><span>Version</span> ${e(t.version)} · ${e(when(t.published_at))}</p><article class="terms" translate="no">${written(t.body)}</article>` : '<p>No terms are published.</p>');

export const signupHtml = (r, csrf) => `<p><span>You are signed in with this address:</span> ${data(r.gmail)}</p><p>With an account of your own you keep the books of your companies yourself: you upload the documents, and the system reads and checks them. Your files are stored by the platform; nobody reads your mailbox or your Google Drive.</p>`
  + `<form method="post" action="/app/register">${hidden('csrf', csrf)}${hidden('terms_version', r.terms.version)}<div class="fields">${field('Your name', (id) => `<input type="text" id="${id}" name="name" minlength="2" maxlength="120" required autocomplete="name">`)}</div>`
  + `<section class="panel"><h2>Terms and privacy</h2>${termsHtml(r.terms)}</section><p><label><input type="checkbox" name="accept" value="yes" required> <span>I have read the terms and accept them</span></label></p><p><button>${icon('yes')}Create my account</button></p></form>`;
export const signupInput = (form) => (get(form, 'accept') === 'yes' ? { name: get(form, 'name'), terms_version: get(form, 'terms_version') } : null);
