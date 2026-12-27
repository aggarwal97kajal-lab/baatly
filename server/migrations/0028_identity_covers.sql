-- Split Identity: each circle can have a cover photo of its own.
CREATE TABLE identity_covers (
  user_id TEXT NOT NULL,
  kind    TEXT NOT NULL,
  photo   TEXT NOT NULL,
  PRIMARY KEY (user_id, kind)
);
ALTER TABLE identities ADD COLUMN cover_ver INTEGER NOT NULL DEFAULT 0;
