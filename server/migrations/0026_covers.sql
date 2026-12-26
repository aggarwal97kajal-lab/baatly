-- The wide picture behind the profile photo. Its own table: a photo and a cover together
-- could be more than one row may hold.
CREATE TABLE covers (
  user_id TEXT PRIMARY KEY,
  photo   TEXT NOT NULL,
  ver     INTEGER NOT NULL
);
ALTER TABLE users ADD COLUMN cover_ver INTEGER NOT NULL DEFAULT 0;
