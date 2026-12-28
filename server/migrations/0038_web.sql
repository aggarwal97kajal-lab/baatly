-- BAATLY Web: a browser linked to the phone. It has a login of its own and its own copy of what comes in.
ALTER TABLE sessions ADD COLUMN kind TEXT NOT NULL DEFAULT 'phone';

-- A code on screen, waiting for the phone. Only public halves of keys and an encrypted box pass through here.
CREATE TABLE web_links (
  id          TEXT PRIMARY KEY,
  secret      TEXT NOT NULL,            -- SHA-256 of what only that browser knows
  pub         TEXT NOT NULL,            -- the browser's one-time X25519 key
  tag         TEXT,                     -- linking by number: proves pub to who types the code
  for_user    TEXT,                     -- linking by number: who may approve it
  device      TEXT NOT NULL DEFAULT '',
  user_id     TEXT,                     -- approved by
  eph         TEXT,
  box         TEXT,
  created_at  INTEGER NOT NULL,
  expires_at  INTEGER NOT NULL
);
CREATE INDEX idx_web_links_for ON web_links(for_user, expires_at);

CREATE TABLE web_inbox (
  id         TEXT PRIMARY KEY,
  to_user    TEXT NOT NULL,
  event      TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_web_inbox_to ON web_inbox(to_user, created_at, id);

-- Whatever is stored for the phone is stored for the browser too, wherever it comes from.
CREATE TRIGGER inbox_to_web AFTER INSERT ON inbox
WHEN EXISTS (SELECT 1 FROM sessions WHERE user_id = NEW.to_user AND kind = 'web')
BEGIN
  INSERT OR IGNORE INTO web_inbox (id, to_user, event, created_at) VALUES (NEW.id, NEW.to_user, NEW.event, NEW.created_at);
END;

CREATE TRIGGER web_gone AFTER DELETE ON sessions
WHEN OLD.kind = 'web' AND NOT EXISTS (SELECT 1 FROM sessions WHERE user_id = OLD.user_id AND kind = 'web')
BEGIN
  DELETE FROM web_inbox WHERE to_user = OLD.user_id;
END;
