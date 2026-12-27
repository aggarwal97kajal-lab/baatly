-- from_id found user_id by username: they then see the username, not the number, even if user_id saved them.
ALTER TABLE dm_requests ADD COLUMN found INTEGER NOT NULL DEFAULT 0;
UPDATE dm_requests SET found = 1 WHERE ok = 0;
