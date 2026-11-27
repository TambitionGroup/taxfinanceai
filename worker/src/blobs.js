// W-07, W-08, W-10: R2 presigned URLs (signed locally with aws4fetch) and verification of the actual bytes.
import { AwsClient } from 'aws4fetch';
import { MAX_BYTES, sha256Hex } from './util.js';

function client(env) {
  return new AwsClient({ accessKeyId: env.R2_ACCESS_KEY_ID, secretAccessKey: env.R2_SECRET_ACCESS_KEY, service: 's3',
    region: 'auto' });
}

function objectUrl(env, key) {
  const path = key.split('/').map(encodeURIComponent).join('/');
  return new URL(`https://${env.R2_ACCOUNT_ID}.r2.cloudflarestorage.com/${env.R2_BUCKET}/${path}`);
}

async function presign(env, key, method, seconds, query = {}) {
  const url = objectUrl(env, key);
  url.searchParams.set('X-Amz-Expires', String(seconds));
  for (const [k, v] of Object.entries(query)) url.searchParams.set(k, v);
  const signed = await client(env).sign(new Request(url, { method }), { aws: { signQuery: true } });
  return signed.url;  // signed here; never fetched by the Worker
}

export function presignUpload(env, stagingKey, seconds) {
  return presign(env, stagingKey, 'PUT', seconds);
}

export function presignDownload(env, storageKey, filename, seconds = 300) {
  const safe = String(filename || 'download').replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 120);
  return presign(env, storageKey, 'GET', seconds, {
    'response-content-disposition': `attachment; filename="${safe}"`,
    'response-content-type': 'application/octet-stream',
    'response-cache-control': 'private, no-store',
  });
}

// Read the staging object, hash the actual bytes, store them content-addressed (never overwriting),
// delete the staging object. Returns {sha256, size, bytes} or {code}.
export async function verifyAndStore(env, companyId, stagingKey) {
  const obj = await env.BLOBS.get(stagingKey);
  if (!obj) return { code: 'E-UPLOAD-MISSING' };
  try {
    if (!(obj.size > 0) || obj.size > MAX_BYTES) return { code: 'E-FMT-SIZE' };
    const bytes = new Uint8Array(await obj.arrayBuffer());
    if (bytes.byteLength !== obj.size) return { code: 'E-BLOB-INTEGRITY' };
    const sha = await sha256Hex(bytes);
    const finalKey = `${companyId}/${sha.slice(0, 2)}/${sha}`;
    const existing = await env.BLOBS.head(finalKey);
    if (existing) {
      if (existing.size !== bytes.byteLength) return { code: 'E-BLOB-INTEGRITY' };
    } else {
      await env.BLOBS.put(finalKey, bytes, { sha256: sha, httpMetadata: { contentType: 'application/octet-stream' } });
    }
    return { sha256: sha, size: bytes.byteLength, bytes, storageKey: finalKey };
  } finally {
    await env.BLOBS.delete(stagingKey);
  }
}
