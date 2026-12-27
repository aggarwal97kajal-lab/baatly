# baatly-api (Cloudflare Worker)

Auth backend: Message Central OTP, passkeys (WebAuthn), device sessions. D1 database `baatly-db-asia`.

- Deploys automatically from `.github/workflows/deploy-server.yml` on push to `main`.
- Secrets (GitHub → Actions): `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, optional `MC_CUSTOMER_ID`, `MC_PASSWORD`.
- Without Message Central secrets the server runs in TEST mode (OTP `123456`).

Local dev: `npm ci && npx wrangler d1 migrations apply baatly-db-asia --local && npx wrangler dev`


## Running it

- **Tests:** `npm test` starts the real server with a fresh local database. A deploy only happens when they pass.
- **Rollback:** after a deploy the live server is checked (`ops/smoke.mjs`); if it isn't healthy the previous version goes live again by itself. By hand: `npx wrangler rollback`. Migrations are not undone, so they must only add things.
- **Backups:** `.github/workflows/backup.yml`, nightly, bucket `baatly-backups`, 35 days. Restore: `npx wrangler r2 object get baatly-backups/db/<date>.sql.gz --file db.sql.gz --remote`, `gunzip db.sql.gz`, create a new database, `npx wrangler d1 execute <new> --remote --file db.sql`, and put its id in the deploy. For "undo the last hours": `npx wrangler d1 time-travel restore baatly-db-asia --timestamp=…`.
- **Logs and traces:** Cloudflare › Workers › baatly-api › Observability. Every answer has an `x-request-id`; search for it as `rid`.
- **Speed:** p95 per route in `api_latency` (Settings › Admin in the app). An hour with p95 over 1 s or more than 2 % errors is logged and e-mailed (needs `RESEND_KEY`).
- **Roles:** owners come from the secret `ADMIN_PHONES` (`+91…`, comma separated). They can make others `moderator` or `admin` in the app.
- **`SERVER_SECRET`** is made by the first deploy. Never change it: two-step PINs are hashed with it.
- **Jobs:** `src/jobs.ts`. Anything slow or that may fail (notifications, telling many people) goes through `enqueue`.
