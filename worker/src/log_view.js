// The log of a company on the page Status (Owner order of 2026-12-25, point 14): what the system did, in its own words, the
// newest first. The same lines are written to the log document of the company in Google Drive.
import { escapeHtml as e } from './util.js';
import { when, words } from './look.js';

const KINDS = { EVENT: 'Event', REMINDER: 'Reminder', FAULT: 'Fault', UPGRADE_REQUEST: 'Upgrade request', CORRECTION: 'Correction' };
export const logLabels = () => Object.values(KINDS);

export function logHtml(r) {
  if (!r?.ok) return '';
  const row = (x) => `<tr><td>${e(when(x.last_at ?? x.event_at))}</td><td>${e(KINDS[x.kind] ?? words(x.kind))}</td><td translate="no">${e(x.text)}</td><td>${x.state === 'OPEN' ? 'Open' : ''}</td></tr>`;
  return `<h2 id="log">Activity log</h2><p>Everything that happened in this company, the newest first.</p>${r.entries.length ? `<table class="wide"><tr><th>Time</th><th>Kind</th><th>What happened</th><th>State</th></tr>${r.entries.map(row).join('')}</table>` : '<p>No entry yet.</p>'}`;
}
