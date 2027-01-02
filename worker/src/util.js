// Small shared helpers (no I/O).

export function hex(buf) {
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export async function sha256Hex(data) {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : data;
  return hex(await crypto.subtle.digest('SHA-256', bytes));
}

export function b64url(bytes) {
  const s = btoa(String.fromCharCode(...new Uint8Array(bytes)));
  return s.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function fromB64url(s) {
  const pad = s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4);
  return Uint8Array.from(atob(pad), (c) => c.charCodeAt(0));
}

export function randomToken(n = 32) {
  return b64url(crypto.getRandomValues(new Uint8Array(n)));
}

export function escapeHtml(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}

export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// The address of a file for the person who looks at it (OD-168). A file of the person's own Google Drive opens there. A file in the
// Drive of the platform has only a number of this program (pf_...) and is opened by this application; the page puts the company into
// its address (storedFiles, called for every finished page). null: this is no number of a file.
const FILE_ID = /^[A-Za-z0-9_-]{1,200}$/;
const STORED = /^pf_[0-9a-f]{32}$/;
export function fileUrl(id, mode = 'open') {
  if (!FILE_ID.test(id ?? '')) return null;
  if (STORED.test(id)) return `/app/c/-/file/${id}`;
  return mode === 'open' ? `https://drive.google.com/open?id=${id}` : `https://drive.google.com/file/d/${id}/${mode}`;
}
// The browser shows its own PDF reader only in a frame without a sandbox; the answer of the file route allows no script by itself (web.js).
export const storedFiles = (html, company) => html
  .replace(/<iframe src="\/app\/c\/-\/file\/[^>]*>/g, (x) => x.replace(/ sandbox="[^"]*"/, ''))
  .replaceAll('"/app/c/-/file/', `"/app/c/${escapeHtml(company ?? '-')}/file/`);
