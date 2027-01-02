// The invented answers of the database for the page Match invoices (match.test.mjs, step7_all.mjs). Synthetic data only.
export const CID = '11111111-1111-4111-8111-111111111111';
export const id = (n) => `22222222-2222-4222-8222-${String(n).padStart(12, '0')}`;
export const key = (kind, n) => `${kind}:${id(n)}`;
export const token = (n) => `${id(n)}.1.1`;
export const Y = { name: '2025', year: 2025, start: '2025-06-10', end: '2026-05-31' };
export const bank = (n, over = {}) => ({ id: id(n), token: token(n), date: '2025-09-08', text: `SYNTHETIC SUPPLY ${n}`, amount: '113.00', currency: 'CAD', account: 'Synthetic Chequing', ...over });
export const row = (n, over = {}) => ({ key: key('SRC', n), group: 'MATCHED', side: 'EXPENSE', booked: false, source_id: id(n), record_id: id(n + 500), name: `synthetic ${n}.pdf`, copy_file_id: `Synthetic-Copy-${n}`, party: `Synthetic Supply ${n}`,
  number: `S-${n}`, issue: '2025-09-01', currency: 'CAD', total: '113.00', tax: '13.00', account: '5000', account_by: 'AI', payment: 'BANK', lines: [bank(n + 900)], asks: [], needs: [], tick: true, ...over });
export const PAID = row(1, { party: 'Synthetic <b>Supply</b>', total: '1130.00', lines: [bank(901, { amount: '1130.00' })] });
export const OPEN = row(2, { group: 'OPEN', payment: 'OPEN', lines: [], currency: 'USD', total: '45.20', tax: undefined });
export const NOACCOUNT = row(3, { group: 'OPEN', payment: undefined, lines: [], account: undefined, account_by: undefined, needs: ['account', 'payment'], tick: false });
export const ASK = row(4, { group: 'QUESTION', payment: undefined, lines: [], candidates: [bank(904, { text: 'SYNTHETIC OTHER NAME' })], asks: ['AMOUNT_ONLY', 'DUPLICATE'], needs: ['payment'], tick: false });
export const BILL = row(5, { key: key('DOC', 5), booked: true, given: 'T-Y25-0005', record_id: undefined });
export const LINE = { key: key('LINE', 6), group: 'LINE', side: 'EXPENSE', party: 'SYNTHETIC PARKING', issue: '2025-10-02', currency: 'CAD', total: '56.50', account: '5100', lines: [bank(6, { text: 'SYNTHETIC PARKING', amount: '56.50', date: '2025-10-02', account: 'Synthetic Card' })], asks: [], needs: [], tick: true };
export const READ = { key: key('FILE', 7), group: 'READ', side: 'EXPENSE', name: 'synthetic 7.pdf', copy_file_id: 'Synthetic-Copy-7', state: 'READ' };
export const group = (code, rows, more = false, count = rows.length) => ({ code, count, rows, more });
export const answer = (over = {}) => ({ ok: true, view: 'LIST', fiscal_year: 2025, year_name: '2025', period_end: '2026-05-31', books: 'WAVE', locked: false, can_confirm: true, counts: { files: 6, payment: 2, open: 2, question: 1, read: 1, booked: 1, lines: 1 },
  no_invoice: { count: 1, sums: [{ currency: 'CAD', total: '20.00' }] }, accounts: { EXPENSE: [{ account: '5000', name: 'Office', role: 'EXPENSE' }, { account: '5100', name: 'Parking & travel', role: 'EXPENSE' }], INCOME: [{ account: '4000', name: 'Sales' }] },
  persons: [{ key: `SHAREHOLDER:${id(70)}`, name: 'Synthetic Shareholder' }, { key: 'OWNER', name: 'Synthetic Owner' }],
  groups: [group('MATCHED', [PAID, BILL]), group('OPEN', [OPEN, NOACCOUNT]), group('QUESTION', [ASK]), group('READ', [READ]), group('LINE', [LINE])], ...over });
