-- Roles for people who run BAATLY (group admins are separate, in group_members).
CREATE TABLE user_roles (
  user_id    TEXT PRIMARY KEY,
  role       TEXT NOT NULL,              -- 'moderator' | 'admin'
  granted_by TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
-- Who did what with those roles.
CREATE TABLE admin_audit (
  id      TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  action  TEXT NOT NULL,
  target  TEXT NOT NULL DEFAULT '',
  at      INTEGER NOT NULL
);
ALTER TABLE reports ADD COLUMN resolved_at INTEGER;
ALTER TABLE reports ADD COLUMN resolved_by TEXT;
-- How long requests take: a small histogram per hour and route, enough for p50/p95/p99.
CREATE TABLE api_latency (
  hour   INTEGER NOT NULL,
  route  TEXT NOT NULL,
  bucket INTEGER NOT NULL,               -- upper edge in ms
  n      INTEGER NOT NULL,
  errors INTEGER NOT NULL DEFAULT 0,     -- of those, 5xx
  PRIMARY KEY (hour, route, bucket)
);
