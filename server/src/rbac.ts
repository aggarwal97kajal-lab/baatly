import { log } from './log';
import { summary } from './metrics';
import { Env, HttpError, json, normalisePhone, now, randomId, readJson } from './util';

/** Roles for the people who run BAATLY, and what each may do. Everyone else is a 'user': nothing here. */
const PERMISSIONS = {
  user: [],
  moderator: ['reports.read', 'reports.resolve'],
  admin: ['reports.read', 'reports.resolve', 'metrics.read', 'roles.manage'],
} as const;
export type Role = keyof typeof PERMISSIONS;
export type Permission = (typeof PERMISSIONS)['admin'][number];

export const can = (role: Role, p: Permission) => (PERMISSIONS[role] as readonly string[]).includes(p);

type Me = { id: string; phone: string };
type Ctx = { req: Request; env: Env; url: URL };

/** Owners come from the ADMIN_PHONES secret, so nobody can lock them out (or in) from the app. */
const isOwner = (env: Env, phone: string) =>
  (env.ADMIN_PHONES ?? '').split(',').some((x) => x.trim().length > 7 && x.trim() === phone);

export async function roleOf(env: Env, me: Me): Promise<Role> {
  if (isOwner(env, me.phone)) return 'admin';
  const r = await env.DB.prepare('SELECT role FROM user_roles WHERE user_id = ?').bind(me.id).first<{ role: string }>();
  return r && r.role in PERMISSIONS ? (r.role as Role) : 'user';
}

async function need(env: Env, me: Me, p: Permission) {
  const role = await roleOf(env, me);
  if (can(role, p)) return;
  log.warn('permission denied', { permission: p, role });
  throw new HttpError(403, 'FORBIDDEN', "You don't have permission to do this.");
}

async function audit(env: Env, me: Me, action: string, target: string) {
  await env.DB.prepare('INSERT INTO admin_audit (id, user_id, action, target, at) VALUES (?,?,?,?,?)').bind(randomId(), me.id, action, target, now()).run();
  log.info('admin action', { action, target });
}

export async function adminRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;

  if (m === 'GET' && p === '/v1/admin/metrics') {
    await need(env, me, 'metrics.read');
    const hours = Math.min(168, Math.max(1, Number(c.url.searchParams.get('hours')) || 24));
    return json(await summary(env, hours));
  }

  if (m === 'GET' && p === '/v1/admin/reports') {
    await need(env, me, 'reports.read');
    const r = await env.DB.prepare(
      `SELECT r.id, r.reason, r.evidence, r.created_at, r.reported, u.name, u.phone,
              (SELECT COUNT(*) FROM reports x WHERE x.reported = r.reported) AS total
         FROM reports r LEFT JOIN users u ON u.id = r.reported
        WHERE r.resolved_at IS NULL ORDER BY r.created_at DESC LIMIT 100`,
    ).all();
    // Reading what people reported is itself on record.
    await audit(env, me, 'reports.read', '');
    return json({ reports: r.results });
  }
  const rep = p.match(/^\/v1\/admin\/reports\/([\w-]+)\/resolve$/);
  if (m === 'POST' && rep) {
    await need(env, me, 'reports.resolve');
    await env.DB.prepare('UPDATE reports SET resolved_at = ?, resolved_by = ? WHERE id = ? AND resolved_at IS NULL').bind(now(), me.id, rep[1]).run();
    await audit(env, me, 'reports.resolve', rep[1]);
    return json({ ok: true });
  }

  if (p === '/v1/admin/roles') {
    await need(env, me, 'roles.manage');
    if (m === 'PUT') {
      const b = await readJson<{ countryCode?: string; number: string; role: string }>(c.req);
      const role = String(b.role ?? '');
      if (!(role in PERMISSIONS)) throw new HttpError(400, 'BAD_ROLE');
      const phone = normalisePhone(b.countryCode ?? '91', b.number);
      if (isOwner(env, phone)) throw new HttpError(400, 'OWNER', "An owner's role can't be changed here.");
      const u = await env.DB.prepare('SELECT id FROM users WHERE phone = ?').bind(phone).first<{ id: string }>();
      if (!u) throw new HttpError(404, 'USER_NOT_FOUND', 'Nobody on BAATLY has this number.');
      if (role === 'user') await env.DB.prepare('DELETE FROM user_roles WHERE user_id = ?').bind(u.id).run();
      else {
        await env.DB.prepare(
          'INSERT INTO user_roles (user_id, role, granted_by, created_at) VALUES (?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET role = excluded.role, granted_by = excluded.granted_by, created_at = excluded.created_at',
        )
          .bind(u.id, role, me.id, now())
          .run();
      }
      await audit(env, me, `role.${role}`, u.id);
    } else if (m !== 'GET') return null;
    const r = await env.DB.prepare('SELECT r.user_id AS id, r.role, u.name, u.phone FROM user_roles r JOIN users u ON u.id = r.user_id ORDER BY r.created_at').all();
    return json({ people: r.results });
  }
  return null;
}
