// Node stand-in for the `cloudflare:workers` module imported by the OAuth provider library.
export class WorkerEntrypoint {
  constructor(ctx, env) { this.ctx = ctx; this.env = env; }
}
