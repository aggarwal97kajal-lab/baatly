-- A browser and the desktop app at the same time: each has its own copy of what comes in.
ALTER TABLE sessions ADD COLUMN spot TEXT NOT NULL DEFAULT 'browser';
ALTER TABLE web_links ADD COLUMN spot TEXT NOT NULL DEFAULT 'browser';

DROP TRIGGER inbox_to_web;
DROP TRIGGER web_gone;
ALTER TABLE web_inbox RENAME TO web_inbox_old;
DROP INDEX idx_web_inbox_to;
CREATE TABLE web_inbox (
  id         TEXT NOT NULL,
  sid        TEXT NOT NULL DEFAULT '',
  to_user    TEXT NOT NULL,
  event      TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (id, sid)
);
CREATE INDEX idx_web_inbox_sid ON web_inbox(sid, created_at, id);
CREATE INDEX idx_web_inbox_user ON web_inbox(to_user);
INSERT INTO web_inbox (id, sid, to_user, event, created_at)
  SELECT o.id, s.id, o.to_user, o.event, o.created_at FROM web_inbox_old o JOIN sessions s ON s.user_id = o.to_user AND s.kind = 'web';
DROP TABLE web_inbox_old;

CREATE TRIGGER inbox_to_web AFTER INSERT ON inbox
WHEN EXISTS (SELECT 1 FROM sessions WHERE user_id = NEW.to_user AND kind = 'web')
BEGIN
  INSERT OR IGNORE INTO web_inbox (id, sid, to_user, event, created_at)
    SELECT NEW.id, s.id, NEW.to_user, NEW.event, NEW.created_at FROM sessions s WHERE s.user_id = NEW.to_user AND s.kind = 'web';
END;

CREATE TRIGGER web_gone AFTER DELETE ON sessions
WHEN OLD.kind = 'web'
BEGIN
  DELETE FROM web_inbox WHERE sid = OLD.id;
END;
