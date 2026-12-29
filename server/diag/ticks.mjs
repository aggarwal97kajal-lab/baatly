// Only counts: no names, numbers or ids.
import { execFileSync } from 'node:child_process';
const q = (sql) => JSON.parse(execFileSync('npx', ['wrangler', 'd1', 'execute', 'baatly-db-asia', '--remote', '--json', '--command', sql], { encoding: 'utf8' }))[0].results;
const show = (t, sql) => { try { console.log(`== ${t}`); for (const r of q(sql)) console.log(JSON.stringify(r)); } catch (e) { console.log('failed', String(e.message).slice(0, 200)); } };
show('users', 'SELECT COUNT(*) n, SUM(photo_ver > 0) ver, SUM(photo IS NOT NULL) photo, SUM(photo_ver > 0 AND photo IS NULL) broken, SUM(photo IS NOT NULL AND photo_ver = 0) hidden FROM users');
show('photo rule', "SELECT COALESCE(json_extract(NULLIF(privacy,''), '$.photo.m'), 0) m, COUNT(*) n, SUM(photo IS NOT NULL) with_photo FROM users GROUP BY 1");
show('identities', 'SELECT kind, COUNT(*) n, SUM(photo IS NOT NULL) photo FROM identities GROUP BY 1');
show('day', 'SELECT COUNT(*) n, SUM(shown >= 0) on_ FROM day_profiles');
show('contacts', 'SELECT COUNT(*) n, COUNT(DISTINCT user_id) owners FROM user_contacts');
show('sessions', 'SELECT kind, spot, COUNT(*) n FROM sessions GROUP BY 1, 2');
show('waiting phone', "SELECT json_extract(event, '$.type') t, json_extract(event, '$.status') s, COUNT(*) n, COUNT(DISTINCT to_user) who FROM inbox GROUP BY 1, 2");
show('waiting web', "SELECT json_extract(event, '$.type') t, json_extract(event, '$.status') s, COUNT(*) n FROM web_inbox GROUP BY 1, 2");
const from = Math.floor(Date.now() / 3600_000) - 30;
show('routes', `SELECT route, SUM(n) n, SUM(errors) errors FROM api_latency WHERE hour >= ${from} AND (route LIKE '%photo%' OR route LIKE '%receipts%' OR route LIKE '%batch%' OR route LIKE 'tick%' OR route LIKE '%users%' OR route LIKE '%match%' OR route LIKE '%/self%') GROUP BY 1 ORDER BY 1`);
