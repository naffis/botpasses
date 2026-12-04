# AGENTS.md

Cross-tool baseline conventions, read by Cursor and other agents. Keep it THIN: only what
applies broadly. Situational knowledge belongs in a skill (loaded on demand), not here.
Litmus test per line: "would removing this cause an agent to make a mistake?" If not, cut it.

## Stack

- TypeScript (Node.js 22.14+ for the CLI and `npm run hosted:dev`; 22.23.4+ to build the site, run tests, or run `npm run hosted`. ESM, `--experimental-strip-types`. No compile step for run)
- SQLite vault at `$VAULT_HOME` (default `$HOME/.botpasses`) · AES-256-GCM envelope encryption
- MCP (stdio + HTTP) + CLI (`npx vault` / `npm run vault -- <command>`) + loopback operator console
- Hosted origins: `https://botpasses.com`, `https://staging.botpasses.com`. Never a platform default hostname.
- Hosted identity is first-party (email OTP + TOTP). This origin is the MCP OAuth authorization server. No Clerk.
- Hosted plane KEK: prefer `VAULT_KEK_WRAPPED` + KMS. `VAULT_KEK_REQUIRE_KMS=1` refuses raw-only. Do not claim zero-knowledge.
- Hosted durability on staging/production is Postgres (Neon on the reference stack: PITR + isolated projects) plus a fail-closed encrypted `pg_dump` to R2 (`BACKUP_KEY` ≠ KEK). SQLite is the local CLI (`VAULT_HOME`) and laptop hosted-dev (`.botpasses-hosted/`). Restore: `docs/ops/restore.md`.

## Commands

- Install: `npm ci && npm --prefix site ci`, then `npm run site:build` once (tests read `site/dist`)
- Dev / CLI: `npx vault <command>` (set `VAULT_HOME` and `VAULT_MASTER_KEY`). Laptop hosted kernel: `npm run hosted:dev`
- Test: `npm test` (prefer a focused file: `node --experimental-strip-types --disable-warning=ExperimentalWarning --test --test-reporter=spec test/<file>.test.ts`)
- Typecheck: `npm run typecheck` · Lint: `npm run lint` · Postgres tests: `npm run test:pg` (needs `DATABASE_URL`)
- Browser smoke: `npm run test:smoke` (skips with a reason unless Playwright and Chromium are installed; CI installs them globally, or set `BOTPASSES_PLAYWRIGHT_PKG` / `BOTPASSES_CHROMIUM`)
- Schema: expand-only; add to `src/store/schema.ts` and a numbered file in `migrations/` (`npm run migrate` applies them; a Postgres test asserts parity)
- Console client: edit `src/hosted/client/*.ts`, then `node --experimental-strip-types --disable-warning=ExperimentalWarning scripts/build-client.ts` to regenerate the committed bundle

## Conventions

- Secrets are injected into **tool/runtime env only**. Never into model context, MCP tool results, operator console JSON, audit logs, or chat. There is no `get_secret`.
- MCP may list names, find by exact name or API host, run `setup` for a provider, request a grant, report grant status. A miss returns a path-only Botpasses `collect_url` (no HMAC). The operator types the secret on that origin. Values stay in the vault process until `vault run` or `http_request`. Tool and HTTP contracts: `docs/reference/mcp.md`, `docs/reference/http-api.md`.
- Tests must fail if a canary secret appears in a mocked LLM/agent conversation after store, grant, or use.
- `master.key`, `.botpasses/`, `.botpasses-hosted/`, `.vault/`, and `.env` stay out of git.

## Workflow

- Smallest safe change; follow existing patterns; verify with `npm test && npm run typecheck` before claiming done.
- Integration trunk: `dev`. Fleet sessions work one ticket per branch and worktree under `/Volumes/Extreme/botpasses-worktrees/`, PR to `dev`, conventional commits; see `.claude/fleet.md`. Never edit or commit in the main checkout for ticket work.

## Do not

- Commit secrets, master keys, or PII; read them from env / `$VAULT_HOME/master.key`.
- Commit operator identifiers (Neon project slugs, Linear workspace URLs, `/Users/…` paths). Those live in gitignored `.env.ops` (see `.env.ops.example`).
- Return a secret **value** from any MCP/API/CLI list/grant/audit path.
- `git stash`.
- Bind local servers to port 8787 (Cursor MCP OAuth loopback). Product HTTP listens on **8788**.
