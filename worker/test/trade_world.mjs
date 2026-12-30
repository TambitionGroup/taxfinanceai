// The answers of catalog_list for a synthetic company, as banking/sql/trade_run.sql gives them: for worker/test/trade.test.mjs and for the pages that a real
// browser opens (worker/test/step7_browser.mjs). Synthetic values only.
export const CID = '11111111-1111-4111-8111-111111111111';
export const id = (n) => `33333333-3333-4333-8333-${String(n).padStart(12, '0')}`;
const tax = (code, name, rate, over = {}) => ({ code, origin: 'CRA', name, short: name.slice(0, 3), rate, on_top: false, recoverable: true, places: [], allowed: true, why: null, state: 'ACTIVE', ...over });
export const TAXES = [tax('HST_ON', 'HST Ontario', 13, { places: ['ON'] }), tax('GST', 'GST', 5, { places: ['AB', 'BC'] }), tax('GST_EXEMPT', 'Exempt sale', 0), tax('GST_ZERO', 'Zero-rated sale', 0), tax('T1', 'Synthetic levy', 8, { origin: 'OWN', short: 'LEVY' })];
export const CHOICES = {
  currencies: ['CAD', 'USD', 'CNY'], provinces: [{ code: 'ON', name: 'Ontario' }, { code: 'QC', name: 'Quebec' }], countries: ['AU', 'CA', 'CN', 'US'],
  accounts: [{ id: id(50), name: 'Synthetic consulting income', names: { 'zh-Hans': '咨询收入', 'zh-Hant': '諮詢收入' }, grp: 'INCOME' }, { id: id(51), name: 'Synthetic office costs', grp: 'EXPENSE' }, { id: id(52), name: 'Synthetic equipment', grp: 'ASSET' }], taxes: TAXES };
export const VALUES = {
  CUSTOMER: { name: 'Synthetic Birch & Co <b>', contact: 'Synthetic Person', email: 'books@synthetic.example', phone: '+1 416-555-0100 x12', phone_2: '416 555 0101', website: 'https://synthetic.example/a', contacts: [{ name: 'Synthetic Second', email: 'second@synthetic.example', phone: '4165550102' }],
    bill_line1: '1 Synthetic Street', bill_line2: 'Suite 2', bill_city: 'Synthetic City', bill_province: 'ON', bill_postal: 'M5V 2T6', bill_country: 'CA', ship_name: 'Synthetic Store', ship_line1: '2 Synthetic Road', ship_line2: 'Dock 1', ship_city: 'Synthetic Town', ship_province: 'New York',
    ship_postal: '10001', ship_country: 'US', ship_phone: '212 555 0100', ship_note: 'Synthetic bell', currency: 'USD', terms: 30, language: 'ZH', account: id(50), taxes: ['HST_ON', 'T1'], note: 'Synthetic note' },
  SUPPLIER: { name: 'Synthetic Maple Supply', contact: 'Synthetic Clerk', email: 'bills@synthetic.example', phone: '416 555 0110', phone_2: '416 555 0111', website: 'http://synthetic.example', contacts: [{ name: 'Synthetic Third' }], bill_line1: '3 Synthetic Lane', bill_line2: 'Unit 4', bill_city: 'Synthetic City',
    bill_province: 'QC', bill_postal: 'H2X 1Y4', bill_country: 'CA', account_number: 'SYN-77', gst_number: '123456782RT0001', currency: 'CAD', terms: 15, account: id(51), taxes: ['GST'], note: 'Synthetic note' },
  PRODUCT: { name: 'Synthetic hour', description: 'Synthetic work\nby the hour', unit: 'hour', price: '1250.00', currency: 'CAD', taxes: ['HST_ON'], income_account: id(50), cost_account: id(52) },
  TAX: { name: 'Synthetic levy', short: 'LEVY', description: 'Synthetic tax', number: 'SYN-1', recoverable: 'NO', on_top: 'YES', rates: [{ from: '2025-01-01', rate: '8' }, { from: '2025-07-01', rate: '9.975' }] },
  LOOK: { layout: 'FRAMED', colour: '1F4E79', title_quote: 'Synthetic offer', title_invoice: 'Synthetic bill', column_item: 'Synthetic item', column_quantity: 'Synthetic pieces', column_price: 'Synthetic each', column_amount: 'Synthetic sum', hide: ['TAX', 'UNIT'], notes: 'Synthetic words', footer: 'Synthetic footer',
    remind: [-3, 7], mail: { INVOICE_EN: { subject: 'Synthetic {number}', body: 'Synthetic {total}' } } },
};
export const MAIL = Object.fromEntries(['QUOTE', 'INVOICE', 'REMINDER', 'RECEIPT', 'STATEMENT'].flatMap((p) => ['EN', 'ZH', 'ZHT'].map((l) => [`${p}_${l}`, { subject: `Synthetic ${p} ${l}`, body: `Synthetic text ${p} ${l}\n{company}` }])));
const NAME = { TAX: 'Synthetic levy', LOOK: undefined };
export const recordOf = (kind, over = {}) => ({ id: id(1), no: 1, kind, version_no: 3, state: 'ACTIVE', name: kind in NAME ? NAME[kind] : VALUES[kind].name, values: VALUES[kind], origin: 'PERSON', set_at: '2026-01-05T15:00:00Z', set_by: 'Synthetic Owner', ...(kind === 'SUPPLIER' ? { t4a: 'YES' } : {}), ...over });
const head = (kind, view, over) => ({ ok: true, kind, view, day: '2026-01-05', may: true, own_books: true, ...over });
export const formAnswer = (kind, record, over = {}) => head(kind, 'FORM', { choices: ['TAX', 'LOOK'].includes(kind) ? null : CHOICES, ...(kind === 'LOOK' ? { mail: MAIL, logo: null } : {}),
  ...(record ? { record, papers: 0, versions: [{ version_no: record.version_no, state: record.state, name: record.name, values: record.values, origin: 'PERSON', set_by: 'Synthetic Owner', set_at: '2026-01-05T15:00:00Z' }] } : {}), ...over });
export const listAnswer = (kind, rows, over = {}) => head(kind, 'LIST', { state: 'ACTIVE', offset: 0, count: rows.length, active: rows.length, archived: 0, found: ['CUSTOMER', 'SUPPLIER'].includes(kind) ? 0 : undefined, rows,
  ...(kind === 'TAX' ? { registration: { registered: true, since: '2025-03-01', number: null }, source: { url: 'https://www.example.org/rates', read_on: '2026-12-30' }, ready: TAXES.filter((x) => x.origin === 'CRA') } : {}), ...over });
export const FILE = { id: id(9), kind: 'CUSTOMER', name: 'synthetic list.csv', added_at: '2026-01-05T15:00:00Z', map: { name: [1], email: [3], contact: [2, 4] }, columns: ['Name', 'First name', 'E-mail', 'Last name', 'Colour'], fields: ['name', 'contact', 'email', 'phone'], lines: 5, good: 3,
  doubtful: [{ line: 3, name: 'Synthetic Three', faults: [{ field: 'email', rule: 'F-469', says: 'This is not an e-mail address. It has the form name@domain.' }] }, { line: 5, faults: [{ field: 'name', rule: 'F-468', says: 'Enter a name.' }] }],
  sample: [{ line: 2, values: { name: '=Synthetic Two', email: 'two@synthetic.example', currency: 'CAD' } }, { line: 4, values: { name: 'Synthetic Four', currency: 'CAD' } }] };
