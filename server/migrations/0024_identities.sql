-- Split Identity: one number, a different name / photo / about for each circle.
-- kind: family | friends | office | unknown (numbers the owner hasn't saved).
CREATE TABLE identities (
  user_id    TEXT NOT NULL,
  kind       TEXT NOT NULL,
  name       TEXT NOT NULL,
  about      TEXT NOT NULL DEFAULT '',
  photo      TEXT,
  photo_ver  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, kind)
);
-- Who is in which circle. One circle per person.
CREATE TABLE identity_people (
  user_id   TEXT NOT NULL,
  person_id TEXT NOT NULL,
  kind      TEXT NOT NULL,
  PRIMARY KEY (user_id, person_id)
);
-- How a member appears to everyone in this group. NULL: each person sees the one they'd see anyway.
ALTER TABLE group_members ADD COLUMN identity TEXT;
