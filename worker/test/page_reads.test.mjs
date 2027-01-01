// What a page asks the database (TFAI-NVR-002 R-030): every read names a tool that only reads, with parameters that the tool
// declares. A parameter that a tool does not know is refused, and the page with it.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pageRequest } from '../src/page_reads.js';

const NAMES = ['home', 'status', 'clients', 'device', 'proposal', 'settings', 'reset', 'inbox', 'processed', 'ledger', 'confirm', 'exceptions', 'record', 'decisions', 'payroll', 'period', 'invoices', 'costs',
  'gst', 'calendar', 'registers', 'tasks', 'cpa', 'workpapers', 'wp', 'trace', 'records', 'sales', 'payments', 'bills', 'entries', 'accounts', 'compare', 'change', 'reports', 'dividends'];
const ID = '11111111-1111-4111-8111-111111111111';
const YEAR = { FY: ['fiscal_year', 'period_end'], LIST: ['fiscal_year', 'period_end'], END: ['period_end'], PAY: ['year', 'period_end'], FOLDER: ['year'] };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const ASKED = ['', '?on=readings', '?on=proposals', '?on=due', '?side=INCOME&year=2025', '?check_id=9&what=ledger', `?task=${ID}`, '?folder=2025/10-Bank-Statement&kind=INVOICE', `?report=${ID}&after=20`, '?day=2026-05-20', '?interim=1', `?run=${ID}&group=AGREES&from=100`, `?kind=invoices&id=${ID}&edit=1`, '?kind=quotes&state=open&q=synthetic&from=50', `?kind=plans&new=1&customer=${ID}`, `?kind=customers&id=${ID}`, '?kind=taxes&new=1',
  `?new=payment&customer=${ID}&invoice=${ID}&line=${ID}`, `?new=refund&note=${ID}`, `?id=${ID}&edit=1`, `?statement=1&customer=${ID}&as=period&currency=CAD&first=2026-01-01&last=2026-06-30`, '?show=lines&q=synthetic&from=50', `?state=unproved&customer=${ID}`,
  `?side=EXPENSE&new=payment&customer=${ID}&invoice=${ID}`, `?side=EXPENSE&state=open&customer=${ID}&q=synthetic&from=50`, '?view=pay&from=50', '?view=waits', '?new=1', `?new=1&supplier=${ID}`, `?source=${ID}`,
  `?state=all&account=${ID}&kind=cost&paper=missing&party=ab&tag=x&first=2026-07-01&last=2026-07-31&since=2026-07-10&q=12.50&from=50`, '?id=33', '?id=33&edit=1', '?copy=33', `?line=${ID}`, `?new=in&line=${ID}`, '?new=journal', '?new=asset', '?many=1&state=clarify', '?state=archived&group=expense&q=88', `?new=1&parent=${ID}`, '?edit=accounts', '?edit=income',
  '?part=made', '?report=PROFIT_LOSS&span=Q2&basis=PAYMENT&compare=YEAR&rows=SHORT&tag=x', '?report=AR_AGING&span=DAYS&to=2026-06-30', `?report=GL_DETAIL&span=DAYS&from=2026-04-01&to=2026-06-30&account=${ID}&offset=500`, `?report=BALANCE_SHEET&line=A:${ID}&col=v&when=THEN&offset=500`, `?report=CASH_FLOW&wave=${ID}`, '?report=PAYROLL&span=PAY:2026-06-30',
  '?part=inside', '?part=inside&span=Q2&of=CASH', '?part=declared', '?months=6&value=40,000.00', '?months=x'];

test('every read of every page names a reading tool and only parameters that the tool declares (R-030, R-026)', () => {
  const seen = new Set();
  for (const name of NAMES) {
    for (const q of ASKED) {
      const { reads } = pageRequest({ name, cid: ID, id: ID }, new URL(`https://app.invalid/app/x${q}`));
      assert.ok(reads.length <= 24 && new Set(reads.map((r) => r.name)).size === reads.length, name);
      for (const r of reads) {
        const c = contract(r.tool);
        const known = Object.keys(c.properties ?? {});
        for (const k of [...Object.keys(r.input), ...Object.keys(r.ref ?? {}), ...(YEAR[r.year] ?? [])]) assert.ok(known.includes(k), `${name}: ${r.tool}.${k}`);
        assert.ok(c['x-read-only'] || r.tool === 'task_get', `${name}: ${r.tool} writes`);  // to read a task may stop one whose time has run out
        seen.add(r.tool);
      }
    }
  }
  assert.ok(seen.size > 25, String(seen.size));
});
