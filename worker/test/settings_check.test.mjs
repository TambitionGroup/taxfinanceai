// OD-078, UL-013 to UL-017, UL-035: the whole-form check of the Settings page (worker/src/settings_check.js) gives each
// message at its field, and the code the page loads gives the same answers as the Worker. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { settingsCheck as check } from '../src/settings_check.js';

const FILLED = { 'profile/F-013': '123456789', 'profile/F-014': 'RC0001', 'profile/F-016': '2025-06-10',
  'tax/F-030': 'true', 'tax/F-036': 'true', 'tax/F-037': 'RT0001', 'tax/F-041': 'false', 'tax/F-042': '',
  'fiscal/F-050': '5', 'fiscal/F-051': '31', 'fiscal/F-055': '2026',
  'fiscal/periods/0/F-052': '2025-06-10', 'fiscal/periods/0/F-053': '2026-05-31', 'fiscal/periods/0/F-054': 'SHORT',
  'fiscal/periods/0/F-056': 'FINALIZED' };
const at = (over, path) => check({ ...FILLED, ...over }).state[path];

test('a correct value is accepted, an empty one is listed as missing, one another answer rules out is off', () => {
  const r = check(FILLED);
  assert.deepEqual(r.bad, []);
  assert.deepEqual(r.state['fiscal/periods/0/F-053'], ['ok', 'The period has 356 days.']);
  assert.ok(r.later.includes('profile/F-010'));
  assert.equal(r.state['tax/F-042'][0], 'off');
});

test('a whole program account of this company is accepted and shortened; one of another company is refused', () => {
  const r = check({ ...FILLED, 'tax/F-037': '123456789 rt 0001' });
  assert.deepEqual([r.clean['tax/F-037'], r.state['tax/F-037'][0]], ['RT0001', 'ok']);
  assert.deepEqual(at({ 'tax/F-037': '987654321RT0001' }, 'tax/F-037'),
    ['bad', 'The nine digits differ from the business number of this company.']);
});

test('the message says what is wrong', () => {
  assert.deepEqual(at({ 'profile/F-013': '12345678' }, 'profile/F-013'), ['bad', '8 of 9 digits. One digit is missing.']);
  assert.match(at({ 'fiscal/periods/0/F-053': '2026-02-30' }, 'fiscal/periods/0/F-053')[1], /year-month-day/);
  assert.match(at({ 'fiscal/F-055': '2024' }, 'fiscal/F-055')[1], /They begin in 2025/);
  assert.deepEqual(['2025', '2026'].map((y) => at({ 'fiscal/F-055': y }, 'fiscal/F-055')[0]), ['ok', 'ok']);  // named by its beginning; a value stored by its end stays valid
  assert.match(at({ 'fiscal/F-050': '4' }, 'fiscal/F-051')[1], /30 days at most/);
});

test('two accounts with one name and a full account number are refused at their fields', () => {
  const acct = (k, name, last4) => ({ [`accounts/${k}/F-060`]: name, [`accounts/${k}/F-064`]: last4 });
  const r = check({ ...FILLED, ...acct('a', 'Chequing', '4321'), ...acct('b', 'chequing', '1234'), ...acct('c', 'Savings', '12345678') },
    { known: ['a', 'b', 'c'] });
  assert.match(r.state['accounts/b/F-060'][1], /already has this name \(last 4 digits 4321\)/);
  assert.match(r.state['accounts/c/F-064'][1], /Only the last 4 digits/);
});
