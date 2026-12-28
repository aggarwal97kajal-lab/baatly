-- Invite links of a group. expires_at / max_uses: NULL = no limit.
CREATE TABLE group_links (
  code       TEXT PRIMARY KEY,
  group_id   TEXT NOT NULL,
  by_user    TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER,
  max_uses   INTEGER,
  uses       INTEGER NOT NULL DEFAULT 0,
  off        INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_group_links ON group_links(group_id);
CREATE TABLE group_link_joins (
  code    TEXT NOT NULL,
  user_id TEXT NOT NULL,
  at      INTEGER NOT NULL,
  PRIMARY KEY (code, user_id)
);
-- Removed by an admin: a link doesn't let them back in, only an admin does.
CREATE TABLE group_removed (
  group_id TEXT NOT NULL,
  user_id  TEXT NOT NULL,
  PRIMARY KEY (group_id, user_id)
);
-- "Founder", "CA": what an admin calls a member in this group.
ALTER TABLE group_members ADD COLUMN tag TEXT;
ALTER TABLE group_members ADD COLUMN tag_color INTEGER NOT NULL DEFAULT 0;
