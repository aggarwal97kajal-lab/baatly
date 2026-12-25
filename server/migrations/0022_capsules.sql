-- Chat Capsules: the server keeps only the key, and hands it out after the date.
-- What the key opens travels end-to-end encrypted, so the server can't read it.
CREATE TABLE capsules (
  id TEXT PRIMARY KEY,
  key TEXT NOT NULL,
  open_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
