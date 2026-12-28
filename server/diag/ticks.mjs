// How long people wait for two ticks: only counts and times, no names, numbers or ids.
import { execSync } from 'node:child_process';

const q = (sql) => JSON.parse(execSync(`npx wrangler d1 execute baatly-db-asia --remote --json --command "${sql}"`, { encoding: 'utf8' }))[0].results;
const from = Math.floor(Date.now() / 3600_000) - 3;
for (const r of q(`SELECT hour, route, bucket, n, errors FROM api_latency WHERE hour >= ${from} AND (route LIKE '%delivered%' OR route LIKE 'tick%' OR route LIKE '%receipts%' OR route = 'POST /v1/messages') ORDER BY hour, route, bucket`))
  console.log(new Date(r.hour * 3600_000).toISOString().slice(11, 16), r.route, `<=${r.bucket} ms`, `x${r.n}`, r.errors ? `${r.errors} failed` : '');
