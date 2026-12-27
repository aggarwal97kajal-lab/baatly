-- Someone found me by my username and I haven't saved them: until ok = 1 they can't call me,
-- add me to groups, or see when I'm online.
CREATE TABLE dm_requests (
  user_id    TEXT NOT NULL,
  from_id    TEXT NOT NULL,
  ok         INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, from_id)
);
CREATE INDEX dm_requests_from ON dm_requests (from_id);
