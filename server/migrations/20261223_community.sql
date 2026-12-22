CREATE TABLE IF NOT EXISTS community_links (
  handle TEXT PRIMARY KEY,
  sid TEXT NOT NULL UNIQUE REFERENCES sessions(id) ON DELETE CASCADE,
  secret TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS community_log (
  uid TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  ref TEXT NOT NULL,
  touched INTEGER NOT NULL,
  PRIMARY KEY(uid,ref)
);
CREATE INDEX IF NOT EXISTS community_cleanup ON community_log(touched);
