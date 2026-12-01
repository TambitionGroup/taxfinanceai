// Cloudflare Worker entry point (production wiring: Neon HTTP driver, global fetch).
import { createWorker } from './app.js';

export default createWorker();
