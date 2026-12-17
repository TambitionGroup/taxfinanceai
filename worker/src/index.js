// Cloudflare Worker entry point (production wiring: Neon HTTP driver, global fetch). WP00-REV-002: the global fetch
// goes through the egress allowlist before any request is served, so no code or library can reach another origin.
import { createWorker } from './app.js';
import { installGlobalEgress } from './egress.js';

installGlobalEgress();
export default createWorker();
