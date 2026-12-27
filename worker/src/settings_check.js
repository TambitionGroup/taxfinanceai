// The checks of the whole Settings form (OD-078, UL-013 to UL-017, UL-035): every field at once, with the message at
// its field. makeSettingsCheck is self-contained: the page (web.js, /app/assets/settings.js) and the Worker run the
// same code on the same rule file. It mirrors the presence and cross-field rules of K3 tfai_settings_check and
// tfai_settings_create, so that the user sees all of them at the field; K3 stays the authority and checks again.
//
// Input: the form's values by path ("profile/F-010", "fiscal/periods/0/F-052", "accounts/<id>/F-060"; the empty rows
// "add a period" and "add an account" are fiscal/periods/new and accounts/new). Output, by path: kind and text.
//   ok     the value is accepted           bad    the value must be corrected before saving
//   later  empty; saving is possible and the field stays listed as missing
//   none   empty and not needed            off    not asked for, because of another answer
import { FIELD_RULES } from './field_rules.js';
import { makeFieldCheck } from './field_check.js';

export function makeSettingsCheck(FC) {
  const PROFILE = ['F-010', 'F-012', 'F-013', 'F-015', 'F-016', 'F-017', 'F-018', 'F-019', 'F-020', 'F-021', 'F-023',
    'F-024', 'F-025', 'F-026', 'F-027'];
  const TAX = ['F-030', 'F-032', 'F-035', 'F-036', 'F-041', 'F-043'];
  const FISCAL = ['F-050', 'F-051', 'F-055'];
  const LEDGER = ['F-090', 'F-096', 'F-097', 'F-098'];
  const PERIOD = ['F-052', 'F-053', 'F-054', 'F-056'];
  const ACCOUNT = ['F-060', 'F-061', 'F-062', 'F-063', 'F-064', 'F-065', 'F-066', 'F-067'];
  const IDENTIFYING = ['F-060', 'F-061', 'F-062', 'F-063', 'F-064'];
  const PROGRAM = { 'F-014': 'RC', 'F-037': 'RT', 'F-042': 'RP' };
  const DAY = 86400000;
  const days = (iso) => Date.parse(`${iso}T00:00:00Z`) / DAY;
  const isoOf = (n) => new Date(n * DAY).toISOString().slice(0, 10);
  const ruleOf = (path) => path.slice(path.lastIndexOf('/') + 1);

  // The form the user means, without changing what it says: spaces, capitals, currency signs, a whole program account
  function tidy(id, raw, bn) {
    const s = FC.rule(id);
    if (!s) return raw;
    if (s.type === 'text') return raw.replace(/[ \t]+/g, ' ').trim();
    const v = raw.trim();
    if (s.type === 'amount') return v.replace(/^(-?)\$/, '$1').replace(/[, ]/g, '').replace(/^\+/, '');
    if (s.type === 'int') return v.replace(/^0+(?=[0-9])/, '');
    if (id === 'F-012') return v.toUpperCase();
    if (id === 'F-013' || id === 'F-064') return v.replace(/[ -]/g, '');
    if (id === 'F-020') {
      const p = v.toUpperCase().replace(/[ -]/g, '');
      return p.length === 6 ? `${p.slice(0, 3)} ${p.slice(3)}` : v.toUpperCase();
    }
    if (id === 'F-022') return v.replace(/[^0-9]/g, '').replace(/^1(?=[0-9]{10}$)/, '');
    if (id === 'F-096') return v.toLowerCase();
    if (PROGRAM[id]) {
      const p = v.toUpperCase().replace(/[ -]/g, '');
      const whole = p.match(/^([0-9]{9})([A-Z]{2}[0-9]{4})$/);
      return whole && whole[1] === bn && whole[2].startsWith(PROGRAM[id]) ? whole[2] : p;
    }
    return v;
  }

  // What is wrong with one value, in words; the rule's own message where nothing more exact can be said
  function wrong(id, v, bn) {
    const digits = (n) => {
      const have = (v.match(/[0-9]/g) ?? []).length;
      if (/[^0-9]/.test(v)) return 'Digits only.';
      return have < n ? `${have} of ${n} digits. ${n - have === 1 ? 'One digit is' : `${n - have} digits are`} missing.`
        : `${have} digits. ${have - n === 1 ? 'One digit is' : `${have - n} digits are`} too many.`;
    };
    if (id === 'F-013') return digits(9);
    if (id === 'F-022' && v.length !== 10) return digits(10);
    if (id === 'F-064') return v.length > 4 && !/[^0-9]/.test(v) ? 'Only the last 4 digits, never the full number.' : digits(4);
    if (PROGRAM[id]) {
      const whole = v.match(/^([0-9]{9})([A-Z]{2})[0-9]{4}$/);
      if (whole && whole[2] === PROGRAM[id]) {
        return bn ? 'The nine digits differ from the business number of this company.'
          : 'Enter the nine digits as the business number first.';
      }
      return `${PROGRAM[id]} and 4 digits, for example ${PROGRAM[id]}0001.`;
    }
    const s = FC.rule(id);
    if (s.type === 'date') {
      if (!FC.isoDate(v)) return 'A date as year-month-day, for example 2026-05-31.';
      return 'This date is in the future.';
    }
    if (id === 'F-034') return 'More than zero and at most 500000.00.';
    if (id === 'F-055') return 'The year in which a fiscal year of the list below begins, for example 2026.';
    return s.message;
  }

  return function check(values, opts = {}) {
    const raw = (p) => String(values[p] ?? '');
    const bn = raw('profile/F-013').replace(/[ -]/g, '');
    const clean = {};
    const state = {};
    const periods = new Set();
    const accounts = new Set();
    const paths = Object.keys(values).filter((p) => FC.rule(ruleOf(p)));
    for (const p of paths) {
      const parts = p.split('/');
      if (parts[1] === 'periods') periods.add(parts[2]);
      if (parts[0] === 'accounts') accounts.add(parts[1]);
      const id = ruleOf(p);
      const v = tidy(id, raw(p), bn);
      clean[p] = v;
      if (v === '') {
        state[p] = ['none', ''];
        continue;
      }
      const typed = FC.rule(id).type === 'bool' ? (v === 'true' ? true : v === 'false' ? false : null) : v;
      state[p] = FC.valid(id, typed) ? ['ok', ''] : ['bad', wrong(id, v, bn)];
    }
    const has = (p) => (clean[p] ?? '') !== '';
    const good = (p) => state[p]?.[0] === 'ok';
    const bad = (p, text) => { if (state[p]?.[0] !== 'bad') state[p] = ['bad', text]; };
    const need = (p) => { if (!has(p)) state[p] = ['later', '']; };
    // a field another answer makes unnecessary: empty it is off; with a value it is refused
    const off = (p, text) => { state[p] = has(p) ? ['bad', text] : ['off', '']; };
    const yes = (p) => (good(p) ? clean[p] === 'true' : undefined);

    PROFILE.forEach((f) => need(`profile/${f}`));
    TAX.forEach((f) => need(`tax/${f}`));
    FISCAL.forEach((f) => need(`fiscal/${f}`));
    LEDGER.forEach((f) => need(`ledger/${f}`));

    // S02
    if (has('profile/F-013')) need('profile/F-014');
    for (const p of ['profile/F-014', 'tax/F-037', 'tax/F-042']) {
      if (good(p) && !has('profile/F-013')) bad(p, 'Enter the business number of this company first.');
    }
    const letters = FC.rule('F-020').first_letter;
    if (good('profile/F-019') && good('profile/F-020')
        && !(letters[clean['profile/F-020'][0]] ?? []).includes(clean['profile/F-019'])) {
      const of = (letters[clean['profile/F-020'][0]] ?? []).join(' or ');
      bad('profile/F-019', `The postal code belongs to ${of}. Correct one of the two.`);
    }
    // S03
    const ccpc = yes('tax/F-030');
    for (const f of ['F-031', 'F-033', 'F-034']) {
      if (ccpc === false) off(`tax/${f}`, 'Only for a CCPC. Empty this field, or answer Yes to CCPC.');
      else if (ccpc) need(`tax/${f}`);
    }
    if (ccpc === false && clean['tax/F-035'] === 'QUARTERLY') bad('tax/F-035', FC.rule('F-035').message);
    const gst = yes('tax/F-036');
    for (const f of ['F-037', 'F-038', 'F-039']) {
      if (gst === false) off(`tax/${f}`, 'Only for a GST/HST registrant. Empty this field, or answer Yes to GST/HST.');
      else if (gst) need(`tax/${f}`);
    }
    if (gst !== false && clean['tax/F-039'] === 'ANNUAL') need('tax/F-040');
    else off('tax/F-040', 'Only for an annual GST/HST filer. Empty this field.');
    const payroll = yes('tax/F-041');
    if (payroll === false) off('tax/F-042', 'Only with an active payroll account. Empty this field, or answer Yes.');
    else if (payroll) need('tax/F-042');
    const inc = good('profile/F-016') ? clean['profile/F-016'] : null;
    if (inc && good('tax/F-038') && clean['tax/F-038'] < inc) {
      bad('tax/F-038', `Before the incorporation date (${inc}).`);
    }
    // S04
    const month = good('fiscal/F-050') ? Number(clean['fiscal/F-050']) : null;
    const day = good('fiscal/F-051') ? Number(clean['fiscal/F-051']) : null;
    const last = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    if (month && day && day > last[month - 1]) bad('fiscal/F-051', `This month has ${last[month - 1]} days at most.`);
    const yearEnd = (start) => {
      for (const y of [0, 1]) {
        const year = Number(start.slice(0, 4)) + y;
        const end = Math.min(day, new Date(Date.UTC(year, month, 0)).getUTCDate());
        const iso = `${year}-${String(month).padStart(2, '0')}-${String(end).padStart(2, '0')}`;
        if (iso >= start) return iso;
      }
      return null;
    };
    const rows = [];
    for (const k of periods) {
      const at = (f) => `fiscal/periods/${k}/${f}`;
      const filled = PERIOD.filter((f) => has(at(f)));
      if (!filled.length) continue;  // an empty row adds nothing
      for (const f of PERIOD) if (!has(at(f))) state[at(f)] = ['bad', 'A period needs all four fields.'];
      rows.push({ at, start: good(at('F-052')) ? clean[at('F-052')] : null, end: good(at('F-053')) ? clean[at('F-053')] : null });
    }
    rows.sort((a, b) => ((a.start ?? '9999') < (b.start ?? '9999') ? -1 : 1));
    let prev = null;
    rows.forEach((r, i) => {
      if (!r.start || !r.end) return;
      const n = days(r.end) - days(r.start) + 1;
      if (r.end <= r.start) bad(r.at('F-053'), 'The end must be after the start.');
      else if (n > 371) bad(r.at('F-053'), `${n} days. A fiscal period has at most 371 days (53 weeks).`);
      if (prev && r.start <= prev.end) bad(r.at('F-052'), `Overlaps the period that ends ${prev.end}.`);
      else if (prev && clean[r.at('F-054')] === 'REGULAR' && days(r.start) !== days(prev.end) + 1) {
        bad(r.at('F-052'), `A regular period starts the day after the previous one: ${isoOf(days(prev.end) + 1)}.`);
      }
      if (i === rows.length - 1 && clean[r.at('F-056')] === 'OPEN' && ['REGULAR', 'SHORT'].includes(clean[r.at('F-054')])
          && month && day && state['fiscal/F-051'][0] === 'ok' && r.end !== yearEnd(r.start)) {
        bad(r.at('F-053'), `The fiscal year end above gives ${yearEnd(r.start)}.`);
      }
      if (state[r.at('F-053')][0] === 'ok') state[r.at('F-053')] = ['ok', `The period has ${n} days.`];
      prev = r;
    });
    const first = rows.find((r) => r.start);
    if (inc && first && inc > first.start) bad('profile/F-016', `After the start of the first fiscal period (${first.start}).`);
    if (!rows.length) state['fiscal/periods'] = ['later', ''];
    // the year in which a fiscal year begins; the year of its end, as earlier versions stored it, stays valid
    if (good('fiscal/F-055') && !rows.some((r) => [r.start, r.end].some((d) => d && d.slice(0, 4) === clean['fiscal/F-055']))) {
      const years = rows.filter((r) => r.start).map((r) => r.start.slice(0, 4));
      bad('fiscal/F-055', years.length ? `No fiscal year below begins in this year. They begin in ${years.join(', ')}.`
        : 'No fiscal year below begins in this year.');
    }
    // S05
    const names = {};
    const known = new Set(opts.known ?? []);  // the accounts of the accepted settings
    for (const k of accounts) {
      const at = (f) => `accounts/${k}/${f}`;
      if (!ACCOUNT.some((f) => has(at(f)))) {
        if (k !== 'new') ACCOUNT.forEach((f) => need(at(f)));
        continue;
      }
      ACCOUNT.forEach((f) => need(at(f)));
      if (!known.has(k)) {
        for (const f of IDENTIFYING) {
          if (!has(at(f))) state[at(f)] = ['bad', f === 'F-060' ? 'Give this account a short name.' : 'Needed for a new account.'];
        }
      }
      const alias = (clean[at('F-060')] ?? '').toLowerCase();
      if (good(at('F-060'))) {
        if (/[0-9]{8,}/.test(alias.replace(/[ -]/g, ''))) bad(at('F-060'), 'Never write an account number in the name.');
        else if (names[alias]) bad(at('F-060'), `Another account already has this name${names[alias]}. Choose a different one.`);
        else names[alias] = has(at('F-064')) ? ` (last 4 digits ${clean[at('F-064')]})` : '';
      }
    }
    const entries = Object.entries(state);
    return { clean, state, bad: entries.filter(([, s]) => s[0] === 'bad').map(([p]) => p),
      later: entries.filter(([, s]) => s[0] === 'later').map(([p]) => p) };
  };
}

export const settingsCheck = makeSettingsCheck(makeFieldCheck(FIELD_RULES));
