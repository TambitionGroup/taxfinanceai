// The answers of entry_list for a synthetic company, as banking/sql/post_run.sql gives them: for worker/test/entry.test.mjs and for the pages that a real browser opens
// (worker/test/step7_browser.mjs). Synthetic values only.
import { id } from './trade_world.mjs';
import { COMPUTERS, MAPLE, OFFICE, RENT } from './bill_world.mjs';

export { COMPUTERS, MAPLE, OFFICE, RENT };
export const BIRCH = 'Synthetic Birch & Co <b>';
export const CHEQUING = 'Synthetic chequing';
export const CARD = 'Synthetic card';
export const DOLLARS = 'Synthetic dollars';
export const SALES = 'Synthetic consulting income';
export const LOAN = 'Synthetic loan';
const zh = (a, b = a) => ({ 'zh-Hans': a, 'zh-Hant': b });
const OF = { [id(51)]: { name: OFFICE, names: zh('办公费', '辦公費') }, [id(52)]: { name: RENT }, [id(53)]: { name: COMPUTERS }, [id(56)]: { name: SALES }, [id(57)]: { name: LOAN }, [id(61)]: { name: CHEQUING }, [id(62)]: { name: DOLLARS }, [id(64)]: { name: CARD } };
export const account = (n) => ({ id: id(n), ...OF[id(n)] });
const lineOf = (n, debit, credit, more = {}) => ({ account: OF[id(n)].name, ...(OF[id(n)].names ? { names: OF[id(n)].names } : {}), ...(debit ? { debit } : {}), ...(credit ? { credit } : {}), ...more });
const BY = { by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' };

// ------------------------------------------------------------------------------------------------------ the list
export const LINE = { SHOP: id(401), KNOWN: id(402), CARD: id(403), TWICE: id(404), MARKED: id(405) };
export const BOOKING = { OUT: id(501), IN: id(502), MOVE: id(503), PRIVATE: id(504), JOURNAL: id(505), SPLIT: id(506), VOID: id(507) };
const ROWS = {
  SHOP: { no: 31, kind: 'CLARIFY', state: 'CLARIFY', day: '2026-07-08', says: 'SYNTHETIC SHOP 12 <b>', out: '100.00', accounts: [account(61)], line: LINE.SHOP, pick: `LINE:${LINE.SHOP}` },
  KNOWN: { no: 32, kind: 'CLARIFY', state: 'CLARIFY', day: '2026-07-07', says: 'SYNTHETIC HOSTING 07', out: '56.50', accounts: [account(61)], line: LINE.KNOWN, pick: `LINE:${LINE.KNOWN}`, proposal: { account: id(51), name: OFFICE, names: zh('办公费', '辦公費'), tax: '13', party: MAPLE, party_id: id(5), by: 'LAST' } },
  OUT: { no: 33, kind: 'COST', state: 'POSTED', day: '2026-07-06', says: 'Synthetic paper', party: MAPLE, tags: ['Synthetic project'], out: '113.00', accounts: [account(51)], paper: 'MISSING', number: 'T-0001', owner: { what: 'BOOKING', kind: 'OUT', id: BOOKING.OUT }, pick: `ID:${BOOKING.OUT}` },
  IN: { no: 34, kind: 'INCOME', state: 'POSTED', day: '2026-07-05', says: 'Synthetic desk rent', in: '1,250.00', accounts: [account(56)], paper: 'NONE', number: 'T-0002', owner: { what: 'BOOKING', kind: 'IN', id: BOOKING.IN }, pick: `ID:${BOOKING.IN}` },
  MOVE: { no: 35, kind: 'TRANSFER', state: 'POSTED', day: '2026-07-04', says: 'Synthetic card payment', amount: '500.00', moved: true, accounts: [account(61), account(64)], paper: 'NOT_NEEDED', number: 'T-0003', owner: { what: 'BOOKING', kind: 'MOVE', id: BOOKING.MOVE } },
  BILL: { no: 21, kind: 'BILL', state: 'POSTED', day: '2026-06-20', says: `${MAPLE} SM-1007`, party: MAPLE, amount: '339.00', accounts: [account(51), account(52)], paper: 'THERE', number: 'SM-1007', owner: { what: 'BILL', side: 'EXPENSE', kind: 'BILL', id: id(101) } },
  ABROAD: { no: 36, kind: 'PAYMENT', state: 'POSTED', day: '2026-06-19', says: 'Synthetic payment abroad', in: '137.00', foreign: '100.00', currency: 'USD', accounts: [account(62)], paper: 'NOT_NEEDED', owner: { what: 'PAYMENT', side: 'INCOME', kind: 'PAYMENT', id: id(80) } },
  VOID: { no: 37, kind: 'COST', state: 'VOID', day: '2026-06-18', says: 'Synthetic mistake', out: '15.00', accounts: [account(51)], number: 'T-0007', owner: { what: 'BOOKING', kind: 'OUT', id: BOOKING.VOID } },
};
export const rowOf = (kind, over = {}) => ({ ...BY, tags: [], ...ROWS[kind], ...over });
export const ALL = ['SHOP', 'KNOWN', 'OUT', 'IN', 'MOVE', 'BILL', 'ABROAD'];
const head = (view, over) => ({ ok: true, view, today: '2026-07-10', may: true, own_books: true, ...over });
export const listAnswer = (rows = ALL.map((k) => rowOf(k)), over = {}) => head('LIST', { state: 'ACTIVE', offset: 0, count: rows.length, all: rows.length, clarify: rows.filter((x) => x.state === 'CLARIFY').length, missing: rows.filter((x) => x.paper === 'MISSING').length, sums: { in: '1,387.00', out: '113.00' },
  accounts: [51, 52, 56, 61, 62, 64].map((n) => ({ ...account(n), group: n < 56 ? 'EXPENSE' : n === 56 ? 'INCOME' : 'ASSET' })), tags: ['Synthetic project'], rows, ...over });

// ------------------------------------------------------------------------------------------------------ the form
const MONEY = [{ ...account(61), currency: 'CAD', special: 'BANK' }, { ...account(62), currency: 'USD', special: 'BANK' }, { ...account(64), currency: 'CAD', special: 'CARD' }];
const COSTS = [{ ...account(51), group: 'EXPENSE' }, { ...account(52), group: 'EXPENSE' }, { ...account(53), group: 'ASSET', asset: { category: 'COMPUTER', class: '50', needs_class: true } }, { ...account(57), group: 'LIABILITY' }, { ...account(56), group: 'INCOME' }];
const INCOME = [{ ...account(56), group: 'INCOME' }, { ...account(57), group: 'LIABILITY' }, { ...account(51), group: 'EXPENSE' }];
const SUPPLIERS = [{ id: id(5), name: MAPLE, kind: 'SUPPLIER' }, { id: id(6), name: 'Synthetic Oak Inc', kind: 'SUPPLIER' }];
const PARTIES = [...SUPPLIERS, { id: id(1), name: BIRCH, kind: 'CUSTOMER' }];
export const FILES = [{ id: id(201), name: 'synthetic receipt 1.pdf' }, { id: id(202), name: 'synthetic receipt 2 <b>.pdf' }];
const CHOICES = {
  OUT: { money: MONEY, accounts: COSTS, parties: PARTIES }, IN: { money: MONEY, accounts: INCOME, parties: [PARTIES[2], ...SUPPLIERS] }, MOVE: { money: MONEY },
  PRIVATE: { accounts: COSTS, parties: PARTIES, currencies: ['CAD', 'USD', 'CNY'], persons: [{ key: 'SHAREHOLDER:7', name: 'Synthetic Person' }, { key: 'OWNER', name: 'The owner' }] },
  JOURNAL: { accounts: [...COSTS, { ...account(61), group: 'ASSET' }, { ...account(62), group: 'ASSET', currency: 'USD' }], currencies: ['CAD', 'USD', 'CNY'] },
};
const partOf = (n, a, over = {}) => ({ n, account: id(a), account_name: OF[id(a)].name, ...(OF[id(a)].names ? { account_names: OF[id(a)].names } : {}), ...over });
const PAID = { currency: 'CAD', amount: '113.00', hst: '13.00', paper: 'MISSING' };
export const PROOF = { SHOP: { line: LINE.SHOP, day: '2026-07-08', says: 'SYNTHETIC SHOP 12 <b>', incoming: false, amount: '100.00', currency: 'CAD', account: CHEQUING, statement_id: id(301), from: '2026-07-01', to: '2026-07-09', source_id: id(211) },
  CARD: { line: LINE.CARD, day: '2026-07-05', says: 'SYNTHETIC PAYMENT THANK YOU', incoming: true, amount: '500.00', currency: 'CAD', account: CARD, statement_id: id(302), from: '2026-07-01', to: '2026-07-09', source_id: id(212) } };
const FORMS = {
  OUT: { kind: 'OUT', values: { day: '2026-07-06', account: id(61), amount: '113.00', party: id(5), what: 'Synthetic paper' }, items: [partOf(1, 51, { amount: '113.00', tax: '13', tag: 'Synthetic project', net: '100.00', hst: '13.00', gross: '113.00' })], figures: PAID },
  EMPTY: { kind: 'OUT', values: { day: '2026-07-10' }, items: [{ n: 1 }], figures: {} },
  IN: { kind: 'IN', values: { day: '2026-07-05', account: id(61), amount: '1,250.00', what: 'Synthetic desk rent', no_paper: 'YES' }, items: [partOf(1, 56, { amount: '1250.00', tax: '0', net: '1,250.00', gross: '1250.00' })], figures: { currency: 'CAD', amount: '1,250.00', paper: 'NONE' } },
  MOVE: { kind: 'MOVE', values: { day: '2026-07-04', account: id(61), to: id(64), amount: '500.00', what: 'Synthetic card payment' }, items: [], figures: { currency: 'CAD', amount: '500.00', to_amount: '500.00', to_currency: 'CAD', paper: 'NOT_NEEDED' } },
  CHANGED: { kind: 'MOVE', values: { day: '2026-07-04', account: id(61), to: id(62), amount: '140.00', to_amount: '100.00' }, items: [], figures: { currency: 'CAD', amount: '140.00', to_amount: '100.00', to_currency: 'USD', rate: '1.4', source: 'OWN', paper: 'NOT_NEEDED' } },
  PRIVATE: { kind: 'PRIVATE', values: { day: '2026-07-03', person: 'SHAREHOLDER:7', currency: 'CAD', amount: '22.60', what: 'Synthetic pens' }, items: [partOf(1, 51, { amount: '22.60', tax: '13', net: '20.00', hst: '2.60', gross: '22.60' })], figures: { currency: 'CAD', amount: '22.60', hst: '2.60', paper: 'MISSING' } },
  ASSET: { kind: 'OUT', values: { day: '2026-07-02', account: id(61), amount: '1,130.00' }, items: [partOf(1, 53, { amount: '1130.00', tax: '13', in_service: '2026-07-02', class: '50', net: '1,000.00', hst: '130.00', gross: '1130.00', asks: { category: 'COMPUTER', class: '50', needs_class: true } })], figures: { currency: 'CAD', amount: '1,130.00', hst: '130.00', paper: 'MISSING' } },
  // criterion 15.22: a bank line of 100.00 in three parts with two taxes; the last one takes the rest
  SPLIT: { kind: 'OUT', line: PROOF.SHOP, fixed: ['account', 'amount', 'day'], values: { day: '2026-07-08', account: id(61), amount: '100.00' }, figures: { currency: 'CAD', amount: '100.00', hst: '5.42', paper: 'MISSING' },
    items: [partOf(1, 51, { amount: '33.33', tax: '13', net: '29.50', hst: '3.83', gross: '33.33' }), partOf(2, 52, { amount: '33.33', net: '33.33', gross: '33.33' }), partOf(3, 57, { net: '33.34', gross: '33.34' })] },
  LINE: { kind: 'OUT', line: PROOF.SHOP, fixed: ['account', 'amount', 'day'], values: { day: '2026-07-08', account: id(61), amount: '100.00' }, items: [{ n: 1 }], figures: { currency: 'CAD', amount: '100.00' } },
  // criterion 15.21: 100.10 against 100.00
  JOURNAL: { kind: 'JOURNAL', values: { day: '2026-06-30', what: 'Synthetic correction' }, items: [{ account: id(51), debit: '100.10' }, { account: id(52), credit: '100.00' }], debit: '100.10', credit: '100.00', difference: '0.10', higher: 'DEBIT', figures: {} },
};
export const formAnswer = (kind, over = {}) => ({ ...head('FORM', { gst: { registered: true, since: '2025-01-01', method: 'REGULAR' }, originals: {} }), ...FORMS[kind], choices: { tags: ['Synthetic project'], files: FILES, ...CHOICES[FORMS[kind].kind], ...over.choices }, ...Object.fromEntries(Object.entries(over).filter(([k]) => k !== 'choices')) });
const NOW = { OUT: ['T-0001', 33], IN: ['T-0002', 34], MOVE: ['T-0003', 35], PRIVATE: ['T-0004', 38], JOURNAL: ['T-0005', 39], SPLIT: ['T-0006', 31] };
export const changeAnswer = (kind, over = {}) => { const r = formAnswer(kind, { id: BOOKING[kind], ref: NOW[kind][0], no: NOW[kind][1], version_no: 1, ...over }); delete r.line; return r; };

// ------------------------------------------------------------------------------------------------------ one transaction
const LINES = {
  OUT: [lineOf(61, '', '113.00'), lineOf(51, '100.00', '', { tag: 'Synthetic project' }), lineOf(57, '13.00', '')], IN: [lineOf(61, '1,250.00', ''), lineOf(56, '', '1,250.00')], MOVE: [lineOf(61, '', '500.00'), lineOf(64, '500.00', '')],
  PRIVATE: [lineOf(57, '', '22.60'), lineOf(51, '20.00', ''), lineOf(57, '2.60', '')], JOURNAL: [lineOf(62, '137.00', '', { foreign: '100.00', currency: 'USD', rate: '1.37', source: 'BANK_OF_CANADA', party: BIRCH }), lineOf(52, '', '137.00')], SPLIT: [lineOf(61, '', '100.00'), lineOf(51, '100.00', '')],
  SHOP: [lineOf(61, '', '100.00'), lineOf(57, '100.00', '')], BILL: [lineOf(51, '300.00', ''), lineOf(57, '', '339.00')],
};
const booking = (kind, over = {}) => { const f = FORMS[kind]; const v = f.values; return { id: BOOKING[kind], no: NOW[kind][1], number: NOW[kind][0], kind: f.kind, state: 'POSTED', version_no: 1, day: v.day, what: v.what, origin: 'PERSON', ...BY, ...(v.account ? { account: MONEY.find((a) => a.id === v.account) } : {}), ...(v.to ? { to: MONEY.find((a) => a.id === v.to) } : {}),
  ...(v.party ? { party: { id: v.party, name: MAPLE, kind: 'SUPPLIER' } } : {}), ...(f.items.length && f.kind !== 'JOURNAL' ? { parts: f.items } : {}), ...(v.person ? { person: 'Synthetic Person' } : {}), ...f.figures, ...over }; };
const history = (x) => [{ version_no: 1, state: x.state, kind: x.kind, day: x.day, says: x.says, total: x.total, origin: 'PERSON', ...BY, lines: [] }];
export function recordOf(kind, over = {}) {
  const row = ROWS[kind] ?? {};
  const f = FORMS[kind];
  const x = { no: row.no ?? NOW[kind]?.[1], kind: row.kind ?? { PRIVATE: 'COST', SPLIT: 'COST', JOURNAL: 'JOURNAL' }[kind], state: row.state ?? 'POSTED', version_no: 1, day: row.day ?? f.values.day, says: row.says ?? f.values.what ?? 'SYNTHETIC SHOP 12 <b>', total: row.out ?? row.in ?? row.amount ?? f?.figures.amount ?? '137.00', origin: kind === 'SHOP' ? 'PROGRAM' : 'PERSON', ...BY,
    ...(row.party ? { party: row.party } : {}), ...(row.paper ?? f?.figures.paper ? { paper: row.paper ?? f.figures.paper } : {}), owner: row.owner ?? (f ? { what: 'BOOKING', kind: f.kind, id: BOOKING[kind], live: true } : undefined), lines: LINES[kind] ?? [], proofs: [], doubles: [], links: [], ...(f ? { booking: booking(kind), items: [], fits: [] } : {}) };
  return { ...x, history: history(x), ...over, ...(x.booking ? { booking: { ...x.booking, ...over.booking } } : {}) };
}
export const shownAnswer = (kind, over = {}, more = {}) => head('RECORD', { originals: { [id(201)]: { file_id: 'synthetic_file_0001', name: 'synthetic receipt 1.pdf' }, [id(211)]: { file_id: 'synthetic_file_0011', name: 'synthetic statement.csv' } }, record: recordOf(kind, over), ...more });
// a bank line that waits, with everything that the program can say about it
export const WAITING = { line: LINE.SHOP, proofs: [PROOF.SHOP], proposal: { account: account(51), tax: '13', party: MAPLE, by: 'LAST' }, offers: [{ code: 'T33', kind: 'BOOKING', id: BOOKING.OUT, no: 1, number: 'Synthetic paper', day: '2026-07-06' }, { code: 'B7', kind: 'BILL', id: id(101), no: 7, number: 'SM-1007', customer: MAPLE, day: '2026-06-20' },
  { code: 'T40', kind: 'TRANSFER', id: LINE.CARD, no: 40, customer: CARD, day: '2026-07-05' }, { code: 'P4', kind: 'PAYMENT', id: id(80), no: 4, customer: MAPLE, day: '2026-07-05' }],
  near: [{ what: 'HALF', line: LINE.CARD, account: CARD, day: '2026-07-05', says: 'SYNTHETIC PAYMENT THANK YOU', incoming: true, amount: '100.00', currency: 'CAD', no: 40 }, { what: 'HALF', line: LINE.KNOWN, account: DOLLARS, day: '2026-07-06', says: 'SYNTHETIC EXCHANGE', incoming: true, amount: '73.00', currency: 'USD', no: 41 },
    { what: 'DOUBLE', line: LINE.TWICE, account: CHEQUING, day: '2026-07-08', says: 'SYNTHETIC SHOP AGAIN', incoming: false, amount: '100.00', currency: 'CAD', no: 42 }] };
