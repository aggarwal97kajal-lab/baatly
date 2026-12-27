-- Stories: likes, and resharing by people who are mentioned (when the owner allows sharing).
ALTER TABLE status_keys ADD COLUMN mentioned INTEGER NOT NULL DEFAULT 0;
-- liked: 0 never, 1 yes, 2 taken back (the owner is told only once).
ALTER TABLE status_views ADD COLUMN liked INTEGER NOT NULL DEFAULT 0;
ALTER TABLE status_views ADD COLUMN reshared INTEGER NOT NULL DEFAULT 0;
