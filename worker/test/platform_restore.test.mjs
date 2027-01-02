// After a restore (R-222, tests/test_platform_restore.py): the platform asks for every file once, brings a missing or changed one back from its encrypted copy, says
// which original is not available, and takes nothing new for a company before its release. The "restore" itself is FX.lost, the statements that leave the database as
// tfai_recover leaves it; the restore of a real set is tested in tests/test_wp09a_recover.py. Synthetic values only.
import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import pg from 'pg';
import { FX, admin, connected, google, inbox, lately, listed, pdf, plain, uma, upload, uri, work } from './platform_tools.mjs';

const operator = new pg.Pool({ connectionString: FX.operator, max: 1 });
after(() => operator.end());
const stored = (name) => [...google.drive('store').values()].find((x) => x.name === name);
const row = async (name) => (await operator.query('SELECT id, drive_id, missing_at, checked_at FROM tfai_store_file WHERE name = $1 AND role = \'INBOX\'', [name])).rows[0];
const NAMES = ['Synthetic kept.pdf', 'Synthetic lost.pdf', 'Synthetic changed.pdf', 'Synthetic gone.pdf'];
let link;

test('before the loss every file has its encrypted copy', async () => {
  await connected();
  for (const n of NAMES) await upload(uma, FX.k1, pdf(n), n);
  await upload(uri, FX.k2, pdf('of the other company'), 'Synthetic other.pdf');
  await work();
  const n = (await operator.query('SELECT count(*) AS files, count(c.copied_at) AS copies FROM tfai_store_file f LEFT JOIN tfai_store_copy c ON c.file_id = f.id WHERE f.state = \'READY\'')).rows[0];
  assert.deepEqual([n.files, n.copies], ['5', '5'], lately());
  link = Object.fromEntries(await Promise.all(NAMES.map(async (x) => [x, listed(await uma.get(inbox(FX.k1)), x)])));
});

test('after a restore each file is asked for, and a missing or changed one comes back from its copy', async () => {
  google.drive('store').delete(stored('Synthetic lost.pdf').id);
  const changed = stored('Synthetic changed.pdf');
  changed.bytes = pdf('somebody wrote over it');
  google.drive('store').delete(stored('Synthetic gone.pdf').id);
  const gone = await row('Synthetic gone.pdf');
  const copy = [...google.drive('copies').values()].find((x) => x.name === `${gone.id}.tfai`);
  google.drive('copies').delete(copy.id);
  for (const q of FX.lost) await operator.query(q);
  assert.match(plain(await admin.get('/app/admin')), /Still to be looked at after a restore 5/);
  await connected();
  await work('2026-07-01T14:00:00Z', 4, '*/10 * * * *');  // the timer goes on with what one run leaves
  await work();
  const page = plain(await admin.get('/app/admin'));
  assert.ok(!page.includes('Still to be looked at'), page.slice(0, 900) + lately());
  assert.match(page, /Originals not available 1/);
  for (const n of NAMES.slice(0, 3)) {
    const res = await uma.raw(link[n]);
    assert.equal(res.status, 200, n + lately());
    assert.deepEqual(new Uint8Array(await res.arrayBuffer()), pdf(n));
  }
  assert.match(plain(await uma.get(link['Synthetic gone.pdf'], 409)), /The original is not available at present/);
  assert.ok((await row('Synthetic gone.pdf')).missing_at);
});

test('a company that is not released yet takes no new file, and the other pages can be read', async () => {
  const r = await uma.json('/app/upload/begin', { company_id: FX.k1, year: '2026', kind: 'INVOICE_EXPENSE', name: 'Synthetic late.pdf', size: '20', sha256: 'a'.repeat(64) });
  assert.equal(r.ok, false);
  assert.ok(listed(await uma.get(inbox(FX.k1)), 'Synthetic kept.pdf'));
});
